import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../domain.dart';
import '../program/pcm_wire.dart';
import '../coordination/coordination_room.dart';
import '../coordination/coordination_models.dart';
import '../media/lan_signaling.dart';
import 'room_authority.dart';
import 'web_guest_page.dart';
import 'web_guest_pcm.dart';
import '../visual/visual_room.dart';
import '../visual/voice_priority.dart';
import '../visual/still_media.dart';
import '../tour/live_route.dart';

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

/// Separate single-use contributor invitation. The ordinary guest QR never
/// grants camera publishing permission.
class CameraInvite {
  const CameraInvite._(this.endpoint, this.token);
  final Uri endpoint;
  final String token;
  static CameraInvite parse(String raw, {bool allowLoopback = false}) {
    final uri = Uri.parse(raw.trim());
    if (uri.path != '/camera') throw const FormatException('Invalid assistant invitation');
    final parsed = RoomInvite.parse(uri.replace(path: '/room').toString(), allowLoopback: allowLoopback);
    return CameraInvite._(parsed.endpoint, parsed.token);
  }
  @override
  String toString() => endpoint.replace(path: '/camera', fragment: token).toString();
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

/// Preserve mDNS host candidates and add LAN-observed IPv4 alternatives for
/// UDP host candidates. This is a trusted-LAN interoperability fallback, not
/// proof the candidate's socket is reachable; original candidates remain.
String addLanMdnsAlternates(String sdp, String address) {
  final ip = InternetAddress.tryParse(address);
  if (ip == null || !isLanIpv4(ip)) return sdp;
  final lines = sdp.split(RegExp(r'\r?\n'));
  final output = <String>[];
  final known = lines.toSet();
  for (final line in lines) {
    output.add(line);
    if (!line.startsWith('a=candidate:')) continue;
    final fields = line.split(RegExp(r' +'));
    if (fields.length < 8 || fields[2].toLowerCase() != 'udp' ||
        !fields[4].toLowerCase().endsWith('.local') ||
        fields[6] != 'typ' || fields[7] != 'host') continue;
    fields[4] = address;
    final alternative = fields.join(' ');
    if (known.add(alternative)) output.add(alternative);
  }
  return output.join(sdp.contains('\r\n') ? '\r\n' : '\n');
}

String _id(Object? value) {
  if (value is! String || !_hexToken(value)) throw const FormatException('Invalid ID');
  return value;
}

/// Media port for dependency inversion and loopback protocol tests.
/// The real adapter creates one WebRTC peer per approved guest.
/// Explicit receive-only native PCM source for trusted-LAN HTTP guests.
abstract interface class BrowserPcmSource {
  Stream<Uint8List> get browserPcmFrames;
}

abstract interface class RoomHostMedia {
  Future<String> offer(String memberId, void Function(ConnectionStatus) onConnection);
  Future<void> accept(String memberId, String answer);
  Future<void> remove(String memberId);
  Future<void> close();
}

/// Local-only HTTP control plane. This is NOT suitable for untrusted networks.
/// Guest audio protocol remains receive-only. Optional separately authorized
/// video extension has no remote director/admin endpoint.
class LanRoomServer {
  LanRoomServer._(this._http, this.authority, this.media, this.invite, this._onChange, this.visual, this.coordination, this.liveRoute, this.audioMode, this.allowOpenBrowserJoin);
  final HttpServer _http;
  final RoomAuthority authority;
  final RoomHostMedia media;
  final RoomInvite invite;
  final VisualRoom? visual;
  final CoordinationRoom? coordination;
  final LiveRoutePublisher? liveRoute;
  final RoomAudioMode audioMode;
  final bool allowOpenBrowserJoin;
  final void Function() _onChange;
  Timer? _sweep;
  bool _closed = false;
  final String browserPin = Random.secure().nextInt(1000000).toString().padLeft(6, '0');
  final Set<String> _browserMembers = {};
  final Set<String> _directMembers = {};
  final Map<String, void Function()> _directStreams = {};
  bool get supportsBrowserPcm => audioMode == RoomAudioMode.pcmProgram && media is BrowserPcmSource;
  DateTime? _pinWindow;
  int _pinFailures = 0;
  DateTime? _openJoinWindow;
  int _openJoinAttempts = 0;

  // Only manual browser joins can use a short, rate-limited room PIN.
  String? _joinToken(HttpRequest request) {
    final full = _bearer(request);
    if (full != null) return full;
    final auth = request.headers.value(HttpHeaders.authorizationHeader);
    if (auth == null && allowOpenBrowserJoin && supportsBrowserPcm) {
      // Explicitly enabled trusted-LAN admission only; never a native,
      // assistant, remote online, or malformed/rejected credential bypass.
      final peer = request.connectionInfo?.remoteAddress;
      if (peer == null || !isLanIpv4(peer, allowLoopback: _http.address.isLoopback) ||
          request.headers.contentType?.mimeType != 'application/json') return null;
      final now = DateTime.now();
      if (_openJoinWindow == null || now.difference(_openJoinWindow!) >= const Duration(minutes: 1)) {
        _openJoinWindow = now;
        _openJoinAttempts = 0;
      }
      if (_openJoinAttempts >= 20) throw const RoomFault(429, 'join_try_later');
      _openJoinAttempts++;
      return invite.token;
    }
    if (auth == null || !RegExp(r'^Bearer [0-9]{6}$').hasMatch(auth)) return null;
    final now = DateTime.now();
    if (_pinWindow == null || now.difference(_pinWindow!) >= const Duration(minutes: 1)) {
      _pinWindow = now;
      _pinFailures = 0;
    }
    if (_pinFailures >= 10) throw const RoomFault(429, 'pin_try_later');
    if (auth.substring(7) != browserPin) {
      _pinFailures++;
      return null;
    }
    return invite.token;
  }

  static Future<LanRoomServer> start({
    required InternetAddress address,
    required RoomAuthority authority,
    required RoomHostMedia media,
    required void Function() onChange,
    bool allowLoopback = false,
    VisualHostMedia? visualMedia,
    bool enableCoordination = false,
    LiveRoutePublisher? liveRoute,
    RoomAudioMode audioMode = RoomAudioMode.rtcAudio,
    bool allowOpenBrowserJoin = false,
  }) async {
    if (!isLanIpv4(address, allowLoopback: allowLoopback)) {
      throw const FormatException('Private IPv4 required');
    }
    // Prefer a stable, easy-to-type port; fall back if already occupied.
    final http = await HttpServer.bind(address, 8080)
        .onError<SocketException>((_, __) => HttpServer.bind(address, 0));
    final invite = RoomInvite._(
      Uri(scheme: 'http', host: address.address, port: http.port),
      authority.invitation,
    );
    final visual = visualMedia == null ? null : VisualRoom(room: authority, media: visualMedia, onChange: onChange);
    final coordination = enableCoordination ? CoordinationRoom(authority, onChange: onChange) : null;
    final server = LanRoomServer._(http, authority, media, invite, onChange, visual, coordination, liveRoute, audioMode,
      allowOpenBrowserJoin && audioMode == RoomAudioMode.pcmProgram && media is BrowserPcmSource);
    http.listen((request) => unawaited(server._handle(request)));
    server._sweep = Timer.periodic(const Duration(seconds: 5), (_) {
      unawaited(server._expire());
    });
    return server;
  }

  String issueCameraInvitation() {
    final extension = visual;
    if (extension == null) throw const RoomFault(404, 'visual_disabled');
    return CameraInvite._(invite.endpoint, extension.issueInvitation()).toString();
  }

  Future<void> _remove(String id) async {
    authority.remove(id);
    _browserMembers.remove(id);
    _directMembers.remove(id);
    _directStreams.remove(id)?.call();
    coordination?.removeGuest(id);
    // Invalidate optional video without delaying audio peer removal.
    final removeVideo = visual?.removeGuest(id);
    try { await media.remove(id); } on Object { /* Best-effort peer disposal. */ }
    await removeVideo;
    _onChange();
  }

  Future<void> _expire() async {
    if (_closed) return;
    for (final id in authority.expire()) {
      await _remove(id);
    }
    coordination?.expire();
    await visual?.expire();
  }

  Future<Map<String, dynamic>> _join(HttpRequest request) async {
    final body = await _jsonBody(request);
    if (body['version'] != _protocol) throw const RoomFault(400, 'version_mismatch');
    if ((body['audioMode'] ?? RoomAudioMode.rtcAudio.name) != audioMode.name) {
      throw const RoomFault(400, 'audio_mode_mismatch');
    }
    final role = body['role'];
    if (role is! String) throw const RoomFault(400, 'role_required');
    final browser = body['browser'] == true;
    if (browser && audioMode != RoomAudioMode.rtcAudio && !supportsBrowserPcm) {
      throw const RoomFault(400, 'browser_voice_only');
    }
    if (role != SessionRole.guest.name) throw const RoomFault(403, 'guest_only');
    final credentials = authority.join(browser ? _joinToken(request) : _bearer(request), role: role);
    if (browser) _browserMembers.add(credentials.memberId);
    _onChange();
    if (browser && supportsBrowserPcm) {
      _directMembers.add(credentials.memberId);
      return {
        'version': _protocol, 'audioMode': audioMode.name, 'transport': 'httpPcm',
        'sessionId': credentials.sessionId, 'memberId': credentials.memberId,
        'memberToken': credentials.token,
      };
    }
    try {
      final offer = await media.offer(credentials.memberId, (state) {
        authority.setConnection(credentials.memberId, state);
        if (state != ConnectionStatus.connected) {
          coordination?.disconnect(credentials.memberId);
          final extension = visual;
          if (extension != null) unawaited(extension.removeGuest(credentials.memberId));
        }
        _onChange();
      }).timeout(_requestTimeout);
      if (!authority.contains(credentials.memberId)) {
        throw const RoomFault(410, 'member_expired');
      }
      return {
        'version': _protocol,
        'audioMode': audioMode.name,
        'sessionId': credentials.sessionId,
        'memberId': credentials.memberId,
        'memberToken': credentials.token,
        'offer': _sdp(browser ? addLanMdnsAlternates(offer, invite.endpoint.host) : offer),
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
        'videoSelected': visual?.selected ?? false,
        'videoEpoch': visual?.epoch ?? 0,
        'stillSelected': visual?.still != null,
        'coordination': view.answered ? coordination?.snapshot(id, token).toJson() : null,
        'liveRoute': view.answered && view.connection == ConnectionStatus.connected
            ? liveRoute?.snapshot?.toJson() : null,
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
      if (_directMembers.contains(id)) throw const RoomFault(409, 'browser_audio_stream_required');
      final body = await _jsonBody(request);
      final answer = _sdp(body['answer']);
      authority.beginAnswer(id, token);
      try {
        final peerAddress = request.connectionInfo?.remoteAddress;
        final resolved = _browserMembers.contains(id) && peerAddress != null &&
                isLanIpv4(peerAddress)
            ? addLanMdnsAlternates(answer, peerAddress.address)
            : answer;
        await media.accept(id, resolved).timeout(_requestTimeout);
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

  Future<Map<String, dynamic>> _visualRequest(HttpRequest request, List<String> path) async {
    final extension = visual;
    if (extension == null) throw const RoomFault(404, 'visual_disabled');
    final token = _bearer(request);
    if (request.method == 'POST' && request.uri.path == '/v1/camera/request') {
      final body = await _jsonBody(request);
      if (body['version'] != _protocol || body['role'] != SessionRole.contributor.name) {
        throw const RoomFault(403, 'contributor_required');
      }
      final credentials = extension.request(token);
      return {'sessionId': credentials.sessionId, 'sourceId': credentials.sourceId, 'sourceToken': credentials.token};
    }
    if (path.length != 4 || !_hexToken(path[2])) throw const RoomFault(404, 'unknown_visual_endpoint');
    final id = path[2], action = path[3];
    if (path[1] == 'camera') {
      final status = extension.status(id, token); // Authenticate before consuming SDP.
      if (action == 'status' && request.method == 'GET') {
        return {'sessionId': authority.sessionId, 'sourceId': status.sourceId,
          'state': status.state.name, 'selected': status.selected, 'quality': status.quality.name,
          'jobs': [for (final job in status.jobs) {'id': job.id, 'offerRequired': job.offerRequired, 'answer': job.answer}]};
      }
      if (action == 'publish' && request.method == 'POST') {
        final body = await _jsonBody(request);
        return {'answer': _sdp(await extension.publish(id, token, _sdp(body['offer'])))};
      }
      if ((action == 'offer' || action == 'drop') && request.method == 'POST') {
        final body = await _jsonBody(request);
        final sub = _id(body['subscriptionId']);
        if (action == 'offer') {
          extension.cameraOffer(id, token, sub, _sdp(body['offer']));
        } else {
          extension.cameraDrop(id, token, sub);
        }
        return {'accepted': true};
      }
      if (action == 'leave' && request.method == 'POST') {
        await extension.leaveCamera(id, token);
        return {'left': true};
      }
    } else if (path[1] == 'visual' && request.method == 'POST') {
      authority.heartbeat(id, token); // No guest-to-contributor credential interchange.
      if (action == 'still') {
        final body = await _jsonBody(request);
        final epoch = body['epoch'];
        if (epoch is! int || epoch < 1) throw const FormatException('Invalid still epoch');
        final image = extension.guestStill(id, token, epoch);
        return {'epoch': epoch, 'hash': image.hash, 'png': base64Encode(image.bytes)};
      }
      if (action == 'offer') {
        final result = extension.requestVideo(id, token);
        return {'subscriptionId': result.id, 'epoch': result.epoch};
      }
      if (action == 'status' || action == 'answer' || action == 'leave') {
        final body = await _jsonBody(request);
        final sub = _id(body['subscriptionId']);
        if (action == 'status') {
          final result = extension.guestStatus(id, token, sub);
          return {'subscriptionId': result.id, 'epoch': result.epoch, 'offer': result.sdp};
        }
        if (action == 'answer') {
          extension.guestAnswer(id, token, sub, _sdp(body['answer']));
          return {'accepted': true};
        }
        await extension.guestLeave(id, token, sub);
        return {'left': true};
      }
    }
    throw const RoomFault(404, 'unknown_visual_endpoint');
  }

  Future<Map<String, dynamic>> _coordinationRequest(HttpRequest request, String member, String action) async {
    final extension = coordination;
    if (extension == null || request.method != 'POST') throw const RoomFault(404, 'coordination_disabled');
    final token = _bearer(request);
    final guest = authority.heartbeat(member, token);
    if (!guest.answered) throw const RoomFault(409, 'guest_not_ready');
    final body = await _jsonBody(request);
    switch (action) {
      case 'ack':
        extension.acknowledge(member, token, positiveId(body['id']));
        break;
      case 'ask':
        extension.ask(member, token, boundedText(body['text'], 240));
        break;
      case 'withdraw':
        extension.withdraw(member, token, positiveId(body['id']));
        break;
      case 'consent':
        extension.setConsent(member, token, positiveId(body['sequence']), requiredBool(body['enabled']),
          policyEpoch: body['policyEpoch'] == null ? null : positiveId(body['policyEpoch']));
        break;
      case 'position':
        extension.updatePosition(member, token, positiveId(body['sequence']),
          coordinate(body['latitude'], 90), coordinate(body['longitude'], 180),
          coordinate(body['accuracy'], 100));
        break;
      default:
        throw const RoomFault(404, 'unknown_coordination_action');
    }
    return {'accepted': true};
  }

  // Authenticated, binary HTTP body on the same TCP path that serves the page.
  // Coalesce 10 ms packets into a bounded live queue, never unbounded history.
  Future<void> _streamBrowserAudio(HttpRequest request, String id) async {
    final token = _bearer(request);
    final member = authority.heartbeat(id, token);
    if (!supportsBrowserPcm || !_directMembers.contains(id)) {
      throw const RoomFault(409, 'stream_unavailable');
    }
    // Reopen the existing authenticated direct membership. A transport loss
    // does not allocate a new slot or renew a retired/expired membership.
    if (!member.answered) {
      authority.beginAnswer(id, token);
      if (!authority.completeAnswer(id)) throw const RoomFault(410, 'member_expired');
    }
    final source = media as BrowserPcmSource;
    final response = request.response;
    final finished = Completer<void>();
    StreamSubscription<Uint8List>? subscription;
    Timer? sender;
    final queued = <Uint8List>[];
    var busy = true;
    void finish() { if (!finished.isCompleted) finished.complete(); }
    final previous = _directStreams[id];
    _directStreams[id] = finish;
    previous?.call();
    authority.setConnection(id, ConnectionStatus.connecting);
    _onChange();
    try {
      response.headers.contentType = ContentType.binary;
      response.bufferOutput = false;
      // TESP, followed by fixed TES1 packets. Flush headers even if muted.
      response.add(const [0x54, 0x45, 0x53, 0x50]);
      unawaited(response.done.then<void>((_) => finish(), onError: (Object _, StackTrace __) => finish()));
      await response.flush().timeout(const Duration(seconds: 2));
      if (finished.isCompleted || !authority.contains(id) ||
          _directStreams[id] != finish) return;
      authority.setConnection(id, ConnectionStatus.connected);
      _onChange();
      busy = false;
      subscription = source.browserPcmFrames.listen((bytes) {
        if (finished.isCompleted || bytes.length != pcmPacketBytes) return;
        if (!authority.canStream(id)) { queued.clear(); return; }
        if (queued.length >= 20) queued.removeAt(0);
        queued.add(bytes);
      }, onError: (Object _) => finish(), onDone: finish);
      // One TCP flush for roughly four blocks, not one flush per 10 ms block.
      // A slow receiver gets at most 200 ms of unsent audio.
      sender = Timer.periodic(const Duration(milliseconds: 40), (_) {
        if (finished.isCompleted) return;
        if (!authority.canStream(id)) { queued.clear(); return; }
        if (busy || queued.isEmpty) return;
        final batch = BytesBuilder(copy: false);
        for (final packet in queued) { batch.add(packet); }
        queued.clear();
        busy = true;
        try {
          response.add(batch.takeBytes());
          unawaited(response.flush().timeout(const Duration(milliseconds: 500)).then<void>(
            (_) { busy = false; }, onError: (Object _, StackTrace __) => finish()));
        } on Object { finish(); }
      });
      await finished.future;
    } on Object {
      // The HTTP body may already be sent; retire rather than writing JSON.
    } finally {
      finish();
      sender?.cancel();
      queued.clear();
      await subscription?.cancel();
      // A superseded response may finish after the new one starts. It must
      // never disconnect that new response or release its membership.
      if (_directStreams[id] == finish) {
        _directStreams.remove(id);
        if (authority.contains(id)) {
          authority.setConnection(id, ConnectionStatus.reconnecting);
          coordination?.disconnect(id);
          final extension = visual;
          if (extension != null) unawaited(extension.removeGuest(id));
          _onChange();
        }
      }
    }
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    response.headers.contentType = ContentType.json;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    response.headers.set('X-Content-Type-Options', 'nosniff');
    response.headers.set('Referrer-Policy', 'no-referrer');
    response.headers.set('Cross-Origin-Resource-Policy', 'same-origin');
    try {
      // Bind control and web assets to the exact private IP, not a foreign
      // hostname (including one resolving to this private IP).
      if (request.headers.value(HttpHeaders.hostHeader) !=
          '${invite.endpoint.host}:${invite.endpoint.port}') {
        throw const RoomFault(403, 'host_not_allowed');
      }
      final origin = request.headers.value('origin');
      if (origin != null && origin != invite.endpoint.origin) {
        throw const RoomFault(403, 'origin_not_allowed');
      }
      if (_closed) throw const RoomFault(410, 'room_ended');
      if (request.uri.hasQuery) throw const RoomFault(400, 'query_not_supported');
      if (request.method == 'GET' &&
          const {'/', '/room', '/room.css', '/room.js'}.contains(request.uri.path)) {
        if (audioMode != RoomAudioMode.rtcAudio && !supportsBrowserPcm) {
          throw const RoomFault(409, 'browser_voice_only');
        }
        response.headers.set('Content-Security-Policy',
          "default-src 'none'; script-src 'self'; style-src 'self'; "
          "connect-src 'self'; media-src 'self' blob:; base-uri 'none'; "
          "form-action 'none'; frame-ancestors 'none'");
        response.headers.set('Permissions-Policy',
          'microphone=(), camera=(), geolocation=()');
        response.headers.set('X-Frame-Options', 'DENY');
        switch (request.uri.path) {
          case '/':
          case '/room':
            response.headers.contentType = ContentType.html;
            response.write(webGuestHtml);
            break;
          case '/room.css':
            response.headers.contentType = ContentType('text', 'css', charset: 'utf-8');
            response.write(webGuestCss);
            break;
          case '/room.js':
            response.headers.contentType = ContentType('application', 'javascript', charset: 'utf-8');
            response.write(supportsBrowserPcm
              ? (allowOpenBrowserJoin ? webGuestPcmJs.replaceFirst('const openJoin=false;', 'const openJoin=true;') : webGuestPcmJs)
              : webGuestJs);
            break;
        }
        return;
      }
      await _expire();
      final path = request.uri.pathSegments;
      if (request.method == 'GET' && path.length == 4 && path[0] == 'v1' &&
          path[1] == 'members' && _hexToken(path[2]) && path[3] == 'audio') {
        await _streamBrowserAudio(request, path[2]);
        return;
      }
      Map<String, dynamic> result;
      if (request.method == 'POST' && request.uri.path == '/v1/join') {
        result = await _join(request);
      } else if (path.length == 4 && path[0] == 'v1' && path[1] == 'members' &&
          _hexToken(path[2])) {
        result = await _member(request, path[2], path[3]);
      } else if (path.length == 4 && path[0] == 'v1' && path[1] == 'coordination' && _hexToken(path[2])) {
        result = await _coordinationRequest(request, path[2], path[3]);
      } else if (path.length >= 2 && path[0] == 'v1' && (path[1] == 'camera' || path[1] == 'visual')) {
        result = await _visualRequest(request, path);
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
    coordination?.close();
    liveRoute?.close();
    try {
      await _http.close(force: true);
    } finally {
      try { await visual?.close(); } finally {
        for (final id in ids) { await _remove(id); }
        await media.close();
        _onChange();
      }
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
    required this.guestCount, this.videoSelected = false, this.videoEpoch = 0, this.stillSelected = false, this.coordination, this.liveRoute,
  });
  final ConnectionStatus connection;
  final bool answered;
  final bool hostMuted;
  final int guestCount;
  final bool videoSelected, stillSelected;
  final int videoEpoch;
  final CoordinationSnapshot? coordination;
  final LiveRouteSnapshot? liveRoute;
}

class LanRoomClient {
  LanRoomClient(this.invite) {
    _http.connectionTimeout = _requestTimeout;
    _http.findProxy = (_) => 'DIRECT';
  }
  final RoomInvite invite;
  final HttpClient _http = HttpClient();

  Future<Map<String, dynamic>> _request(String method, String path, String token,
      [Map<String, dynamic>? body, Duration timeout = _requestTimeout]) async {
    final request = await _http.openUrl(method, invite.endpoint.replace(path: path))
        .timeout(timeout);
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
    final response = await request.close().timeout(timeout);
    if (response.statusCode != HttpStatus.ok) {
      final status = response.statusCode;
      await response.drain<void>().timeout(timeout);
      throw RoomFault(status, 'request_rejected');
    }
    return _jsonBody(response).timeout(timeout);
  }

  Future<RoomJoinResult> join({RoomAudioMode audioMode = RoomAudioMode.rtcAudio}) async {
    final result = await _request('POST', '/v1/join', invite.token, {
      'version': _protocol, 'role': 'guest', 'audioMode': audioMode.name,
    });
    if (result['version'] != _protocol || (result['audioMode'] ?? RoomAudioMode.rtcAudio.name) != audioMode.name) {
      throw const FormatException('Protocol or audio mode mismatch');
    }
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
    final result = await _request('GET', '/v1/members/${member.memberId}/status', member.token, null, const Duration(seconds: 5));
    if (result['sessionId'] != member.sessionId || result['answered'] is! bool ||
        result['hostMuted'] is! bool || result['guestCount'] is! int ||
        (result['videoSelected'] != null && result['videoSelected'] is! bool) ||
        (result['videoEpoch'] != null && result['videoEpoch'] is! int) ||
        (result['stillSelected'] != null && result['stillSelected'] is! bool)) {
      throw const FormatException('Invalid status');
    }
    final remote = ConnectionStatus.values.where((state) => state.name == result['connection']);
    if (remote.isEmpty) throw const FormatException('Unknown connection state');
    LiveRouteSnapshot? route;
    if (result['answered'] == true && remote.first == ConnectionStatus.connected && result['liveRoute'] != null) {
      // Optional content failure must not invalidate otherwise valid voice state.
      try { route = LiveRouteSnapshot.fromJson(result['liveRoute']); } on FormatException { /* Hide invalid route. */ }
    }
    return RoomRemoteStatus(
      liveRoute: route,
      connection: remote.first, answered: result['answered'] as bool,
      hostMuted: result['hostMuted'] as bool, guestCount: result['guestCount'] as int,
      videoSelected: result['videoSelected'] as bool? ?? false,
      videoEpoch: result['videoEpoch'] as int? ?? 0,
      stillSelected: result['stillSelected'] as bool? ?? false,
      coordination: result['coordination'] == null ? null : CoordinationSnapshot.fromJson(objectMap(result['coordination'])),
    );
  }

  Future<void> leave(GuestCredentials member) async {
    await _request('POST', '/v1/members/${member.memberId}/leave', member.token);
  }

  Future<void> _coordinate(GuestCredentials member, String action, Map<String, dynamic> body) async {
    final result = await _request('POST', '/v1/coordination/${member.memberId}/$action',
      member.token, body, const Duration(seconds: 5));
    if (result['accepted'] != true) throw const FormatException('Coordination action rejected');
  }
  Future<void> acknowledge(GuestCredentials member, int id) => _coordinate(member, 'ack', {'id': id});
  Future<void> ask(GuestCredentials member, String text) => _coordinate(member, 'ask', {'text': text});
  Future<void> withdrawQuestion(GuestCredentials member, int id) => _coordinate(member, 'withdraw', {'id': id});
  Future<void> locationConsent(GuestCredentials member, int sequence, bool enabled, {int? policyEpoch}) =>
    _coordinate(member, 'consent', {'sequence': sequence, 'enabled': enabled, 'policyEpoch': policyEpoch});
  Future<void> sharePosition(GuestCredentials member, int sequence, double lat, double lon, double accuracy) =>
    _coordinate(member, 'position', {'sequence': sequence, 'latitude': lat, 'longitude': lon, 'accuracy': accuracy});

  Future<ApprovedStill> fetchStill(GuestCredentials member, int epoch) async {
    final result = await _request('POST', '/v1/visual/${member.memberId}/still', member.token,
      {'epoch': epoch}, const Duration(seconds: 5));
    final encoded = result['png'];
    if (result['epoch'] != epoch || encoded is! String || encoded.length > ((maxStillBytes + 2) ~/ 3) * 4) {
      throw const FormatException('Invalid still response');
    }
    // Rights authorization was performed by the director before selection.
    final image = ApprovedStill.normalized(base64Decode(encoded), rightsConfirmed: true);
    if (image.hash != result['hash']) throw const FormatException('Image integrity mismatch');
    return image;
  }

  Future<VideoSubscriptionTicket> videoOffer(GuestCredentials member) async {
    final result = await _request('POST', '/v1/visual/${member.memberId}/offer', member.token);
    final epoch = result['epoch'];
    if (epoch is! int || epoch < 1) throw const FormatException('Invalid video epoch');
    return VideoSubscriptionTicket(_id(result['subscriptionId']), epoch);
  }
  Future<VideoSubscriptionOffer> videoStatus(GuestCredentials member, String subscriptionId) async {
    final result = await _request('POST', '/v1/visual/${member.memberId}/status', member.token,
      {'subscriptionId': subscriptionId}, const Duration(seconds: 5));
    final epoch = result['epoch'];
    if (epoch is! int || _id(result['subscriptionId']) != subscriptionId) {
      throw const FormatException('Invalid video status');
    }
    return VideoSubscriptionOffer(subscriptionId, epoch,
      result['offer'] == null ? null : _sdp(result['offer']));
  }
  Future<void> videoAnswer(GuestCredentials member, String subscriptionId, String answer) async {
    final result = await _request('POST', '/v1/visual/${member.memberId}/answer', member.token,
      {'subscriptionId': subscriptionId, 'answer': _sdp(answer)});
    if (result['accepted'] != true) throw const FormatException('Video answer rejected');
  }
  Future<void> videoLeave(GuestCredentials member, String subscriptionId) async {
    await _request('POST', '/v1/visual/${member.memberId}/leave', member.token,
      {'subscriptionId': subscriptionId}, const Duration(seconds: 5));
  }

  void close() => _http.close(force: true);
}


class CameraClient {
  CameraClient(CameraInvite invite) : _client = LanRoomClient(RoomInvite._(invite.endpoint, invite.token));
  final LanRoomClient _client;
  Future<CameraCredentials> request() async {
    final result = await _client._request('POST', '/v1/camera/request', _client.invite.token,
      {'version': _protocol, 'role': SessionRole.contributor.name});
    return CameraCredentials(sessionId: _id(result['sessionId']), sourceId: _id(result['sourceId']),
      token: _id(result['sourceToken']));
  }
  Future<CameraView> status(CameraCredentials credentials) async {
    final result = await _client._request('GET', '/v1/camera/${credentials.sourceId}/status',
      credentials.token, null, const Duration(seconds: 5));
    if (result['sessionId'] != credentials.sessionId || result['sourceId'] != credentials.sourceId ||
        result['selected'] is! bool) throw const FormatException('Invalid camera status');
    final qualities = VisualQuality.values.where((q) => q.name == result['quality']);
    if (qualities.isEmpty) throw const FormatException('Unknown video quality');
    final states = CameraState.values.where((s) => s.name == result['state']);
    if (states.isEmpty) throw const FormatException('Invalid camera state');
    final rawJobs = result['jobs'];
    if (rawJobs is! List<dynamic> || rawJobs.length > 2) throw const FormatException('Invalid camera jobs');
    final jobs = <CameraVideoJob>[];
    for (final raw in rawJobs) {
      if (raw is! Map<String, dynamic> || raw['offerRequired'] is! bool) {
        throw const FormatException('Invalid camera job');
      }
      jobs.add(CameraVideoJob(_id(raw['id']), raw['offerRequired'] as bool,
        raw['answer'] == null ? null : _sdp(raw['answer'])));
    }
    if (jobs.map((job) => job.id).toSet().length != jobs.length) throw const FormatException('Duplicate camera job');
    return CameraView(credentials.sourceId, states.first, result['selected'] as bool, jobs: List.unmodifiable(jobs), quality: qualities.first);
  }
  Future<String> publish(CameraCredentials credentials, String offer) async {
    final result = await _client._request('POST', '/v1/camera/${credentials.sourceId}/publish',
      credentials.token, {'offer': _sdp(offer)});
    return _sdp(result['answer']);
  }
  Future<void> offerGuest(CameraCredentials credentials, String subscriptionId, String offer) async {
    final result = await _client._request('POST', '/v1/camera/${credentials.sourceId}/offer',
      credentials.token, {'subscriptionId': subscriptionId, 'offer': _sdp(offer)});
    if (result['accepted'] != true) throw const FormatException('Video offer rejected');
  }
  Future<void> dropGuest(CameraCredentials credentials, String subscriptionId) async {
    await _client._request('POST', '/v1/camera/${credentials.sourceId}/drop',
      credentials.token, {'subscriptionId': subscriptionId}, const Duration(seconds: 5));
  }
  Future<void> leave(CameraCredentials credentials) async {
    await _client._request('POST', '/v1/camera/${credentials.sourceId}/leave',
      credentials.token, null, const Duration(seconds: 5));
  }
  void close() => _client.close();
}
