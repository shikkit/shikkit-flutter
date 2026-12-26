import 'dart:async';
import 'dart:convert';

import 'package:test/test.dart';

import 'package:shikkit_reference_backend/src/auth/token_verifier.dart';
import 'package:shikkit_reference_backend/src/wire/errors.dart' as errors;
import 'package:shelf/shelf.dart' show Response;

import 'support/body_probe.dart';
import 'support/fake_upstream.dart' show UpstreamBehavior, UpstreamFrame;
import 'support/relay_session.dart';
import 'support/request_end.dart';

/// CR-0005 stories 1 and 2 at handler level.
///
/// Story 1: a request the relay can refuse from what it already knows
/// (declared size, kill switch, token, allow-list) is refused without the
/// body ever being listened to, and the answer keeps its wire shape (error
/// body, request id header, CORS headers for an allowed origin, exactly one
/// log line).
///
/// Story 2: a body the relay must read is read under the hard cap; over the
/// cap the relay stops reading after at most the limit plus one chunk, and
/// no concurrency slot is held during the read.
///
/// Story 4: a valid small request behaves as before (FR-015). Unlike
/// stories 1 and 2 it runs against a started relay with default limits
/// ([RelaySession]), so the wire headers and the log line are the real
/// ones. It passes before and after the change: it is a guard, not a proof.
void main() {
  group('story 1: refused before the body is read', () {
    test('(a) declared over limit, no token: 413, body not read', () async {
      final rig = await HandlerRig.start(maxRequestBytes: 32);
      try {
        final probe = BodyProbe([List.filled(80, 97)]);
        final response = await rig.send(
          'POST',
          headers: const {'content-length': '80'},
          probe: probe,
        );

        expect(response.statusCode, 413);
        expect(await _errorCode(response), 'request_too_large');
        expect(probe.listened, isFalse);
        expect(rig.verifierCalls.calls, 0);
        expect(rig.spy.admitCalls, 0);
        expect(rig.upstream.requests, isEmpty);
      } finally {
        await rig.close();
      }
    });

    test(
      '(b) declared over limit, valid token: 413, verifier not called',
      () async {
        final rig = await HandlerRig.start(maxRequestBytes: 32);
        try {
          final probe = BodyProbe([List.filled(80, 97)]);
          final response = await rig.send(
            'POST',
            headers: const {
              'content-length': '80',
              'authorization': 'Bearer good',
            },
            probe: probe,
          );

          expect(response.statusCode, 413);
          expect(await _errorCode(response), 'request_too_large');
          expect(probe.listened, isFalse);
          expect(rig.verifierCalls.calls, 0);
          expect(rig.spy.admitCalls, 0);
          expect(rig.upstream.requests, isEmpty);
        } finally {
          await rig.close();
        }
      },
    );

    for (final (name, authHeaders) in [
      ('no token', null),
      ('rejected token', <String, String>{'authorization': 'Bearer bad'}),
    ]) {
      test('(c) $name, small declared body: 401, body not read', () async {
        final rig = await HandlerRig.start(maxRequestBytes: 32);
        try {
          final probe = BodyProbe([List.filled(4, 97)]);
          final response = await rig.send(
            'POST',
            headers: {'content-length': '4', ...?authHeaders},
            probe: probe,
          );

          expect(response.statusCode, 401);
          expect(await _errorCode(response), 'unauthenticated');
          expect(probe.listened, isFalse);
          expect(rig.verifierCalls.calls, authHeaders == null ? 0 : 1);
          expect(rig.spy.admitCalls, 0);
          expect(rig.upstream.requests, isEmpty);
        } finally {
          await rig.close();
        }
      });

      test(
        '(c) $name, large real body under a small declared size: 401',
        () async {
          final rig = await HandlerRig.start(maxRequestBytes: 32);
          try {
            final probe = BodyProbe(List.filled(10, List.filled(10, 97)));
            final response = await rig.send(
              'POST',
              headers: {'content-length': '4', ...?authHeaders},
              probe: probe,
            );

            expect(response.statusCode, 401);
            expect(await _errorCode(response), 'unauthenticated');
            expect(probe.listened, isFalse);
            expect(rig.spy.admitCalls, 0);
            expect(rig.upstream.requests, isEmpty);
          } finally {
            await rig.close();
          }
        },
      );

      test(
        '(c) $name, undeclared chunked large body: 401, body not read',
        () async {
          final rig = await HandlerRig.start(maxRequestBytes: 32);
          try {
            final probe = BodyProbe(List.filled(10, List.filled(10, 97)));
            final response = await rig.send(
              'POST',
              headers: {'transfer-encoding': 'chunked', ...?authHeaders},
              probe: probe,
            );

            expect(response.statusCode, 401);
            expect(await _errorCode(response), 'unauthenticated');
            expect(probe.listened, isFalse);
            expect(rig.spy.admitCalls, 0);
            expect(rig.upstream.requests, isEmpty);
          } finally {
            await rig.close();
          }
        },
      );

      test('(c) $name, declared over-limit body: 413 wins over 401', () async {
        final rig = await HandlerRig.start(maxRequestBytes: 32);
        try {
          final probe = BodyProbe([List.filled(80, 97)]);
          final response = await rig.send(
            'POST',
            headers: {'content-length': '80', ...?authHeaders},
            probe: probe,
          );

          expect(response.statusCode, 413);
          expect(await _errorCode(response), 'request_too_large');
          expect(probe.listened, isFalse);
          expect(rig.verifierCalls.calls, 0);
          expect(rig.spy.admitCalls, 0);
          expect(rig.upstream.requests, isEmpty);
        } finally {
          await rig.close();
        }
      });
    }

    test('(d) kill switch, small declared body: 503, body not read', () async {
      final rig = await HandlerRig.start(maxRequestBytes: 32);
      try {
        rig.killSwitch.active = true;
        final probe = BodyProbe([List.filled(4, 97)]);
        final response = await rig.send(
          'POST',
          headers: const {'content-length': '4'},
          probe: probe,
        );

        expect(response.statusCode, 503);
        expect(await _errorCode(response), 'assistant_disabled');
        expect(probe.listened, isFalse);
        expect(rig.verifierCalls.calls, 0);
        expect(rig.spy.admitCalls, 0);
        expect(rig.upstream.requests, isEmpty);
      } finally {
        await rig.close();
      }
    });

    test(
      '(d) kill switch, declared over-limit body: 413 wins (size first)',
      () async {
        final rig = await HandlerRig.start(maxRequestBytes: 32);
        try {
          rig.killSwitch.active = true;
          final probe = BodyProbe([List.filled(80, 97)]);
          final response = await rig.send(
            'POST',
            headers: const {'content-length': '80'},
            probe: probe,
          );

          expect(response.statusCode, 413);
          expect(await _errorCode(response), 'request_too_large');
          expect(probe.listened, isFalse);
          expect(rig.verifierCalls.calls, 0);
          expect(rig.spy.admitCalls, 0);
          expect(rig.upstream.requests, isEmpty);
        } finally {
          await rig.close();
        }
      },
    );

    test('(d) kill switch, chunked body: 503, body not read', () async {
      final rig = await HandlerRig.start(maxRequestBytes: 32);
      try {
        rig.killSwitch.active = true;
        final probe = BodyProbe(List.filled(10, List.filled(10, 97)));
        final response = await rig.send(
          'POST',
          headers: const {'transfer-encoding': 'chunked'},
          probe: probe,
        );

        expect(response.statusCode, 503);
        expect(await _errorCode(response), 'assistant_disabled');
        expect(probe.listened, isFalse);
        expect(rig.verifierCalls.calls, 0);
        expect(rig.spy.admitCalls, 0);
        expect(rig.upstream.requests, isEmpty);
      } finally {
        await rig.close();
      }
    });

    test(
      '(e) allow-list refusal with a valid token: 503, body not read',
      () async {
        final rig = await HandlerRig.start(maxRequestBytes: 32);
        try {
          rig.allowlist.refused.add('user-a');
          final probe = BodyProbe([List.filled(4, 97)]);
          final response = await rig.send(
            'POST',
            headers: const {
              'content-length': '4',
              'authorization': 'Bearer good',
            },
            probe: probe,
          );

          expect(response.statusCode, 503);
          expect(await _errorCode(response), 'assistant_disabled');
          expect(probe.listened, isFalse);
          expect(rig.verifierCalls.calls, 1);
          expect(rig.spy.admitCalls, 0);
          expect(rig.upstream.requests, isEmpty);
        } finally {
          await rig.close();
        }
      },
    );

    test(
      '(f) verifier that throws: 503 auth_unavailable, body not read',
      () async {
        final rig = await HandlerRig.start(
          maxRequestBytes: 32,
          verifier: _ThrowingVerifier(),
        );
        try {
          final probe = BodyProbe([List.filled(4, 97)]);
          final response = await rig.send(
            'POST',
            headers: const {
              'content-length': '4',
              'authorization': 'Bearer good',
            },
            probe: probe,
          );

          expect(response.statusCode, 503);
          expect(await _errorCode(response), 'auth_unavailable');
          expect(probe.listened, isFalse);
          expect(rig.spy.admitCalls, 0);
          expect(rig.upstream.requests, isEmpty);
        } finally {
          await rig.close();
        }
      },
    );

    for (final junk in ['abc', '-5']) {
      test(
        '(g) content-length "$junk" counts as undeclared: 401, no crash',
        () async {
          final rig = await HandlerRig.start(maxRequestBytes: 32);
          try {
            final probe = BodyProbe([List.filled(4, 97)]);
            final response = await rig.send(
              'POST',
              headers: {'content-length': junk},
              probe: probe,
            );

            expect(response.statusCode, 401);
            expect(await _errorCode(response), 'unauthenticated');
            expect(probe.listened, isFalse);
            expect(rig.verifierCalls.calls, 0);
            expect(rig.spy.admitCalls, 0);
            expect(rig.upstream.requests, isEmpty);
          } finally {
            await rig.close();
          }
        },
      );
    }

    test(
      '(h) content-length exactly 32 reaches the token check: 401',
      () async {
        final rig = await HandlerRig.start(maxRequestBytes: 32);
        try {
          final probe = BodyProbe([List.filled(32, 97)]);
          final response = await rig.send(
            'POST',
            headers: const {'content-length': '32'},
            probe: probe,
          );

          expect(response.statusCode, 401);
          expect(await _errorCode(response), 'unauthenticated');
          expect(probe.listened, isFalse);
        } finally {
          await rig.close();
        }
      },
    );

    test('(h) content-length 33 is over the limit: 413', () async {
      final rig = await HandlerRig.start(maxRequestBytes: 32);
      try {
        final probe = BodyProbe([List.filled(33, 97)]);
        final response = await rig.send(
          'POST',
          headers: const {'content-length': '33'},
          probe: probe,
        );

        expect(response.statusCode, 413);
        expect(await _errorCode(response), 'request_too_large');
        expect(probe.listened, isFalse);
        expect(rig.verifierCalls.calls, 0);
      } finally {
        await rig.close();
      }
    });

    test(
      '(i) a refusal keeps its body, request id, CORS headers and one log line',
      () async {
        final rig = await HandlerRig.start(
          maxRequestBytes: 32,
          corsAllowedOrigins: 'https://app.example',
        );
        try {
          final probe = BodyProbe([List.filled(4, 97)]);
          final response = await rig.send(
            'POST',
            headers: const {
              'content-length': '4',
              'origin': 'https://app.example',
            },
            probe: probe,
          );

          expect(response.statusCode, 401);
          final expectedBody = await _bodyBytes(errors.unauthenticated());
          expect(await _bodyBytes(response), expectedBody);
          expect(
            response.headers.containsKey('x-shikkit-request-id'),
            isTrue,
            reason: 'no x-shikkit-request-id on the response',
          );
          expect(
            response.headers['access-control-allow-origin'],
            'https://app.example',
          );
          expect(rig.logs, hasLength(1));
          final outcome = jsonDecode(rig.logs.single) as Map<String, Object?>;
          expect(
            outcome['requestId'],
            response.headers['x-shikkit-request-id'],
          );
          expect(outcome['status'], 401);
          expect(outcome, endedAs('refused', reason: 'unauthenticated'));
          expect(probe.listened, isFalse);
        } finally {
          await rig.close();
        }
      },
    );

    test(
      '(j) a preflight with a body is answered 204 without reading it',
      () async {
        final rig = await HandlerRig.start(
          maxRequestBytes: 32,
          corsAllowedOrigins: 'https://app.example',
        );
        try {
          final probe = BodyProbe(List.filled(10, List.filled(10, 97)));
          final response = await rig.send(
            'OPTIONS',
            headers: const {
              'origin': 'https://app.example',
              'access-control-request-method': 'POST',
            },
            probe: probe,
          );

          expect(response.statusCode, 204);
          expect(probe.listened, isFalse);
          expect(rig.verifierCalls.calls, 0);
          expect(rig.spy.admitCalls, 0);
          expect(rig.upstream.requests, isEmpty);
        } finally {
          await rig.close();
        }
      },
    );
  });

  group('story 2: capped read', () {
    test(
      '(a) an over-limit chunked body stops reading at the limit plus one chunk',
      () async {
        final rig = await HandlerRig.start(maxRequestBytes: 32);
        try {
          // A would-be-endless body, guarded to stop after 1000 chunks so the
          // test ends even against a relay that reads it all.
          final probe = BodyProbe(List.filled(1000, List.filled(10, 97)));
          final response = await rig.send(
            'POST',
            headers: const {
              'authorization': 'Bearer good',
              'content-type': 'application/json',
            },
            probe: probe,
          );

          expect(response.statusCode, 413);
          expect(await _errorCode(response), 'request_too_large');
          expect(
            probe.bytesPulled,
            lessThanOrEqualTo(32 + 10),
            reason: 'read ${probe.bytesPulled} bytes',
          );
          expect(probe.listened, isTrue);
          expect(rig.upstream.requests, isEmpty);
          expect(rig.spy.recordCalls, 0);
          expect(rig.spy.admitCalls, 0);
        } finally {
          await rig.close();
        }
      },
    );

    test(
      '(b) a declared size within the limit but a real body over it: 413',
      () async {
        final rig = await HandlerRig.start(maxRequestBytes: 32);
        try {
          final probe = BodyProbe(List.filled(10, List.filled(10, 97)));
          final response = await rig.send(
            'POST',
            headers: const {
              'content-length': '10',
              'authorization': 'Bearer good',
              'content-type': 'application/json',
            },
            probe: probe,
          );

          expect(response.statusCode, 413);
          expect(await _errorCode(response), 'request_too_large');
          expect(rig.upstream.requests, isEmpty);
          expect(rig.spy.recordCalls, 0);
          expect(rig.spy.admitCalls, 0);
        } finally {
          await rig.close();
        }
      },
    );

    test(
      '(c) a body of exactly the limit is not refused by the size rules',
      () async {
        final rig = await HandlerRig.start(maxRequestBytes: 32);
        try {
          final probe = BodyProbe([utf8.encode('a' * 32)]);
          final response = await rig.send(
            'POST',
            headers: const {
              'content-length': '32',
              'authorization': 'Bearer good',
              'content-type': 'application/json',
            },
            probe: probe,
          );

          expect(response.statusCode, 400);
          expect(await _errorCode(response), 'invalid_request');
        } finally {
          await rig.close();
        }
      },
    );

    test(
      '(d) no admission while the body is still arriving (FR-008)',
      () async {
        final rig = await HandlerRig.start(script: _okScript());
        try {
          final gate = Completer<void>();
          final probe = BodyProbe.gated(gate.future, [
            utf8.encode(jsonEncode(jsonBody())),
          ]);
          final pending = rig.send(
            'POST',
            headers: const {
              'authorization': 'Bearer good',
              'content-type': 'application/json',
            },
            probe: probe,
          );

          await Future<void>.delayed(const Duration(milliseconds: 100));
          expect(
            rig.spy.admitCalls,
            0,
            reason: 'admitted before the read ended',
          );

          gate.complete();
          final response = await pending;
          expect(response.statusCode, 200);
          expect(rig.spy.admitCalls, 1);
        } finally {
          await rig.close();
        }
      },
    );

    test('(e) an over-cap body leaves the concurrency slot free', () async {
      final rig = await HandlerRig.start(maxConcurrent: 1, script: _okScript());
      try {
        final overCap = BodyProbe(List.filled(40, List.filled(8192, 97)));
        final refused = await rig.send(
          'POST',
          headers: const {
            'authorization': 'Bearer good',
            'content-type': 'application/json',
          },
          probe: overCap,
        );
        expect(refused.statusCode, 413);
        expect(rig.spy.admitCalls, 0);

        final small = await rig.send(
          'POST',
          headers: const {
            'authorization': 'Bearer good',
            'content-type': 'application/json',
          },
          probe: BodyProbe([utf8.encode(jsonEncode(jsonBody()))]),
        );
        expect(small.statusCode, 200);
        expect(rig.spy.admitCalls, 1);
      } finally {
        await rig.close();
      }
    });
  });

  group('story 4: valid small request', () {
    // FR-015. These pass before and after the change: they pin what must not
    // move for a well-behaved caller.
    test('a small valid non-streaming request behaves as before', () async {
      final session = await RelaySession.start();
      try {
        final response = await session.post(
          '/chat/completions',
          token: 'good',
          body: jsonEncode(jsonBody()),
        );

        expect(response.statusCode, 200);
        expect(
          response.headers['content-type'],
          startsWith('application/json'),
        );
        expect(
          response.headers['x-shikkit-request-id'],
          isNotNull,
          reason: 'no x-shikkit-request-id on the response',
        );

        // The provider's completion is relayed unchanged in shape.
        final completion = jsonDecode(response.body) as Map<String, Object?>;
        expect(completion['choices'], isA<List>());
        final usage = completion['usage'] as Map<String, Object?>;
        expect(usage['prompt_tokens'], 5);
        expect(usage['completion_tokens'], 3);

        // One provider call, usage recorded once, nothing released.
        expect(session.upstream.requests, hasLength(1));
        expect(session.spy.admitCalls, 1);
        expect(session.spy.admitted, 1);
        expect(session.spy.recordCalls, 1);
        expect(session.spy.releaseCalls, 0);

        // Exactly one log line, carrying the response's request id, the
        // status and the token counts.
        expect(session.logs, hasLength(1));
        final outcome = session.outcomeFor(response);
        expect(outcome['status'], 200);
        expect(outcome, endedAs('completed'));
        expect(outcome['promptTokens'], 5);
        expect(outcome['completionTokens'], 3);
        expect(outcome['estimated'], isFalse);
      } finally {
        await session.close();
      }
    });

    test(
      'a small valid streaming request still streams and records once',
      () async {
        final session = await RelaySession.start(
          script: [
            UpstreamBehavior.sse(
              frames: [
                UpstreamFrame({
                  'choices': [
                    {
                      'delta': {'content': 'hel'},
                    },
                  ],
                }),
                UpstreamFrame({
                  'choices': [
                    {
                      'delta': {'content': 'lo'},
                    },
                  ],
                }),
              ],
              promptTokens: 2,
              completionTokens: 2,
            ),
          ],
        );
        try {
          final response = await session.post(
            '/chat/completions',
            token: 'good',
            body: jsonEncode(jsonBody({'stream': true})),
          );

          expect(response.statusCode, 200);
          expect(
            response.headers['content-type'],
            startsWith('text/event-stream'),
          );
          expect(
            response.headers['x-shikkit-request-id'],
            isNotNull,
            reason: 'no x-shikkit-request-id on the response',
          );
          expect(response.body, contains(r'"content":"hel"'));
          expect(response.body, contains(r'"content":"lo"'));
          expect(response.body, contains('data: [DONE]'));
          expect(response.body, contains('"prompt_tokens":2'));

          // Recorded once, when the stream ended; nothing released.
          expect(session.upstream.requests, hasLength(1));
          expect(session.spy.admitCalls, 1);
          expect(session.spy.admitted, 1);
          expect(session.spy.recordCalls, 1);
          expect(session.spy.releaseCalls, 0);

          // Exactly one log line for the stream.
          expect(session.logs, hasLength(1));
          final outcome = session.outcomeFor(response);
          expect(outcome['status'], 200);
          expect(outcome, endedAs('completed'));
          expect(outcome['promptTokens'], 2);
          expect(outcome['completionTokens'], 2);
          expect(outcome['estimated'], isFalse);
        } finally {
          await session.close();
        }
      },
    );
  });
}

/// One scripted successful upstream round trip.
List<UpstreamBehavior> _okScript() => [
  UpstreamBehavior.json(text: 'ok', promptTokens: 5, completionTokens: 3),
];

/// Decodes a JSON error response and returns `error.code`.
Future<String> _errorCode(Response response) async {
  final bytes = await _bodyBytes(response);
  final decoded = jsonDecode(utf8.decode(bytes)) as Map<String, Object?>;
  return (decoded['error'] as Map<String, Object?>)['code']! as String;
}

Future<List<int>> _bodyBytes(Response response) async {
  final bytes = <int>[];
  await for (final chunk in response.read()) {
    bytes.addAll(chunk);
  }
  return bytes;
}

/// Token verifier that fails like a broken auth dependency.
final class _ThrowingVerifier implements TokenVerifier {
  @override
  Future<VerifiedUser?> verify(String bearerToken) async {
    throw StateError('verifier is down');
  }
}
