import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

const int maxSdpBytes = 64 * 1024;
const Duration _timeout = Duration(seconds: 10);

/// Intentionally narrow scope: trusted private IPv4 networks only.
/// Loopback is accepted exclusively in explicitly enabled tests.
bool isLanIpv4(InternetAddress address, {bool allowLoopback = false}) {
  if (address.type != InternetAddressType.IPv4) return false;
  final bytes = address.rawAddress;
  return bytes[0] == 10 ||
      (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
      (bytes[0] == 192 && bytes[1] == 168) ||
      (bytes[0] == 169 && bytes[1] == 254) ||
      (allowLoopback && bytes[0] == 127);
}

class LanInvite {
  LanInvite._(this.endpoint, this.token);

  final Uri endpoint;
  final String token;

  static LanInvite parse(String raw, {bool allowLoopback = false}) {
    final uri = Uri.parse(raw.trim());
    final address = InternetAddress.tryParse(uri.host);
    if (uri.scheme != 'http' ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.path != '/session' ||
        !uri.hasPort ||
        uri.port < 1 ||
        uri.port > 65535 ||
        address == null ||
        !isLanIpv4(address, allowLoopback: allowLoopback) ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(uri.fragment)) {
      throw const FormatException('Invalid local test invitation');
    }
    return LanInvite._(
      Uri(scheme: 'http', host: address.address, port: uri.port),
      uri.fragment,
    );
  }

  @override
  String toString() =>
      endpoint.replace(path: '/session', fragment: token).toString();
}

String _newToken() {
  final random = Random.secure();
  return List<String>.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

bool _matchesToken(String? header, String token) {
  if (header == null || !header.startsWith('Bearer ')) return false;
  final provided = header.substring(7);
  if (provided.length != token.length) return false;
  var difference = 0;
  for (var i = 0; i < token.length; i++) {
    difference |= provided.codeUnitAt(i) ^ token.codeUnitAt(i);
  }
  return difference == 0;
}

Future<Map<String, dynamic>> _readJson(Stream<List<int>> stream) async {
  final buffer = BytesBuilder(copy: false);
  await for (final chunk in stream.timeout(_timeout)) {
    if (buffer.length + chunk.length > maxSdpBytes) {
      throw const FormatException('Signaling payload too large');
    }
    buffer.add(chunk);
  }
  final decoded = jsonDecode(utf8.decode(buffer.takeBytes()));
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Expected a JSON object');
  }
  return decoded;
}

String _readSdp(Map<String, dynamic> data, String type) {
  final sdp = data['sdp'];
  if (data['type'] != type ||
      sdp is! String ||
      sdp.isEmpty ||
      utf8.encode(sdp).length > maxSdpBytes - 1024) {
    throw const FormatException('Invalid SDP message');
  }
  return sdp;
}

/// Local, single-guest signaling spike. HTTP is deliberately used only
/// in an isolated, trusted test LAN. It is NOT production authentication
/// and does not protect SDP against an on-path attacker.
class LanSignalHost {
  LanSignalHost._(this._server, this.invite, this._offer, this._accept);

  final HttpServer _server;
  final LanInvite invite;
  final String _offer;
  final Future<void> Function(String answer) _accept;
  bool _answerAccepted = false;
  bool _answerInProgress = false;

  static Future<LanSignalHost> start({
    required InternetAddress bindAddress,
    required String offer,
    required Future<void> Function(String answer) acceptAnswer,
    bool allowLoopback = false,
  }) async {
    if (!isLanIpv4(bindAddress, allowLoopback: allowLoopback)) {
      throw const FormatException('Select an explicit private IPv4 address');
    }
    _readSdp(<String, dynamic>{'type': 'offer', 'sdp': offer}, 'offer');
    final server = await HttpServer.bind(bindAddress, 0);
    final invite = LanInvite._(
      Uri(scheme: 'http', host: bindAddress.address, port: server.port),
      _newToken(),
    );
    final instance = LanSignalHost._(server, invite, offer, acceptAnswer);
    server.listen(
      (HttpRequest request) => unawaited(instance._handle(request)),
    );
    return instance;
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    response.headers.contentType = ContentType.json;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    try {
      if (!_matchesToken(
        request.headers.value(HttpHeaders.authorizationHeader),
        invite.token,
      )) {
        response.statusCode = HttpStatus.unauthorized;
      } else if (request.uri.hasQuery) {
        response.statusCode = HttpStatus.badRequest;
      } else if (request.method == 'GET' && request.uri.path == '/offer') {
        if (_answerAccepted || _answerInProgress) {
          response.statusCode = HttpStatus.conflict;
        } else {
          response.write(jsonEncode(<String, dynamic>{
            'type': 'offer',
            'sdp': _offer,
          }));
        }
      } else if (request.method == 'POST' && request.uri.path == '/answer') {
        if (_answerAccepted || _answerInProgress) {
          response.statusCode = HttpStatus.conflict;
        } else {
          _answerInProgress = true;
          try {
            final sdp = _readSdp(await _readJson(request), 'answer');
            await _accept(sdp).timeout(_timeout);
            _answerAccepted = true;
            response.write('{"accepted":true}');
          } finally {
            _answerInProgress = false;
          }
        }
      } else {
        response.statusCode = HttpStatus.notFound;
      }
    } on FormatException {
      response.statusCode = HttpStatus.badRequest;
    } on TimeoutException {
      response.statusCode = HttpStatus.requestTimeout;
    } on Exception {
      response.statusCode = HttpStatus.internalServerError;
    } finally {
      try {
        await response.close();
      } on Object {
        // The remote client may disconnect during shutdown.
      }
    }
  }

  Future<void> close() async {
    await _server.close(force: true);
  }
}

class LanSignalGuest {
  LanSignalGuest(this.invite) {
    _client.connectionTimeout = _timeout;
    _client.findProxy = (_) => 'DIRECT';
  }

  final LanInvite invite;
  final HttpClient _client = HttpClient();

  Future<Map<String, dynamic>> _request(
    String method,
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    final uri = invite.endpoint.replace(path: path);
    final request = await _client.openUrl(method, uri).timeout(_timeout);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${invite.token}');
    if (body != null) {
      final encoded = utf8.encode(jsonEncode(body));
      if (encoded.length > maxSdpBytes) {
        request.abort();
        throw const FormatException('Signaling payload too large');
      }
      request.headers.contentType = ContentType.json;
      request.add(encoded);
    }
    final response = await request.close().timeout(_timeout);
    if (response.statusCode != HttpStatus.ok) {
      final status = response.statusCode;
      // Do not follow a redirect or wait on an untrusted error body.
      _client.close(force: true);
      throw HttpException('Local signaling failed (HTTP $status)');
    }
    return _readJson(response);
  }

  Future<String> offer() async =>
      _readSdp(await _request('GET', '/offer'), 'offer');

  Future<void> submitAnswer(String sdp) async {
    final body = <String, dynamic>{'type': 'answer', 'sdp': sdp};
    _readSdp(body, 'answer');
    final response = await _request('POST', '/answer', body);
    if (response['accepted'] != true) {
      throw const FormatException('Answer was not accepted');
    }
  }

  void close() => _client.close(force: true);
}
