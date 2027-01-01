import 'dart:async';
import 'dart:convert';
import 'dart:io' show HandshakeException;

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

void main() {
  test('ProviderFailureKind has exactly the three proxy failure values', () {
    expect(ProviderFailureKind.values, [
      ProviderFailureKind.limitReached,
      ProviderFailureKind.unauthenticated,
      ProviderFailureKind.unavailable,
    ]);
  });

  test('ProviderFailure defaults detail to empty and carries the fields', () {
    const failure = ProviderFailure(ProviderFailureKind.limitReached);
    expect(failure.kind, ProviderFailureKind.limitReached);
    expect(failure.detail, '');
    expect(failure.resetAt, isNull);
    expect(failure.statusCode, isNull);

    final resetAt = DateTime.utc(2026, 10, 18);
    final full = ProviderFailure(
      ProviderFailureKind.unauthenticated,
      resetAt: resetAt,
      statusCode: 401,
      detail: 'developer note',
    );
    expect(full.kind, ProviderFailureKind.unauthenticated);
    expect(full.resetAt, resetAt);
    expect(full.resetAt!.isUtc, isTrue);
    expect(full.statusCode, 401);
    expect(full.detail, 'developer note');
  });

  test('ProviderException defaults failure to unavailable', () {
    expect(
      ProviderException('x').failure.kind,
      ProviderFailureKind.unavailable,
    );
  });

  test('existing ProviderException call shape and toString stay unchanged', () {
    final error = ProviderException('msg', statusCode: 500, cause: 'boom');
    expect(error.message, 'msg');
    expect(error.statusCode, 500);
    expect(error.cause, 'boom');
    expect(error.failure.kind, ProviderFailureKind.unavailable);
    expect(error.toString(), 'ProviderException (HTTP 500): msg');
  });

  group('ProviderFailure.noAnswer', () {
    const base = 'https://relay.example/v1';

    ProviderConfig config() => ProviderConfig(
      baseUrl: Uri.parse(base),
      model: 'demo-model',
      apiKey: 'test-key',
    );

    ModelRequest request() => const ModelRequest(
      history: [Message(role: MessageRole.user, content: 'Hello')],
      maxTokens: 8,
    );

    OpenAiCompatibleProvider providerFor(
      http.Client client, {
      Duration timeout = const Duration(seconds: 60),
    }) {
      return OpenAiCompatibleProvider(
        config(),
        client: client,
        timeout: timeout,
        warningSink: (_) {},
      );
    }

    Future<ProviderException> failureOf(Future<void> Function() run) async {
      try {
        await run();
      } on ProviderException catch (error) {
        return error;
      }
      fail('expected ProviderException');
    }

    Future<ProviderException> failedComplete(
      OpenAiCompatibleProvider provider,
    ) {
      return failureOf(() => provider.complete(request()));
    }

    Future<ProviderException> failedStream(OpenAiCompatibleProvider provider) {
      return failureOf(() => provider.completeStream(request()).drain());
    }

    test('defaults to false and is carried when set', () {
      const plain = ProviderFailure(ProviderFailureKind.unavailable);
      expect(plain.noAnswer, isFalse);

      const flagged = ProviderFailure(
        ProviderFailureKind.unavailable,
        noAnswer: true,
      );
      expect(flagged.noAnswer, isTrue);

      // A failure keeps the flag when it also carries a relay request id.
      const rebuilt = ProviderFailure(
        ProviderFailureKind.unavailable,
        noAnswer: true,
        relayRequestId: 'relay-1',
      );
      expect(rebuilt.noAnswer, isTrue);
      expect(rebuilt.relayRequestId, 'relay-1');
    });

    test('true for a transport failure before response headers', () async {
      final client = MockClient(
        (_) async => throw http.ClientException('offline'),
      );
      final error = await failedComplete(providerFor(client));
      expect(error.failure.noAnswer, isTrue);
      expect(error.failure.emptyReply, isNull);

      final streamed = await failedStream(
        providerFor(
          MockClient.streaming(
            (request, _) async => throw http.ClientException('offline'),
          ),
        ),
      );
      expect(streamed.failure.noAnswer, isTrue);
      expect(streamed.failure.emptyReply, isNull);
    });

    test('true for a TLS handshake failure before response headers', () async {
      const failure = HandshakeException(
        'Connection terminated during handshake',
      );
      final error = await failedComplete(
        providerFor(MockClient((_) async => throw failure)),
      );
      expect(error.failure.kind, ProviderFailureKind.unavailable);
      expect(error.failure.noAnswer, isTrue);
      expect(error.failure.emptyReply, isNull);
      expect(error.cause, same(failure));

      final streamed = await failedStream(
        providerFor(MockClient.streaming((request, _) async => throw failure)),
      );
      expect(streamed.failure.kind, ProviderFailureKind.unavailable);
      expect(streamed.failure.noAnswer, isTrue);
      expect(streamed.failure.emptyReply, isNull);
      expect(streamed.cause, same(failure));
    });

    test('true for a timeout before response headers', () async {
      final pending = Completer<http.Response>();
      final error = await failedComplete(
        providerFor(
          MockClient((_) => pending.future),
          timeout: const Duration(milliseconds: 50),
        ),
      );
      expect(error.failure.noAnswer, isTrue);
      expect(error.failure.emptyReply, isNull);

      final pendingStream = Completer<http.StreamedResponse>();
      final streamed = await failedStream(
        providerFor(
          MockClient.streaming((request, _) => pendingStream.future),
          timeout: const Duration(milliseconds: 50),
        ),
      );
      expect(streamed.failure.noAnswer, isTrue);
      expect(streamed.failure.emptyReply, isNull);
    });

    test('false for a token failure', () async {
      final provider = OpenAiCompatibleProvider(
        ProviderConfig.proxy(
          baseUrl: Uri.parse(base),
          model: 'demo-model',
          tokenProvider: () async => throw StateError('no session'),
        ),
        client: MockClient((_) async => http.Response('unreachable', 500)),
        warningSink: (_) {},
      );
      final error = await failedComplete(provider);
      expect(error.failure.kind, ProviderFailureKind.unauthenticated);
      expect(error.failure.noAnswer, isFalse);
      expect(error.failure.emptyReply, isNull);
    });

    test('false for HTTP errors and unreadable answers', () async {
      final httpError = await failedComplete(
        providerFor(MockClient((_) async => http.Response('down', 500))),
      );
      expect(httpError.failure.statusCode, 500);
      expect(httpError.failure.noAnswer, isFalse);
      expect(httpError.failure.emptyReply, isNull);

      final streamError = await failedStream(
        providerFor(
          MockClient.streaming(
            (request, _) async => http.StreamedResponse(
              Stream<List<int>>.value(utf8.encode('down')),
              503,
            ),
          ),
        ),
      );
      expect(streamError.failure.statusCode, 503);
      expect(streamError.failure.noAnswer, isFalse);
      expect(streamError.failure.emptyReply, isNull);

      final unreadable = await failedComplete(
        providerFor(MockClient((_) async => http.Response('not json', 200))),
      );
      expect(unreadable.failure.kind, ProviderFailureKind.unavailable);
      expect(unreadable.failure.noAnswer, isFalse);
      expect(unreadable.failure.emptyReply, isNull);

      final unreadableStream = await failedStream(
        providerFor(
          MockClient.streaming(
            (request, _) async => http.StreamedResponse(
              Stream<List<int>>.value(utf8.encode('data: not json\n\n')),
              200,
            ),
          ),
        ),
      );
      expect(unreadableStream.failure.noAnswer, isFalse);
      expect(unreadableStream.failure.emptyReply, isNull);
    });

    test('false for an error-body timeout after headers', () async {
      final stalledBody = StreamController<List<int>>();
      final provider = providerFor(
        MockClient.streaming(
          (request, _) async => http.StreamedResponse(stalledBody.stream, 500),
        ),
        timeout: const Duration(milliseconds: 50),
      );
      final error = await failedStream(provider);
      expect(error.message, 'Provider request timed out.');
      expect(error.failure.kind, ProviderFailureKind.unavailable);
      expect(error.failure.noAnswer, isFalse);
      expect(error.failure.emptyReply, isNull);
      await stalledBody.close();
    });

    test(
      'false for a stream broken after headers and keeps the relay id',
      () async {
        Stream<List<int>> broken() async* {
          yield utf8.encode(
            'data: {"choices":[{"delta":{"content":"Hi"}}]}\n\n',
          );
          throw http.ClientException('connection reset');
        }

        final provider = providerFor(
          MockClient.streaming(
            (request, _) async => http.StreamedResponse(
              broken(),
              200,
              headers: const {'X-ShikKit-Request-Id': 'relay-1'},
            ),
          ),
        );
        final error = await failedStream(provider);
        expect(error.failure.noAnswer, isFalse);
        expect(error.failure.emptyReply, isNull);
        expect(error.failure.relayRequestId, 'relay-1');
      },
    );

    test('false for caller cancel (no failure is raised)', () async {
      final abort = Completer<void>();
      final provider = providerFor(
        MockClient.streaming((request, _) {
          final pending = Completer<http.StreamedResponse>();
          final trigger = (request as http.AbortableRequest).abortTrigger;
          if (trigger != null) {
            unawaited(
              trigger.then((_) {
                if (!pending.isCompleted) {
                  pending.completeError(
                    http.RequestAbortedException(request.url),
                  );
                }
              }),
            );
          }
          return pending.future;
        }),
        timeout: const Duration(seconds: 30),
      );

      final events = <ModelStreamEvent>[];
      final closed = Completer<void>();
      final subscription = provider
          .completeStream(request(), abort: abort.future)
          .listen(events.add, onDone: closed.complete);
      await Future<void>.delayed(Duration.zero);
      abort.complete();
      await closed.future.timeout(const Duration(seconds: 5));
      await subscription.cancel();

      expect(events, isEmpty);
    });
  });

  group('ProviderFailure.emptyReply', () {
    test('EmptyReplyReason has exactly cut, filtered and other', () {
      expect(EmptyReplyReason.values, [
        EmptyReplyReason.cut,
        EmptyReplyReason.filtered,
        EmptyReplyReason.other,
      ]);
    });

    test('defaults to null and is carried when set', () {
      const plain = ProviderFailure(ProviderFailureKind.unavailable);
      expect(plain.emptyReply, isNull);

      for (final reason in EmptyReplyReason.values) {
        final failure = ProviderFailure(
          ProviderFailureKind.unavailable,
          emptyReply: reason,
        );
        expect(failure.emptyReply, reason);
      }
    });

    test('is null on HTTP failures, including sign-in and usage limit', () {
      final signIn = classifyHttpFailure(
        statusCode: 401,
        body: '{"error":{"message":"sign in"}}',
        headers: const {},
        mode: ProviderMode.proxy,
      );
      expect(signIn.kind, ProviderFailureKind.unauthenticated);
      expect(signIn.emptyReply, isNull);

      final limit = classifyHttpFailure(
        statusCode: 429,
        body: '{"error":{"code":"usage_limit_reached"}}',
        headers: const {'Retry-After': '60'},
        mode: ProviderMode.proxy,
      );
      expect(limit.kind, ProviderFailureKind.limitReached);
      expect(limit.emptyReply, isNull);

      final serverError = classifyHttpFailure(
        statusCode: 500,
        body: 'down',
        headers: const {},
        mode: ProviderMode.direct,
      );
      expect(serverError.kind, ProviderFailureKind.unavailable);
      expect(serverError.emptyReply, isNull);
    });

    test('is null on error frames', () {
      final limit = classifyErrorFrame({
        'error': {
          'code': 'usage_limit_reached',
          'reset_at': '2026-10-19T00:00:00Z',
        },
      });
      expect(limit.kind, ProviderFailureKind.limitReached);
      expect(limit.emptyReply, isNull);

      final other = classifyErrorFrame({
        'error': {'message': 'bad'},
      });
      expect(other.kind, ProviderFailureKind.unavailable);
      expect(other.emptyReply, isNull);
    });
  });
}
