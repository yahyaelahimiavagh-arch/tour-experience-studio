import 'dart:async';
import 'dart:typed_data';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import '../domain.dart';
import '../media/local_rtc_peer.dart';
import '../session/lan_room_protocol.dart';
import '../tour/tour_program_port.dart';
import '../visual/voice_priority.dart';
import 'pcm_wire.dart';
import 'pcm_health.dart';
import 'program_platform.dart';

abstract interface class TourRoomMedia implements RoomHostMedia {
  void mute(bool muted);
  Future<VoiceHealth> voiceHealth(String memberId);
  TourProgramPort get program;
}

class _ProgramPeer {
  _ProgramPeer(this.peer, this.onConnection);
  final RTCPeerConnection peer;
  final void Function(ConnectionStatus) onConnection;
  RTCDataChannel? channel;
  ConnectionStatus rtc = ConnectionStatus.connecting;
  bool answered = false, busy = false, closed = false;
  final meter = PcmSendMeter();
  int epoch = 0;
  ConnectionStatus? _reported;
  void invalidate() { epoch++; meter.reset(); }
  bool get open => !closed && rtc == ConnectionStatus.connected &&
    channel?.state == RTCDataChannelState.RTCDataChannelOpen;
  void report() {
    final state = open ? ConnectionStatus.connected
      : rtc == ConnectionStatus.connected ? ConnectionStatus.connecting : rtc;
    if (state == _reported) return;
    _reported = state;
    invalidate();
    onConnection(state);
  }
}

/// Explicit Android typed PCM candidate, not an injected WebRTC audio track.
/// Media travels over a data-only DTLS/SCTP peer. Guests publish no data.
/// One pending send per guest; congestion drops frames, never buffers history.
class PcmRoomHostMedia implements TourRoomMedia, BrowserPcmSource {
  PcmRoomHostMedia._(this._canSend, this._onChange, this.microphoneOnly);
  final bool microphoneOnly;
  final bool Function(String) _canSend;
  final void Function() _onChange;
  final _now = pcmMonotonicClock();
  Timer? _monitor;
  final Map<String, _ProgramPeer> _peers = {};
  final Set<String> _pending = {};
  late final NativePcmProgram _source;
  final _browserFrames = StreamController<Uint8List>.broadcast(sync: true);
  @override
  Stream<Uint8List> get browserPcmFrames => _browserFrames.stream;
  bool _closed = false, _muted = false, _faulted = false;
  @override
  TourProgramPort get program => microphoneOnly ? const UnboundTourProgramPort() : _source;
  int captureFrames = 0, capturePeak = 0, _windowPeak = 0;
  bool get failed => _faulted;
  PcmSendSnapshot? sendSnapshot(String memberId) =>
    _peers[memberId]?.meter.snapshot(_now());

  static Future<PcmRoomHostMedia> capture({required bool Function(String) canSend,
      required void Function() onFailure, required void Function() onChange,
      bool microphoneOnly = false}) async {
    final media = PcmRoomHostMedia._(canSend, onChange, microphoneOnly);
    media._source = NativePcmProgram(ProgramPlatform(microphoneOnly: microphoneOnly), onFrame: media._frame,
      onFailure: () {
        media._faulted = true;
        media.mute(true);
        if (!media._browserFrames.isClosed) unawaited(media._browserFrames.close());
        for (final id in media._peers.keys.toList()) {
          final entry = media._peers[id];
          if (entry != null) {
            entry.onConnection(ConnectionStatus.failed);
            unawaited(media._retire(id, entry));
          }
        }
        onFailure();
      });
    try {
      await media._source.start();
      media._monitor = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (!media._closed) {
          media.capturePeak = media._windowPeak;
          media._windowPeak = 0;
          media._onChange();
        }
      });
      return media;
    }
    catch (_) { await media.close(); rethrow; }
  }

  bool _eligible(String id, _ProgramPeer member) => !_closed && !_muted &&
    !_faulted && member.answered && member.open && _peers[id] == member && _canSend(id);

  void _frame(PcmPacket packet) {
    if (_closed || _faulted) return;
    captureFrames++;
    final samples = ByteData.sublistView(packet.pcm);
    for (var offset = 0; offset < pcmBytes; offset += 2) {
      final value = samples.getInt16(offset, Endian.little).abs();
      if (value > _windowPeak) _windowPeak = value;
    }
    if (_muted) return;
    final binary = packet.encode();
    if (!_browserFrames.isClosed) _browserFrames.add(binary);
    final now = _now();
    for (final entry in _peers.entries.toList()) {
      final member = entry.value;
      if (!_eligible(entry.key, member)) continue;
      member.meter.attempt(now);
      if (member.busy) { member.meter.result(now, submitted: false); continue; }
      member.busy = true;
      unawaited(_send(entry.key, member, binary, member.epoch, now));
    }
  }

  Future<void> _send(String id, _ProgramPeer member, Uint8List binary,
      int epoch, int queuedAt) async {
    bool submitted = false;
    bool current() => member.epoch == epoch && _eligible(id, member);
    try {
      final channel = member.channel!;
      final buffered = await channel.getBufferedAmount().timeout(const Duration(milliseconds: 100));
      if (!current() || !pcmMaySubmit(queuedAt: queuedAt, now: _now(),
          queuedBytes: buffered, packetBytes: binary.length)) return;
      await channel.send(RTCDataChannelMessage.fromBinary(binary)).timeout(const Duration(milliseconds: 150));
      submitted = true;
    } catch (_) {
      // A timed-out native operation may still complete. Retire this
      // exact peer even on mute/reconnect; do not affect a replacement.
      if (!_closed && _peers[id] == member) {
        member.onConnection(ConnectionStatus.failed);
        await _retire(id, member);
      }
    } finally {
      if (current()) member.meter.result(_now(), submitted: submitted);
      member.busy = false;
    }
  }

  Future<void> _retire(String id, _ProgramPeer member) async {
    if (_peers[id] != member) return;
    try { await remove(id); } catch (_) { /* Already inaccessible for sends. */ }
  }

  @override
  void mute(bool muted) {
    if (_muted == muted) return;
    _muted = muted;
    for (final member in _peers.values) { member.invalidate(); }
  }

  @override
  Future<VoiceHealth> voiceHealth(String memberId) async {
    final member = _peers[memberId];
    if (member == null || !member.open) return VoiceHealth.severe;
    if (_muted || _faulted) return VoiceHealth.unknown;
    return member.meter.snapshot(_now()).health;
  }

  @override
  Future<String> offer(String memberId, void Function(ConnectionStatus) onConnection) async {
    if (_closed || _faulted || !_source.captureReady || _peers.containsKey(memberId) || !_pending.add(memberId)) {
      throw StateError('Program peer unavailable');
    }
    RTCPeerConnection? peer;
    _ProgramPeer? member;
    try {
      peer = await createLocalPeer();
      final created = _ProgramPeer(peer, onConnection);
      member = created;
      if (_closed || !_pending.contains(memberId)) throw StateError('Invitation revoked');
      _peers[memberId] = created;
      peer.onConnectionState = (state) {
        if (_peers[memberId] != created || created.closed) return;
        created.rtc = rtcStatus(state);
        if (created.rtc == ConnectionStatus.failed || created.rtc == ConnectionStatus.disconnected) {
          created.onConnection(ConnectionStatus.failed);
          unawaited(_retire(memberId, created));
        } else { created.report(); }
      };
      peer.onTrack = (event) {
        event.track.enabled = false;
        created.onConnection(ConnectionStatus.failed);
        unawaited(_retire(memberId, created));
      };
      peer.onDataChannel = (unexpected) {
        unawaited(unexpected.close());
        created.onConnection(ConnectionStatus.failed);
        unawaited(_retire(memberId, created));
      };
      final init = RTCDataChannelInit()..ordered = false..maxRetransmits = 0;
      final channel = await peer.createDataChannel(pcmChannelLabel, init);
      if (_closed || _peers[memberId] != created) {
        await channel.close();
        throw StateError('Invitation revoked');
      }
      created.channel = channel;
      channel.onDataChannelState = (state) {
        if (_peers[memberId] != created) return;
        if (state == RTCDataChannelState.RTCDataChannelClosed ||
            state == RTCDataChannelState.RTCDataChannelClosing) {
          created.onConnection(ConnectionStatus.failed);
          unawaited(_retire(memberId, created));
        } else { created.report(); }
      };
      channel.onMessage = (_) {
        // Receive-only guest: any application message revokes this data peer.
        created.onConnection(ConnectionStatus.failed);
        unawaited(_retire(memberId, created));
      };
      final offer = await localSdp(peer, await peer.createOffer(<String, dynamic>{}));
      requirePcmDataSdp(offer);
      if (_closed || _peers[memberId] != created) throw StateError('Invitation revoked');
      return offer;
    } catch (_) {
      if (member != null && _peers[memberId] == member) { await remove(memberId); }
      else if (peer != null && member?.closed != true) { await disposePeer(peer); }
      rethrow;
    } finally { _pending.remove(memberId); }
  }

  @override
  Future<void> accept(String memberId, String answer) async {
    final member = _peers[memberId];
    if (_closed || member == null || member.closed) throw StateError('Program peer unavailable');
    requirePcmDataSdp(answer);
    await member.peer.setRemoteDescription(RTCSessionDescription(answer, 'answer'));
    if (_closed || _peers[memberId] != member) throw StateError('Program peer revoked');
    member.answered = true;
    member.report();
  }

  @override
  Future<void> remove(String memberId) async {
    _pending.remove(memberId);
    final member = _peers.remove(memberId);
    if (member == null) return;
    member.closed = true;
    member.invalidate();
    final channel = member.channel;
    member.peer.onDataChannel = null;
    try {
      if (channel != null) { channel.onMessage = null; channel.onDataChannelState = null; await channel.close(); }
    } catch (_) { /* Still dispose peer. */ }
    finally { await disposePeer(member.peer); }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _muted = true;
    _monitor?.cancel();
    _pending.clear();
    final sourceClose = _source.close();
    try {
      for (final id in _peers.keys.toList()) { try { await remove(id); } catch (_) {} }
    } finally {
      await sourceClose;
      if (!_browserFrames.isClosed) await _browserFrames.close();
    }
  }
}
