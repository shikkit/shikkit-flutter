import 'dart:async';
import 'dart:convert';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

/// CR-0023 (US6, FR-016): an error reply whose body never finishes —
/// including the first 401 and the retried 401 — is cancelled after the
/// request timeout and fails with the classified timeout failure. A user
/// Stop during the stall still ends the turn as cancelled, and a transport
/// error while reading an error body stays a classified failure. The body
/// subscription is cancelled even when an injected client ignores the abort
/// trigger.
void main() {
  const base = 'https://relay.example/v1';
  const shortTimeout = Duration(milliseconds: 200);

  ModelRequest sampleRequest() {
    return ModelRequest(
      history: const [Message(role: MessageRole.user, content: 'Hello')],
      maxTokens: 64,
    );
  }

  OpenAiCompatibleProvider providerFor(http.Client client) {
    return OpenAiCompatibleProvider(
      ProviderConfig.proxy(
        baseUrl: Uri.parse(base),
        model: 'demo-model',
        tokenProvider: () async => 'stale-token',
        refreshToken: () async => 'fresh-token',
      ),
      client: client,
      timeout: shortTimeout,
      warningSink: (_) {},
    );
  }

  final timedOutFailure = isA<ProviderException>()
      .having(
        (error) => error.message,
        'message',
        'Provider request timed out.',
      )
      .having(
        (error) => error.failure.kind,
        'kind',
        ProviderFailureKind.unavailable,
      );

  /// A body that never yields and never closes. [onCancel] observes the
  /// provider cancelling its subscription.
  Stream<List<int>> stalledBody({void Function()? onCancel}) {
    final controller = StreamController<List<int>>(onCancel: onCancel);
    return controller.stream;
  }

  group('a stalled error body is bounded by the request timeout', () {
    test('stalled first 401 body ends with the timeout failure and cancels the '
        'request', () async {
      http.AbortableRequest? sent;
      final client = MockClient.streaming((request, _) async {
        sent = request as http.AbortableRequest;
        return http.StreamedResponse(stalledBody(), 401);
      });
      final provider = providerFor(client);

      await expectLater(
        provider.completeStream(sampleRequest()).toList(),
        throwsA(timedOutFailure),
      );

      final sawAbort = Completer<void>();
      unawaited(sent!.abortTrigger!.then((_) => sawAbort.complete()));
      await sawAbort.future.timeout(const Duration(seconds: 1));
    }, timeout: const Timeout(Duration(seconds: 5)));

    test('stalled 5xx error body ends with the timeout failure and cancels the '
        'request', () async {
      http.AbortableRequest? sent;
      final client = MockClient.streaming((request, _) async {
        sent = request as http.AbortableRequest;
        return http.StreamedResponse(stalledBody(), 500);
      });
      final provider = providerFor(client);

      await expectLater(
        provider.completeStream(sampleRequest()).toList(),
        throwsA(timedOutFailure),
      );

      final sawAbort = Completer<void>();
      unawaited(sent!.abortTrigger!.then((_) => sawAbort.complete()));
      await sawAbort.future.timeout(const Duration(seconds: 1));
    }, timeout: const Timeout(Duration(seconds: 5)));

    test(
      'a stalled second 401 attempt has its own timeout',
      () async {
        var sends = 0;
        final client = MockClient.streaming((request, _) async {
          sends++;
          if (sends == 1) {
            // A real 401 body that finishes, so the retry starts.
            return http.StreamedResponse(
              Stream<List<int>>.value(
                utf8.encode('{"error":{"code":"unauthenticated"}}'),
              ),
              401,
            );
          }
          return http.StreamedResponse(stalledBody(), 401);
        });
        final provider = providerFor(client);

        await expectLater(
          provider.completeStream(sampleRequest()).toList(),
          throwsA(timedOutFailure),
        );
        expect(sends, 2);
      },
      timeout: const Timeout(Duration(seconds: 5)),
    );

    test('a client that ignores the abort trigger still has its body '
        'subscription cancelled', () async {
      final cancelled = Completer<void>();
      final client = MockClient.streaming((request, _) async {
        // The trigger is deliberately ignored: only the subscription
        // cancel is observed.
        return http.StreamedResponse(
          stalledBody(onCancel: cancelled.complete),
          500,
        );
      });
      final provider = providerFor(client);

      await expectLater(
        provider.completeStream(sampleRequest()).toList(),
        throwsA(timedOutFailure),
      );

      await cancelled.future.timeout(const Duration(seconds: 1));
    }, timeout: const Timeout(Duration(seconds: 5)));

    test(
      'a transport error while reading an error body is a classified failure',
      () async {
        final client = MockClient.streaming((request, _) async {
          return http.StreamedResponse(
            Stream<List<int>>.error(http.ClientException('socket exploded')),
            503,
          );
        });
        final provider = providerFor(client);

        await expectLater(
          provider.completeStream(sampleRequest()).toList(),
          throwsA(
            isA<ProviderException>()
                .having(
                  (error) => error.message,
                  'message',
                  'Provider request failed: socket exploded',
                )
                .having(
                  (error) => error.failure.kind,
                  'kind',
                  ProviderFailureKind.unavailable,
                ),
          ),
        );
      },
    );

    test(
      'an error body that is not UTF-8 still ends as the HTTP failure',
      () async {
        final client = MockClient.streaming((request, _) async {
          // "é" in Latin-1, as some gateways send their error pages.
          return http.StreamedResponse(Stream.value([0xE9, 0x20]), 500);
        });
        final provider = providerFor(client);

        await expectLater(
          provider.completeStream(sampleRequest()).toList(),
          throwsA(
            isA<ProviderException>().having(
              (error) => error.failure.statusCode,
              'statusCode',
              500,
            ),
          ),
        );
      },
      timeout: const Timeout(Duration(seconds: 5)),
    );

    test(
      'Stop during a stall ends the turn as cancelled',
      () async {
        final client = MockClient.streaming((request, _) async {
          return http.StreamedResponse(stalledBody(), 401);
        });
        final provider = providerFor(client);
        final conversation = AgentConversation(
          provider: provider,
          tools: AgentToolRegistry(),
          isAuthenticated: () => true,
        );

        final token = TurnCancellation();
        Timer(const Duration(milliseconds: 100), token.cancel);

        TurnResult? finished;
        await for (final event in conversation.sendStream(
          'Hello',
          cancellation: token,
        )) {
          if (event is TurnFinished) finished = event.result;
        }

        expect(finished, isNotNull);
        expect(finished!.stopReason, TurnStopReason.cancelled);
        expect(finished.failure, isNull);
      },
      timeout: const Timeout(Duration(seconds: 5)),
    );
  });
}
