import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shikkit_reference_backend/reference_backend.dart';
import 'package:shikkit_reference_backend/src/limits/memory_usage_store.dart';
import 'package:shikkit_reference_backend/src/wire/errors.dart' as errors;
import 'package:shelf/shelf.dart' show Response;
import 'package:test/test.dart';

import 'support/failing_file_store.dart';
import 'support/fake_upstream.dart';
import 'support/relay_session.dart';
import 'support/request_end.dart';

/// CR-0010: the relay over a real socket when its usage store fails.
///
/// The store is the real `FileUsageStore` inside [FailingFileStore]; its
/// write hook throws while `failing` is true. The relay is a real
/// `RelaySession` with a concurrency limit of 1. Every case observes the
/// answers and the log lines only: no exception text, path or body is ever
/// expected in an answer, and none is printed here.
void main() {
  test('a failed write at admission answers 503 and keeps no slot', () async {
    final dir = await Directory.systemTemp.createTemp('store_failure_');
    addTearDown(() async {
      if (dir.existsSync()) await dir.delete(recursive: true);
    });
    final failing = FailingFileStore(dir);
    failing.failing = true;
    final session = await RelaySession.start(
      maxConcurrent: 1,
      store: failing.store,
      script: [_ok],
    );
    addTearDown(session.close);

    final first = await session.post(
      '/chat/completions',
      body: chat,
      token: 'good',
    );

    // The existing service-unavailable answer, byte for byte.
    expect(first.statusCode, 503, reason: first.body);
    expect(_errorCode(first.body), 'upstream_unavailable');
    expect(first.body, await _bodyOf(errors.upstreamUnavailable()));
    expect(first.body, isNot(contains('simulated')));
    expect(first.body, isNot(contains('usage.json')));
    expect(first.headers['x-shikkit-request-id'], isNotNull);

    // One log line for the request, and no provider call.
    expect(session.logs, hasLength(1));
    final outcome = session.outcomeFor(first);
    expect(outcome['status'], 503);
    expect(outcome, endedAs('failed', reason: 'relay_error'));
    expect(session.upstream.requests, isEmpty);

    // The admission was not kept: with writing working again, the same
    // user's next request is judged on its own, not refused 429.
    failing.failing = false;
    final second = await session.post(
      '/chat/completions',
      body: chat,
      token: 'good',
    );
    expect(second.statusCode, 200, reason: second.body);

    // The failed admission was never admitted, so the handler never
    // released it: no release call for the first request.
    expect(session.spy.admitCalls, 2);
    expect(session.spy.releaseCalls, 0);
    expect(session.spy.recordCalls, 1);
  });

  group('a failed write while finishing a request', () {
    test(
      'a non-streaming completion keeps its 200 when record fails',
      () async {
        final dir = await _tempDir();
        final failing = FailingFileStore(dir);
        final session = await RelaySession.start(
          maxConcurrent: 1,
          store: _ArmsAtEndStore(failing),
          script: [_ok, _ok],
        );
        addTearDown(session.close);

        final first = await session.post(
          '/chat/completions',
          body: chat,
          token: 'good',
        );

        // The answer already decided: the completion body, not a 503.
        expect(first.statusCode, 200, reason: first.body);
        expect(_content(first.body), 'ok');
        final outcome = session.outcomeFor(first);
        expect(outcome, endedAs('completed'));
        expect(outcome['promptTokens'], 5);
        expect(outcome['completionTokens'], 3);

        // The slot was freed in memory, so the relay keeps serving the user.
        final second = await session.post(
          '/chat/completions',
          body: chat,
          token: 'good',
        );
        expect(second.statusCode, 200, reason: second.body);
      },
    );

    test('a clamp refusal keeps its 400 when release fails', () async {
      final dir = await _tempDir();
      final failing = FailingFileStore(dir);
      final session = await RelaySession.start(
        maxConcurrent: 1,
        store: _ArmsAtEndStore(failing),
        script: [_ok, _ok],
      );
      addTearDown(session.close);

      // Not JSON: refused before admission, so no slot is taken.
      final malformed = await session.post(
        '/chat/completions',
        body: '{',
        token: 'good',
      );
      expect(malformed.statusCode, 400, reason: malformed.body);
      expect(_errorCode(malformed.body), 'invalid_request');

      // A well-formed shape refused by the clamp after admission: an
      // invalid `max_tokens`, as in clamp_test.dart.
      final first = await session.post(
        '/chat/completions',
        body: '{"messages":[],"max_tokens":"x"}',
        token: 'good',
      );

      expect(first.statusCode, 400, reason: first.body);
      expect(_errorCode(first.body), 'invalid_request');
      expect(
        session.outcomeFor(first),
        endedAs('refused', reason: 'invalid_request'),
      );

      final second = await session.post(
        '/chat/completions',
        body: chat,
        token: 'good',
      );
      expect(second.statusCode, 200, reason: second.body);
    });

    test(
      'a streaming completion keeps its stream and ok log when record fails',
      () async {
        final dir = await _tempDir();
        final failing = FailingFileStore(dir);
        final session = await RelaySession.start(
          maxConcurrent: 1,
          store: _ArmsAtEndStore(failing),
          script: [_sse, _ok],
        );
        addTearDown(session.close);

        final first = await session.post(
          '/chat/completions',
          body: streamRequest,
          token: 'good',
        );

        // The client receives the normal stream, ended as usual.
        expect(first.statusCode, 200, reason: first.body);
        final frames = first.body
            .split('\n\n')
            .where((frame) => frame.trim().isNotEmpty)
            .toList();
        expect(frames, isNotEmpty);
        expect(frames.last, 'data: [DONE]');
        expect(frames.where((frame) => frame.contains('[DONE]')), hasLength(1));
        expect(first.body, isNot(contains('upstream_unavailable')));

        // The failure at the end does not relabel the request.
        final outcome = session.outcomeFor(first);
        expect(outcome['status'], 200);
        expect(outcome, endedAs('completed'));
        expect(outcome['promptTokens'], 7);
        expect(outcome['completionTokens'], 3);

        // The relay keeps serving.
        final second = await session.post(
          '/chat/completions',
          body: chat,
          token: 'good',
        );
        expect(second.statusCode, 200, reason: second.body);
      },
    );

    test(
      'a dropped stream with a failing release raises no unhandled error',
      () async {
        final dir = await _tempDir();
        final failing = FailingFileStore(dir);
        final zoneErrors = <Object>[];
        await runZonedGuarded(() async {
          final session = await RelaySession.start(
            maxConcurrent: 1,
            store: _ArmsAtEndStore(failing),
            script: [
              // The provider accepts the stream, writes no frame, then drops
              // the socket: the relay ends the request with a release, not
              // a record.
              UpstreamBehavior.dropAfter(
                frames: [
                  UpstreamFrame({'choices': <Object?>[]}),
                ],
                after: 0,
              ),
              _ok,
            ],
          );
          try {
            final dropped = await session.post(
              '/chat/completions',
              body: streamRequest,
              token: 'good',
            );
            expect(dropped.statusCode, 200, reason: dropped.body);
          } on TimeoutException {
            // Today the relay never ends this response body; the failure
            // this test reports is the unhandled error collected below.
          }

          // The relay keeps serving the same user.
          final next = await session.post(
            '/chat/completions',
            body: chat,
            token: 'good',
          );
          expect(next.statusCode, 200, reason: next.body);
          await session.close();
        }, (error, stackTrace) => zoneErrors.add(error));
        expect(zoneErrors, isEmpty, reason: 'unhandled errors: $zoneErrors');
      },
    );
  });

  test(
    "a completed request keeps its 200 when a host's own store throws",
    () async {
      final session = await RelaySession.start(
        maxConcurrent: 1,
        store: _ThrowingEndStore(MemoryUsageStore()),
        script: [_ok, _ok],
      );
      addTearDown(session.close);

      final first = await session.post(
        '/chat/completions',
        body: chat,
        token: 'good',
      );

      expect(first.statusCode, 200, reason: first.body);
      expect(first.body, isNot(contains('host-store-detail')));

      final second = await session.post(
        '/chat/completions',
        body: chat,
        token: 'good',
      );
      expect(second.statusCode, 200, reason: second.body);
    },
  );

  test(
    'with working writes the file store serves and records as before',
    () async {
      final dir = await _tempDir();
      final failing = FailingFileStore(dir);
      final fileSession = await RelaySession.start(
        maxConcurrent: 1,
        store: failing.store,
        script: [_ok],
      );
      final memorySession = await RelaySession.start(
        maxConcurrent: 1,
        script: [_ok],
      );
      try {
        final fromFile = await fileSession.post(
          '/chat/completions',
          body: chat,
          token: 'good',
        );
        final fromMemory = await memorySession.post(
          '/chat/completions',
          body: chat,
          token: 'good',
        );

        // The answer is the one a working relay always gave.
        expect(fromFile.statusCode, 200, reason: fromFile.body);
        expect(fromFile.statusCode, fromMemory.statusCode);
        expect(fromFile.body, fromMemory.body);

        // The response headers are those of the same request on the memory
        // store, apart from the per-request id and the response date.
        final fileHeaders = {...fromFile.headers}
          ..remove('x-shikkit-request-id')
          ..remove('date');
        final memoryHeaders = {...fromMemory.headers}
          ..remove('x-shikkit-request-id')
          ..remove('date');
        expect(fileHeaders, memoryHeaders);
        expect(fromFile.headers['x-shikkit-request-id'], isNotNull);

        // The usage file holds what the in-memory store holds after the
        // same request: no slot in flight, and the provider's token counts.
        final snapshot =
            jsonDecode(await File('${dir.path}/usage.json').readAsString())
                as Map<String, Object?>;
        final users = snapshot['users'] as Map<String, Object?>;
        final user = users['user-a'] as Map<String, Object?>;
        expect(user['inFlight'], 0);
        final usage = user['usage'] as Map<String, Object?>;
        final total = usage.values.cast<int>().reduce((a, b) => a + b);
        expect(total, 8); // _ok: 5 prompt tokens + 3 completion tokens.

        // The writes really happened through the file store's hook.
        expect(failing.hookCalls, greaterThanOrEqualTo(2));
      } finally {
        await fileSession.close();
        await memorySession.close();
      }
    },
  );
}

/// A small valid non-streaming chat body.
const chat =
    '{"model":"client-model","stream":false,'
    '"messages":[{"role":"user","content":"hello"}]}';

/// A small valid streaming chat body.
const streamRequest =
    '{"model":"client-model","stream":true,'
    '"messages":[{"role":"user","content":"hi"}]}';

/// One scripted successful upstream round trip.
UpstreamBehavior get _ok =>
    UpstreamBehavior.json(text: 'ok', promptTokens: 5, completionTokens: 3);

/// One scripted streaming round trip that ends with its usage chunk.
UpstreamBehavior get _sse => UpstreamBehavior.sse(
  frames: [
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
  ],
  promptTokens: 7,
  completionTokens: 3,
);

/// A temp directory per test, removed afterwards.
Future<Directory> _tempDir() async {
  final dir = await Directory.systemTemp.createTemp('store_failure_');
  addTearDown(() async {
    if (dir.existsSync()) await dir.delete(recursive: true);
  });
  return dir;
}

/// `error.code` of a JSON error body.
String _errorCode(String body) {
  final decoded = jsonDecode(body) as Map<String, Object?>;
  return (decoded['error'] as Map<String, Object?>)['code']! as String;
}

/// `choices[0].message.content` of a chat completion body.
String _content(String body) {
  final decoded = jsonDecode(body) as Map<String, Object?>;
  final choices = decoded['choices'] as List<Object?>;
  final message =
      (choices.single as Map<String, Object?>)['message']
          as Map<String, Object?>;
  return message['content']! as String;
}

/// The exact body of a shelf [Response], as the client receives it.
Future<String> _bodyOf(Response response) async {
  final bytes = <int>[];
  await for (final chunk in response.read()) {
    bytes.addAll(chunk);
  }
  return utf8.decode(bytes);
}

/// A store that admits with working writes and fails the first write at
/// the end of a request, deterministically.
///
/// The disk "breaks" exactly between a request's admission and its
/// completion: every [admit] disarms the failure, the first `record` or
/// `release` arms it and fails. That is the flag flip the tasks describe
/// ("failing = true right after the admit"), placed where no race with
/// the handler can move it. Nothing here touches the exception text.
final class _ArmsAtEndStore implements UsageStore {
  _ArmsAtEndStore(this.helper);

  final FailingFileStore helper;
  var _armed = false;

  @override
  Future<Admission> admit(
    String userId,
    DateTime now, {
    required int limitTokens,
    required Duration window,
    required int maxConcurrent,
  }) {
    helper.failing = false;
    return helper.store.admit(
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
    return _armAndCall(
      () => helper.store.record(userId, tokens, now, window: window),
    );
  }

  @override
  Future<void> release(String userId) {
    return _armAndCall(() => helper.store.release(userId));
  }

  Future<void> _armAndCall(Future<void> Function() call) {
    if (!_armed) {
      _armed = true;
      helper.failing = true;
    }
    return call();
  }
}

/// A host's own store whose end-of-request calls apply the change and then
/// always throw, with a working admission.
///
/// Like the file store on a broken disk, it frees the slot and counts the
/// tokens in memory first (contracts/store-failure-behavior.md), so the
/// proof below is the handler guard alone, not the file store.
final class _ThrowingEndStore implements UsageStore {
  _ThrowingEndStore(this.inner);

  final UsageStore inner;

  @override
  Future<Admission> admit(
    String userId,
    DateTime now, {
    required int limitTokens,
    required Duration window,
    required int maxConcurrent,
  }) {
    return inner.admit(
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
    await inner.record(userId, tokens, now, window: window);
    throw StateError('host-store-detail');
  }

  @override
  Future<void> release(String userId) async {
    await inner.release(userId);
    throw StateError('host-store-detail');
  }
}
