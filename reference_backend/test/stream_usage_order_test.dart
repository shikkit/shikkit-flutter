import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shikkit_reference_backend/reference_backend.dart';
import 'package:shikkit_reference_backend/src/limits/memory_usage_store.dart';
import 'package:test/test.dart';

import 'support/fake_upstream.dart';
import 'support/relay_session.dart';
import 'support/request_end.dart';

const _streamRequest =
    '{"model":"client-model","stream":true,'
    '"messages":[{"role":"user","content":"hi"}]}';

List<String> _frames(String body) => body
    .split('\n\n')
    .map((frame) => frame.trim())
    .where((frame) => frame.isNotEmpty)
    .toList();

void _expectDone(List<String> frames, {required bool present}) {
  final count = frames.where((frame) => frame == 'data: [DONE]').length;
  if (present) {
    expect(count, 1);
    expect(frames.last, 'data: [DONE]');
  } else {
    expect(count, 0);
  }
}

final class _GatedStore implements UsageStore, UsageReader {
  final MemoryUsageStore _inner = MemoryUsageStore();
  final Completer<void> gate = Completer<void>();
  final Completer<void> recordStarted = Completer<void>();
  final Completer<void> recordFinished = Completer<void>();

  @override
  Future<Admission> admit(
    String userId,
    DateTime now, {
    required int limitTokens,
    required Duration window,
    required int maxConcurrent,
  }) {
    return _inner.admit(
      userId,
      now,
      limitTokens: limitTokens,
      window: window,
      maxConcurrent: maxConcurrent,
    );
  }

  @override
  Future<void> record(
    String userId,
    int tokens,
    DateTime now, {
    required Duration window,
  }) async {
    if (!recordStarted.isCompleted) recordStarted.complete();
    await gate.future;
    await _inner.record(userId, tokens, now, window: window);
    if (!recordFinished.isCompleted) recordFinished.complete();
  }

  @override
  Future<void> release(String userId) => _inner.release(userId);

  @override
  Future<int> usedTokens(
    String userId,
    DateTime now, {
    required Duration window,
  }) {
    return _inner.usedTokens(userId, now, window: window);
  }
}

final class _FailingRecordStore implements UsageStore, UsageReader {
  final MemoryUsageStore _inner = MemoryUsageStore();

  @override
  Future<Admission> admit(
    String userId,
    DateTime now, {
    required int limitTokens,
    required Duration window,
    required int maxConcurrent,
  }) {
    return _inner.admit(
      userId,
      now,
      limitTokens: limitTokens,
      window: window,
      maxConcurrent: maxConcurrent,
    );
  }

  @override
  Future<void> record(
    String userId,
    int tokens,
    DateTime now, {
    required Duration window,
  }) {
    throw StateError('write failed');
  }

  @override
  Future<void> release(String userId) => _inner.release(userId);

  @override
  Future<int> usedTokens(
    String userId,
    DateTime now, {
    required Duration window,
  }) {
    return _inner.usedTokens(userId, now, window: window);
  }
}

final class _OpenStream {
  _OpenStream(
    this._client,
    this.response,
    this.buffer,
    this.done,
    this.subscription,
  );

  final http.Client _client;
  final http.StreamedResponse response;
  final StringBuffer buffer;
  final Completer<void> done;
  final StreamSubscription<String> subscription;

  String get text => buffer.toString();

  Future<void> close() async {
    await subscription.cancel();
    _client.close();
  }
}

Future<_OpenStream> _openStream(RelaySession session) async {
  final client = http.Client();
  final request =
      http.Request(
          'POST',
          session.server.baseUrl.replace(path: '/chat/completions'),
        )
        ..headers.addAll({
          'authorization': 'Bearer good',
          'content-type': 'application/json',
        })
        ..body = _streamRequest;
  final response = await client
      .send(request)
      .timeout(const Duration(seconds: 2));
  final buffer = StringBuffer();
  final done = Completer<void>();
  final subscription = response.stream
      .transform(utf8.decoder)
      .listen(
        buffer.write,
        onDone: () {
          if (!done.isCompleted) done.complete();
        },
        onError: (Object error, StackTrace stack) {
          if (!done.isCompleted) done.completeError(error, stack);
        },
      );
  return _OpenStream(client, response, buffer, done, subscription);
}

Future<void> _until(bool Function() predicate, String reason) async {
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) fail(reason);
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  test('content arrives before the write, and DONE only after it', () async {
    final store = _GatedStore();
    final now = DateTime.utc(2027, 1, 1, 10);
    final session = await RelaySession.start(
      store: store,
      limitTokens: 10,
      clock: () => now,
      script: [
        UpstreamBehavior.sse(
          frames: [
            const UpstreamFrame({
              'choices': [
                {
                  'delta': {'content': 'hi'},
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
    final chat = await _openStream(session);
    addTearDown(chat.close);

    await _until(
      () => store.recordStarted.isCompleted && chat.text.contains('hi'),
      'content arrives while the write is gated',
    );
    expect(store.recordFinished.isCompleted, isFalse);
    expect(chat.text, isNot(contains('[DONE]')));

    store.gate.complete();
    await chat.done.future.timeout(const Duration(seconds: 2));

    expect(store.recordFinished.isCompleted, isTrue);
    final frames = _frames(chat.text);
    expect(frames.any((frame) => frame.contains('hi')), isTrue);
    _expectDone(frames, present: true);
    expect(session.outcomes, hasLength(1));
    expect(session.outcomes.single, endedAs('completed'));
  });

  test('a read right after DONE includes that reply', () async {
    final now = DateTime.utc(2027, 1, 1, 10);
    final session = await RelaySession.start(
      limitTokens: 10,
      clock: () => now,
      script: [
        UpstreamBehavior.sse(
          frames: [
            const UpstreamFrame({
              'choices': [
                {
                  'delta': {'content': 'hi'},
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

    final response = await session.post(
      '/chat/completions',
      body: _streamRequest,
      token: 'good',
    );
    expect(response.statusCode, 200);
    _expectDone(_frames(response.body), present: true);

    final usage = await session.get(
      '/allowances',
      headers: const {'authorization': 'Bearer good'},
    );
    final body = jsonDecode(usage.body) as Map<String, Object?>;
    final values = body['usage']! as Map<String, Object?>;
    expect(values['used_percent'], 80);
  });

  test('a failing record still delivers DONE', () async {
    final now = DateTime.utc(2027, 1, 1, 10);
    final session = await RelaySession.start(
      store: _FailingRecordStore(),
      limitTokens: 10,
      clock: () => now,
      script: [
        UpstreamBehavior.sse(
          frames: [
            const UpstreamFrame({
              'choices': [
                {
                  'delta': {'content': 'hi'},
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

    final response = await session.post(
      '/chat/completions',
      body: _streamRequest,
      token: 'good',
    );

    expect(response.statusCode, 200);
    final frames = _frames(response.body);
    expect(frames.any((frame) => frame.contains('hi')), isTrue);
    _expectDone(frames, present: true);
    expect(session.outcomes.single, endedAs('completed'));
  });

  test(
    'a provider that keeps the connection open after DONE does not delay it',
    () async {
      final session = await RelaySession.start(
        script: [
          HoldUpstream(
            frames: [
              const UpstreamFrame({
                'choices': [
                  {
                    'delta': {'content': 'hi'},
                  },
                ],
              }),
              UpstreamFrame(RawEvent('data: [DONE]\n\n')),
            ],
          ),
        ],
      );
      addTearDown(session.close);

      final watch = Stopwatch()..start();
      final response = await session.post(
        '/chat/completions',
        body: _streamRequest,
        token: 'good',
      );
      watch.stop();

      expect(response.statusCode, 200);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
      final frames = _frames(response.body);
      expect(frames.any((frame) => frame.contains('hi')), isTrue);
      _expectDone(frames, present: true);
    },
  );

  test(
    'a client closing during a slow write is logged completed, not stopped',
    () async {
      final store = _GatedStore();
      final now = DateTime.utc(2027, 1, 1, 10);
      final session = await RelaySession.start(
        store: store,
        limitTokens: 10,
        clock: () => now,
        script: [
          UpstreamBehavior.sse(
            frames: [
              const UpstreamFrame({
                'choices': [
                  {
                    'delta': {'content': 'hi'},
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
      final chat = await _openStream(session);

      await _until(
        () => store.recordStarted.isCompleted && chat.text.contains('hi'),
        'slow write starts',
      );
      await chat.close();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      store.gate.complete();

      await _until(
        () => session.outcomes.isNotEmpty,
        'request log after the write completes',
      );
      expect(session.outcomes.single, endedAs('completed'));
      expect(session.outcomes.single['status'], 200);
    },
  );

  group('streams without DONE', () {
    test('usage only ends with one synthesized DONE, last', () async {
      final session = await RelaySession.start(
        script: [
          UpstreamBehavior.sse(
            frames: [
              const UpstreamFrame({
                'choices': [
                  {
                    'delta': {'content': 'hi'},
                  },
                ],
              }),
            ],
            promptTokens: 7,
            completionTokens: 3,
            done: false,
          ),
        ],
      );
      addTearDown(session.close);

      final response = await session.post(
        '/chat/completions',
        body: _streamRequest,
        token: 'good',
      );

      expect(response.statusCode, 200);
      final frames = _frames(response.body);
      expect(frames.any((frame) => frame.contains('hi')), isTrue);
      _expectDone(frames, present: true);
      expect(session.outcomes.single, endedAs('completed'));
    });

    test('a provider error ends with one error frame and no DONE', () async {
      final session = await RelaySession.start(
        script: [
          UpstreamBehavior.sse(
            frames: [
              const UpstreamFrame({
                'choices': [
                  {
                    'delta': {'content': 'hi'},
                  },
                ],
              }),
              UpstreamFrame(
                RawEvent(
                  'data: {"error":{"message":"provider failed","code":"secret"}}\n\n',
                ),
              ),
            ],
            done: false,
          ),
        ],
      );
      addTearDown(session.close);

      final response = await session.post(
        '/chat/completions',
        body: _streamRequest,
        token: 'good',
      );

      expect(response.statusCode, 200);
      final frames = _frames(response.body);
      expect(
        frames.where((frame) => frame.contains('upstream_unavailable')),
        hasLength(1),
      );
      _expectDone(frames, present: false);
      expect(
        session.outcomes.single,
        endedAs('failed', reason: 'reply_broken'),
      );
    });

    test('idle ends with one error frame and no DONE', () async {
      final session = await RelaySession.start(
        extraEnv: const {'STREAM_IDLE_TIMEOUT_SECONDS': '1'},
        script: [
          HoldUpstream(
            frames: [
              const UpstreamFrame({
                'choices': [
                  {
                    'delta': {'content': 'hi'},
                  },
                ],
              }),
            ],
          ),
        ],
      );
      addTearDown(session.close);

      final response = await session.post(
        '/chat/completions',
        body: _streamRequest,
        token: 'good',
      );

      expect(response.statusCode, 200);
      final frames = _frames(response.body);
      expect(
        frames.where((frame) => frame.contains('upstream_unavailable')),
        hasLength(1),
      );
      _expectDone(frames, present: false);
      expect(
        session.outcomes.single,
        endedAs('failed', reason: 'provider_timeout'),
      );
    });
  });
}
