import 'dart:convert';
import 'dart:io';

import 'package:shikkit_reference_backend/reference_backend.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'support/fake_upstream.dart';
import 'support/jwt_fixtures.dart';
import 'support/request_end.dart';

/// CR-0001 wiring tests: with `AUTH_MODE=jwks`, `startServer(config)` (no
/// injected verifier) must honour `JWT_SUBJECT_CLAIMS`. The bug was missing
/// wiring, so these go through the real config-to-verifier path.
void main() {
  group('startServer wiring: jwks honours JWT_SUBJECT_CLAIMS', () {
    test('a nameid-only token is accepted and logged as that user', () async {
      final session = await _JwksSession.open();
      try {
        final response = await session.post(
          session.chat(),
          token: session.jwks.mint(
            includeSubject: false,
            extraClaims: const {'nameid': 'u-42'},
          ),
        );

        expect(response.statusCode, 200);
        expect(jsonDecode(session.logs.last)['userId'], 'u-42');
      } finally {
        await session.close();
      }
    });

    test('nameid wins over sub when both are present', () async {
      final session = await _JwksSession.open();
      try {
        final response = await session.post(
          session.chat(),
          token: session.jwks.mint(
            subject: 's-9',
            extraClaims: const {'nameid': 'u-42'},
          ),
        );

        expect(response.statusCode, 200);
        expect(jsonDecode(session.logs.last)['userId'], 'u-42');
      } finally {
        await session.close();
      }
    });

    test(
      'with JWT_SUBJECT_CLAIMS absent the user id still comes from sub',
      () async {
        final session = await _JwksSession.open(jwtSubjectClaims: null);
        try {
          final response = await session.post(
            session.chat(),
            token: session.jwks.mint(subject: 'u-1'),
          );

          expect(response.statusCode, 200);
          expect(jsonDecode(session.logs.last)['userId'], 'u-1');
        } finally {
          await session.close();
        }
      },
    );

    test('a blanks-only JWT_SUBJECT_CLAIMS is treated as unset', () async {
      final session = await _JwksSession.open(jwtSubjectClaims: ' , ');
      try {
        final response = await session.post(
          session.chat(),
          token: session.jwks.mint(subject: 'u-1'),
        );

        expect(response.statusCode, 200);
        expect(jsonDecode(session.logs.last)['userId'], 'u-1');
      } finally {
        await session.close();
      }
    });

    test(
      'a sub-only token is refused with 401, no provider call, no usage',
      () async {
        final session = await _JwksSession.open();
        try {
          final response = await session.post(
            session.chat(),
            token: session.jwks.mint(subject: 'u-1'),
          );

          _expectError(response, 401, 'unauthenticated');
          final outcome = jsonDecode(session.logs.last) as Map<String, Object?>;
          expect(outcome, endedAs('refused', reason: 'unauthenticated'));
          expect(outcome['userId'], isNull);
          expect(session.upstream.requests, isEmpty);
        } finally {
          await session.close();
        }
      },
    );
  });
}

void _expectError(http.Response response, int status, String code) {
  expect(response.statusCode, status);
  final body = jsonDecode(response.body) as Map<String, Object?>;
  final error = body['error']! as Map<String, Object?>;
  expect(error['code'], code);
}

final class _JwksSession {
  _JwksSession({
    required this.upstream,
    required this.jwks,
    required this.server,
    required this.client,
    required this.logs,
  });

  final FakeUpstream upstream;
  final JwksServer jwks;
  final BackendServer server;
  final http.Client client;
  final List<String> logs;

  /// Serves a `jwks` relay with no injected verifier, so `_verifierFor` in
  /// `reference_backend.dart` is the wiring under test.
  /// [jwtSubjectClaims] is the `JWT_SUBJECT_CLAIMS` environment value; the
  /// default configures `nameid`, null omits the setting.
  static Future<_JwksSession> open({
    String? jwtSubjectClaims = 'nameid',
  }) async {
    final upstream = await FakeUpstream.start(
      script: [
        UpstreamBehavior.json(text: 'ok', promptTokens: 5, completionTokens: 3),
      ],
    );
    final jwks = await JwksServer.start();
    final logs = <String>[];
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    final config = BackendConfig.fromEnvironment({
      'PROVIDER_API_KEY': 'sk-jwks-test',
      'UPSTREAM_BASE_URL': upstream.baseUrl,
      'MODEL': 'jwks-model',
      'AUTH_MODE': 'jwks',
      'ENVIRONMENT': 'production',
      'JWKS_URL': jwks.jwksUrl,
      'JWT_ISSUER': Hs256Tokens.defaultIssuer,
      'JWT_AUDIENCE': Hs256Tokens.defaultAudience,
      'JWT_SUBJECT_CLAIMS': ?jwtSubjectClaims,
      'LIMIT_TOKENS': '100000',
      'PORT': '$port',
    });
    final server = await startServer(
      config,
      killSwitch: DefaultKillSwitch(const {}),
      logger: logs.add,
    );
    return _JwksSession(
      upstream: upstream,
      jwks: jwks,
      server: server,
      client: http.Client(),
      logs: logs,
    );
  }

  String chat() => jsonEncode({
    'model': 'client-model',
    'stream': false,
    'messages': [
      {'role': 'user', 'content': 'hello'},
    ],
  });

  Future<http.Response> post(String body, {required String token}) {
    return client.post(
      server.baseUrl.replace(path: '/chat/completions'),
      headers: {
        'authorization': 'Bearer $token',
        'content-type': 'application/json',
      },
      body: body,
    );
  }

  Future<void> close() async {
    await server.close();
    await upstream.close();
    await jwks.close();
    client.close();
  }
}
