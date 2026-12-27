import 'dart:async';
import 'dart:typed_data';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import '../domain.dart';
import '../media/local_rtc_peer.dart';
import '../session/lan_room_protocol.dart';
import '../tour/tour_program_port.dart';
import '../visual/voice_priority.dart';
import 'pcm_wire.dart';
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
  bool get open => !closed && rtc == ConnectionStatus.connected &&
    channel?.state == RTCDataChannelState.RTCDataChannelOpen;
  void report() => onConnection(open ? ConnectionStatus.connected
    : rtc == ConnectionStatus.connected ? ConnectionStatus.connecting : rtc);
}

/// Explicit Android typed PCM candidate, not an injected WebRTC audio track.
/// Media travels over a data-only DTLS/SCTP peer. Guests publish no data.
/// One pending send per guest; congestion drops frames, never buffers history.
class PcmRoomHostMedia implements TourRoomMedia {
  PcmRoomHostMedia._(this._canSend);
  final bool Function(String) _canSend;
  final Map<String, _ProgramPeer> _peers = {};
  final Set<String> _pending = {};
  late final NativePcmProgram _source;
  bool _closed = false, _muted = false, _faulted = false;
  @override
  TourProgramPort get program => _source;

  static Future<PcmRoomHostMedia> capture({required bool Function(String) canSend,
      required void Function() onFailure}) async {
    final media = PcmRoomHostMedia._(canSend);
    media._source = NativePcmProgram(const ProgramPlatform(), onFrame: media._frame,
      onFailure: () {
        media._faulted = true;
        media.mute(true);
        for (final entry in media._peers.values.toList()) {
          entry.onConnection(ConnectionStatus.failed);
        }
        onFailure();
      });
    try { await media._source.start(); return media; }
    catch (_) { await media.close(); rethrow; }
  }

  void _frame(PcmPacket packet) {
    if (_closed || _faulted || _muted) return;
    final binary = packet.encode();
    for (final entry in _peers.entries.toList()) {
      final member = entry.value;
      if (!member.answered || !member.open || member.busy || !_canSend(entry.key)) continue;
      member.busy = true;
      unawaited(_send(entry.key, member, binary));
    }
  }

  Future<void> _send(String id, _ProgramPeer member, Uint8List binary) async {
    try {
      final channel = member.channel!;
      // Query actual native backlog, not only a cached event counter.
      final buffered = await channel.getBufferedAmount().timeout(const Duration(milliseconds: 100));
      if (_closed || _muted || _faulted || !member.open || !_canSend(id) ||
          _peers[id] != member || buffered < 0 || buffered > 3 * pcmPacketBytes) return;
      await channel.send(RTCDataChannelMessage.fromBinary(binary)).timeout(const Duration(milliseconds: 150));
    } catch (_) {
      member.onConnection(ConnectionStatus.failed);
      await remove(id);
    } finally { member.busy = false; }
  }

  @override
  void mute(bool muted) { _muted = muted; }

  @override
  Future<VoiceHealth> voiceHealth(String memberId) async {
    // Audio RTP stats do not exist in data mode. Do not pretend healthy;
    // the existing conservative visual budget will suspend if unmeasured.
    return _peers[memberId]?.open == true ? VoiceHealth.unknown : VoiceHealth.severe;
  }

  @override
  Future<String> offer(String memberId, void Function(ConnectionStatus) onConnection) async {
    if (_closed || _faulted || !_source.sourceReady || _peers.containsKey(memberId) || !_pending.add(memberId)) {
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
        created.report();
      };
      peer.onTrack = (event) {
        event.track.enabled = false;
        created.onConnection(ConnectionStatus.failed);
        unawaited(remove(memberId));
      };
      peer.onDataChannel = (unexpected) {
        unawaited(unexpected.close());
        created.onConnection(ConnectionStatus.failed);
        unawaited(remove(memberId));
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
        } else { created.report(); }
      };
      channel.onMessage = (_) {
        // Receive-only guest: any application message revokes this data peer.
        created.onConnection(ConnectionStatus.failed);
        unawaited(remove(memberId));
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
    _pending.clear();
    final sourceClose = _source.close();
    try {
      for (final id in _peers.keys.toList()) { try { await remove(id); } catch (_) {} }
    } finally { await sourceClose; }
  }
}
