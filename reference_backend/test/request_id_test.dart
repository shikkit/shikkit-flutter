import 'dart:async';

import 'package:shikkit_reference_backend/reference_backend.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'support/fake_upstream.dart';
import 'support/relay_session.dart';

/// CR-0004: every response carries `X-ShikKit-Request-Id`, a random
/// 24-hex id, equal to the `requestId` of exactly one log line.
void main() {
  const chatBody = '{"model":"m","messages":[{"role":"user","content":"hi"}]}';
  final idPattern = RegExp(r'^[0-9a-f]{24}$');

  void expectId(String? id) {
    expect(id, isNotNull);
    expect(idPattern.hasMatch(id!), isTrue, reason: id);
    // The id derives from nothing sensitive.
    expect(id.contains('good'), isFalse);
    expect(id.contains('sk-relay-session-test'), isFalse);
    expect(id.contains('user-a'), isFalse);
  }

  void expectCorrelated(
    RelaySession session,
    http.Response response,
    int status,
  ) {
    expectId(response.headers['x-shikkit-request-id']);
    final outcome = session.outcomeFor(response);
    expect(outcome['status'], status);
  }

  group('status cases', () {
    late RelaySession session;

    setUp(() async {
      session = await RelaySession.start(
        script: List.filled(
          2,
          UpstreamBehavior.json(
            text: 'ok',
            promptTokens: 5,
            completionTokens: 3,
          ),
        ),
      );
    });

    tearDown(() async {
      await session.close();
    });

    test('200 JSON', () async {
      final response = await session.post(
        '/chat/completions',
        body: chatBody,
        token: 'good',
      );
      expect(response.statusCode, 200);
      expectCorrelated(session, response, 200);
    });

    test('401 token-less', () async {
      final response = await session.post('/chat/completions', body: chatBody);
      expect(response.statusCode, 401);
      expectCorrelated(session, response, 401);
    });

    test('404 unknown path', () async {
      final response = await session.post('/nope', body: chatBody);
      expect(response.statusCode, 404);
      expectCorrelated(session, response, 404);
    });

    test('405 GET on the chat path', () async {
      final response = await session.get('/chat/completions');
      expect(response.statusCode, 405);
      expectCorrelated(session, response, 405);
    });

    test('405 for a non-allowed OPTIONS', () async {
      final response = await session.options(
        '/chat/completions',
        origin: 'https://evil.example',
      );
      expect(response.statusCode, 405);
      expectCorrelated(session, response, 405);
    });

    test('GET /healthz', () async {
      final response = await session.get('/healthz');
      expect(response.statusCode, 200);
      expectCorrelated(session, response, 200);
    });
  });

  test(
    '200 stream: header at response start, log line at stream end',
    () async {
      final session = await RelaySession.start(
        script: [
          UpstreamBehavior.sse(
            frames: [
              UpstreamFrame({
                'choices': [
                  {
                    'delta': {'content': 'ok'},
                  },
                ],
              }),
            ],
            promptTokens: 5,
            completionTokens: 3,
          ),
        ],
      );
      addTearDown(session.close);
      final client = http.Client();
      addTearDown(client.close);
      final request =
          http.Request(
              'POST',
              session.server.baseUrl.replace(path: '/chat/completions'),
            )
            ..headers['content-type'] = 'application/json'
            ..headers['authorization'] = 'Bearer good'
            ..body =
                '{"model":"m","messages":[{"role":"user","content":"hi"}],'
                '"stream":true}';
      final streamed = await client
          .send(request)
          .timeout(const Duration(seconds: 3));
      // The id is already on the response start, before any body byte.
      expectId(streamed.headers['x-shikkit-request-id']);
      await streamed.stream.drain<void>();
      final id = streamed.headers['x-shikkit-request-id']!;
      await _until(() => session.outcomes.any((o) => o['requestId'] == id));
      final outcome = session.outcomes.singleWhere((o) => o['requestId'] == id);
      expect(outcome['status'], 200);
    },
  );

  test('a stream that fails mid-way still correlates', () async {
    final session = await RelaySession.start(
      script: [
        const DropUpstream(
          frames: [
            UpstreamFrame({
              'choices': [
                {
                  'delta': {'content': 'partial'},
                },
              ],
            }),
          ],
        ),
      ],
    );
    addTearDown(session.close);
    final client = http.Client();
    addTearDown(client.close);
    final request =
        http.Request(
            'POST',
            session.server.baseUrl.replace(path: '/chat/completions'),
          )
          ..headers['content-type'] = 'application/json'
          ..headers['authorization'] = 'Bearer good'
          ..body =
              '{"model":"m","messages":[{"role":"user","content":"hi"}],'
              '"stream":true}';
    final streamed = await client
        .send(request)
        .timeout(const Duration(seconds: 3));
    expectId(streamed.headers['x-shikkit-request-id']);
    try {
      await streamed.stream.drain<void>();
    } catch (_) {
      // The upstream dropped the connection mid-body; that is the case.
    }
    final id = streamed.headers['x-shikkit-request-id']!;
    await _until(() => session.outcomes.any((o) => o['requestId'] == id));
  });

  test('413 oversized body', () async {
    final session = await RelaySession.start(maxRequestBytes: 32);
    addTearDown(session.close);
    final response = await session.post(
      '/chat/completions',
      body:
          '{"model":"m","messages":[{"role":"user","content":"${'x' * 80}"}]}',
      token: 'good',
    );
    expect(response.statusCode, 413);
    expectCorrelated(session, response, 413);
  });

  test('400 invalid body', () async {
    final session = await RelaySession.start();
    addTearDown(session.close);
    final response = await session.post(
      '/chat/completions',
      body: '{',
      token: 'good',
    );
    expect(response.statusCode, 400);
    expectCorrelated(session, response, 400);
  });

  test('429 limit', () async {
    final session = await RelaySession.start(limitTokens: 1);
    addTearDown(session.close);
    await session.post('/chat/completions', body: chatBody, token: 'good');
    final response = await session.post(
      '/chat/completions',
      body: chatBody,
      token: 'good',
    );
    expect(response.statusCode, 429);
    expectCorrelated(session, response, 429);
  });

  test('429 concurrent', () async {
    final session = await RelaySession.start(
      maxConcurrent: 1,
      script: [
        UpstreamBehavior.sse(
          frames: [
            UpstreamFrame({
              'choices': [
                {
                  'delta': {'content': 'wait'},
                },
              ],
            }, delayBefore: const Duration(milliseconds: 400)),
          ],
          promptTokens: 1,
          completionTokens: 1,
        ),
      ],
    );
    addTearDown(session.close);
    final first = session.post(
      '/chat/completions',
      body:
          '{"model":"m","messages":[{"role":"user","content":"hi"}],'
          '"stream":true}',
      token: 'good',
    );
    await _until(() => session.upstream.requests.isNotEmpty);
    final second = await session.post(
      '/chat/completions',
      body: chatBody,
      token: 'good',
    );
    await first;
    expect(second.statusCode, 429);
    expectCorrelated(session, second, 429);
  });

  test('503 kill switch', () async {
    final session = await RelaySession.start(killActive: true);
    addTearDown(session.close);
    final response = await session.post(
      '/chat/completions',
      body: chatBody,
      token: 'good',
    );
    expect(response.statusCode, 503);
    expectCorrelated(session, response, 503);
  });

  test('503 auth unavailable', () async {
    final session = await RelaySession.start(verifier: _ThrowingVerifier());
    addTearDown(session.close);
    final response = await session.post(
      '/chat/completions',
      body: chatBody,
      token: 'good',
    );
    expect(response.statusCode, 503);
    expectCorrelated(session, response, 503);
  });

  test('503 upstream failure', () async {
    final session = await RelaySession.start(
      script: [UpstreamBehavior.error(500)],
    );
    addTearDown(session.close);
    final response = await session.post(
      '/chat/completions',
      body: chatBody,
      token: 'good',
    );
    expect(response.statusCode, 503);
    expectCorrelated(session, response, 503);
  });

  test('a preflight 204', () async {
    final session = await RelaySession.start(
      extraEnv: {'CORS_ALLOWED_ORIGINS': 'https://app.example'},
    );
    addTearDown(session.close);
    final response = await session.options(
      '/chat/completions',
      origin: 'https://app.example',
      headers: {'access-control-request-method': 'POST'},
    );
    expect(response.statusCode, 204);
    expectCorrelated(session, response, 204);
  });

  test('50 sequential requests get distinct ids', () async {
    final session = await RelaySession.start();
    addTearDown(session.close);
    final ids = <String>{};
    for (var i = 0; i < 50; i++) {
      final response = await session.post('/chat/completions', body: chatBody);
      expect(response.statusCode, 401);
      final id = response.headers['x-shikkit-request-id'];
      expectId(id);
      ids.add(id!);
    }
    expect(ids, hasLength(50));
  });

  test('ids from two separate sessions never collide', () async {
    Future<Set<String>> fifty() async {
      final session = await RelaySession.start();
      try {
        final ids = <String>{};
        for (var i = 0; i < 50; i++) {
          final response = await session.post(
            '/chat/completions',
            body: chatBody,
          );
          ids.add(response.headers['x-shikkit-request-id']!);
        }
        return ids;
      } finally {
        await session.close();
      }
    }

    final first = await fifty();
    final second = await fifty();
    expect(first.intersection(second), isEmpty);
  });

  test('a caller-sent id is ignored', () async {
    final session = await RelaySession.start();
    addTearDown(session.close);
    final response = await session.post(
      '/chat/completions',
      body: chatBody,
      headers: {'x-shikkit-request-id': 'caller-chosen'},
    );
    expect(response.statusCode, 401);
    final id = response.headers['x-shikkit-request-id'];
    expectId(id);
    expect(id, isNot('caller-chosen'));
    for (final line in session.logs) {
      expect(line.contains('caller-chosen'), isFalse, reason: line);
    }
  });
}

final class _ThrowingVerifier implements TokenVerifier {
  @override
  Future<VerifiedUser?> verify(String bearerToken) async {
    throw StateError('verifier unavailable');
  }
}

Future<void> _until(bool Function() done) async {
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (!done()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('timed out waiting for the condition');
    }
    await Future<void>.delayed(const Duration(milliseconds: 15));
  }
}
