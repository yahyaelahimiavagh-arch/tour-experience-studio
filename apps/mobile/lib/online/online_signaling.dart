import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'online_authority.dart';
import 'online_contract.dart';

const _timeout = Duration(seconds: 8);
Future<Map<String, dynamic>> _body(Stream<List<int>> stream) async {
  final bytes = BytesBuilder(copy: false), watch = Stopwatch()..start();
  await for (final chunk in stream.timeout(_timeout)) {
    if (watch.elapsed > _timeout) throw TimeoutException('Body timeout');
    if (chunk.length > onlineMaxBody - bytes.length) throw const OnlineFault(413, 'body_too_large');
    bytes.add(chunk);
  }
  return onlineObject(jsonDecode(utf8.decode(bytes.takeBytes())));
}
String? _bearer(HttpRequest request) {
  final header = request.headers.value(HttpHeaders.authorizationHeader);
  if (header == null || !header.startsWith('Bearer ')) return null;
  final token = header.substring(7);
  return isOnlineSecret(token) ? token : null;
}
class _Rate {
  _Rate(this.last);
  int last, count = 0;
}

/// Source-only HTTPS signaling service. Explicit HTTP loopback test mode is
/// unavailable on non-loopback interfaces. No static assets or media relay.
class OnlineSignalingServer {
  OnlineSignalingServer._(this._server, this.authority);
  final HttpServer _server;
  final OnlineAuthority authority;
  final _watch = Stopwatch()..start();
  final _rates = <String, _Rate>{};
  Timer? _sweep;
  int _inFlight = 0;
  bool _closed = false;
  int get port => _server.port;

  static Future<OnlineSignalingServer> start({required InternetAddress address, required int port,
    required OnlineAuthority authority, SecurityContext? tls, bool allowLoopbackTest = false}) async {
    if (tls == null && (!allowLoopbackTest || address.address != '127.0.0.1')) {
      throw ArgumentError('TLS required outside explicit IPv4 loopback tests');
    }
    final http = tls == null ? await HttpServer.bind(address, port) :
      await HttpServer.bindSecure(address, port, tls);
    http.idleTimeout = const Duration(seconds: 20);
    final server = OnlineSignalingServer._(http, authority);
    http.listen((request) => unawaited(server._handle(request)), onError: (Object error) { /* Never log handshake/request data. */ });
    server._sweep = Timer.periodic(const Duration(seconds: 5), (_) {
      authority.expire();
      server._pruneRates();
    });
    return server;
  }
  void _pruneRates() {
    final now = _watch.elapsedMilliseconds;
    _rates.removeWhere((_, rate) => now - rate.last >= 60000);
  }
  bool _allow(HttpRequest request) {
    final address = request.connectionInfo?.remoteAddress.address ?? 'unknown';
    _pruneRates();
    if (!_rates.containsKey(address) && _rates.length >= 128) return false;
    final now = _watch.elapsedMilliseconds;
    final rate = _rates.putIfAbsent(address, () => _Rate(now));
    if (now - rate.last >= 1000) { rate.last = now; rate.count = 0; }
    return ++rate.count <= 30;
  }

  Future<Map<String, dynamic>> _dispatch(HttpRequest request) async {
    if (request.uri.hasQuery || request.uri.hasFragment) throw const OnlineFault(400, 'invalid_path');
    final token = _bearer(request);
    if (token == null) throw const OnlineFault(401, 'unauthorized');
    final path = request.uri.pathSegments;
    if (path.length < 3 || path[0] != 'v1' || path[1] != 'online') {
      throw const OnlineFault(404, 'unknown_endpoint');
    }
    if (request.method == 'POST' && path.length == 3 && path[2] == 'rooms') {
      final data = await _body(request);
      if (data['version'] != onlineProtocol) throw const OnlineFault(400, 'version');
      final room = authority.create(token);
      return {'roomId': room.roomId, 'directorToken': room.token, 'invitation': room.invitation};
    }
    final id = onlineId(path[2]);
    if (path.length == 4 && request.method == 'POST' && path[3] == 'join') {
      final body = await _body(request);
      if (body['version'] != onlineProtocol || body['role'] != 'guest') {
        throw const OnlineFault(403, 'guest_only');
      }
      final guest = authority.join(id, token);
      return {'roomId': id, 'memberId': guest.memberId, 'guestToken': guest.token};
    }
    if (path.length == 5 && path[3] == 'director') {
      authority.authenticateDirector(id, token);
      final action = path[4];
      if (request.method == 'GET' && action == 'status') {
        return {'members': authority.directorStatus(id, token).map((m) => m.toJson()).toList()};
      }
      if (request.method != 'POST') throw const OnlineFault(404, 'unknown_endpoint');
      final body = await _body(request);
      switch (action) {
        case 'offer':
          authority.offer(id, token, onlineId(body['memberId']), requireOnlineAudioSdp(body['sdp'], sendOnly: true));
          break;
        case 'activate':
          authority.activate(id, token, onlineId(body['memberId']));
          break;
        case 'remove':
          authority.remove(id, token, onlineId(body['memberId']));
          break;
        case 'mute':
          final value = body['muted'];
          if (value is! bool) throw const FormatException('Boolean required');
          authority.setMuted(id, token, value);
          break;
        case 'rotate':
          return {'invitation': authority.rotateInvitation(id, token)};
        case 'lock':
          authority.lockInvitation(id, token);
          break;
        case 'end':
          authority.end(id, token);
          break;
        default:
          throw const OnlineFault(404, 'unknown_endpoint');
      }
      return {'accepted': true};
    }
    if (path.length == 6 && path[3] == 'guest') {
      final member = onlineId(path[4]), action = path[5];
      authority.authenticateGuest(id, member, token);
      if (request.method == 'GET' && action == 'status') {
        final view = authority.guestStatus(id, member, token);
        return {'stage': view.stage.name, 'offer': view.offer, 'muted': view.muted};
      }
      if (request.method != 'POST') throw const OnlineFault(404, 'unknown_endpoint');
      final body = await _body(request);
      if (action == 'answer') {
        authority.answer(id, member, token, requireOnlineAudioSdp(body['sdp'], sendOnly: false));
      } else if (action == 'leave') {
        authority.leave(id, member, token);
      } else { throw const OnlineFault(404, 'unknown_endpoint'); }
      return {'accepted': true};
    }
    throw const OnlineFault(404, 'unknown_endpoint');
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    response.headers.contentType = ContentType.json;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    response.headers.set('X-Content-Type-Options', 'nosniff');
    var counted = false;
    try {
      if (_closed) throw const OnlineFault(410, 'service_closed');
      if (_inFlight >= 32 || !_allow(request)) throw const OnlineFault(429, 'rate_limited');
      _inFlight++; counted = true;
      if (request.contentLength > onlineMaxBody) throw const OnlineFault(413, 'body_too_large');
      response.write(jsonEncode(await _dispatch(request)));
    } on OnlineFault catch (fault) {
      response.statusCode = fault.status;
      response.write(jsonEncode({'error': fault.code}));
    } on FormatException {
      response.statusCode = 400;
      response.write('{"error":"bad_request"}');
    } on TimeoutException {
      response.statusCode = 408;
      response.write('{"error":"timeout"}');
    } catch (_) {
      response.statusCode = 500;
      response.write('{"error":"request_failed"}');
    } finally {
      try { await response.close(); } catch (_) {}
      if (counted) _inFlight--;
    }
  }
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _sweep?.cancel();
    authority.close();
    _rates.clear();
    await _server.close(force: true);
  }
}

class OnlineSignalingClient {
  OnlineSignalingClient(Uri origin, {bool allowLoopbackTest = false})
      : origin = onlineOrigin(origin.toString(), allowLoopbackTest: allowLoopbackTest) {
    _http.connectionTimeout = _timeout;
    _http.findProxy = (_) => 'DIRECT';
    // Default platform certificate verification. Never override badCertificateCallback.
  }
  final Uri origin;
  final HttpClient _http = HttpClient();
  Future<Map<String, dynamic>> _request(String path, String token,
      {Map<String, dynamic>? body}) async {
    onlineId(token);
    final request = await _http.openUrl(body == null ? 'GET' : 'POST', origin.replace(path: path)).timeout(_timeout);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    if (body != null) {
      final bytes = utf8.encode(jsonEncode(body));
      if (bytes.length > onlineMaxBody) { request.abort(); throw const FormatException('Body too large'); }
      request.headers.contentType = ContentType.json;
      request.add(bytes);
    }
    final response = await request.close().timeout(_timeout);
    if (response.statusCode != 200) {
      // Never follow a redirect or echo remote error bodies/credentials.
      await response.drain<void>().timeout(_timeout);
      throw OnlineFault(response.statusCode, 'request_rejected');
    }
    return _body(response).timeout(_timeout);
  }
  Future<OnlineDirectorCredentials> create(String provision) async {
    final result = await _request('/v1/online/rooms', provision, body: {'version': onlineProtocol});
    return OnlineDirectorCredentials(onlineId(result['roomId']), onlineId(result['directorToken']), onlineId(result['invitation']));
  }
  Future<OnlineGuestCredentials> join(OnlineInvitation invite) async {
    if (invite.origin != origin) throw const FormatException('Origin mismatch');
    final result = await _request('/v1/online/${invite.roomId}/join', invite.token,
      body: {'version': onlineProtocol, 'role': 'guest'});
    if (result['roomId'] != invite.roomId) throw const FormatException('Room mismatch');
    return OnlineGuestCredentials(invite.roomId, onlineId(result['memberId']), onlineId(result['guestToken']));
  }
  String _directorPath(OnlineDirectorCredentials cred, String action) =>
      '/v1/online/${cred.roomId}/director/$action';
  String _guestPath(OnlineGuestCredentials cred, String action) =>
      '/v1/online/${cred.roomId}/guest/${cred.memberId}/$action';
  Future<List<OnlineMemberView>> directorStatus(OnlineDirectorCredentials cred) async {
    final result = await _request(_directorPath(cred, 'status'), cred.token);
    final raw = result['members'];
    if (raw is! List<dynamic> || raw.length > 5) throw const FormatException('Invalid member list');
    final members = raw.map((m) => OnlineMemberView.fromJson(onlineObject(m))).toList(growable: false);
    if (members.map((m) => m.id).toSet().length != members.length) throw const FormatException('Duplicate member');
    return members;
  }
  Future<OnlineGuestView> guestStatus(OnlineGuestCredentials cred) async =>
      OnlineGuestView.fromJson(await _request(_guestPath(cred, 'status'), cred.token));
  Future<void> _directorAction(OnlineDirectorCredentials cred, String action, Map<String, dynamic> body) async {
    final result = await _request(_directorPath(cred, action), cred.token, body: body);
    if (result['accepted'] != true) throw const FormatException('Director action rejected');
  }
  Future<void> offer(OnlineDirectorCredentials cred, String memberId, String sdp) =>
      _directorAction(cred, 'offer', {'memberId': memberId, 'sdp': requireOnlineAudioSdp(sdp, sendOnly: true)});
  Future<void> activate(OnlineDirectorCredentials cred, String memberId) =>
      _directorAction(cred, 'activate', {'memberId': memberId});
  Future<void> remove(OnlineDirectorCredentials cred, String memberId) =>
      _directorAction(cred, 'remove', {'memberId': memberId});
  Future<void> mute(OnlineDirectorCredentials cred, bool muted) =>
      _directorAction(cred, 'mute', {'muted': muted});
  Future<void> lock(OnlineDirectorCredentials cred) => _directorAction(cred, 'lock', {});
  Future<String> rotate(OnlineDirectorCredentials cred) async =>
      onlineId((await _request(_directorPath(cred, 'rotate'), cred.token, body: {}))['invitation']);
  Future<void> end(OnlineDirectorCredentials cred) => _directorAction(cred, 'end', {});
  Future<void> answer(OnlineGuestCredentials cred, String sdp) async {
    final result = await _request(_guestPath(cred, 'answer'), cred.token, body: {
      'sdp': requireOnlineAudioSdp(sdp, sendOnly: false),
    });
    if (result['accepted'] != true) throw const FormatException('Answer rejected');
  }
  Future<void> leave(OnlineGuestCredentials cred) async {
    final result = await _request(_guestPath(cred, 'leave'), cred.token, body: {});
    if (result['accepted'] != true) throw const FormatException('Leave rejected');
  }
  void close() => _http.close(force: true);
}
