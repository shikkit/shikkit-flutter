import 'dart:convert';
import 'dart:io';

import 'package:shikkit_reference_backend/reference_backend.dart';
import 'package:shikkit_reference_backend/src/auth/jwt_verifier.dart';
import 'package:shikkit_reference_backend/src/limits/memory_usage_store.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'support/fake_upstream.dart';
import 'support/jwt_fixtures.dart';
import 'support/relay_session.dart';
import 'support/request_end.dart';

/// `startServer(..., logger:)` is one JSON object per request and nothing
/// else. Keys are only those of the request record below.
const _outcomeKeys = {
  'requestId',
  'time',
  'userId',
  'conversationId',
  'request',
  'model',
  'status',
  'outcome',
  'reason',
  'promptTokens',
  'cachedTokens',
  'completionTokens',
  'estimated',
  'ending',
  'actions',
  'firstMs',
  'latencyMs',
  'grace',
};

const _model = 'server-model';
const _apiKey = 'sk-handler-test';
const _message = 'please-do-not-log-this-message';

void main() {
  test('size check runs before kill switch, auth, and admit', () async {
    final session = await _Session.probe(
      maxRequestBytes: 32,
      upstreamScript: const [],
    );
    try {
      final response = await session.post(
        _chat(content: 'x' * 80),
        token: 'good',
      );
      _expectError(response, 413, 'request_too_large');
      expect(session.order.events, isEmpty);
      expect(session.upstream.requests, isEmpty);
      expect(session.spy.admitted, 0);
      session.expectLogs(requests: 1, absent: [_message, 'good']);
      expect(
        session.outcomes.single,
        endedAs('refused', reason: 'request_too_large'),
      );
    } finally {
      await session.close();
    }
  });

  test('an active kill switch runs before authenticate', () async {
    final session = await _Session.probe(killActive: true);
    try {
      final response = await session.post(_chat(), token: 'good');
      _expectError(response, 503, 'assistant_disabled');
      expect(session.order.events, ['kill']);
      expect(session.upstream.requests, isEmpty);
      expect(session.spy.admitted, 0);
      session.expectLogs(requests: 1, absent: [_message, 'good']);
      expect(
        session.outcomes.single,
        endedAs('refused', reason: 'assistant_disabled'),
      );
    } finally {
      await session.close();
    }
  });

  test('a rejected token is 401 before admit', () async {
    final session = await _Session.jwt();
    try {
      final missing = await session.post(_chat());
      final malformed = await session.post(_chat(), token: 'not-a-jwt');
      final expired = await session.post(
        _chat(),
        token: session.tokens.expired,
      );

      _expectError(missing, 401, 'unauthenticated');
      _expectError(malformed, 401, 'unauthenticated');
      _expectError(expired, 401, 'unauthenticated');
      expect(session.upstream.requests, isEmpty);
      expect(session.spy.admitCalls, 0);
      expect(session.spy.recordCalls, 0);
      expect(session.spy.releaseCalls, 0);
      session.expectLogs(
        requests: 3,
        absent: [_message, 'not-a-jwt', session.tokens.expired],
      );
      expect(
        session.outcomes,
        everyElement(endedAs('refused', reason: 'unauthenticated')),
      );
    } finally {
      await session.close();
    }
  });

  test('pipeline order is admit, forward, then record', () async {
    final session = await _Session.probe();
    try {
      final response = await session.post(
        _chat(model: 'client-model', maxTokens: 9999),
        token: 'good',
      );

      expect(response.statusCode, 200);
      expect(session.order.events, ['kill', 'auth', 'admit', 'record']);
      expect(session.spy.upstreamAtAdmit, 0);
      expect(session.spy.upstreamAtRecord, 1);
      expect(session.spy.admitted, 1);
      expect(session.spy.recordCalls, 1);
      expect(session.spy.releaseCalls, 0);
      expect(session.spy.tokensRecorded.single, 8);
      final forwarded = jsonDecode(session.upstream.requests.single.body);
      expect(forwarded, isA<Map>());
      expect((forwarded as Map)['model'], _model);
      expect(forwarded['max_tokens'], lessThanOrEqualTo(64));
      session.expectLogs(requests: 1, absent: [_message, 'good']);
      expect(session.outcomes.single, endedAs('completed'));
      expect(session.outcomes.single['status'], 200);
      expect(session.outcomes.single['promptTokens'], 5);
      expect(session.outcomes.single['completionTokens'], 3);
      expect(session.outcomes.single['estimated'], isFalse);
    } finally {
      await session.close();
    }
  });

  test(
    'an invalid body is refused before admit and does not call upstream',
    () async {
      final session = await _Session.probe();
      try {
        final response = await session.post('{', token: 'good');
        _expectError(response, 400, 'invalid_request');
        expect(session.order.events, ['kill', 'auth']);
        expect(session.upstream.requests, isEmpty);
        expect(session.spy.admitCalls, 0);
        expect(session.spy.admitted, 0);
        expect(session.spy.releaseCalls, 0);
        expect(session.spy.recordCalls, 0);
        session.expectLogs(requests: 1, absent: [_message, 'good']);
        expect(
          session.outcomes.single,
          endedAs('refused', reason: 'invalid_request'),
        );
      } finally {
        await session.close();
      }
    },
  );

  test('usage limit is 429 and isolates users across clients', () async {
    final session = await _Session.jwt(
      limitTokens: 5,
      script: [
        UpstreamBehavior.json(text: 'ok', promptTokens: 3, completionTokens: 3),
        UpstreamBehavior.json(text: 'ok', promptTokens: 3, completionTokens: 3),
      ],
    );
    try {
      final phone = http.Client();
      final web = http.Client();
      try {
        final tokenA = session.tokens.mint(subject: 'user-a');
        final tokenB = session.tokens.mint(subject: 'user-b');
        final first = await _send(phone, session, _chat(), tokenA);
        final second = await _send(web, session, _chat(), tokenA);
        final other = await _send(phone, session, _chat(), tokenB);

        expect(first.statusCode, 200);
        _expectError(second, 429, 'usage_limit_reached');
        final error = jsonDecode(second.body) as Map;
        final resetAt = (error['error'] as Map)['reset_at'];
        expect(resetAt, isA<String>());
        expect(DateTime.parse(resetAt as String).toUtc(), _windowEnd());
        expect(second.headers['retry-after'], isNotNull);
        expect(int.parse(second.headers['retry-after']!), greaterThan(0));
        expect(other.statusCode, 200);
        expect(session.upstream.requests, hasLength(2));
        expect(session.spy.admitted, 2);
        expect(session.spy.recordCalls + session.spy.releaseCalls, 2);
        session.expectLogs(requests: 3, absent: [_message, tokenA, tokenB]);
        expect(
          session.outcomes[1],
          endedAs('refused', reason: 'usage_limit_reached'),
        );
      } finally {
        phone.close();
        web.close();
      }
    } finally {
      await session.close();
    }
  });

  test(
    'too many simultaneous requests are 429 before a second upstream call',
    () async {
      final session = await _Session.probe(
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
            promptTokens: 2,
            completionTokens: 2,
          ),
        ],
      );
      try {
        final first = session.post(_chat(stream: true), token: 'good');
        await _until(
          () =>
              session.spy.admitted == 1 &&
              session.upstream.requests.length == 1,
        );
        final second = await session.post(_chat(), token: 'good');
        _expectError(second, 429, 'too_many_requests');
        expect(session.upstream.requests, hasLength(1));
        final finished = await first.timeout(const Duration(seconds: 3));
        expect(finished.statusCode, 200);
        expect(session.spy.admitted, 1);
        expect(session.spy.recordCalls + session.spy.releaseCalls, 1);
        session.expectLogs(requests: 2, absent: [_message, 'good']);
        expect(
          session.outcomes,
          unorderedMatches([
            endedAs('completed'),
            endedAs('refused', reason: 'too_many_requests'),
          ]),
        );
      } finally {
        await session.close();
      }
    },
  );

  test('upstream 429 becomes 503 upstream_unavailable', () async {
    final session = await _Session.probe(
      script: [
        UpstreamBehavior.error(
          429,
          body: '{"error":{"message":"SECRET_UPSTREAM_BODY"}}',
        ),
      ],
    );
    try {
      final response = await session.post(_chat(), token: 'good');
      _expectError(response, 503, 'upstream_unavailable');
      expect(response.body.contains('usage_limit_reached'), isFalse);
      expect(response.body.contains('SECRET_UPSTREAM_BODY'), isFalse);
      expect(session.upstream.requests, hasLength(1));
      expect(session.spy.admitted, 1);
      expect(session.spy.recordCalls + session.spy.releaseCalls, 1);
      if (session.spy.recordCalls == 1) {
        expect(session.spy.tokensRecorded.single, 0);
      }
      session.expectLogs(requests: 1, absent: [_message, 'good']);
      expect(
        session.outcomes.single,
        endedAs('failed', reason: 'provider_busy'),
      );
    } finally {
      await session.close();
    }
  });

  test(
    'a throwing verifier is 503 auth_unavailable and does not admit',
    () async {
      final session = await _Session.probe(throwOnVerify: true);
      try {
        final response = await session.post(_chat(), token: 'good');
        _expectError(response, 503, 'auth_unavailable');
        expect(response.body.contains('good'), isFalse);
        expect(session.upstream.requests, isEmpty);
        expect(session.spy.admitCalls, 0);
        expect(session.spy.recordCalls, 0);
        expect(session.spy.releaseCalls, 0);
        session.expectLogs(requests: 1, absent: [_message, 'good']);
        expect(
          session.outcomes.single,
          endedAs('failed', reason: 'auth_unavailable'),
        );
        expect(session.outcomes.single['userId'], anyOf(isNull, ''));
      } finally {
        await session.close();
      }
    },
  );

  test('a client disconnect closes the admission exactly once', () async {
    final session = await _Session.probe(
      script: [
        UpstreamBehavior.sse(
          frames: [
            UpstreamFrame({
              'choices': [
                {
                  'delta': {'content': 'partial'},
                },
              ],
            }),
            UpstreamFrame({
              'choices': [
                {
                  'delta': {'content': 'later'},
                },
              ],
            }, delayBefore: const Duration(seconds: 5)),
          ],
          promptTokens: 4,
          completionTokens: 4,
        ),
      ],
    );
    final io = HttpClient();
    try {
      final request = await io.postUrl(
        session.server.baseUrl.replace(path: '/chat/completions'),
      );
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer good');
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      request.add(utf8.encode(_chat(stream: true)));
      final response = await request.close();
      final first = await response.first.timeout(const Duration(seconds: 2));
      expect(first, isNotEmpty);
      io.close(force: true);
      await _until(
        () => session.spy.recordCalls + session.spy.releaseCalls == 1,
      );
      expect(session.spy.admitted, 1);
      session.expectLogs(requests: 1, absent: [_message, 'good']);
    } finally {
      io.close(force: true);
      await session.close();
    }
  });

  test('GET /healthz is 200 without a token and hides configuration', () async {
    final session = await _Session.probe();
    try {
      final response = await session.client.get(
        session.server.baseUrl.replace(path: '/healthz'),
      );
      expect(response.statusCode, 200);
      final haystack = '${response.body} ${response.headers}';
      expect(haystack.contains(_apiKey), isFalse);
      expect(haystack.contains(_model), isFalse);
      expect(haystack.contains(session.upstream.baseUrl), isFalse);
      session.expectLogs(requests: 1, absent: [_apiKey, _model]);
    } finally {
      await session.close();
    }
  });

  test('other paths and methods return 404 or 405', () async {
    final session = await _Session.probe();
    try {
      final completions = session.server.baseUrl.replace(
        path: '/chat/completions',
      );
      final health = session.server.baseUrl.replace(path: '/healthz');
      final responses = await Future.wait([
        session.client.get(completions),
        session.client.post(health),
        session.client.delete(session.server.baseUrl.replace(path: '/nope')),
        session.client.put(completions),
      ]);
      for (final response in responses) {
        expect(response.statusCode, anyOf(404, 405));
      }
      session.expectLogs(requests: 4, absent: [_apiKey, _model]);
    } finally {
      await session.close();
    }
  });

  group('REASONING_EFFORT (CR-0046)', () {
    test('every provider request carries the relay effort', () async {
      final kinds = ['user', 'continuation', 'summary'];
      final script = <UpstreamBehavior>[];
      final cases = <({String kind, bool stream})>[];
      for (final kind in kinds) {
        for (final stream in [false, true]) {
          cases.add((kind: kind, stream: stream));
          script.add(
            stream
                ? UpstreamBehavior.sse(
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
                  )
                : UpstreamBehavior.json(
                    text: 'ok',
                    promptTokens: 5,
                    completionTokens: 3,
                  ),
          );
        }
      }
      final session = await RelaySession.start(
        extraEnv: {'REASONING_EFFORT': 'low'},
        script: script,
      );
      try {
        for (final c in cases) {
          final response = await session.post(
            '/chat/completions',
            token: 'good',
            body: jsonEncode({
              'model': 'client-model',
              'messages': _messagesFor(c.kind),
              'stream': c.stream,
            }),
          );
          expect(
            response.statusCode,
            200,
            reason: '${c.kind} stream=${c.stream}: ${response.body}',
          );
        }
        expect(session.upstream.requests, hasLength(cases.length));
        for (var i = 0; i < cases.length; i++) {
          final body = jsonDecode(session.upstream.requests[i].body) as Map;
          expect(body['reasoning_effort'], 'low', reason: 'request $i');
        }
      } finally {
        await session.close();
      }
    });

    test('a client reasoning_effort arrives as the relay setting', () async {
      final session = await RelaySession.start(
        extraEnv: {'REASONING_EFFORT': 'low'},
        script: [
          UpstreamBehavior.json(
            text: 'ok',
            promptTokens: 5,
            completionTokens: 3,
          ),
        ],
      );
      try {
        final response = await session.post(
          '/chat/completions',
          token: 'good',
          body: jsonEncode({
            'model': 'client-model',
            'messages': _messagesFor('user'),
            'reasoning_effort': 'high',
          }),
        );
        expect(response.statusCode, 200);
        final body = jsonDecode(session.upstream.requests.single.body) as Map;
        expect(body['reasoning_effort'], 'low');
      } finally {
        await session.close();
      }
    });

    test('without the setting no provider body carries an effort', () async {
      final session = await RelaySession.start(
        script: [
          UpstreamBehavior.json(
            text: 'ok',
            promptTokens: 5,
            completionTokens: 3,
          ),
          UpstreamBehavior.json(
            text: 'ok',
            promptTokens: 5,
            completionTokens: 3,
          ),
        ],
      );
      try {
        for (final extra in <Map<String, Object?>>[
          {},
          {'reasoning_effort': 'high'},
        ]) {
          final response = await session.post(
            '/chat/completions',
            token: 'good',
            body: jsonEncode({
              'model': 'client-model',
              'messages': _messagesFor('user'),
              ...extra,
            }),
          );
          expect(response.statusCode, 200);
        }
        expect(session.upstream.requests, hasLength(2));
        for (final request in session.upstream.requests) {
          final body = jsonDecode(request.body) as Map;
          expect(body.containsKey('reasoning_effort'), isFalse);
        }
      } finally {
        await session.close();
      }
    });
  });

  group('OUTPUT_LIMIT_FIELD (CR-0046)', () {
    test(
      'max_completion_tokens is sent for streamed and plain requests',
      () async {
        final session = await RelaySession.start(
          extraEnv: {'OUTPUT_LIMIT_FIELD': 'max_completion_tokens'},
          script: [
            UpstreamBehavior.json(
              text: 'ok',
              promptTokens: 5,
              completionTokens: 3,
            ),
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
        try {
          for (final stream in [false, true]) {
            final response = await session.post(
              '/chat/completions',
              token: 'good',
              body: jsonEncode({
                'model': 'client-model',
                'messages': _messagesFor('user'),
                'max_tokens': 5000,
                'stream': stream,
              }),
            );
            expect(
              response.statusCode,
              200,
              reason: 'stream=$stream: ${response.body}',
            );
          }
          expect(session.upstream.requests, hasLength(2));
          for (final request in session.upstream.requests) {
            final body = jsonDecode(request.body) as Map;
            final limit = body['max_completion_tokens'];
            expect(limit, isA<int>());
            expect(limit as int, lessThanOrEqualTo(64));
            expect(body.containsKey('max_tokens'), isFalse);
          }
        } finally {
          await session.close();
        }
      },
    );

    test('without the setting, requests carry max_tokens only', () async {
      final session = await RelaySession.start(
        script: [
          UpstreamBehavior.json(
            text: 'ok',
            promptTokens: 5,
            completionTokens: 3,
          ),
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
      try {
        for (final stream in [false, true]) {
          final response = await session.post(
            '/chat/completions',
            token: 'good',
            body: jsonEncode({
              'model': 'client-model',
              'messages': _messagesFor('user'),
              'max_tokens': 5000,
              'stream': stream,
            }),
          );
          expect(
            response.statusCode,
            200,
            reason: 'stream=$stream: ${response.body}',
          );
        }
        expect(session.upstream.requests, hasLength(2));
        for (final request in session.upstream.requests) {
          final body = jsonDecode(request.body) as Map;
          final limit = body['max_tokens'];
          expect(limit, isA<int>());
          expect(limit as int, lessThanOrEqualTo(64));
          expect(body.containsKey('max_completion_tokens'), isFalse);
        }
      } finally {
        await session.close();
      }
    });
  });
}

List<Map<String, Object?>> _messagesFor(String kind) {
  return switch (kind) {
    'user' => [
      {'role': 'user', 'content': _message},
    ],
    'continuation' => [
      {'role': 'user', 'content': 'do it'},
      {
        'role': 'assistant',
        'tool_calls': [
          {
            'id': 'call_1',
            'type': 'function',
            'function': {'name': 'lookup', 'arguments': '{}'},
          },
        ],
      },
      {'role': 'tool', 'tool_call_id': 'call_1', 'content': '{"ok":true}'},
    ],
    'summary' => [
      {'role': 'user', 'content': 'previous conversation'},
      {
        'role': 'tool',
        'tool_call_id': 'earlier_conversation',
        'content': 'summary',
      },
    ],
    _ => throw ArgumentError.value(kind, 'kind'),
  };
}

String _chat({
  String model = 'client-model',
  String content = _message,
  int? maxTokens,
  bool stream = false,
}) {
  return jsonEncode({
    'model': model,
    'messages': [
      {'role': 'user', 'content': content},
    ],
    'max_tokens': ?maxTokens,
    if (stream) 'stream': true,
  });
}

void _expectError(http.Response response, int status, String code) {
  expect(response.statusCode, status);
  final decoded = jsonDecode(response.body);
  expect(decoded, isA<Map>());
  expect((decoded as Map)['error'], isA<Map>());
  expect((decoded['error'] as Map)['code'], code);
}

DateTime _windowEnd() {
  const window = Duration(hours: 24);
  final now = DateTime.now().toUtc();
  final size = window.inMicroseconds;
  final start = (now.microsecondsSinceEpoch ~/ size) * size;
  return DateTime.fromMicrosecondsSinceEpoch(start, isUtc: true).add(window);
}

Future<void> _until(bool Function() done) async {
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (!done()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('timed out waiting for the handler');
    }
    await Future<void>.delayed(const Duration(milliseconds: 15));
  }
}

Future<http.Response> _send(
  http.Client client,
  _Session session,
  String body,
  String token,
) {
  return client
      .post(
        session.server.baseUrl.replace(path: '/chat/completions'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer $token',
        },
        body: body,
      )
      .timeout(const Duration(seconds: 3));
}

final class _Order {
  final events = <String>[];
}

final class _ProbeKillSwitch implements KillSwitch {
  _ProbeKillSwitch(this.order, {this.active = false});

  final _Order order;
  final bool active;

  @override
  bool isActive() {
    order.events.add('kill');
    return active;
  }
}

final class _ProbeVerifier implements TokenVerifier {
  _ProbeVerifier(this.order, {this.throwOnVerify = false});

  final _Order order;
  final bool throwOnVerify;

  @override
  Future<VerifiedUser?> verify(String bearerToken) async {
    order.events.add('auth');
    if (throwOnVerify) throw StateError('verifier down');
    if (bearerToken == 'good') return const VerifiedUser('user-a');
    return null;
  }
}

final class _SpyUsageStore implements UsageStore {
  _SpyUsageStore(this.inner, this.order, this.upstream);

  final UsageStore inner;
  final _Order order;
  final FakeUpstream upstream;
  int admitCalls = 0;
  int admitted = 0;
  int recordCalls = 0;
  int releaseCalls = 0;
  int? upstreamAtAdmit;
  int? upstreamAtRecord;
  final tokensRecorded = <int>[];

  @override
  Future<Admission> admit(
    String userId,
    DateTime now, {
    required int limitTokens,
    required Duration window,
    required int maxConcurrent,
  }) async {
    admitCalls += 1;
    upstreamAtAdmit ??= upstream.requests.length;
    final result = await inner.admit(
      userId,
      now,
      limitTokens: limitTokens,
      window: window,
      maxConcurrent: maxConcurrent,
    );
    if (result is Admitted) {
      admitted += 1;
      order.events.add('admit');
    }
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
    tokensRecorded.add(tokens);
    upstreamAtRecord = upstream.requests.length;
    order.events.add('record');
    await inner.record(userId, tokens, now, window: window);
  }

  @override
  Future<void> release(String userId) async {
    releaseCalls += 1;
    order.events.add('release');
    await inner.release(userId);
  }
}

final class _Session {
  _Session({
    required this.upstream,
    required this.server,
    required this.client,
    required this.logs,
    required this.spy,
    required this.order,
    required this.tokens,
  });

  final FakeUpstream upstream;
  final BackendServer server;
  final http.Client client;
  final List<String> logs;
  final _SpyUsageStore spy;
  final _Order order;
  final Hs256Tokens tokens;

  List<Map<String, Object?>> get outcomes => logs.map(_outcome).toList();

  static Future<_Session> probe({
    int maxRequestBytes = 262144,
    int maxConcurrent = 2,
    int limitTokens = 100000,
    int maxOutputTokens = 64,
    bool killActive = false,
    bool throwOnVerify = false,
    List<UpstreamBehavior> script = const [],
    List<UpstreamBehavior>? upstreamScript,
  }) {
    return _open(
      maxRequestBytes: maxRequestBytes,
      maxConcurrent: maxConcurrent,
      limitTokens: limitTokens,
      maxOutputTokens: maxOutputTokens,
      script:
          upstreamScript ??
          (script.isEmpty
              ? [
                  UpstreamBehavior.json(
                    text: 'ok',
                    promptTokens: 5,
                    completionTokens: 3,
                  ),
                ]
              : script),
      killActive: killActive,
      throwOnVerify: throwOnVerify,
      useJwt: false,
    );
  }

  static Future<_Session> jwt({
    int limitTokens = 100000,
    int maxConcurrent = 2,
    List<UpstreamBehavior> script = const [],
  }) {
    return _open(
      limitTokens: limitTokens,
      maxConcurrent: maxConcurrent,
      script: script.isEmpty
          ? [
              UpstreamBehavior.json(
                text: 'ok',
                promptTokens: 5,
                completionTokens: 3,
              ),
            ]
          : script,
      useJwt: true,
    );
  }

  static Future<_Session> _open({
    required int limitTokens,
    required int maxConcurrent,
    required List<UpstreamBehavior> script,
    required bool useJwt,
    int maxRequestBytes = 262144,
    int maxOutputTokens = 64,
    bool killActive = false,
    bool throwOnVerify = false,
  }) async {
    final upstream = await FakeUpstream.start(script: script);
    final logs = <String>[];
    final order = _Order();
    final spy = _SpyUsageStore(MemoryUsageStore(), order, upstream);
    final tokens = Hs256Tokens();
    final killSwitch = _ProbeKillSwitch(order, active: killActive);
    final TokenVerifier verifier = useJwt
        ? JwtVerifier.hs256(
            tokens.secret,
            issuer: tokens.issuer,
            audience: tokens.audience,
          )
        : _ProbeVerifier(order, throwOnVerify: throwOnVerify);
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    final config = BackendConfig.fromEnvironment({
      'PROVIDER_API_KEY': _apiKey,
      'UPSTREAM_BASE_URL': upstream.baseUrl,
      'MODEL': _model,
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
    });
    final server = await startServer(
      config,
      verifier: verifier,
      store: spy,
      killSwitch: killSwitch,
      logger: logs.add,
    );
    return _Session(
      upstream: upstream,
      server: server,
      client: http.Client(),
      logs: logs,
      spy: spy,
      order: order,
      tokens: tokens,
    );
  }

  Future<http.Response> post(String body, {String? token}) {
    return client
        .post(
          server.baseUrl.replace(path: '/chat/completions'),
          headers: {
            'content-type': 'application/json',
            if (token != null) 'authorization': 'Bearer $token',
          },
          body: body,
        )
        .timeout(const Duration(seconds: 3));
  }

  void expectLogs({required int requests, required List<String> absent}) {
    expect(logs, hasLength(requests));
    final ids = <String>{};
    for (final line in logs) {
      final outcome = _outcome(line);
      expect(ids.add(outcome['requestId']! as String), isTrue);
      for (final secret in absent) {
        expect(line.contains(secret), isFalse, reason: line);
      }
    }
  }

  Future<void> close() async {
    client.close();
    await server.close();
    await upstream.close();
  }
}

Map<String, Object?> _outcome(String line) {
  final decoded = jsonDecode(line);
  expect(decoded, isA<Map>(), reason: line);
  final outcome = Map<String, Object?>.from(decoded as Map);
  expect(_outcomeKeys.containsAll(outcome.keys), isTrue, reason: line);
  expect(outcome['requestId'], isA<String>());
  expect((outcome['requestId']! as String).isNotEmpty, isTrue);
  expect(outcome['status'], isA<int>());
  expect(outcome['outcome'], isA<String>());
  expect(outcome['estimated'], isA<bool>());
  expect(outcome['latencyMs'], isA<int>());
  expect(outcome['latencyMs'] as int, greaterThanOrEqualTo(0));
  return outcome;
}
