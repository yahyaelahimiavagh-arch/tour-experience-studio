import 'dart:async';
import 'dart:io';
import '../lib/online/online_authority.dart';
import '../lib/online/online_signaling.dart';

/// Manual development service entry point, never deployed by CI or the app.
/// Certificate/key paths and random provisioning token are runtime-only.
Future<void> main() async {
  final env = Platform.environment;
  OnlineSignalingServer? server;
  try {
    final cert = env['TES_TLS_CERT'], key = env['TES_TLS_KEY'], secret = env['TES_PROVISIONING_TOKEN'];
    if (cert == null || key == null || secret == null) throw StateError('TLS configuration required');
    final tls = SecurityContext()..useCertificateChain(cert)..usePrivateKey(key);
    final address = InternetAddress.tryParse(env['TES_BIND'] ?? '127.0.0.1');
    final port = int.tryParse(env['TES_PORT'] ?? '8443');
    if (address == null || port == null || port < 1 || port > 65535) throw StateError('Invalid bind configuration');
    server = await OnlineSignalingServer.start(address: address, port: port,
      authority: OnlineAuthority(provisioningToken: secret), tls: tls);
    stdout.writeln('HTTPS trial signaling started; no media forwarding.');
    final stopped = Completer<void>();
    final signal = ProcessSignal.sigint.watch().listen((_) { if (!stopped.isCompleted) stopped.complete(); });
    await stopped.future;
    await signal.cancel();
  } catch (_) {
    // Never print certificate paths, secrets or request details.
    stderr.writeln('Unable to start HTTPS signaling; check runtime configuration.');
    exitCode = 1;
  } finally { await server?.close(); }
}
