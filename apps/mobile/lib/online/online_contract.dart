import 'dart:convert';
import 'dart:math';

const onlineMaxBody = 96 * 1024;
const onlineProtocol = 1;
final _secure = Random.secure();
String onlineSecret() => List<String>.generate(32, (_) => _secure.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
bool isOnlineSecret(String value) => RegExp(r'^[0-9a-f]{64}$').hasMatch(value);
bool onlineSecretMatches(String expected, String? provided) {
  if (provided == null || expected.length != provided.length) return false;
  var difference = 0;
  for (var i = 0; i < expected.length; i++) { difference |= expected.codeUnitAt(i) ^ provided.codeUnitAt(i); }
  return difference == 0;
}
String onlineId(Object? raw) {
  if (raw is! String || !isOnlineSecret(raw)) throw const FormatException('Invalid identifier');
  return raw;
}
Map<String, dynamic> onlineObject(Object? value) {
  if (value is! Map<String, dynamic>) throw const FormatException('Object required');
  return value;
}

class OnlineFault implements Exception {
  const OnlineFault(this.status, this.code);
  final int status;
  final String code;
}

/// Scheme and origin are fixed for all subsequent calls. HTTP is permitted
/// solely in explicit loopback test mode; no bypass for TLS certificates.
Uri onlineOrigin(String raw, {bool allowLoopbackTest = false}) {
  final uri = Uri.parse(raw.trim());
  final testHttp = allowLoopbackTest && uri.scheme == 'http' && uri.host == '127.0.0.1' && uri.hasPort;
  if ((uri.scheme != 'https' && !testHttp) || uri.host.isEmpty ||
      uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment ||
      (uri.path.isNotEmpty && uri.path != '/') || uri.port < 1 || uri.port > 65535) {
    throw const FormatException('HTTPS server origin required');
  }
  return Uri(scheme: uri.scheme, host: uri.host, port: uri.hasPort ? uri.port : null);
}

class OnlineInvitation {
  const OnlineInvitation(this.origin, this.roomId, this.token);
  final Uri origin;
  final String roomId, token;
  static OnlineInvitation parse(String raw, {bool allowLoopbackTest = false}) {
    final uri = Uri.parse(raw.trim());
    final path = uri.pathSegments;
    if (uri.userInfo.isNotEmpty || uri.hasQuery || path.length != 2 || path[0] != 'join') {
      throw const FormatException('Invalid online invitation');
    }
    final origin = onlineOrigin(Uri(scheme: uri.scheme, host: uri.host,
      port: uri.hasPort ? uri.port : null).toString(), allowLoopbackTest: allowLoopbackTest);
    return OnlineInvitation(origin, onlineId(path[1]), onlineId(uri.fragment));
  }

  /// Called only by explicit UI to render/share. Never log invitations.
  String shareLink() => origin.replace(path: '/join/$roomId', fragment: token).toString();
}

class OnlineDirectorCredentials {
  const OnlineDirectorCredentials(this.roomId, this.token, this.invitation);
  final String roomId, token, invitation;
}
class OnlineGuestCredentials {
  const OnlineGuestCredentials(this.roomId, this.memberId, this.token);
  final String roomId, memberId, token;
}

enum OnlineStage { requested, offered, answered, active }

class OnlineMemberView {
  const OnlineMemberView(this.id, this.stage, this.answer);
  final String id;
  final OnlineStage stage;
  final String? answer;
  Map<String, dynamic> toJson() => {'id': id, 'stage': stage.name, 'answer': answer};
  factory OnlineMemberView.fromJson(Map<String, dynamic> json) {
    final stage = onlineStage(json['stage']);
    final answer = json['answer'];
    if ((stage == OnlineStage.answered) != (answer != null)) throw const FormatException('Invalid answer state');
    return OnlineMemberView(onlineId(json['id']), stage, answer == null ? null : requireOnlineAudioSdp(answer, sendOnly: false));
  }
}
OnlineStage onlineStage(Object? raw) {
  final matches = OnlineStage.values.where((s) => s.name == raw);
  if (matches.isEmpty) throw const FormatException('Invalid online stage');
  return matches.first;
}

class OnlineGuestView {
  const OnlineGuestView(this.stage, this.offer, this.muted);
  final OnlineStage stage;
  final String? offer;
  final bool muted;
  factory OnlineGuestView.fromJson(Map<String, dynamic> json) {
    final stage = onlineStage(json['stage']), offer = json['offer'], muted = json['muted'];
    if (muted is! bool || (stage == OnlineStage.offered) != (offer != null)) {
      throw const FormatException('Invalid online status');
    }
    return OnlineGuestView(stage, offer == null ? null : requireOnlineAudioSdp(offer, sendOnly: true), muted);
  }
}

/// Single media section with explicit one-way audio and DTLS-SRTP.
/// This is a restrictive source-level gate, not full SDP/ICE parsing.
String requireOnlineAudioSdp(Object? raw, {required bool sendOnly}) {
  if (raw is! String || raw.isEmpty || utf8.encode(raw).length > 8000 || raw.codeUnits.any((c) => c != 10 && c != 13 && c != 9 && (c < 32 || c > 126))) {
    throw const FormatException('Invalid online SDP size');
  }
  var mediaCount = 0, fingerprints = 0;
  String? sessionDirection, mediaDirection;
  const directions = {'a=sendrecv', 'a=sendonly', 'a=recvonly', 'a=inactive'};
  final fingerprint = RegExp(r'^a=fingerprint:sha-256 (?:[0-9a-fA-F]{2}:){31}[0-9a-fA-F]{2}$');
  for (final line in raw.split(RegExp(r'\r?\n')).map((s) => s.trim())) {
    if (line.startsWith('m=')) {
      mediaCount++;
      final fields = line.substring(2).split(RegExp(r'\s+'));
      if (mediaCount != 1 || fields.length < 4 || fields[0] != 'audio' ||
          fields[2] != 'UDP/TLS/RTP/SAVPF') throw const FormatException('Single secure audio section required');
      final port = int.tryParse(fields[1]);
      if (port == null || port < 1 || port > 65535) throw const FormatException('Invalid media port');
    } else if (directions.contains(line)) {
      if (mediaCount == 0) {
        if (sessionDirection != null) throw const FormatException('Duplicate direction');
        sessionDirection = line;
      } else {
        if (mediaDirection != null) throw const FormatException('Duplicate direction');
        mediaDirection = line;
      }
    } else if (line.startsWith('a=fingerprint:')) {
      if (!fingerprint.hasMatch(line)) throw const FormatException('SHA256 DTLS fingerprint required');
      fingerprints++;
    }
  }
  if (mediaCount != 1 || fingerprints == 0 ||
      (mediaDirection ?? sessionDirection) != (sendOnly ? 'a=sendonly' : 'a=recvonly')) {
    throw const FormatException('Wrong online media direction or fingerprint');
  }
  return raw;
}

/// Operator-provided ICE endpoints only; no hard-coded provider or embedded
/// secrets. First gate supports DNS names / IPv4, optional explicit port,
/// and TURN transport selector; credentials never enter signaling URLs.
class OnlineIceConfig {
  OnlineIceConfig({String stun = '', String turn = '', String username = '', String credential = ''})
    : _stun = stun.trim(), _turn = turn.trim(), _username = username.trim(), _credential = credential {
    if (_stun.isNotEmpty) _check(_stun, turn: false);
    if (_turn.isNotEmpty) {
      _check(_turn, turn: true);
      if (_username.isEmpty || _username.length > 256 || _credential.isEmpty || _credential.length > 512 ||
          _username.contains(RegExp(r'[\x00-\x1f]')) || _credential.contains(RegExp(r'[\x00-\x1f]'))) {
        throw const FormatException('TURN credentials required');
      }
    } else if (_username.isNotEmpty || _credential.isNotEmpty) {
      throw const FormatException('TURN endpoint required for credentials');
    }
  }
  final String _stun, _turn, _username, _credential;
  static void _check(String value, {required bool turn}) {
    final pattern = RegExp(turn
      ? r'^turns?:[a-zA-Z0-9.-]+(?::[0-9]{1,5})?(?:\?transport=(udp|tcp))?$'
      : r'^stuns?:[a-zA-Z0-9.-]+(?::[0-9]{1,5})?$');
    if (value.length > 256 || !pattern.hasMatch(value)) throw const FormatException('Unsupported ICE endpoint');
    final explicitPort = RegExp(r':([0-9]{1,5})(?:\?|$)').firstMatch(value);
    if (explicitPort != null) {
      final port = int.parse(explicitPort.group(1)!);
      if (port < 1 || port > 65535) throw const FormatException('Invalid ICE port');
    }
  }
  Map<String, dynamic> rtcConfiguration() => {
    'iceServers': <Map<String, dynamic>>[
      if (_stun.isNotEmpty) {'urls': [_stun]},
      if (_turn.isNotEmpty) {'urls': [_turn], 'username': _username, 'credential': _credential},
    ],
    'sdpSemantics': 'unified-plan',
  };
}
