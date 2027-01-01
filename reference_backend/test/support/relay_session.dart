import 'dart:convert';
import 'dart:io';

import 'package:shikkit_reference_backend/reference_backend.dart';
import 'package:shikkit_reference_backend/src/auth/jwt_verifier.dart';
import 'package:shikkit_reference_backend/src/limits/memory_usage_store.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'fake_upstream.dart';
import 'jwt_fixtures.dart';

/// One relay under test, shared by the CR-0004 test files.
///
/// Modeled on `_Session._open` in `handler_test.dart`, with the additions the
/// wire-rule tests need: [extraEnv] for `BASE_PATH`, `CORS_ALLOWED_ORIGINS`
/// and auth overrides, request helpers for any path (including `OPTIONS`),
/// a verifier-call counter, and [outcomeFor] to correlate a response with its
/// log line through the `x-shikkit-request-id` header.
final class RelaySession {
  RelaySession._({
    required this.upstream,
    required this.server,
    required this.logs,
    required this.spy,
    required this.verifierCalls,
    required this.killSwitch,
    required this.tokens,
    required http.Client client,
  }) : _client = client;

  /// The fake upstream the relay forwards to.
  final FakeUpstream upstream;

  /// The started relay.
  final BackendServer server;

  /// Captured `logger` lines (one JSON object per request).
  final List<String> logs;

  /// Spy usage store counting `admit`, `record` and `release`.
  final SpyUsageStore spy;

  /// How many times the token verifier was called.
  final VerifierCounter verifierCalls;

  /// Kill switch probe; flip [KillSwitchProbe.active] to simulate downtime.
  final KillSwitchProbe killSwitch;

  /// HS256 fixtures (only meaningful for [RelaySession.jwt]).
  final Hs256Tokens tokens;

  final http.Client _client;

  /// Static-auth session. The valid token is `good`.
  ///
  /// [store] replaces the default in-memory usage store (still wrapped in
  /// the spy), so tests can hand the relay a store whose writes fail.
  static Future<RelaySession> start({
    List<UpstreamBehavior> script = const [],
    int limitTokens = 100000,
    int maxConcurrent = 2,
    int maxRequestBytes = 262144,
    int maxOutputTokens = 64,
    bool killActive = false,
    Map<String, String> extraEnv = const {},
    TokenVerifier? verifier,
    UsageStore? store,
    DateTime Function()? clock,
  }) {
    return _open(
      useJwt: false,
      script: script,
      limitTokens: limitTokens,
      maxConcurrent: maxConcurrent,
      maxRequestBytes: maxRequestBytes,
      maxOutputTokens: maxOutputTokens,
      killActive: killActive,
      extraEnv: extraEnv,
      verifier: verifier,
      store: store,
      clock: clock,
    );
  }

  /// HS256 session, as `_Session.jwt` in `handler_test.dart`.
  static Future<RelaySession> jwt({
    List<UpstreamBehavior> script = const [],
    int limitTokens = 100000,
    int maxConcurrent = 2,
    int maxRequestBytes = 262144,
    int maxOutputTokens = 64,
    bool killActive = false,
    Map<String, String> extraEnv = const {},
    TokenVerifier? verifier,
    DateTime Function()? clock,
  }) {
    return _open(
      useJwt: true,
      script: script,
      limitTokens: limitTokens,
      maxConcurrent: maxConcurrent,
      maxRequestBytes: maxRequestBytes,
      maxOutputTokens: maxOutputTokens,
      killActive: killActive,
      extraEnv: extraEnv,
      verifier: verifier,
      store: null,
      clock: clock,
    );
  }

  static Future<RelaySession> _open({
    required bool useJwt,
    required List<UpstreamBehavior> script,
    required int limitTokens,
    required int maxConcurrent,
    required int maxRequestBytes,
    required int maxOutputTokens,
    required bool killActive,
    required Map<String, String> extraEnv,
    required TokenVerifier? verifier,
    required UsageStore? store,
    required DateTime Function()? clock,
  }) async {
    final upstream = await FakeUpstream.start(
      script: script.isEmpty
          ? [
              UpstreamBehavior.json(
                text: 'ok',
                promptTokens: 5,
                completionTokens: 3,
              ),
            ]
          : script,
    );
    final logs = <String>[];
    final spy = SpyUsageStore(store ?? MemoryUsageStore());
    final tokens = Hs256Tokens();
    final killSwitch = KillSwitchProbe(active: killActive);
    final counter = VerifierCounter();
    final TokenVerifier effective = verifier != null
        ? counter.wrap(verifier)
        : useJwt
        ? counter.wrap(
            JwtVerifier.hs256(
              tokens.secret,
              issuer: tokens.issuer,
              audience: tokens.audience,
            ),
          )
        : counter.wrap(const StaticTokenVerifier());
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    final config = BackendConfig.fromEnvironment({
      'PROVIDER_API_KEY': 'sk-relay-session-test',
      'UPSTREAM_BASE_URL': upstream.baseUrl,
      'MODEL': 'server-model',
      'AUTH_MODE': useJwt ? 'hs256' : 'static',
      'ENVIRONMENT': useJwt ? 'production' : 'development',
      if (useJwt) 'JWT_HS256_SECRET': tokens.secret,
      if (useJwt) 'JWT_ISSUER': tokens.issuer,
      if (useJwt) 'JWT_AUDIENCE': tokens.audience,
      'LIMIT_TOKENS': '$limitTokens',
      'MAX_CONCURRENT_PER_USER': '$maxConcurrent',
      'MAX_REQUEST_BYTES': '$maxRequestBytes',
      'MAX_OUTPUT_TOKENS': '$maxOutputTokens',
      'UPSTREAM_TIMEOUT_SECONDS': '3',
      'STREAM_IDLE_TIMEOUT_SECONDS': '3',
      'PORT': '$port',
      ...extraEnv,
    });
    final server = await startServer(
      config,
      verifier: effective,
      store: spy,
      killSwitch: killSwitch,
      logger: logs.add,
      clock: clock,
    );
    return RelaySession._(
      upstream: upstream,
      server: server,
      logs: logs,
      spy: spy,
      verifierCalls: counter,
      killSwitch: killSwitch,
      tokens: tokens,
      client: http.Client(),
    );
  }

  /// `POST [path]` with optional body, extra headers and bearer token.
  Future<http.Response> post(
    String path, {
    String? body,
    Map<String, String>? headers,
    String? token,
  }) {
    return _client
        .post(
          server.baseUrl.replace(path: path),
          headers: {
            if (body != null) 'content-type': 'application/json',
            if (token != null) 'authorization': 'Bearer $token',
            ...?headers,
          },
          body: body,
        )
        .timeout(const Duration(seconds: 3));
  }

  /// `OPTIONS [path]`, optionally with an `Origin` and extra headers.
  Future<http.Response> options(
    String path, {
    String? origin,
    Map<String, String>? headers,
  }) {
    return _client
        .send(
          http.Request('OPTIONS', server.baseUrl.replace(path: path))
            ..headers.addAll({
              if (origin != null) 'origin': origin,
              ...?headers,
            }),
        )
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 3));
  }

  /// `GET [path]` with optional extra headers.
  Future<http.Response> get(String path, {Map<String, String>? headers}) {
    return _client
        .get(server.baseUrl.replace(path: path), headers: headers)
        .timeout(const Duration(seconds: 3));
  }

  /// The log line whose `requestId` equals the response's
  /// `x-shikkit-request-id` header, decoded.
  ///
  /// Fails when the header is missing, or when no exactly-one matching line
  /// has been written yet.
  Map<String, Object?> outcomeFor(http.Response response) {
    final id = response.headers['x-shikkit-request-id'];
    expect(id, isNotNull, reason: 'no x-shikkit-request-id on the response');
    final matches = <Map<String, Object?>>[];
    for (final line in logs) {
      final decoded = jsonDecode(line);
      expect(decoded, isA<Map>(), reason: line);
      final outcome = Map<String, Object?>.from(decoded as Map);
      if (outcome['requestId'] == id) matches.add(outcome);
    }
    expect(matches, hasLength(1), reason: 'log lines for request id $id');
    return matches.single;
  }

  /// Decoded log lines, oldest first.
  List<Map<String, Object?>> get outcomes => logs
      .map((line) => Map<String, Object?>.from(jsonDecode(line) as Map))
      .toList();

  /// Stops the client, the relay and the fake upstream.
  Future<void> close() async {
    _client.close();
    await server.close();
    await upstream.close();
  }
}

/// Counts [TokenVerifier.verify] calls around an inner verifier.
final class VerifierCounter {
  VerifierCounter();

  int _calls = 0;

  /// How many times the wrapped verifier was called so far.
  int get calls => _calls;

  TokenVerifier wrap(TokenVerifier inner) => _CountingVerifier(this, inner);
}

final class _CountingVerifier implements TokenVerifier {
  _CountingVerifier(this._counter, this._inner);

  final VerifierCounter _counter;
  final TokenVerifier _inner;

  @override
  Future<VerifiedUser?> verify(String bearerToken) {
    _counter._calls += 1;
    return _inner.verify(bearerToken);
  }
}

/// Static verifier matching `handler_test.dart`'s probe: `good` is valid.
final class StaticTokenVerifier implements TokenVerifier {
  const StaticTokenVerifier();

  @override
  Future<VerifiedUser?> verify(String bearerToken) async {
    if (bearerToken == 'good') return const VerifiedUser('user-a');
    return null;
  }
}

/// Kill switch whose activity can be flipped after startup.
final class KillSwitchProbe implements KillSwitch {
  KillSwitchProbe({this.active = false});

  /// Whether the relay reports the assistant as disabled.
  bool active;

  @override
  bool isActive() => active;
}

/// Usage store spy counting `admit`, `record` and `release`.
final class SpyUsageStore implements UsageStore, UsageReader {
  SpyUsageStore(this.inner);

  final UsageStore inner;
  int admitCalls = 0;
  int admitted = 0;
  int recordCalls = 0;
  int releaseCalls = 0;

  @override
  Future<Admission> admit(
    String userId,
    DateTime now, {
    required int limitTokens,
    required Duration window,
    required int maxConcurrent,
  }) async {
    admitCalls += 1;
    final result = await inner.admit(
      userId,
      now,
      limitTokens: limitTokens,
      window: window,
      maxConcurrent: maxConcurrent,
    );
    if (result is Admitted) admitted += 1;
    return result;
  }

  @override
  Future<void> record(
    String userId,
    int tokens,
    DateTime now, {
    required Duration window,
  }) async {
    recordCalls += 1;
    await inner.record(userId, tokens, now, window: window);
  }

  @override
  Future<void> release(String userId) async {
    releaseCalls += 1;
    await inner.release(userId);
  }

  @override
  Future<int> usedTokens(
    String userId,
    DateTime now, {
    required Duration window,
  }) {
    final target = inner;
    if (target is UsageReader) {
      return (target as UsageReader).usedTokens(userId, now, window: window);
    }
    return Future<int>.error(UnsupportedError('store cannot read usage'));
  }
}
