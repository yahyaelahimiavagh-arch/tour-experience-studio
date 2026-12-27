import 'package:flutter_webrtc/flutter_webrtc.dart';
import '../domain.dart';
import '../pilot/audio_diagnostics.dart';
import '../pilot/webrtc_diagnostics.dart';
import '../media/local_rtc_peer.dart';
import '../session/webrtc_room.dart';
import 'online_contract.dart';
import 'online_session.dart';
import 'online_signaling.dart';

class WebRtcOnlineGuestMedia implements OnlineGuestMedia {
  WebRtcOnlineGuestMedia(this.ice);
  final OnlineIceConfig ice;
  RTCPeerConnection? _peer;
  MediaStreamTrack? _track;
  bool _closed = false, _listening = false;
  bool get receivedTrack => _track != null;
  Future<AudioRtpSnapshot?> readAudioStats() => _closed ? Future<AudioRtpSnapshot?>.value(null) : readInboundAudioStats(_peer);

  @override
  Future<String> answer(String offer, void Function() onLost) async {
    requireOnlineAudioSdp(offer, sendOnly: true);
    if (_closed || _peer != null) throw StateError('Peer unavailable');
    final peer = await createPeerConnection(ice.rtcConfiguration());
    if (_closed) { await disposePeer(peer); throw StateError('Guest closed'); }
    _peer = peer;
    peer.onConnectionState = (state) {
      final connection = rtcStatus(state);
      if (!_closed && (connection == ConnectionStatus.failed || connection == ConnectionStatus.disconnected ||
          connection == ConnectionStatus.reconnecting)) onLost();
    };
    peer.onTrack = (event) {
      if (_closed || event.track.kind != 'audio' || _track != null) {
        event.track.enabled = false;
        if (!_closed) onLost();
        return;
      }
      _track = event.track;
      event.track.enabled = _listening;
    };
    try {
      await peer.setRemoteDescription(RTCSessionDescription(offer, 'offer'));
      if (_closed) throw StateError('Guest closed');
      final answer = await localSdp(peer, await peer.createAnswer(<String, dynamic>{}));
      if (_closed) throw StateError('Guest closed');
      return requireOnlineAudioSdp(answer, sendOnly: false);
    } catch (_) { await close(); rethrow; }
  }

  @override
  void setListening(bool enabled) {
    _listening = enabled && !_closed;
    _track?.enabled = _listening;
  }
  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    setListening(false);
    final peer = _peer;
    _peer = null; _track = null;
    if (peer != null) await disposePeer(peer);
  }
}

/// Provisioning credential is used once for room creation, not stored in
/// member credentials or passed to peers. Capture occurs only on UI action.
Future<OnlineDirectorSession> startOnlineDirector(Uri origin, String provision, OnlineIceConfig ice,
    void Function() onChange, {required bool Function() stillAllowed}) async {
  final client = OnlineSignalingClient(origin);
  OnlineDirectorCredentials? credentials;
  WebRtcRoomHostMedia? media;
  try {
    credentials = await client.create(provision);
    if (!stillAllowed()) throw StateError('Start cancelled');
    media = await WebRtcRoomHostMedia.capture(peerFactory: () => createPeerConnection(ice.rtcConfiguration()));
    if (!stillAllowed()) { media.mute(true); throw StateError('Start cancelled'); }
    final session = OnlineDirectorSession(client, credentials, media, setMediaMuted: media.mute, onChange: onChange);
    await session.start();
    if (session.closed || !stillAllowed()) { await session.close(); throw StateError('Online director unavailable'); }
    return session;
  } catch (_) {
    try { await media?.close(); } catch (_) {}
    try { if (credentials != null) await client.end(credentials).timeout(const Duration(seconds: 3)); } catch (_) {}
    client.close(); rethrow;
  }
}

Future<OnlineGuestSession> startOnlineGuest(OnlineInvitation invite, OnlineIceConfig ice, void Function() onChange, {required bool Function() stillAllowed}) async {
  final client = OnlineSignalingClient(invite.origin);
  OnlineGuestCredentials? credentials;
  final media = WebRtcOnlineGuestMedia(ice);
  try {
    credentials = await client.join(invite);
    if (!stillAllowed()) throw StateError('Join cancelled');
    final session = OnlineGuestSession(client, credentials, media, onChange: onChange);
    await session.start();
    if (session.closed || !stillAllowed()) { await session.close(); throw StateError('Online guest unavailable'); }
    return session;
  } catch (_) {
    try { await media.close(); } catch (_) {}
    try { if (credentials != null) await client.leave(credentials).timeout(const Duration(seconds: 3)); } catch (_) {}
    client.close(); rethrow;
  }
}
