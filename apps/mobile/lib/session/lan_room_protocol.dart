import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../domain.dart';
import '../media/lan_signaling.dart';
import 'room_authority.dart';

const _protocol = 1;
const _maxPayload = 96 * 1024;
const _requestTimeout = Duration(seconds: 25);

/// QR encodes this URL; token in fragment is not sent in a normal HTTP request.
/// The app explicitly parses it and sends the token in an authorization header.
class RoomInvite {
  const RoomInvite._(this.endpoint, this.token);
  final Uri endpoint;
  final String token;

  static RoomInvite parse(String text, {bool allowLoopback = false}) {
    final uri = Uri.parse(text.trim());
    final addr = InternetAddress.tryParse(uri.host);
    if (uri.scheme != 'http' || addr == null ||
        !isLanIpv4(addr, allowLoopback: allowLoopback) ||
        uri.userInfo.isNotEmpty || uri.hasQuery || !uri.hasPort ||
        uri.port < 1 || uri.port > 65535 || uri.path != '/room' ||
        !_hexToken(uri.fragment)) {
      throw const FormatException('Invalid private room invitation');
    }
    return RoomInvite._(Uri(scheme: 'http', host: addr.address, port: uri.port), uri.fragment);
  }

  @override
  String toString() => endpoint.replace(path: '/room', fragment: token).toString();
}

bool _hexToken(String value) => RegExp(r'^[a-f0-9]{32}$').hasMatch(value);
String? _bearer(HttpRequest request) {
  final value = request.headers.value(HttpHeaders.authorizationHeader);
  if (value == null || !value.startsWith('Bearer ')) return null;
  final token = value.substring(7);
  return _hexToken(token) ? token : null;
}

Future<Map<String, dynamic>> _jsonBody(Stream<List<int>> input) async {
  final data = BytesBuilder(copy: false);
  await for (final chunk in input.timeout(_requestTimeout)) {
    if (data.length + chunk.length > _maxPayload) {
      throw const RoomFault(413, 'payload_too_large');
    }
    data.add(chunk);
  }
  final decoded = jsonDecode(utf8.decode(data.takeBytes()));
  if (decoded is! Map<String, dynamic>) throw const FormatException('Expected object');
  return decoded;
}

String _sdp(Object? value) {
  if (value is! String || value.isEmpty || utf8.encode(value).length > _maxPayload - 4096) {
    throw const FormatException('Invalid media description');
  }
  return value;
}

String _id(Object? value) {
  if (value is! String || !_hexToken(value)) throw const FormatException('Invalid ID');
  return value;
}

/// Media port for dependency inversion and loopback protocol tests.
/// The real adapter creates one WebRTC peer per approved guest.
abstract interface class RoomHostMedia {
  Future<String> offer(String memberId, void Function(ConnectionStatus) onConnection);
  Future<void> accept(String memberId, String answer);
  Future<void> remove(String memberId);
  Future<void> close();
}

/// Local-only HTTP control plane. This is NOT suitable for untrusted networks.
/// All remote members subscribe as guests; no publishing/admin endpoint exists.
class LanRoomServer {
  LanRoomServer._(this._http, this.authority, this.media, this.invite, this._onChange);
  final HttpServer _http;
  final RoomAuthority authority;
  final RoomHostMedia media;
  final RoomInvite invite;
  final void Function() _onChange;
  Timer? _sweep;
  bool _closed = false;

  static Future<LanRoomServer> start({
    required InternetAddress address,
    required RoomAuthority authority,
    required RoomHostMedia media,
    required void Function() onChange,
    bool allowLoopback = false,
  }) async {
    if (!isLanIpv4(address, allowLoopback: allowLoopback)) {
      throw const FormatException('Private IPv4 required');
    }
    final http = await HttpServer.bind(address, 0);
    final invite = RoomInvite._(
      Uri(scheme: 'http', host: address.address, port: http.port),
      authority.invitation,
    );
    final server = LanRoomServer._(http, authority, media, invite, onChange);
    http.listen((request) => unawaited(server._handle(request)));
    server._sweep = Timer.periodic(const Duration(seconds: 5), (_) {
      unawaited(server._expire());
    });
    return server;
  }

  Future<void> _remove(String id) async {
    authority.remove(id);
    try { await media.remove(id); } on Object { /* Best-effort peer disposal. */ }
    _onChange();
  }

  Future<void> _expire() async {
    if (_closed) return;
    for (final id in authority.expire()) {
      await _remove(id);
    }
  }

  Future<Map<String, dynamic>> _join(HttpRequest request) async {
    final body = await _jsonBody(request);
    if (body['version'] != _protocol) throw const RoomFault(400, 'version_mismatch');
    final role = body['role'];
    if (role is! String) throw const RoomFault(400, 'role_required');
    final credentials = authority.join(_bearer(request), role: role);
    _onChange();
    try {
      final offer = await media.offer(credentials.memberId, (state) {
        authority.setConnection(credentials.memberId, state);
        _onChange();
      }).timeout(_requestTimeout);
      if (!authority.contains(credentials.memberId)) {
        throw const RoomFault(410, 'member_expired');
      }
      return {
        'version': _protocol,
        'sessionId': credentials.sessionId,
        'memberId': credentials.memberId,
        'memberToken': credentials.token,
        'offer': _sdp(offer),
      };
    } on Object {
      await _remove(credentials.memberId);
      rethrow;
    }
  }

  Future<Map<String, dynamic>> _member(HttpRequest request, String id, String action) async {
    final token = _bearer(request);
    if (action == 'status' && request.method == 'GET') {
      final view = authority.heartbeat(id, token);
      return {
        'sessionId': authority.sessionId,
        'connection': view.connection.name,
        'answered': view.answered,
        'hostMuted': authority.muted,
        'guestCount': authority.guests.length,
      };
    }
    if (action == 'leave' && request.method == 'POST') {
      authority.leave(id, token);
      await _remove(id);
      return {'left': true};
    }
    if (action == 'answer' && request.method == 'POST') {
      // Validate token before consuming and applying the media description.
      authority.heartbeat(id, token);
      final body = await _jsonBody(request);
      final answer = _sdp(body['answer']);
      authority.beginAnswer(id, token);
      try {
        await media.accept(id, answer).timeout(_requestTimeout);
        if (!authority.completeAnswer(id)) throw const RoomFault(410, 'member_expired');
      } on Object {
        await _remove(id);
        rethrow;
      }
      _onChange();
      return {'accepted': true};
    }
    throw const RoomFault(404, 'unknown_action');
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    response.headers.contentType = ContentType.json;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    try {
      if (_closed) throw const RoomFault(410, 'room_ended');
      if (request.uri.hasQuery) throw const RoomFault(400, 'query_not_supported');
      await _expire();
      final path = request.uri.pathSegments;
      Map<String, dynamic> result;
      if (request.method == 'POST' && request.uri.path == '/v1/join') {
        result = await _join(request);
      } else if (path.length == 4 && path[0] == 'v1' && path[1] == 'members' &&
          _hexToken(path[2])) {
        result = await _member(request, path[2], path[3]);
      } else {
        throw const RoomFault(404, 'unknown_endpoint');
      }
      response.write(jsonEncode(result));
    } on RoomFault catch (fault) {
      response.statusCode = fault.status;
      response.write(jsonEncode({'error': fault.code}));
    } on FormatException {
      response.statusCode = HttpStatus.badRequest;
      response.write('{"error":"bad_request"}');
    } on TimeoutException {
      response.statusCode = HttpStatus.requestTimeout;
      response.write('{"error":"timeout"}');
    } on Object {
      response.statusCode = HttpStatus.internalServerError;
      response.write('{"error":"request_failed"}');
    } finally {
      try { await response.close(); } on Object { /* disconnected client */ }
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _sweep?.cancel();
    final ids = authority.end();
    try {
      await _http.close(force: true);
    } finally {
      for (final id in ids) { await _remove(id); }
      await media.close();
      _onChange();
    }
  }
}

class RoomJoinResult {
  const RoomJoinResult(this.credentials, this.offer);
  final GuestCredentials credentials;
  final String offer;
}

class RoomRemoteStatus {
  const RoomRemoteStatus({
    required this.connection, required this.answered, required this.hostMuted,
    required this.guestCount,
  });
  final ConnectionStatus connection;
  final bool answered;
  final bool hostMuted;
  final int guestCount;
}

class LanRoomClient {
  LanRoomClient(this.invite) {
    _http.connectionTimeout = _requestTimeout;
    _http.findProxy = (_) => 'DIRECT';
  }
  final RoomInvite invite;
  final HttpClient _http = HttpClient();

  Future<Map<String, dynamic>> _request(String method, String path, String token,
      [Map<String, dynamic>? body]) async {
    final request = await _http.openUrl(method, invite.endpoint.replace(path: path))
        .timeout(_requestTimeout);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    if (body != null) {
      final bytes = utf8.encode(jsonEncode(body));
      if (bytes.length > _maxPayload) {
        request.abort();
        throw const FormatException('Payload too large');
      }
      request.headers.contentType = ContentType.json;
      request.add(bytes);
    }
    final response = await request.close().timeout(_requestTimeout);
    if (response.statusCode != HttpStatus.ok) {
      final status = response.statusCode;
      await response.drain<void>().timeout(_requestTimeout);
      throw RoomFault(status, 'request_rejected');
    }
    return _jsonBody(response);
  }

  Future<RoomJoinResult> join() async {
    final result = await _request('POST', '/v1/join', invite.token, {
      'version': _protocol, 'role': 'guest',
    });
    if (result['version'] != _protocol) throw const FormatException('Protocol mismatch');
    return RoomJoinResult(
      GuestCredentials(
        sessionId: _id(result['sessionId']), memberId: _id(result['memberId']),
        token: _id(result['memberToken']),
      ),
      _sdp(result['offer']),
    );
  }

  Future<void> answer(GuestCredentials member, String sdp) async {
    final result = await _request('POST', '/v1/members/${member.memberId}/answer',
        member.token, {'answer': _sdp(sdp)});
    if (result['accepted'] != true) throw const FormatException('Answer rejected');
  }

  Future<RoomRemoteStatus> status(GuestCredentials member) async {
    final result = await _request('GET', '/v1/members/${member.memberId}/status', member.token);
    if (result['sessionId'] != member.sessionId || result['answered'] is! bool ||
        result['hostMuted'] is! bool || result['guestCount'] is! int) {
      throw const FormatException('Invalid status');
    }
    final remote = ConnectionStatus.values.where((state) => state.name == result['connection']);
    if (remote.isEmpty) throw const FormatException('Unknown connection state');
    return RoomRemoteStatus(
      connection: remote.first, answered: result['answered'] as bool,
      hostMuted: result['hostMuted'] as bool, guestCount: result['guestCount'] as int,
    );
  }

  Future<void> leave(GuestCredentials member) async {
    await _request('POST', '/v1/members/${member.memberId}/leave', member.token);
  }

  void close() => _http.close(force: true);
}
