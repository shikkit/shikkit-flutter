import 'dart:convert';
import 'dart:io';

import 'package:shikkit_reference_backend/reference_backend.dart';
import 'package:shikkit_reference_backend/src/limits/memory_usage_store.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'support/fake_upstream.dart';
import 'support/jwt_fixtures.dart';
import 'support/relay_session.dart';

/// CR-0004 (US5, FR-018/FR-019): a request without a usable bearer token is
/// refused with `401 unauthenticated` and costs nothing — no verifier call,
/// no provider call, no usage — in every auth mode.
void main() {
  for (final mode in const ['jwks', 'hs256', 'custom', 'static']) {
    group('AUTH_MODE=$mode refuses a token-less request', () {
      late _AuthSession session;

      setUpAll(() async {
        session = await _AuthSession.open(mode);
      });

      tearDownAll(() async {
        await session.close();
      });

      test('each token-less variant gets 401 and costs nothing', () async {
        final variants = <String, Map<String, String>>{
          'no Authorization header': {},
          'empty Authorization header': {'authorization': ''},
          'non-bearer scheme': {'authorization': 'Basic abc'},
          'blank bearer token': {'authorization': 'Bearer '},
        };
        for (final entry in variants.entries) {
          final response = await session.postChat(headers: entry.value);
          expect(
            response.statusCode,
            401,
            reason: '${entry.key}: expected 401',
          );
          final error =
              (jsonDecode(response.body) as Map<String, Object?>)['error']
                  as Map<String, Object?>;
          expect(
            error['code'],
            'unauthenticated',
            reason: '${entry.key}: expected unauthenticated',
          );
        }
        expect(session.upstream.requests, isEmpty);
        expect(session.spy.admitCalls, 0);
        expect(session.spy.recordCalls, 0);
        expect(session.spy.releaseCalls, 0);
      });
    });
  }

  group('static with an injected spy verifier', () {
    test('verify is never called for a token-less request', () async {
      final session = await _AuthSession.open('static');
      try {
        final response = await session.postChat(
          headers: const {'authorization': 'Basic abc'},
        );
        expect(response.statusCode, 401);
        expect(session.verifierCalls, 0);
        expect(session.upstream.requests, isEmpty);
        expect(session.spy.admitCalls, 0);
      } finally {
        await session.close();
      }
    });
  });

  group('hs256 with an injected spy verifier', () {
    test('verify is never called for a token-less request', () async {
      final session = await _AuthSession.open('hs256', spyVerifier: true);
      try {
        final response = await session.postChat(
          headers: const {'authorization': 'Bearer '},
        );
        expect(response.statusCode, 401);
        expect(session.verifierCalls, 0);
        expect(session.upstream.requests, isEmpty);
        expect(session.spy.admitCalls, 0);
      } finally {
        await session.close();
      }
    });
  });
}

/// One relay in a given auth mode, with a spy usage store and (for the spy
/// cases) a counting verifier that would accept any token it sees, so a
/// token-less request reaching `verify` fails the test instead of passing.
final class _AuthSession {
  _AuthSession._({
    required this.upstream,
    required this.server,
    required this.spy,
    required VerifierCounter verifierCalls,
    required http.Client client,
  }) : _verifierCalls = verifierCalls,
       _client = client;

  final FakeUpstream upstream;
  final BackendServer server;
  final SpyUsageStore spy;
  final VerifierCounter _verifierCalls;
  final http.Client _client;

  /// How many times the wrapped verifier was called.
  int get verifierCalls => _verifierCalls.calls;

  static Future<_AuthSession> open(
    String mode, {
    bool spyVerifier = false,
  }) async {
    final upstream = await FakeUpstream.start();
    final spy = SpyUsageStore(MemoryUsageStore());
    final counter = VerifierCounter();
    final tokens = Hs256Tokens();
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    final config = BackendConfig.fromEnvironment({
      'PROVIDER_API_KEY': 'sk-token-less-test',
      'UPSTREAM_BASE_URL': upstream.baseUrl,
      'MODEL': 'token-less-model',
      'AUTH_MODE': mode,
      'ENVIRONMENT': mode == 'static' ? 'development' : 'production',
      if (mode == 'jwks') 'JWKS_URL': 'http://127.0.0.1:1/jwks.json',
      if (mode == 'jwks') 'JWT_ISSUER': tokens.issuer,
      if (mode == 'jwks') 'JWT_AUDIENCE': tokens.audience,
      if (mode == 'hs256') 'JWT_HS256_SECRET': tokens.secret,
      if (mode == 'hs256') 'JWT_ISSUER': tokens.issuer,
      if (mode == 'hs256') 'JWT_AUDIENCE': tokens.audience,
      'LIMIT_TOKENS': '100000',
      'MAX_CONCURRENT_PER_USER': '2',
      'MAX_REQUEST_BYTES': '262144',
      'MAX_OUTPUT_TOKENS': '64',
      'UPSTREAM_TIMEOUT_SECONDS': '3',
      'STREAM_IDLE_TIMEOUT_SECONDS': '3',
      'PORT': '$port',
    });
    final server = await startServer(
      config,
      // No verifier for jwks/hs256/custom in the per-mode groups: startServer
      // builds the real one, exactly as an operator runs it. The spy verifier
      // (static and one hs256 case) accepts every token it sees, so a blank
      // or non-bearer header that reached verify would fail the assertions.
      verifier: spyVerifier ? counter.wrap(_AcceptingSpyVerifier()) : null,
      store: spy,
      killSwitch: KillSwitchProbe(),
      logger: (_) {},
    );
    return _AuthSession._(
      upstream: upstream,
      server: server,
      spy: spy,
      verifierCalls: counter,
      client: http.Client(),
    );
  }

  Future<http.Response> postChat({Map<String, String>? headers}) {
    return _client
        .post(
          server.baseUrl.replace(path: '/chat/completions'),
          headers: {'content-type': 'application/json', ...?headers},
          body: jsonEncode({
            'model': 'client-model',
            'stream': false,
            'messages': [
              {'role': 'user', 'content': 'hello'},
            ],
          }),
        )
        .timeout(const Duration(seconds: 3));
  }

  Future<void> close() async {
    _client.close();
    await server.close();
    await upstream.close();
  }
}

/// Counts its own calls and would accept any token, proving the bearer check
/// happens before the verifier.
final class _AcceptingSpyVerifier implements TokenVerifier {
  @override
  Future<VerifiedUser?> verify(String bearerToken) async {
    return const VerifiedUser('spy-user');
  }
}
