import 'dart:convert';
import 'dart:io';

import 'package:shikkit_reference_backend/reference_backend.dart';
import 'package:shikkit_reference_backend/src/auth/jwt_verifier.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'support/fake_upstream.dart';
import 'support/jwt_fixtures.dart';
import 'support/request_end.dart';

/// Pilot gating: buyer id from a non-`sub` claim (`JWT_SUBJECT_CLAIMS`) and
/// the `ALLOWLIST` refusing non-pilot buyers with `503 assistant_disabled`
/// (contracts in the example host app's repo).
void main() {
  group('JwtVerifier.hs256 subject claims', () {
    test('reads the buyer id from nameid when sub is absent', () async {
      final tokens = Hs256Tokens();
      final verifier = JwtVerifier.hs256(
        tokens.secret,
        issuer: tokens.issuer,
        audience: tokens.audience,
        subjectClaims: const ['nameid', 'unique_name'],
      );
      final token = tokens.mint(
        includeSubject: false,
        extraClaims: const {'nameid': '355218', 'unique_name': '355218'},
      );

      final user = await verifier.verify(token);

      expect(user, isNotNull);
      expect(user!.id, '355218');
    });

    test('falls back through the claim list in order', () async {
      final tokens = Hs256Tokens();
      final verifier = JwtVerifier.hs256(
        tokens.secret,
        subjectClaims: const ['nameid', 'unique_name'],
      );
      final token = tokens.mint(
        includeSubject: false,
        extraClaims: const {'nameid': '', 'unique_name': '999001'},
      );

      expect((await verifier.verify(token))!.id, '999001');
    });

    test('a token without any configured claim is not a user', () async {
      final tokens = Hs256Tokens();
      final verifier = JwtVerifier.hs256(
        tokens.secret,
        subjectClaims: const ['nameid'],
      );
      // Only `sub` is present; nameid is not.
      final token = tokens.mint();

      expect(await verifier.verify(token), isNull);
    });

    test('default subject claims still read sub', () async {
      final tokens = Hs256Tokens();
      final verifier = JwtVerifier.hs256(
        tokens.secret,
        issuer: tokens.issuer,
        audience: tokens.audience,
      );

      expect((await verifier.verify(tokens.valid))!.id, tokens.subject);
    });
  });

  group('BackendConfig pilot settings', () {
    test('parses JWT_SUBJECT_CLAIMS and ALLOWLIST', () {
      final config = BackendConfig.fromEnvironment({
        'PROVIDER_API_KEY': 'sk-x',
        'MODEL': 'm',
        'AUTH_MODE': 'hs256',
        'JWT_HS256_SECRET': Hs256Tokens.defaultSecret,
        'JWT_SUBJECT_CLAIMS': 'nameid, unique_name ,',
        'ALLOWLIST': '355218, 448001,',
        'LIMIT_TOKENS': '1000',
      });

      expect(config.jwtSubjectClaims, ['nameid', 'unique_name']);
      expect(config.allowlist, {'355218', '448001'});
    });

    test('both default off when unset', () {
      final config = BackendConfig.fromEnvironment({
        'PROVIDER_API_KEY': 'sk-x',
        'MODEL': 'm',
        'AUTH_MODE': 'hs256',
        'JWT_HS256_SECRET': Hs256Tokens.defaultSecret,
        'LIMIT_TOKENS': '1000',
      });

      expect(config.jwtSubjectClaims, isNull);
      expect(config.allowlist, isEmpty);
    });
  });

  group('allowlist request pipeline', () {
    test('a buyer not on the allowlist gets 503 assistant_disabled', () async {
      final session = await _PilotSession.open(allowlist: '355218');
      try {
        final admitted = await session.post(
          session.chat(),
          token: session.tokenFor('355218'),
        );
        final refused = await session.post(
          session.chat(),
          token: session.tokenFor('999001'),
        );

        expect(admitted.statusCode, 200);
        _expectError(refused, 503, 'assistant_disabled');
        expect(session.upstream.requests, hasLength(1));
        expect(
          jsonDecode(session.logs.last),
          endedAs('refused', reason: 'assistant_disabled'),
          reason: 'refusal logs its code without the token',
        );
        // The outcome log carries the buyer id (the limits key) but never
        // the message body or the bearer token.
        expect(session.logs.last.contains('Bearer'), isFalse);
        expect(session.logs.last.contains('hello'), isFalse);
      } finally {
        await session.close();
      }
    });

    test('an absent allowlist admits every verified buyer', () async {
      final session = await _PilotSession.open(allowlist: null);
      try {
        final response = await session.post(
          session.chat(),
          token: session.tokenFor('999001'),
        );

        expect(response.statusCode, 200);
      } finally {
        await session.close();
      }
    });
  });
}

void _expectError(http.Response response, int status, String code) {
  expect(response.statusCode, status);
  final body = jsonDecode(response.body) as Map<String, Object?>;
  final error = body['error']! as Map<String, Object?>;
  expect(error['code'], code);
}

final class _PilotSession {
  _PilotSession({
    required this.upstream,
    required this.server,
    required this.client,
    required this.logs,
    required this.tokens,
  });

  final FakeUpstream upstream;
  final BackendServer server;
  final http.Client client;
  final List<String> logs;
  final Hs256Tokens tokens;

  static Future<_PilotSession> open({String? allowlist}) async {
    final upstream = await FakeUpstream.start(
      script: [
        UpstreamBehavior.json(text: 'ok', promptTokens: 5, completionTokens: 3),
      ],
    );
    final logs = <String>[];
    final tokens = Hs256Tokens();
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    final config = BackendConfig.fromEnvironment({
      'PROVIDER_API_KEY': 'sk-pilot-test',
      'UPSTREAM_BASE_URL': upstream.baseUrl,
      'MODEL': 'pilot-model',
      'AUTH_MODE': 'hs256',
      'ENVIRONMENT': 'production',
      'JWT_HS256_SECRET': tokens.secret,
      'JWT_ISSUER': tokens.issuer,
      'JWT_AUDIENCE': tokens.audience,
      'JWT_SUBJECT_CLAIMS': 'nameid,unique_name',
      'ALLOWLIST': ?allowlist,
      'LIMIT_TOKENS': '100000',
      'PORT': '$port',
    });
    final server = await startServer(
      config,
      killSwitch: DefaultKillSwitch(const {}),
      logger: logs.add,
    );
    return _PilotSession(
      upstream: upstream,
      server: server,
      client: http.Client(),
      logs: logs,
      tokens: tokens,
    );
  }

  /// Buyer token carrying [nameid] instead of `sub` (the example host app's
  /// token shape).
  String tokenFor(String nameid) {
    return tokens.mint(
      includeSubject: false,
      extraClaims: {'nameid': nameid, 'unique_name': nameid},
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
        'content-type': 'application/json',
        'authorization': 'Bearer $token',
      },
      body: body,
    );
  }

  Future<void> close() async {
    await server.close();
    await upstream.close();
    client.close();
  }
}
