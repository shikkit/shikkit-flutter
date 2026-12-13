@TestOn('vm')
/// Spec 013 phase 5 parity suite (FR-017, research.md D11).
///
/// One scenario list, executed once per [clientFactories] entry against a
/// fresh loopback server. Assertions are core-level (`TurnResult.stopReason`,
/// failure kind, `ProviderFailure.resetAt`). Mid-body user cancel follows
/// research.md §Known issues KI-1: the outcome string is compared, not an
/// absolute cancelled turn. No `MockClient` — abort, timeout, and cancel
/// scenarios use the real socket server (spec 012 D5).
library;

import 'dart:async';
import 'dart:convert';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_dio/shikkit_dio.dart';
import 'package:dio/dio.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'client_factories.dart';
import 'loopback_server.dart';

void main() {
  group('p01 stream deltas and finish_reason', () {
    test('both factories', () async {
      final captures = await _forEachFactory(respond: respondFullTurn);
      for (final capture in captures.values) {
        final result = _requireResult(capture);
        // `TextCompleted.truncated` is core's projection of finish_reason:
        // true only for `length`. The fixture sends `stop`.
        expect(capture.deltas, fullTurnDeltas);
        expect(capture.truncated, isFalse, reason: fullTurnFinishReason);
        expect(result.stopReason, TurnStopReason.completed);
        expect(result.failure, isNull);
        expect(result.finalText, fullTurnText);
      }
      _expectSame(captures);
    });
  });

  group('p02 error frame mid-stream', () {
    test('both factories', () async {
      final captures = await _forEachFactory(respond: respondErrorFrame);
      for (final capture in captures.values) {
        final result = _requireResult(capture);
        expect(capture.deltas, [errorFrameDelta]);
        expect(result.stopReason, TurnStopReason.providerError);
        expect(result.failure?.kind, ProviderFailureKind.unavailable);
        expect(result.failure?.detail, contains('upstream_unavailable'));
      }
      _expectSame(captures);
    });
  });

  group('p03 401 followed by token refresh and retry', () {
    test('both factories', () async {
      final signatures = <String, String>{};
      for (final entry in clientFactories.entries) {
        var tokenCalls = 0;
        var refreshCalls = 0;
        final session = await _open(
          factory: entry.value,
          respond: respond401ThenSse,
          tokenProvider: () async {
            tokenCalls += 1;
            return 'test-token';
          },
          refreshToken: () async {
            refreshCalls += 1;
            return 'fresh-token';
          },
        );
        try {
          final capture = await _collect(session);
          final result = _requireResult(capture);
          expect(refreshCalls, 1, reason: entry.key);
          expect(tokenCalls, 1, reason: entry.key);
          expect(
            result.stopReason,
            TurnStopReason.completed,
            reason: entry.key,
          );
          expect(result.failure, isNull, reason: entry.key);
          expect(result.finalText, fullTurnText, reason: entry.key);
          expect(session.server.requests, hasLength(2), reason: entry.key);
          expect(
            session.server.requests[0].headers['authorization'],
            'Bearer test-token',
            reason: entry.key,
          );
          expect(
            session.server.requests[1].headers['authorization'],
            'Bearer fresh-token',
            reason: entry.key,
          );
          signatures[entry.key] = _coreSig(capture);
        } finally {
          await session.close();
        }
      }
      expect(signatures['ShikKitDioClient'], signatures['IOClient']);
    });
  });

  group('p04 429 usage_limit_reached with Retry-After and reset_at', () {
    test('both factories', () async {
      final captures = await _forEachFactory(respond: respond429);
      final resetAt = DateTime.parse(limitResetAtIso).toUtc();
      for (final capture in captures.values) {
        final result = _requireResult(capture);
        expect(result.stopReason, TurnStopReason.limitReached);
        expect(result.failure, isNotNull);
        expect(result.failure!.kind, ProviderFailureKind.limitReached);
        // reset_at wins over Retry-After (provider_failure.dart _resetAt).
        expect(result.failure!.resetAt, resetAt);
      }
      _expectSame(captures);
    });
  });

  group('p05 a 5xx', () {
    test('both factories', () async {
      final captures = await _forEachFactory(respond: respond5xx);
      for (final capture in captures.values) {
        final result = _requireResult(capture);
        expect(result.stopReason, TurnStopReason.providerError);
        expect(result.failure?.kind, ProviderFailureKind.unavailable);
        expect(result.failure?.statusCode, 500);
      }
      _expectSame(captures);
    });
  });

  group('p06 the request timeout', () {
    test('both factories', () async {
      final captures = await _forEachFactory(
        respond: null,
        timeout: const Duration(milliseconds: 500),
        limit: const Duration(seconds: 3),
      );
      for (final capture in captures.values) {
        _expectTimeoutFailure(capture);
        expect(capture.deltas, isEmpty);
      }
      _expectSame(captures);
    });
  });

  group('p07 the idle timeout mid-body', () {
    test('both factories', () async {
      // Headers and one SSE chunk arrive immediately; the next byte never
      // does. `_withIdleTimeout` applies the provider timeout to each body
      // read, so the idle timer — not the request timer — is what fires.
      final captures = await _forEachFactory(
        respond: respondChunkedThenStall,
        timeout: const Duration(milliseconds: 500),
        limit: const Duration(seconds: 3),
      );
      for (final capture in captures.values) {
        _expectTimeoutFailure(capture);
        expect(capture.deltas, [stalledDelta]);
      }
      _expectSame(captures);
    });
  });

  group('p08 user cancel before headers', () {
    test('both factories', () async {
      // Cancel only after the request is on the wire, while the server is
      // still stalling. That is before any response headers. Empirically
      // IOClient yields cancelled / failure null (the SSE-loop race in
      // research.md KI-1 does not apply: `_openStream` returns null on
      // callerAborted). Absolute assertion, not the outcome-string fallback.
      final captures = <String, _Capture>{};
      for (final entry in clientFactories.entries) {
        final session = await _open(
          factory: entry.value,
          respond: null,
          timeout: const Duration(seconds: 10),
        );
        try {
          final pending = _collect(session, limit: const Duration(seconds: 3));
          await session.server.untilRequests(1);
          session.cancellation.cancel();
          final capture = await pending;
          await _expectSocketsClosed(session.server);
          captures[entry.key] = capture;
        } finally {
          await session.close();
        }
      }
      for (final capture in captures.values) {
        final result = _requireResult(capture);
        expect(result.stopReason, TurnStopReason.cancelled);
        expect(result.failure, isNull);
        expect(capture.deltas, isEmpty);
      }
      _expectSame(captures);
    });
  });

  group('p09 user cancel mid-body', () {
    test('both factories', () async {
      // research.md §Known issues KI-1: core's `_readModel` cancels the
      // completeStream subscription in the same turn the abort fires, so a
      // mid-body user cancel currently yields no finished turn and an
      // unhandled ProviderException — identically on IOClient. Do not assert
      // cancelled / failure null. Same outcome-string approach as T019.
      final outcomes = <String, String>{};
      for (final entry in clientFactories.entries) {
        final run = await _runMidBodyCancelTurn(entry.value);
        expect(run.socketClosed, isTrue, reason: entry.key);
        outcomes[entry.key] = run.outcome;
      }
      expect(
        outcomes['IOClient'],
        'delta|no-turn|no-done|unhandled:ProviderException',
        reason: 'current core behaviour, research.md KI-1',
      );
      expect(outcomes['ShikKitDioClient'], outcomes['IOClient']);
    });
  });

  group('p10 telling a timeout apart from a cancel', () {
    test('both orders on both factories', () async {
      // (i) The abort trigger is armed (TurnCancellation not fired) and the
      // request stalls. The provider timeout fires and completes that trigger.
      // `_readModel` would report cancelled if the user cancel had already
      // fired, so this order does not call cancel. Both clients must report
      // the timeout failure, not cancelled.
      final timedOut = await _forEachFactory(
        respond: null,
        timeout: const Duration(milliseconds: 500),
        limit: const Duration(seconds: 3),
      );
      for (final capture in timedOut.values) {
        _expectTimeoutFailure(capture);
        expect(capture.result!.stopReason, isNot(TurnStopReason.cancelled));
      }
      _expectSame(timedOut);

      // (ii) User cancel after the request is received and before the
      // provider timeout elapses. Pre-headers, so KI-1's SSE-loop race does
      // not apply; IOClient yields cancelled / failure null.
      final cancelled = <String, _Capture>{};
      for (final entry in clientFactories.entries) {
        final session = await _open(
          factory: entry.value,
          respond: null,
          timeout: const Duration(seconds: 2),
        );
        try {
          final pending = _collect(session, limit: const Duration(seconds: 3));
          await session.server.untilRequests(1);
          session.cancellation.cancel();
          final capture = await pending;
          await _expectSocketsClosed(session.server);
          cancelled[entry.key] = capture;
        } finally {
          await session.close();
        }
      }
      for (final capture in cancelled.values) {
        final result = _requireResult(capture);
        expect(result.stopReason, TurnStopReason.cancelled);
        expect(result.failure, isNull);
      }
      _expectSame(cancelled);
    });
  });

  group('p11 the server drops the connection mid-body', () {
    test('both factories', () async {
      final captures = await _forEachFactory(
        respond: respondChunkThenDestroy,
        limit: const Duration(seconds: 3),
      );
      for (final capture in captures.values) {
        final result = _requireResult(capture);
        expect(result.stopReason, TurnStopReason.providerError);
        expect(result.failure?.kind, ProviderFailureKind.unavailable);
      }
      // Transport exception text differs by client; kind and stop reason do not.
      _expectSame(captures, includeDetail: false);
    });
  });

  group('p12 request fidelity', () {
    test('both factories', () async {
      final recorded = <String, LoopbackRequest>{};
      for (final entry in clientFactories.entries) {
        final session = await _open(
          factory: entry.value,
          respond: respondFullTurn,
        );
        try {
          final capture = await _collect(session);
          _requireResult(capture);
          expect(session.server.requests, hasLength(1), reason: entry.key);
          recorded[entry.key] = session.server.requests.single;
        } finally {
          await session.close();
        }
      }
      final io = recorded['IOClient']!;
      final dio = recorded['ShikKitDioClient']!;
      expect(dio.method, io.method);
      expect(dio.path, io.path);
      expect(io.method, 'POST');
      expect(io.path, '/v1/chat/completions');
      // Header order and hop-by-hop / transport headers are intentionally not
      // compared: `host`, `content-length`, `user-agent`, `accept`,
      // `accept-encoding`, `connection`. Core sets authorization and
      // content-type; those must match. Body bytes are compared as decoded
      // JSON, not as raw bytes.
      expect(_coreHeaders(dio), _coreHeaders(io));
      expect(_coreHeaders(io)['authorization'], 'Bearer test-token');
      expect(_coreHeaders(io)['content-type'], 'application/json');
      // Core builds the body; both transports must put the identical
      // finalize() bytes on the wire (T053: byte-compared).
      expect(dio.body, io.body, reason: 'body bytes must be identical');
      expect(jsonDecode(utf8.decode(io.body)), isA<Map<String, Object?>>());
    });
  });

  group('p13 the Dio receiveTimeout race', () {
    test('both legs classified at core level', () async {
      // FR-013: the two legs are not the same failure. The adapter's Dio
      // receiveTimeout wins and reaches core as a transport failure; the
      // IOClient twin hits core's own request timeout. Both are classified.
      for (final name in clientFactories.keys) {
        final server = await LoopbackServer.bind();
        final http.Client client;
        final Duration timeout;
        if (name == 'ShikKitDioClient') {
          client = ShikKitDioClient(
            Dio(BaseOptions(receiveTimeout: const Duration(milliseconds: 150))),
          );
          timeout = const Duration(seconds: 10);
        } else {
          client = clientFactories[name]!();
          timeout = const Duration(milliseconds: 500);
        }
        final provider = OpenAiCompatibleProvider(
          ProviderConfig.proxy(
            baseUrl: Uri.parse('http://127.0.0.1:${server.port}/v1'),
            model: 'demo-model',
            tokenProvider: () async => 'test-token',
          ),
          client: client,
          timeout: timeout,
          warningSink: (_) {},
        );
        try {
          final future = provider
              .completeStream(
                const ModelRequest(
                  history: [Message(role: MessageRole.user, content: 'hello')],
                  maxTokens: 16,
                ),
              )
              .toList();
          await server.untilRequests(1);
          try {
            await future;
            fail('$name: expected the provider to throw');
          } on ProviderException catch (error) {
            expect(
              error.failure.kind,
              ProviderFailureKind.unavailable,
              reason: name,
            );
            if (name == 'ShikKitDioClient') {
              expect(error.message, startsWith('Provider request failed'));
              expect(error.message, isNot(contains('timed out')));
              final dioError = _shikKitDioTimeout(error);
              expect(dioError, isNotNull, reason: name);
              expect(dioError!.kind, ShikKitDioFailureKind.timeout);
            } else {
              expect(error.message, 'Provider request timed out.');
            }
          }
        } finally {
          await server.dispose();
          client.close();
        }
      }
    });
  });

  group('p14 abort closes the server-side connection', () {
    test('before headers and mid-body, both factories', () async {
      const closeWait = Duration(seconds: 2);
      for (final entry in clientFactories.entries) {
        final stall = await LoopbackServer.bind();
        final client = entry.value();
        try {
          final abort = Completer<void>();
          final request = http.AbortableRequest(
            'POST',
            Uri.parse('http://127.0.0.1:${stall.port}/stall'),
            abortTrigger: abort.future,
          );
          final sendFuture = client.send(request);
          await stall.untilRequests(1);
          abort.complete();
          await expectLater(
            sendFuture,
            throwsA(isA<http.RequestAbortedException>()),
            reason: '${entry.key} before headers',
          );
          await _expectSocketsClosed(stall, timeout: closeWait);
        } finally {
          await stall.dispose();
          client.close();
        }

        final mid = await LoopbackServer.bind(respond: respondChunkedThenStall);
        final midClient = entry.value();
        try {
          final abort = Completer<void>();
          final request = http.AbortableRequest(
            'POST',
            Uri.parse('http://127.0.0.1:${mid.port}/stream'),
            abortTrigger: abort.future,
          );
          final response = await midClient.send(request);
          final errors = <Object>[];
          final bodyFinished = Completer<void>();
          response.stream.listen(
            (_) {
              if (!abort.isCompleted) abort.complete();
            },
            onError: (Object error) {
              errors.add(error);
              if (!bodyFinished.isCompleted) bodyFinished.complete();
            },
            onDone: () {
              if (!bodyFinished.isCompleted) bodyFinished.complete();
            },
          );
          await bodyFinished.future.timeout(closeWait);
          expect(errors, hasLength(1), reason: '${entry.key} mid-body');
          expect(
            errors.single,
            isA<http.RequestAbortedException>(),
            reason: '${entry.key} mid-body',
          );
          await _expectSocketsClosed(mid, timeout: closeWait);
        } finally {
          await mid.dispose();
          midClient.close();
        }
      }
    });
  });

  group('p15 the [DONE] break', () {
    test('both factories', () async {
      // Core breaks out of the SSE loop on `[DONE]` and cancels the body
      // subscription. The turn still completes, with no surfaced error
      // (research.md D5 rev 2, the finished-guard's everyday path).
      for (final entry in clientFactories.entries) {
        final session = await _open(
          factory: entry.value,
          respond: respondDoneOnly,
        );
        Object? unhandled;
        var unhandledCount = 0;
        _Capture? capture;
        try {
          await runZonedGuarded(
            () async {
              capture = await _collect(session);
            },
            (Object error, StackTrace _) {
              unhandledCount += 1;
              unhandled = error;
            },
          );
          final result = _requireResult(capture!);
          expect(
            result.stopReason,
            TurnStopReason.completed,
            reason: entry.key,
          );
          expect(result.failure, isNull, reason: entry.key);
          expect(result.finalText, 'Hello', reason: entry.key);
          expect(capture!.deltas, ['Hello'], reason: entry.key);
          expect(capture!.streamDone, isTrue, reason: entry.key);
          expect(capture!.streamError, isNull, reason: entry.key);
          expect(unhandledCount, 0, reason: '$unhandled');
        } finally {
          await session.close();
        }
      }
    });
  });
}

/// Core-level timeout classification from `_timedOut`: unavailable, no HTTP
/// status, empty detail. A transport failure puts the client message in detail;
/// a 5xx sets [ProviderFailure.statusCode].
void _expectTimeoutFailure(_Capture capture) {
  final result = _requireResult(capture);
  expect(result.stopReason, TurnStopReason.providerError);
  expect(result.failure, isNotNull);
  expect(result.failure!.kind, ProviderFailureKind.unavailable);
  expect(result.failure!.statusCode, isNull);
  expect(result.failure!.detail, isEmpty);
  expect(result.failure!.resetAt, isNull);
}

TurnResult _requireResult(_Capture capture) {
  final result = capture.result;
  if (result == null) {
    fail(
      'turn did not finish '
      '(deltas=${capture.deltas}, streamError=${capture.streamError})',
    );
  }
  return result;
}

void _expectSame(Map<String, _Capture> captures, {bool includeDetail = true}) {
  expect(
    _coreSig(captures['ShikKitDioClient']!, includeDetail: includeDetail),
    _coreSig(captures['IOClient']!, includeDetail: includeDetail),
  );
}

String _coreSig(_Capture capture, {bool includeDetail = true}) {
  final failure = capture.result?.failure;
  return [
    capture.deltas.join('|'),
    'trunc:${capture.truncated}',
    'stop:${capture.result?.stopReason.name}',
    'kind:${failure?.kind.name}',
    'reset:${failure?.resetAt?.toUtc().toIso8601String()}',
    'status:${failure?.statusCode}',
    if (includeDetail) 'detail:${failure?.detail}',
    'final:${capture.result?.finalText}',
    'user:${capture.result?.userMessage}',
  ].join(';');
}

Map<String, String> _coreHeaders(LoopbackRequest request) {
  return {
    'authorization': request.headers['authorization'] ?? '',
    'content-type': request.headers['content-type'] ?? '',
  };
}

/// Walks [error]'s cause chain for an [ShikKitDioException] of kind timeout.
ShikKitDioException? _shikKitDioTimeout(Object error) {
  final seen = <Object>{};
  Object? current = error;
  while (current != null && seen.add(current)) {
    if (current is ShikKitDioException &&
        current.kind == ShikKitDioFailureKind.timeout) {
      return current;
    }
    if (current is ProviderException) {
      current = current.cause;
      continue;
    }
    if (current is ShikKitDioException) {
      current = current.cause;
      continue;
    }
    if (current is DioException) {
      current = current.error;
      continue;
    }
    break;
  }
  return null;
}

Future<void> _expectSocketsClosed(
  LoopbackServer server, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  expect(server.connections, isNotEmpty);
  for (final conn in server.connections) {
    await conn.closed.future.timeout(timeout);
  }
  expect(server.openCount, 0);
}

Future<Map<String, _Capture>> _forEachFactory({
  required void Function(LoopbackConn conn)? respond,
  Duration timeout = const Duration(seconds: 10),
  Duration limit = const Duration(seconds: 5),
  bool expectClosed = false,
}) async {
  final captures = <String, _Capture>{};
  for (final entry in clientFactories.entries) {
    final session = await _open(
      factory: entry.value,
      respond: respond,
      timeout: timeout,
    );
    try {
      final capture = await _collect(session, limit: limit);
      if (expectClosed || _scenarioCloses(respond, timeout)) {
        await _expectSocketsClosed(session.server);
      }
      captures[entry.key] = capture;
    } finally {
      await session.close();
    }
  }
  return captures;
}

bool _scenarioCloses(
  void Function(LoopbackConn conn)? respond,
  Duration timeout,
) {
  return respond == null ||
      respond == respondChunkedThenStall ||
      respond == respondChunkThenDestroy ||
      timeout <= const Duration(seconds: 1);
}

class _Session {
  _Session({
    required this.server,
    required this.client,
    required this.conversation,
    required this.cancellation,
  });

  final LoopbackServer server;
  final http.Client client;
  final AgentConversation conversation;
  final TurnCancellation cancellation;

  Future<void> close() async {
    await server.dispose();
    client.close();
  }
}

Future<_Session> _open({
  required ClientFactory factory,
  required void Function(LoopbackConn conn)? respond,
  Duration timeout = const Duration(seconds: 10),
  Future<String> Function()? tokenProvider,
  Future<String> Function()? refreshToken,
}) async {
  final server = await LoopbackServer.bind(respond: respond);
  final client = factory();
  final provider = OpenAiCompatibleProvider(
    ProviderConfig.proxy(
      baseUrl: Uri.parse('http://127.0.0.1:${server.port}/v1'),
      model: 'demo-model',
      tokenProvider: tokenProvider ?? () async => 'test-token',
      refreshToken: refreshToken,
    ),
    client: client,
    timeout: timeout,
    warningSink: (_) {},
  );
  return _Session(
    server: server,
    client: client,
    conversation: AgentConversation(
      provider: provider,
      tools: AgentToolRegistry(),
      isAuthenticated: () async => true,
    ),
    cancellation: TurnCancellation(),
  );
}

class _Capture {
  _Capture({
    required this.deltas,
    required this.truncated,
    required this.result,
    required this.streamDone,
    required this.streamError,
  });

  final List<String> deltas;
  final bool? truncated;
  final TurnResult? result;
  final bool streamDone;
  final Object? streamError;
}

Future<_Capture> _collect(
  _Session session, {
  Duration limit = const Duration(seconds: 5),
}) async {
  final deltas = <String>[];
  bool? truncated;
  TurnResult? result;
  var streamDone = false;
  Object? streamError;
  final finished = Completer<void>();
  final sub = session.conversation
      .sendStream('hello', cancellation: session.cancellation)
      .listen(
        (event) {
          if (event is TextDelta) deltas.add(event.text);
          if (event is TextCompleted) truncated = event.truncated;
          if (event is TurnFinished) result = event.result;
        },
        onError: (Object error, StackTrace _) {
          streamError = error;
          if (!finished.isCompleted) finished.complete();
        },
        onDone: () {
          streamDone = true;
          if (!finished.isCompleted) finished.complete();
        },
      );
  try {
    await finished.future.timeout(limit);
  } on TimeoutException {
    // The caller asserts on a missing turn.
  }
  if (!streamDone) {
    await sub.cancel().timeout(const Duration(seconds: 2), onTimeout: () {});
  }
  return _Capture(
    deltas: deltas,
    truncated: truncated,
    result: result,
    streamDone: streamDone,
    streamError: streamError,
  );
}

/// T019's outcome string: delta, turn/no-turn, done/no-done, unhandled type.
/// Copied in shape from `shikkit_dio_client_test.dart` `_runMidBodyCancelTurn`.
Future<({String outcome, bool socketClosed})> _runMidBodyCancelTurn(
  ClientFactory factory,
) async {
  final server = await LoopbackServer.bind(respond: respondChunkedThenStall);
  Object? unhandled;
  var unhandledCount = 0;
  TurnResult? turnResult;
  var sawDelta = false;
  var streamDone = false;

  final client = factory();
  await runZonedGuarded(
    () async {
      final provider = OpenAiCompatibleProvider(
        ProviderConfig.proxy(
          baseUrl: Uri.parse('http://127.0.0.1:${server.port}/v1'),
          model: 'demo-model',
          tokenProvider: () async => 'test-token',
        ),
        client: client,
        timeout: const Duration(seconds: 10),
        warningSink: (_) {},
      );
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry(),
        isAuthenticated: () async => true,
      );
      final cancellation = TurnCancellation();
      final finished = Completer<void>();
      late final StreamSubscription<AgentEvent> sub;
      sub = conversation
          .sendStream('hello', cancellation: cancellation)
          .listen(
            (event) {
              if (event is TextDelta && !sawDelta) {
                sawDelta = true;
                cancellation.cancel();
              }
              if (event is TurnFinished) {
                turnResult = event.result;
                if (!finished.isCompleted) finished.complete();
              }
            },
            onDone: () {
              streamDone = true;
              if (!finished.isCompleted) finished.complete();
            },
            onError: (Object error, StackTrace _) {
              if (!finished.isCompleted) finished.complete();
            },
          );
      await finished.future.timeout(
        const Duration(seconds: 2),
        onTimeout: () {},
      );
      await sub.cancel().timeout(const Duration(seconds: 2), onTimeout: () {});
      try {
        await server.connections.single.closed.future.timeout(
          const Duration(seconds: 2),
        );
      } on TimeoutException {
        // Recorded below as socketClosed == false.
      }
    },
    (Object error, StackTrace _) {
      unhandledCount += 1;
      unhandled = error;
    },
  );

  try {
    final socketClosed =
        server.connections.length == 1 &&
        server.connections.single.closed.isCompleted &&
        server.openCount == 0;
    final result = turnResult;
    final outcome = [
      sawDelta ? 'delta' : 'no-delta',
      result == null
          ? 'no-turn'
          : 'turn:${result.stopReason.name}/'
                'failure:${result.failure?.kind.name}',
      streamDone ? 'done' : 'no-done',
      unhandledCount == 0
          ? 'no-unhandled'
          : 'unhandled:${unhandled.runtimeType}',
    ].join('|');
    return (outcome: outcome, socketClosed: socketClosed);
  } finally {
    await server.dispose();
    client.close();
  }
}
