// UpstreamClient does not exist yet. The analyzer treats that unresolved
// type as nullable, which is not a separate defect in these tests.
// ignore_for_file: unchecked_use_of_nullable_value

import 'dart:async';
import 'dart:convert';

import 'package:shikkit_reference_backend/src/upstream/upstream_client.dart';
import 'package:test/test.dart';

import 'support/fake_upstream.dart';

const _apiKey = 'sk-upstream-SECRET';
const _userToken = 'user-bearer-DO-NOT-FORWARD';

void main() {
  test(
    'a non-streaming call sends the provider key and returns usage',
    () async {
      await _run((upstream, client) async {
        upstream.setScript([
          UpstreamBehavior.json(
            text: 'hello',
            promptTokens: 11,
            completionTokens: 4,
          ),
        ]);

        final completion = await client.complete(
          _body(),
          callerHeaders: const {'authorization': 'Bearer $_userToken'},
        );

        expect(completion.usage.promptTokens, 11);
        expect(completion.usage.completionTokens, 4);
        expect(completion.usage.estimated, isFalse);
        expect(completion.body, contains('"prompt_tokens":11'));
        expect(completion.body, contains('hello'));
        _expectProviderKeyOnly(upstream);
      });
    },
  );

  test(
    'upstream 500 is UpstreamUnavailable and hides the upstream body',
    () async {
      await _run((upstream, client) async {
        upstream.setScript([
          UpstreamBehavior.error(
            500,
            body: '{"error":{"message":"SECRET_UPSTREAM_BODY"}}',
          ),
        ]);

        await _expectUnavailable(() => client.complete(_body()));
      });
    },
  );

  test('upstream 429 is UpstreamUnavailable and is not passed through', () async {
    await _run((upstream, client) async {
      upstream.setScript([
        UpstreamBehavior.error(
          429,
          body:
              '{"error":{"message":"SECRET_UPSTREAM_BODY","code":"rate_limit"}}',
        ),
      ]);

      await _expectUnavailable(() => client.complete(_body()));
    });
  });

  test('a timeout is UpstreamUnavailable', () async {
    await _run((upstream, client) async {
      upstream.setScript([UpstreamBehavior.stall(const Duration(hours: 1))]);

      await expectLater(
        client.complete(_body()).timeout(const Duration(seconds: 2)),
        throwsA(isA<UpstreamUnavailable>()),
      );
    }, timeout: const Duration(milliseconds: 200));
  });

  test(
    'the first stream frame is relayed before the upstream finishes',
    () async {
      await _run((upstream, client) async {
        upstream.setScript([
          UpstreamBehavior.sse(
            frames: [
              UpstreamFrame({
                'choices': [
                  {
                    'delta': {'content': 'Hi'},
                  },
                ],
              }),
              UpstreamFrame({
                'choices': [
                  {
                    'delta': {'content': ' there'},
                  },
                ],
              }, delayBefore: const Duration(milliseconds: 500)),
            ],
            promptTokens: 3,
            completionTokens: 2,
          ),
        ]);

        final relay = client.relay(
          _body(stream: true),
          callerHeaders: const {'authorization': 'Bearer $_userToken'},
        );
        final capture = _Capture.start(relay);
        final started = DateTime.now();
        await _until(() => capture.frames.isNotEmpty);
        expect(
          DateTime.now().difference(started),
          lessThan(const Duration(milliseconds: 300)),
        );
        expect(capture.frames.first, contains('Hi'));

        await capture.done.timeout(const Duration(seconds: 2));
        final usage = await capture.usage.timeout(const Duration(seconds: 2));
        expect(usage.estimated, isFalse);
        expect(usage.promptTokens, 3);
        expect(usage.completionTokens, 2);
        expect(capture.frames.join(), contains('[DONE]'));
        _expectProviderKeyOnly(upstream);
      });
    },
  );

  test('cancelling the caller aborts the upstream request', () async {
    await _run((upstream, client) async {
      upstream.setScript([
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
        ),
      ]);

      final relay = client.relay(_body(stream: true));
      final capture = _Capture.start(relay);
      await _until(() => capture.frames.isNotEmpty);
      await capture.subscription.cancel();

      final usage = await capture.usage.timeout(const Duration(seconds: 2));
      expect(usage.estimated, isTrue);
      expect(
        usage.promptTokens + usage.completionTokens,
        _estimate(upstream.requests.single.body, capture.frames),
      );
      // The Dart HTTP server cannot observe a client socket close during an
      // idle streamed response: FakeUpstream.clientCloses stays 0 until the
      // next scripted frame write fails seconds later, even after a raw
      // Socket.destroy(). The abort is therefore asserted by its observable
      // effect: the relay ends promptly (usage resolved inside the 2s timeout
      // above, well before the frame scheduled five seconds out) and the
      // cancelled subscription never relays that later frame.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(capture.frames, hasLength(1));
      _expectProviderKeyOnly(upstream);
    });
  });

  test('a gap longer than the idle timeout aborts and estimates', () async {
    await _run((upstream, client) async {
      upstream.setScript([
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
                  'delta': {'content': 'too late'},
                },
              ],
            }, delayBefore: const Duration(seconds: 2)),
          ],
        ),
      ]);

      final relay = client.relay(_body(stream: true));
      final capture = _Capture.start(relay);
      final started = DateTime.now();
      final usage = await capture.usage.timeout(const Duration(seconds: 2));
      expect(
        DateTime.now().difference(started),
        lessThan(const Duration(seconds: 1)),
      );
      expect(usage.estimated, isTrue);
      expect(capture.frames.join().contains('[DONE]'), isFalse);
      expect(
        usage.promptTokens + usage.completionTokens,
        _estimate(upstream.requests.single.body, capture.frames),
      );
    }, idleTimeout: const Duration(milliseconds: 150));
  });

  test('a drop after output relays an error frame and no DONE', () async {
    await _run((upstream, client) async {
      upstream.setScript([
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
      ]);

      final relay = client.relay(_body(stream: true));
      final capture = _Capture.start(relay);
      await capture.done.timeout(const Duration(seconds: 2));
      final usage = await capture.usage.timeout(const Duration(seconds: 2));

      expect(capture.frames.where(_isUnavailableFrame), isNotEmpty);
      expect(capture.frames.join().contains('[DONE]'), isFalse);
      expect(usage.estimated, isTrue);
      expect(
        usage.promptTokens + usage.completionTokens,
        _estimate(upstream.requests.single.body, capture.frames),
      );
      _expectProviderKeyOnly(upstream);
    });
  });

  // CR-0006: a stream that delivered content, a finish reason and the usage
  // chunk is finished. When the provider then closes without its end marker
  // the relay ends it with `[DONE]` and adds no error frame.

  test(
    'a finished stream closed without DONE is ended with one DONE',
    () async {
      await _run((upstream, client) async {
        upstream.setScript([
          UpstreamBehavior.sse(
            frames: _finishedStream,
            promptTokens: 7,
            completionTokens: 3,
            done: false,
          ),
        ]);

        final capture = _Capture.start(client.relay(_body(stream: true)));
        await capture.done.timeout(const Duration(seconds: 2));
        final usage = await capture.usage.timeout(const Duration(seconds: 2));

        expect(capture.frames, isNotEmpty);
        expect(capture.frames.last, 'data: [DONE]\n\n');
        expect(
          capture.frames.where((frame) => frame.contains('[DONE]')),
          hasLength(1),
        );
        expect(capture.frames.where(_isUnavailableFrame), isEmpty);
        expect(usage.promptTokens, 7);
        expect(usage.completionTokens, 3);
        expect(usage.estimated, isFalse);
      });
    },
  );

  test(
    'a finished stream closed with its own DONE keeps exactly that one DONE',
    () async {
      await _run((upstream, client) async {
        upstream.setScript([
          UpstreamBehavior.sse(
            frames: _finishedStream,
            promptTokens: 7,
            completionTokens: 3,
          ),
        ]);

        final capture = _Capture.start(client.relay(_body(stream: true)));
        await capture.done.timeout(const Duration(seconds: 2));
        final usage = await capture.usage.timeout(const Duration(seconds: 2));

        expect(capture.frames.last, 'data: [DONE]\n\n');
        expect(
          capture.frames.where((frame) => frame.contains('[DONE]')),
          hasLength(1),
        );
        expect(capture.frames.where(_isUnavailableFrame), isEmpty);
        expect(usage.promptTokens, 7);
        expect(usage.completionTokens, 3);
        expect(usage.estimated, isFalse);
      });
    },
  );
}

/// A stream's content frame and its finish frame; the usage chunk follows.
const _finishedStream = [
  UpstreamFrame({
    'choices': [
      {
        'delta': {'content': 'hi'},
      },
    ],
  }),
  UpstreamFrame({
    'choices': [
      {'delta': {}, 'finish_reason': 'stop'},
    ],
  }),
];

Map<String, Object?> _body({bool stream = false}) {
  return {
    'model': 'client-model',
    'messages': [
      {'role': 'user', 'content': 'hello'},
    ],
    if (stream) 'stream': true,
  };
}

Future<void> _run(
  Future<void> Function(FakeUpstream upstream, UpstreamClient client) body, {
  Duration timeout = const Duration(seconds: 2),
  Duration idleTimeout = const Duration(seconds: 2),
}) async {
  final upstream = await FakeUpstream.start();
  final client = UpstreamClient(
    apiKey: _apiKey,
    baseUrl: Uri.parse(upstream.baseUrl),
    timeout: timeout,
    idleTimeout: idleTimeout,
  );
  try {
    await body(upstream, client);
  } finally {
    await client.close();
    await upstream.close();
  }
}

Future<void> _expectUnavailable(
  Future<UpstreamCompletion> Function() call,
) async {
  Object? error;
  try {
    await call().timeout(const Duration(seconds: 2));
  } catch (caught) {
    error = caught;
  }
  expect(error, isA<UpstreamUnavailable>());
  expect('$error'.contains('SECRET_UPSTREAM_BODY'), isFalse);
  expect('$error'.contains('upstream failure'), isFalse);
}

void _expectProviderKeyOnly(FakeUpstream upstream) {
  expect(upstream.requests, isNotEmpty);
  for (final request in upstream.requests) {
    expect(request.path, endsWith('/chat/completions'));
    expect(request.headers['authorization'], 'Bearer $_apiKey');
    final haystack = '${request.headers} ${request.body}';
    expect(haystack.contains(_userToken), isFalse);
  }
}

int _estimate(String requestBody, List<String> frames) {
  final relayed = frames.where((frame) => !_isUnavailableFrame(frame)).join();
  return requestBody.length ~/ 4 + relayed.length ~/ 4;
}

bool _isUnavailableFrame(String frame) {
  final payload = _payload(frame);
  if (!payload.startsWith('{')) return false;
  final decoded = jsonDecode(payload);
  if (decoded is! Map) return false;
  final error = decoded['error'];
  if (error is! Map) return false;
  return error['code'] == 'upstream_unavailable';
}

String _payload(String frame) {
  final trimmed = frame.trim();
  if (trimmed.startsWith('data:')) return trimmed.substring(5).trim();
  return trimmed;
}

Future<void> _until(bool Function() done) async {
  final deadline = DateTime.now().add(const Duration(seconds: 2));
  while (!done()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('timed out waiting for a relay frame');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

final class _Capture {
  _Capture(this.frames, this.done, this.usage, this.subscription);

  static _Capture start(UpstreamRelay relay) {
    final frames = <String>[];
    final done = Completer<void>();
    final subscription = relay.frames.listen(
      frames.add,
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
      onError: (Object error, StackTrace stack) {
        if (!done.isCompleted) done.completeError(error, stack);
      },
    );
    unawaited(
      done.future.then<void>(
        (void value) {},
        onError: (Object error, StackTrace stack) {},
      ),
    );
    return _Capture(frames, done.future, relay.usage, subscription);
  }

  final List<String> frames;
  final Future<void> done;
  final Future<UpstreamUsage> usage;
  final StreamSubscription<String> subscription;
}
