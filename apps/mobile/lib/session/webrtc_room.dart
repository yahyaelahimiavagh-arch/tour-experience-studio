import 'dart:async';
import 'dart:io';

import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../domain.dart';
import '../routes/route_manifest.dart';
import '../studio/audio_assets.dart';
import '../tour/live_route.dart';
import '../tour/live_tour_controller.dart';
import '../tour/tour_program_port.dart';
import '../program/pcm_wire.dart';
import '../program/pcm_health.dart';
import '../program/program_platform.dart';
import '../program/room_program_media.dart';
import '../pilot/listener_gate.dart';
import '../pilot/audio_diagnostics.dart';
import '../pilot/webrtc_diagnostics.dart';
import '../coordination/coordination_room.dart';
import '../coordination/coordination_models.dart';
import '../coordination/guest_location_share.dart';
import '../location/geolocator_port.dart';
import '../location/location_port.dart';
import '../media/lan_signaling.dart';
import '../media/local_rtc_peer.dart';
import '../visual/webrtc_visual_media.dart';
import '../visual/visual_room.dart';
import '../visual/voice_priority.dart';
import '../visual/still_media.dart';
import 'lan_room_protocol.dart';
import 'room_authority.dart';
import 'sdp_policy.dart';

/// One explicitly captured microphone, a separate outbound peer for each
/// guest. No music is injected and no guest publishes a microphone/camera.
class WebRtcRoomHostMedia implements TourRoomMedia {
  WebRtcRoomHostMedia._(this._microphone, this._peerFactory);
  final Future<RTCPeerConnection> Function() _peerFactory;
  final MediaStream _microphone;
  final Map<String, RTCPeerConnection> _peers = {};
  final Set<String> _pending = {};
  bool _closed = false;

  static Future<WebRtcRoomHostMedia> capture({Future<RTCPeerConnection> Function()? peerFactory}) async {
    final stream = await navigator.mediaDevices.getUserMedia(<String, dynamic>{
      'audio': <String, dynamic>{
        'echoCancellation': true, 'noiseSuppression': true, 'autoGainControl': true,
      },
      'video': false,
    });
    if (stream.getAudioTracks().length != 1 || stream.getVideoTracks().isNotEmpty) {
      for (final track in stream.getTracks()) { await track.stop(); }
      await stream.dispose();
      throw StateError('No microphone track');
    }
    return WebRtcRoomHostMedia._(stream, peerFactory ?? createLocalPeer);
  }

  @override
  TourProgramPort get program => const UnboundTourProgramPort();

  @override
  Future<VoiceHealth> voiceHealth(String memberId) async {
    final peer = _peers[memberId];
    if (_closed || peer == null) return VoiceHealth.unknown;
    try {
      final stats = await peer.getStats().timeout(const Duration(seconds: 2));
      if (_closed || _peers[memberId] != peer) return VoiceHealth.unknown;
      return classifyVoiceMetrics(stats.where((s) => s.type == 'remote-inbound-rtp' &&
        (s.values['kind'] == null || s.values['kind'] == 'audio')).map((s) => s.values));
    } catch (_) { return VoiceHealth.unknown; }
  }

  @override
  void mute(bool muted) {
    if (_closed) return;
    for (final track in _microphone.getAudioTracks()) { track.enabled = !muted; }
  }

  @override
  Future<String> offer(String memberId, void Function(ConnectionStatus) onConnection) async {
    if (_closed || _peers.containsKey(memberId) || !_pending.add(memberId)) {
      throw StateError('Peer already exists or media closed');
    }
    RTCPeerConnection? connection;
    var registered = false;
    try {
      connection = await _peerFactory();
      final current = connection;
      if (_closed || !_pending.contains(memberId)) throw StateError('Invitation revoked');
      _peers[memberId] = current;
      registered = true;
      current.onConnectionState = (state) {
        if (_peers[memberId] == current && !_closed) onConnection(rtcStatus(state));
      };
      current.onTrack = (event) {
        // Defense in depth: never enable unexpected inbound media on host.
        event.track.enabled = false;
      };
      for (final track in _microphone.getAudioTracks()) {
        await current.addTransceiver(
          track: track,
          init: RTCRtpTransceiverInit(
            direction: TransceiverDirection.SendOnly,
            streams: <MediaStream>[_microphone],
          ),
        );
      }
      final offer = await localSdp(current, await current.createOffer(<String, dynamic>{}));
      if (_closed || _peers[memberId] != current) throw StateError('Invitation revoked');
      return offer;
    } on Object {
      final ownedPeer = _peers.remove(memberId);
      if (ownedPeer != null) {
        await disposePeer(ownedPeer);
      } else if (connection != null && !registered) {
        // Creation finished after a concurrent revoke or close.
        await disposePeer(connection);
      }
      rethrow;
    } finally {
      _pending.remove(memberId);
    }
  }

  @override
  Future<void> accept(String memberId, String answer) async {
    final peer = _peers[memberId];
    if (_closed || peer == null) throw StateError('Unknown peer');
    requireReceiveOnlyAudioAnswer(answer);
    await peer.setRemoteDescription(RTCSessionDescription(answer, 'answer'));
  }

  @override
  Future<void> remove(String memberId) async {
    _pending.remove(memberId);
    final peer = _peers.remove(memberId);
    if (peer != null) await disposePeer(peer);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    mute(true);
    _closed = true;
    _pending.clear();
    final peers = _peers.values.toList(growable: false);
    _peers.clear();
    for (final peer in peers) {
      try { await disposePeer(peer); } on Object { /* Continue disposing. */ }
    }
    try {
      for (final track in _microphone.getTracks()) { await track.stop(); }
    } finally {
      await _microphone.dispose();
    }
  }
}

class LanRoomHost {
  LanRoomHost._(this.server, this.media, this.visualMedia, this.tour) {
    if (visualMedia != null) {
      _monitor = Timer.periodic(const Duration(seconds: 4), (_) => unawaited(_monitorVoice()));
    }
  }
  Timer? _monitor;
  bool _monitoring = false, _closed = false;
  Future<void> _monitorVoice() async {
    final extension = visual;
    if (_closed || _monitoring || extension == null || !extension.hasVisual ||
        extension.quality == VisualQuality.voiceOnly) return;
    _monitoring = true;
    try {
      final active = guests.where((g) => g.answered).toList(growable: false);
      final samples = await Future.wait<VoiceHealth>(active.map((g) =>
        g.connection == ConnectionStatus.connected ? media.voiceHealth(g.id) :
        Future<VoiceHealth>.value(VoiceHealth.degraded)));
      if (!_closed && extension.hasVisual) await extension.observeVoice(samples);
    } finally { _monitoring = false; }
  }
  final LanRoomServer server;
  final TourRoomMedia media;
  RoomAudioMode get audioMode => server.audioMode;
  final WebRtcVisualHostMedia? visualMedia;
  final LiveTourController? tour;
  VisualRoom? get visual => server.visual;
  CoordinationRoom? get coordination => server.coordination;
  String issueCameraInvitation() => server.issueCameraInvitation();

  static Future<LanRoomHost> start(
    InternetAddress address, {
    required void Function() onChange,
    int capacity = 5,
    RoomAudioMode audioMode = RoomAudioMode.rtcAudio,
    bool enableVisual = false,
    bool enableCoordination = false,
    bool allowOpenBrowserJoin = false,
    RouteManifest? route,
    AuthorizedAudioStore? routeAudio,
    bool Function()? stillAllowed,
  }) async {
    if (!isLanIpv4(address)) throw const FormatException('Private IPv4 required');
    if (stillAllowed?.call() == false) throw StateError('Start cancelled');
    if ((route == null) != (routeAudio == null)) throw ArgumentError('Route and audio library must be paired');
    final publisher = route == null ? null : LiveRoutePublisher(route);
    final authority = RoomAuthority(capacity: audioMode == RoomAudioMode.pcmProgram && capacity > 2 ? 2 : capacity);
    final TourRoomMedia media = audioMode == RoomAudioMode.pcmProgram
        ? await PcmRoomHostMedia.capture(canSend: authority.canStream, onChange: onChange,
          microphoneOnly: route == null, onFailure: () {
            if (authority.status == SessionStatus.active) authority.setMuted(true);
            onChange();
          })
        : await WebRtcRoomHostMedia.capture();
    final visualMedia = enableVisual ? WebRtcVisualHostMedia() : null;
    try {
      if (stillAllowed?.call() == false) throw StateError('Start cancelled');
      final server = await LanRoomServer.start(
        address: address, authority: authority, media: media, onChange: onChange,
        visualMedia: visualMedia, enableCoordination: enableCoordination, liveRoute: publisher, audioMode: audioMode,
        allowOpenBrowserJoin: allowOpenBrowserJoin,
      );
      if (stillAllowed?.call() == false) {
        media.mute(true);
        await server.close();
        throw StateError('Start cancelled');
      }
      // The default RTP path remains mic-only. Explicit PCM candidate binds
      // only after the native source has provided typed frame evidence.
      final tour = publisher == null ? null : LiveTourController(publisher: publisher,
        audio: routeAudio!, locationPort: const GeolocatorPort(), clock: MonotonicSessionClock(),
        program: media.program, onChange: onChange, failClosed: () {
          media.mute(true);
          if (authority.status == SessionStatus.active) authority.setMuted(true);
        });
      return LanRoomHost._(server, media, visualMedia, tour);
    } on Object {
      try { await visualMedia?.close(); } finally { await media.close(); }
      rethrow;
    }
  }

  String get invitation => server.invite.toString();
  String get browserAddress => '${server.invite.endpoint.host}:${server.invite.endpoint.port}';
  String get browserPin => server.browserPin;
  List<GuestView> get guests => server.authority.guests;
  bool get muted => server.authority.muted;
  int? get captureFrames => media is PcmRoomHostMedia ? (media as PcmRoomHostMedia).captureFrames : null;
  int? get capturePeak => media is PcmRoomHostMedia ? (media as PcmRoomHostMedia).capturePeak : null;
  bool get programFailed {
    final current = media;
    return current is PcmRoomHostMedia && current.failed;
  }
  PcmSendSnapshot? programSend(String memberId) {
    final current = media;
    return current is PcmRoomHostMedia ? current.sendSnapshot(memberId) : null;
  }

  void setMuted(bool muted) {
    if (_closed || (!muted && programFailed)) return;
    server.authority.setMuted(muted);
    media.mute(muted);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _monitor?.cancel();
    // Disable the microphone before waiting for HTTP/peer disposal.
    media.mute(true);
    final tourClose = tour?.close();
    try { await server.close(); } finally { await tourClose; }
  }
}

class LanRoomGuest {
  LanRoomGuest._(this._client, this.credentials, this._peer, this._onChange, this.audioMode);

  final LanRoomClient _client;
  final GuestCredentials credentials;
  final RTCPeerConnection _peer;
  final RoomAudioMode audioMode;
  NativePcmListener? _pcm;
  RTCDataChannel? _pcmChannel;
  Timer? _pcmConnectionWatch, _pcmStatusWatch;
  Future<void>? _closeFuture;
  PcmReceiveSnapshot? get programHealth => _pcm?.health;
  PcmFailure? _programFailure;
  PcmFailure? get programFailure => _programFailure ?? programHealth?.failure;
  bool get _programAllowsVisual => audioMode != RoomAudioMode.pcmProgram ||
      programHealth?.flow == PcmFlow.flowing;
  ConnectionStatus _rtcConnection = ConnectionStatus.connecting;
  final void Function() _onChange;
  final List<MediaStreamTrack> _remoteTracks = [];
  Timer? _heartbeat;
  bool _closed = false;
  bool _polling = false;
  final _listener = ListenerGate();
  int _authorityEpoch = 0;
  bool get closed => _closed;
  bool get listening => _listener.listening;
  Future<AudioRtpSnapshot?> readAudioStats() => _closed || audioMode == RoomAudioMode.pcmProgram ? Future<AudioRtpSnapshot?>.value(null) : readInboundAudioStats(_peer);
  void _syncListening() {
    for (final track in _remoteTracks) { track.enabled = _listener.listening; }
    _pcm?.setAllowed(_listener.listening);
  }

  void _programHealthChanged(PcmReceiveSnapshot health) {
    if (_closed) return;
    if (health.flow != PcmFlow.flowing) {
      if (_still != null || _stillLoading) clearStill();
      if (_video != null) unawaited(stopVideo());
    }
    _onChange();
  }

  void _endProgram(PcmFailure failure) {
    if (_closed) return;
    _programFailure = failure;
    unawaited(close());
  }

  void _watchProgramConnection() {
    if (_closed || audioMode != RoomAudioMode.pcmProgram || !_listener.answerAccepted) return;
    if (_connection == ConnectionStatus.connected) {
      _pcmConnectionWatch?.cancel();
      _pcmConnectionWatch = null;
    } else if (_connection == ConnectionStatus.failed || _connection == ConnectionStatus.disconnected) {
      _endProgram(PcmFailure.connectionEnded);
    } else {
      _pcmConnectionWatch ??= Timer(const Duration(milliseconds: pcmConnectTimeoutMs), () {
        if (!_closed && _connection != ConnectionStatus.connected) _endProgram(PcmFailure.connectionTimeout);
      });
    }
  }

  void _updateConnection() {
    if (_closed) return;
    final state = audioMode == RoomAudioMode.pcmProgram &&
      _rtcConnection == ConnectionStatus.connected &&
      _pcmChannel?.state != RTCDataChannelState.RTCDataChannelOpen
      ? ConnectionStatus.connecting : _rtcConnection;
    if (_connection != state) {
      _authorityEpoch++;
      _liveRoute = null;
      _listener.connection(state);
    }
    _connection = state;
    _watchProgramConnection();
    if (_closed) return;
    _syncListening();
    if (state != ConnectionStatus.connected) {
      clearStill();
      final share = _locationShare;
      if (share != null && share.active) unawaited(share.stop(unavailable: true));
      unawaited(stopVideo());
    } else { unawaited(refresh()); }
    _onChange();
  }
  bool _statusUnavailable = false;
  ConnectionStatus _connection = ConnectionStatus.connecting;
  RoomRemoteStatus? _remote;
  LiveRouteSnapshot? _liveRoute;
  LiveRouteSnapshot? get liveRoute => _liveRoute;
  GuestVideoReceiver? _video;
  GuestLocationShare? _locationShare;
  GuestLocationShare? get locationShare => _locationShare;
  CoordinationSnapshot? get coordination => _remote?.coordination;
  bool _foreground = true;
  void coordinationForeground(bool value) {
    if (_foreground != value) {
      _authorityEpoch++;
      _liveRoute = null;
      _listener.statusLost();
    }
    _foreground = value;
    _listener.foreground = value;
    _syncListening();
    _locationShare?.setForeground(value);
    if (value && !_closed) unawaited(refresh());
  }
  Future<void> startLocationShare() async {
    final snapshot = coordination;
    if (_closed || !_foreground || _connection != ConnectionStatus.connected ||
        snapshot == null || !snapshot.locationAllowed || _statusUnavailable) {
      throw StateError('Location sharing unavailable');
    }
    final share = _locationShare ??= GuestLocationShare(port: const GeolocatorPort(),
      clock: MonotonicSessionClock(), initialSequence: snapshot.sequence,
      consent: (sequence, enabled, policyEpoch) => _client.locationConsent(credentials, sequence, enabled, policyEpoch: policyEpoch),
      sendPosition: (sequence, lat, lon, accuracy) => _client.sharePosition(credentials, sequence, lat, lon, accuracy),
      onChange: () { if (!_closed) _onChange(); });
    share.setForeground(_foreground);
    await share.start(policyEpoch: snapshot.locationEpoch);
  }
  Future<void> acknowledgeAnnouncement(int id) async {
    await _client.acknowledge(credentials, id);
    await refresh();
  }
  Future<void> askQuestion(String text) async {
    await _client.ask(credentials, text);
    await refresh();
  }
  Future<void> withdrawQuestion(int id) async {
    await _client.withdrawQuestion(credentials, id);
    await refresh();
  }

  ApprovedStill? _still;
  int _stillGeneration = 0;
  bool _stillLoading = false;
  ApprovedStill? get still => _still;
  bool get stillLoading => _stillLoading;
  bool get stillAllowed => !_closed && _foreground && _programAllowsVisual &&
    _connection == ConnectionStatus.connected && (_remote?.stillSelected ?? false) && !_statusUnavailable;
  void clearStill() {
    _stillGeneration++;
    _still = null;
    _stillLoading = false;
    if (!_closed) _onChange();
  }
  Future<void> loadStill() async {
    if (!stillAllowed || _stillLoading) throw StateError('Image unavailable');
    final epoch = _remote!.videoEpoch, generation = ++_stillGeneration;
    _stillLoading = true;
    _onChange();
    try {
      final image = await _client.fetchStill(credentials, epoch);
      final current = await _client.status(credentials);
      if (!_closed && generation == _stillGeneration && stillAllowed &&
          current.stillSelected && current.videoEpoch == epoch && _remote?.videoEpoch == epoch) {
        _still = image;
      }
    } finally {
      if (generation == _stillGeneration) {
        _stillLoading = false;
        if (!_closed) _onChange();
      }
    }
  }
  bool get videoActive => _video != null && !_video!.closed;
  MediaStream? get videoStream => _video?.stream;
  bool get videoAllowed => !_closed && _foreground && _programAllowsVisual &&
      _connection == ConnectionStatus.connected && (_remote?.videoSelected ?? false) && !_statusUnavailable;

  ConnectionStatus get connection => _connection;
  RoomRemoteStatus? get remote => _remote;
  bool get statusUnavailable => _statusUnavailable;
  bool get muted => _listener.locallyMuted;
  bool get receivedTrack => audioMode == RoomAudioMode.pcmProgram
      ? _pcmChannel?.state == RTCDataChannelState.RTCDataChannelOpen : _remoteTracks.isNotEmpty;

  static Future<LanRoomGuest> join(String rawInvitation, {required void Function() onChange,
      RoomAudioMode audioMode = RoomAudioMode.rtcAudio, bool Function()? stillAllowed}) async {
    final invite = RoomInvite.parse(rawInvitation);
    final client = LanRoomClient(invite);
    GuestCredentials? credentials;
    RTCPeerConnection? peer;
    LanRoomGuest? created;
    try {
      if (stillAllowed?.call() == false) throw StateError('Join cancelled');
      final result = await client.join(audioMode: audioMode);
      credentials = result.credentials;
      if (stillAllowed?.call() == false) throw StateError('Join cancelled');
      peer = await createLocalPeer();
      final guest = created = LanRoomGuest._(client, credentials, peer, onChange, audioMode);
      if (stillAllowed?.call() == false) throw StateError('Join cancelled');
      if (audioMode == RoomAudioMode.pcmProgram) {
        requirePcmDataSdp(result.offer);
        final listener = guest._pcm = NativePcmListener(const ProgramPlatform(),
          onHealth: guest._programHealthChanged,
          onStall: () => unawaited(guest.refresh()),
          onFailure: () => guest._endProgram(guest.programHealth?.failure ?? PcmFailure.nativeSink));
        await listener.start();
        if (guest._closed || stillAllowed?.call() == false) throw StateError('Join cancelled');
        peer.onDataChannel = (channel) {
          if (guest._closed || guest._pcmChannel != null || channel.label != pcmChannelLabel) {
            unawaited(channel.close());
            unawaited(guest.close());
            return;
          }
          guest._pcmChannel = channel;
          channel.onDataChannelState = (state) {
            if (state == RTCDataChannelState.RTCDataChannelClosed ||
                state == RTCDataChannelState.RTCDataChannelClosing) {
              guest._endProgram(PcmFailure.connectionEnded);
            } else { guest._updateConnection(); }
          };
          channel.onMessage = (message) {
            if (guest._closed) return;
            try {
              if (!message.isBinary) throw const FormatException('Unexpected PCM media');
              listener.receive(PcmPacket.decode(message.binary));
            } on FormatException { unawaited(guest.close()); }
          };
          guest._updateConnection();
        };
      } else {
        peer.onDataChannel = (channel) {
          unawaited(channel.close());
          unawaited(guest.close());
        };
      }
      peer.onConnectionState = (state) {
        if (guest._closed) return;
        guest._rtcConnection = rtcStatus(state);
        guest._updateConnection();
      };
      peer.onTrack = (event) {
        event.track.enabled = false;
        if (guest._closed) return;
        if (audioMode != RoomAudioMode.rtcAudio || event.track.kind != 'audio' || (guest._remoteTracks.isNotEmpty &&
            !guest._remoteTracks.contains(event.track))) {
          unawaited(guest.close());
          return;
        }
        if (!guest._remoteTracks.contains(event.track)) guest._remoteTracks.add(event.track);
        guest._syncListening();
        onChange();
      };
      await peer.setRemoteDescription(RTCSessionDescription(result.offer, 'offer'));
      final answer = await localSdp(peer, await peer.createAnswer(<String, dynamic>{}));
      if (audioMode == RoomAudioMode.pcmProgram) requirePcmDataSdp(answer);
      if (guest._closed || stillAllowed?.call() == false) throw StateError('Join cancelled');
      await client.answer(credentials, answer);
      if (guest._closed || stillAllowed?.call() == false) throw StateError('Join cancelled');
      guest._listener.answerAccepted = true;
      guest._watchProgramConnection();
      if (guest._closed) throw StateError('Program connection ended');
      guest._syncListening();
      guest._heartbeat = Timer.periodic(const Duration(seconds: 8), (_) {
        unawaited(guest.refresh());
      });
      unawaited(guest.refresh());
      return guest;
    } on Object {
      if (created != null) { await created.close(); rethrow; }
      try {
        if (credentials != null) await client.leave(credentials).timeout(const Duration(seconds: 3));
      } on Object { /* A dead host cannot revoke remotely; lease expires. */ }
      client.close();
      if (peer != null) await disposePeer(peer);
      rethrow;
    }
  }

  Future<void> refresh() async {
    if (_closed || _polling) return;
    _polling = true;
    final epoch = _authorityEpoch;
    try {
      final status = await _client.status(credentials);
      if (!_closed && epoch == _authorityEpoch) {
        _pcmStatusWatch?.cancel();
        _pcmStatusWatch = null;
        if (audioMode == RoomAudioMode.pcmProgram && status.answered &&
            (status.connection == ConnectionStatus.failed || status.connection == ConnectionStatus.disconnected)) {
          _endProgram(PcmFailure.connectionEnded);
          return;
        }
        _listener.confirm(answered: status.answered, connection: status.connection, muted: status.hostMuted);
        _syncListening();
        final previousEpoch = _remote?.videoEpoch;
        _remote = status;
        _liveRoute = _foreground && _connection == ConnectionStatus.connected &&
            status.answered && status.connection == ConnectionStatus.connected ? status.liveRoute : null;
        _statusUnavailable = false;
        _locationShare?.reconcile(status.connection == ConnectionStatus.connected ? status.coordination : null);
        if (!status.stillSelected || previousEpoch != status.videoEpoch ||
            status.connection != ConnectionStatus.connected) clearStill();
        final video = _video;
        if (video != null && (!status.videoSelected ||
            (video.epoch != null && video.epoch != status.videoEpoch))) {
          unawaited(stopVideo());
        }
      }
    } on Object catch (error) {
      if (!_closed && epoch == _authorityEpoch) {
        _listener.statusLost();
        _syncListening();
        if (error is RoomFault && (error.status == 401 || error.status == 410)) {
          await close();
          return;
        }
        _statusUnavailable = true;
        if (audioMode == RoomAudioMode.pcmProgram) {
          _pcmStatusWatch ??= Timer(const Duration(milliseconds: pcmConnectTimeoutMs), () {
            if (!_closed && _statusUnavailable) _endProgram(PcmFailure.statusUnavailable);
          });
        }
        _remote = null;
        _liveRoute = null;
        _locationShare?.reconcile(null);
        clearStill();
        unawaited(stopVideo());
      }
    } finally {
      _polling = false;
      if (!_closed) _onChange();
    }
  }

  Future<void> startVideo() async {
    if (!videoAllowed || videoActive) throw StateError('Video unavailable');
    late final GuestVideoReceiver receiver;
    receiver = GuestVideoReceiver(_client, credentials, () {
      if (_video == receiver && receiver.closed) _video = null;
      if (!_closed) _onChange();
    });
    _video = receiver;
    _onChange();
    try {
      await receiver.open();
      if (!videoAllowed || (receiver.epoch != null && receiver.epoch != _remote?.videoEpoch)) {
        await receiver.close();
      }
    } catch (_) {
      if (_video == receiver) _video = null;
      if (!_closed) _onChange();
      rethrow;
    }
  }

  Future<void> stopVideo() async {
    final video = _video;
    _video = null;
    if (!_closed) _onChange();
    try { await video?.close(); } catch (_) { /* Never break guide audio. */ }
  }

  void setMuted(bool muted) {
    if (_closed) return;
    _listener.locallyMuted = muted;
    _syncListening();
    _onChange();
  }

  /// Rejoin is explicit: stop this peer and request a fresh membership,
  /// not an unverified promise of seamless or automatic continuation.
  Future<void> close() {
    final existing = _closeFuture;
    if (existing != null) return existing;
    final done = Completer<void>();
    _closeFuture = done.future;
    unawaited(() async {
      try { await _closeGuest(); } catch (_) { /* Session is locally terminal. */ }
      finally { done.complete(); }
    }());
    return done.future;
  }

  Future<void> _closeGuest() async {
    _closed = true;
    _pcmConnectionWatch?.cancel();
    _pcmConnectionWatch = null;
    _pcmStatusWatch?.cancel();
    _pcmStatusWatch = null;
    _listener.close();
    _syncListening();
    _remote = null;
    _liveRoute = null;
    _onChange();
    _heartbeat?.cancel();
    clearStill();
    final videoClose = stopVideo();
    final locationClose = _locationShare?.close();
    for (final track in _remoteTracks) { track.enabled = false; }
    final pcmClose = _pcm?.close();
    final pcmChannel = _pcmChannel;
    _pcmChannel = null;
    _peer.onDataChannel = null;
    try {
      if (pcmChannel != null) {
        pcmChannel.onMessage = null; pcmChannel.onDataChannelState = null;
        try { await pcmChannel.close(); } catch (_) {}
      }
      await disposePeer(_peer);
    } finally {
      await pcmClose;
      try {
        await _client.leave(credentials).timeout(const Duration(seconds: 3));
      } on Object { /* The short membership lease is the fallback. */ }
      try { await videoClose; } catch (_) {}
      try { await locationClose; } catch (_) {}
      _client.close();
    }
  }
}
