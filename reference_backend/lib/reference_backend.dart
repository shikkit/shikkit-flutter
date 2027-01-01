import 'dart:io';

import 'package:shelf/shelf_io.dart' as shelf_io;

import 'src/auth/jwt_verifier.dart';
import 'src/auth/token_verifier.dart';
import 'src/config.dart';
import 'src/handler.dart';
import 'src/limits/allowlist.dart';
import 'src/limits/kill_switch.dart';
import 'src/limits/memory_usage_store.dart';
import 'src/limits/usage_store.dart';
import 'src/upstream/upstream_client.dart';

export 'src/auth/token_verifier.dart';
export 'src/config.dart';
export 'src/limits/allowlist.dart';
export 'src/limits/kill_switch.dart';
export 'src/limits/usage_store.dart' hide usedTokensInLedger;

/// A running reference backend.
final class BackendServer {
  BackendServer._(this._server, this._upstream, this.baseUrl);

  final HttpServer _server;
  final UpstreamClient _upstream;

  /// Origin with no path, for example `http://127.0.0.1:8080`.
  final Uri baseUrl;

  /// Stops accepting requests and closes the upstream client.
  Future<void> close() async {
    await _server.close(force: true);
    await _upstream.close();
  }
}

/// Serves [config] on its port.
///
/// [verifier], [store], [killSwitch], and [allowlist] replace the
/// environment defaults.
/// [logger] receives one JSON line per request, the record of that request:
/// who sent it and when, what it asked for, what it used, and how it ended
/// and why (`outcome`, with `reason` for a refusal or a failure). It
/// receives one line per event of an activity report that was taken, and a
/// `messages` line when message text is recorded. Message text and action
/// content appear only when the two logging settings are on.
/// [address] defaults to loopback. The process entrypoint passes
/// [InternetAddress.anyIPv4] so a container's published port accepts traffic.
Future<BackendServer> startServer(
  BackendConfig config, {
  TokenVerifier? verifier,
  UsageStore? store,
  KillSwitch? killSwitch,
  Allowlist? allowlist,
  void Function(String line)? logger,
  UpstreamClient? upstream,
  InternetAddress? address,
  DateTime Function()? clock,
}) async {
  final client =
      upstream ??
      UpstreamClient(
        apiKey: config.providerApiKey,
        baseUrl: config.upstreamBaseUrl,
        timeout: config.upstreamTimeout,
        idleTimeout: config.idleTimeout,
      );
  final server = await shelf_io.serve(
    createHandler(
      config: config,
      verifier: verifier ?? _verifierFor(config),
      store: store ?? MemoryUsageStore(),
      killSwitch: killSwitch ?? DefaultKillSwitch(const {}),
      allowlist: allowlist ?? ConfigAllowlist.forIds(config.allowlist),
      upstream: client,
      logger: logger,
      clock: clock,
    ),
    address ?? InternetAddress.loopbackIPv4,
    config.port,
  );
  return BackendServer._(
    server,
    client,
    Uri(scheme: 'http', host: server.address.host, port: server.port),
  );
}

TokenVerifier _verifierFor(BackendConfig config) {
  switch (config.authMode) {
    case 'hs256':
      return JwtVerifier.hs256(
        config.jwtHs256Secret ?? '',
        issuer: config.jwtIssuer,
        audience: config.jwtAudience,
        subjectClaims: config.jwtSubjectClaims ?? const ['sub'],
      );
    case 'jwks':
      return JwtVerifier.jwks(
        Uri.parse(config.jwksUrl ?? ''),
        issuer: config.jwtIssuer ?? '',
        audience: config.jwtAudience ?? '',
        subjectClaims: config.jwtSubjectClaims ?? const ['sub'],
      );
    case 'static':
      return StaticTokenVerifier(
        tokens: const {},
        environment: config.environment,
      );
    default:
      return _UnavailableVerifier();
  }
}

final class _UnavailableVerifier implements TokenVerifier {
  @override
  Future<VerifiedUser?> verify(String bearerToken) async {
    throw StateError('Token verifier is not configured.');
  }
}
