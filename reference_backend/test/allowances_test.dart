import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_reference_backend/reference_backend.dart';
import 'package:test/test.dart';

import 'support/fake_upstream.dart';
import 'support/relay_session.dart';
import 'support/request_end.dart';

/// CR-0038: `GET {base}/allowances` and the `ACTIONS_OFF` setting.
const _allowances = '/allowances';
const _token = 'good';

Map<String, String> _configEnv([Map<String, String> extra = const {}]) => {
  'PROVIDER_API_KEY': 'sk-allowances-test',
  'MODEL': 'server-model',
  'AUTH_MODE': 'static',
  'ENVIRONMENT': 'development',
  'LIMIT_TOKENS': '1000',
  ...extra,
};

Map<String, Object?> _errorCode(http.Response response) {
  final body = jsonDecode(response.body) as Map<String, Object?>;
  return body['error'] as Map<String, Object?>;
}

final class _ThrowingVerifier implements TokenVerifier {
  @override
  Future<VerifiedUser?> verify(String bearerToken) async {
    throw StateError('verifier-detail');
  }
}

final class _SingleUserVerifier implements TokenVerifier {
  _SingleUserVerifier(this.token, this.userId);

  final String token;
  final String userId;

  @override
  Future<VerifiedUser?> verify(String bearerToken) async {
    if (bearerToken == token) return VerifiedUser(userId);
    return null;
  }
}

void main() {
  group('ACTIONS_OFF config', () {
    test('defaults to empty', () {
      final config = BackendConfig.fromEnvironment(_configEnv());
      expect(config.validate(), isEmpty);
      expect(config.actionsOff, isEmpty);
    });

    test('parses an ordered set, drops repeats and skips empty entries', () {
      final config = BackendConfig.fromEnvironment(
        _configEnv({'ACTIONS_OFF': ' name_b, name_a, name_b, , name_c '}),
      );
      expect(config.validate(), isEmpty);
      expect(config.actionsOff.toList(), ['name_b', 'name_a', 'name_c']);
    });

    test('accepts 64-character names and refuses 65', () {
      final ok = 'a' * 64;
      expect(
        BackendConfig.fromEnvironment(
          _configEnv({'ACTIONS_OFF': ok}),
        ).validate(),
        isEmpty,
      );
      final tooLong = 'a' * 65;
      final errors = BackendConfig.fromEnvironment(
        _configEnv({'ACTIONS_OFF': tooLong}),
      ).validate();
      expect(errors.any((line) => line.contains('ACTIONS_OFF')), isTrue);
    });

    test('an invalid entry fails start-up, names ACTIONS_OFF and echoes at '
        'most 100 characters', () {
      final errors = BackendConfig.fromEnvironment(
        _configEnv({'ACTIONS_OFF': 'bad-name'}),
      ).validate();
      expect(errors, isNotEmpty);
      final text = errors.join('\n');
      expect(text, contains('ACTIONS_OFF'));
      expect(text, contains('bad-name'));

      final long = 'x' * 200;
      final longErrors = BackendConfig.fromEnvironment(
        _configEnv({'ACTIONS_OFF': long}),
      ).validate();
      final longText = longErrors.join('\n');
      expect(longText, contains('ACTIONS_OFF'));
      expect(longText, contains('x' * 100));
      expect(longText.contains('x' * 101), isFalse);
    });
  });

  group('GET /allowances', () {
    test('empty setting gives an empty list and one request line', () async {
      final session = await RelaySession.start();
      try {
        final response = await session.get(
          _allowances,
          headers: const {'authorization': 'Bearer $_token'},
        );
        expect(response.statusCode, 200);
        expect(response.headers['content-type'], contains('application/json'));
        expect(response.headers['cache-control'], 'no-store');
        final body = jsonDecode(response.body) as Map<String, Object?>;
        expect(body['actions_off'], isEmpty);
        final usage = body['usage'] as Map<String, Object?>;
        expect(usage['used_percent'], 0);
        expect(DateTime.tryParse(usage['resets_at'] as String)?.isUtc, isTrue);
        final id = response.headers['x-shikkit-request-id'];
        expect(id, isNotNull);
        expect(RegExp(r'^[0-9a-f]{24}$').hasMatch(id!), isTrue);
        final outcome = session.outcomeFor(response);
        expect(session.logs, hasLength(1));
        expect(outcome['status'], 200);
        expect(outcome, endedAs('completed'));
        expect(outcome['userId'], 'user-a');
        expect(outcome['grace'], isNull);
        expect(session.spy.admitCalls, 0);
        expect(session.spy.recordCalls, 0);
        expect(session.spy.releaseCalls, 0);
        expect(session.spy.admitted, 0);
        expect(session.verifierCalls.calls, 1);
        expect(session.upstream.requests, isEmpty);
      } finally {
        await session.close();
      }
    });

    test('configured names keep order and remove repeats', () async {
      final session = await RelaySession.start(
        extraEnv: const {
          'ACTIONS_OFF': 'submit_order, lookup_status, submit_order, ,',
        },
      );
      try {
        final response = await session.get(
          _allowances,
          headers: const {'authorization': 'Bearer $_token'},
        );
        expect(response.statusCode, 200);
        expect(response.headers['content-type'], contains('application/json'));
        expect(response.headers['cache-control'], 'no-store');
        final body = jsonDecode(response.body) as Map<String, Object?>;
        expect(body['actions_off'], ['submit_order', 'lookup_status']);
        expect(body['usage'], isA<Map<String, Object?>>());
      } finally {
        await session.close();
      }
    });

    test('kill switch gives 503 assistant_disabled before the token', () async {
      final session = await RelaySession.start(killActive: true);
      try {
        final response = await session.get(
          _allowances,
          headers: const {'authorization': 'Bearer $_token'},
        );
        expect(response.statusCode, 503);
        expect(_errorCode(response)['code'], 'assistant_disabled');
        expect(
          session.outcomeFor(response),
          endedAs('refused', reason: 'assistant_disabled'),
        );
        expect(session.verifierCalls.calls, 0);
        expect(session.spy.admitCalls, 0);
      } finally {
        await session.close();
      }
    });

    test('a user outside ALLOWLIST gets 503 assistant_disabled', () async {
      final session = await RelaySession.start(
        extraEnv: const {'ALLOWLIST': 'someone-else'},
      );
      try {
        final response = await session.get(
          _allowances,
          headers: const {'authorization': 'Bearer $_token'},
        );
        expect(response.statusCode, 503);
        expect(_errorCode(response)['code'], 'assistant_disabled');
        expect(
          session.outcomeFor(response),
          endedAs('refused', reason: 'assistant_disabled'),
        );
        expect(session.verifierCalls.calls, 1);
        expect(session.spy.admitCalls, 0);
      } finally {
        await session.close();
      }
    });

    test('no token and a bad token are 401 unauthenticated', () async {
      final session = await RelaySession.start();
      try {
        final missing = await session.get(_allowances);
        expect(missing.statusCode, 401);
        expect(_errorCode(missing)['code'], 'unauthenticated');
        expect(
          session.outcomeFor(missing),
          endedAs('refused', reason: 'unauthenticated'),
        );

        final bad = await session.get(
          _allowances,
          headers: const {'authorization': 'Bearer not-a-token'},
        );
        expect(bad.statusCode, 401);
        expect(_errorCode(bad)['code'], 'unauthenticated');
        expect(
          session.outcomeFor(bad),
          endedAs('refused', reason: 'unauthenticated'),
        );
        expect(session.spy.admitCalls, 0);
      } finally {
        await session.close();
      }
    });

    test('a verifier failure is 503 auth_unavailable', () async {
      final session = await RelaySession.start(verifier: _ThrowingVerifier());
      try {
        final response = await session.get(
          _allowances,
          headers: const {'authorization': 'Bearer $_token'},
        );
        expect(response.statusCode, 503);
        expect(_errorCode(response)['code'], 'auth_unavailable');
        expect(response.body.contains('verifier-detail'), isFalse);
        final outcome = session.outcomeFor(response);
        expect(outcome, endedAs('refused', reason: 'auth_unavailable'));
        expect(outcome['userId'], isNull);
        expect(session.spy.admitCalls, 0);
      } finally {
        await session.close();
      }
    });

    test('any other method is 405 with an empty body', () async {
      final session = await RelaySession.start();
      final client = http.Client();
      try {
        final post = await session.post(
          _allowances,
          body: '{"model":"m","messages":[]}',
          token: _token,
        );
        expect(post.statusCode, 405);
        expect(post.body, isEmpty);
        expect(session.outcomeFor(post)['status'], 405);
        expect(session.outcomeFor(post), endedAs('refused'));

        for (final method in ['PUT', 'DELETE']) {
          final request = http.Request(
            method,
            session.server.baseUrl.replace(path: _allowances),
          )..headers['authorization'] = 'Bearer $_token';
          final answer = await http.Response.fromStream(
            await client.send(request),
          );
          expect(answer.statusCode, 405, reason: method);
          expect(answer.body, isEmpty, reason: method);
        }
        expect(session.spy.admitCalls, 0);
        expect(session.upstream.requests, isEmpty);
      } finally {
        client.close();
        await session.close();
      }
    });

    test(
      'is answered over the usage limit, using no slot or turn grace',
      () async {
        final session = await RelaySession.start(
          limitTokens: 1,
          script: [
            UpstreamBehavior.json(
              text: 'ok',
              promptTokens: 5,
              completionTokens: 3,
            ),
          ],
        );
        try {
          final first = await session.post(
            '/chat/completions',
            body: '{"model":"m","messages":[{"role":"user","content":"hi"}]}',
            token: _token,
          );
          expect(first.statusCode, 200);
          final refused = await session.post(
            '/chat/completions',
            body: '{"model":"m","messages":[{"role":"user","content":"hi"}]}',
            token: _token,
          );
          expect(refused.statusCode, 429);

          final admints = session.spy.admitCalls;
          final records = session.spy.recordCalls;
          final releases = session.spy.releaseCalls;
          final upstreamCount = session.upstream.requests.length;
          final response = await session.get(
            _allowances,
            headers: const {'authorization': 'Bearer $_token'},
          );
          expect(response.statusCode, 200);
          final body = jsonDecode(response.body) as Map<String, Object?>;
          expect(body['actions_off'], isEmpty);
          final usage = body['usage'] as Map<String, Object?>;
          expect(usage['used_percent'], 100);
          final outcome = session.outcomeFor(response);
          expect(outcome['status'], 200);
          expect(outcome, endedAs('completed'));
          expect(outcome['grace'], isNull);
          expect(session.spy.admitCalls, admints);
          expect(session.spy.recordCalls, records);
          expect(session.spy.releaseCalls, releases);
          expect(session.upstream.requests, hasLength(upstreamCount));
        } finally {
          await session.close();
        }
      },
    );

    test(
      'works with a base path prefix and an optional trailing slash',
      () async {
        final session = await RelaySession.start(
          extraEnv: const {
            'BASE_PATH': '/prefix/v1',
            'ACTIONS_OFF': 'lookup_status',
          },
        );
        try {
          for (final path in const [
            '/prefix/v1/allowances',
            '/prefix/v1/allowances/',
          ]) {
            final response = await session.get(
              path,
              headers: const {'authorization': 'Bearer $_token'},
            );
            expect(response.statusCode, 200, reason: path);
            final body = jsonDecode(response.body) as Map<String, Object?>;
            expect(body['actions_off'], ['lookup_status']);
            final usage = body['usage'] as Map<String, Object?>;
            expect(usage['used_percent'], 0);
          }
          final atRoot = await session.get(
            _allowances,
            headers: const {'authorization': 'Bearer $_token'},
          );
          expect(atRoot.statusCode, 404);
          final otherMethod = await session.post(
            '/prefix/v1/allowances',
            body: '{}',
            token: _token,
          );
          expect(otherMethod.statusCode, 405);
        } finally {
          await session.close();
        }
      },
    );

    test(
      'preflight from an allowed origin allows GET here and POST elsewhere',
      () async {
        const origin = 'https://app.example';
        final session = await RelaySession.start(
          extraEnv: const {'CORS_ALLOWED_ORIGINS': origin},
        );
        try {
          final here = await session.options(
            _allowances,
            origin: origin,
            headers: const {'access-control-request-method': 'GET'},
          );
          expect(here.statusCode, 204);
          expect(here.headers['access-control-allow-origin'], origin);
          expect(here.headers['access-control-allow-methods'], 'GET');
          expect(
            here.headers['access-control-allow-headers'],
            'Authorization, Content-Type',
          );

          for (final path in const ['/chat/completions', '/events']) {
            final there = await session.options(
              path,
              origin: origin,
              headers: const {'access-control-request-method': 'POST'},
            );
            expect(there.statusCode, 204, reason: path);
            expect(there.headers['access-control-allow-methods'], 'POST');
          }
          expect(session.spy.admitCalls, 0);
          expect(session.spy.recordCalls, 0);
          expect(session.upstream.requests, isEmpty);
        } finally {
          await session.close();
        }
      },
    );
  });

  test(
    'a quick reply for a switched-off action is refused against the real relay',
    () async {
      final upstream = await FakeUpstream.start();
      final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = socket.port;
      await socket.close();
      final config = BackendConfig.fromEnvironment({
        ..._configEnv({
          'UPSTREAM_BASE_URL': upstream.baseUrl,
          'PORT': '$port',
          'LIMIT_TOKENS': '100000',
          'ACTIONS_OFF': 'lookup_status',
        }),
      });
      expect(config.validate(), isEmpty);
      final server = await startServer(
        config,
        verifier: _SingleUserVerifier('user-token', 'user-1'),
        logger: (_) {},
      );
      final client = http.Client();
      var runs = 0;
      try {
        final conversation = AgentConversation(
          provider: OpenAiCompatibleProvider(
            ProviderConfig.proxy(
              baseUrl: server.baseUrl,
              model: 'client-model',
              tokenProvider: () async => 'user-token',
            ),
            client: client,
            warningSink: (_) {},
          ),
          tools: AgentToolRegistry()
            ..add(
              AgentTool(
                name: 'lookup_status',
                description: 'Look up the status of one item.',
                params: const [],
                handler: (args, ctx) {
                  runs++;
                  return {'status': 'ready'};
                },
              ),
            ),
          isAuthenticated: () => true,
          relaySwitchesActions: true,
        );

        final events = await conversation
            .runActionStream('lookup_status', const {})
            .toList();
        final outcome = events.whereType<ActionFinished>().single.outcome;
        expect(outcome.status, ActionStatus.invalidArguments);
        expect(outcome.error, 'The action is currently unavailable.');
        expect(runs, 0);
        expect(upstream.requests, isEmpty);
      } finally {
        client.close();
        await server.close();
        await upstream.close();
      }
    },
  );
}
