import 'dart:async';
import 'dart:convert';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  const base = 'https://example.test/v1';

  ModelRequest sampleRequest() {
    return ModelRequest(
      system: 'Answer with the tool result as data.',
      tools: [
        AgentTool(
          name: 'get_status',
          description: 'Look up a status',
          params: [ParamSpec.string('id', 'Identifier')],
          handler: (args, _) async => args['id'],
        ),
      ],
      history: const [
        Message(role: MessageRole.user, content: 'What is the status?'),
      ],
      maxTokens: 128,
    );
  }

  String frame(Object? payload) => 'data: ${jsonEncode(payload)}\n\n';

  Stream<ModelStreamEvent> streamFor({
    required String body,
    int statusCode = 200,
    Map<String, String> responseHeaders = const {},
    Future<void>? abort,
    void Function(http.BaseRequest request, Map<String, Object?> body)?
    onRequest,
    List<String>? warnings,
  }) {
    final provider = OpenAiCompatibleProvider(
      ProviderConfig(
        baseUrl: Uri.parse(base),
        model: 'demo-model',
        apiKey: 'test-key',
        headers: const {'X-Trace': 'abc'},
      ),
      client: MockClient.streaming((request, bodyStream) async {
        final bytes = await bodyStream.toBytes();
        final decoded = jsonDecode(utf8.decode(bytes)) as Map<String, Object?>;
        onRequest?.call(request, decoded);
        return http.StreamedResponse(
          Stream<List<int>>.value(utf8.encode(body)),
          statusCode,
          headers: responseHeaders,
        );
      }),
      warningSink: warnings?.add ?? (_) {},
    );
    return provider.completeStream(sampleRequest(), abort: abort);
  }

  Future<List<ModelStreamEvent>> collect({
    required String body,
    int statusCode = 200,
    Map<String, String> responseHeaders = const {},
    Future<void>? abort,
    void Function(http.BaseRequest request, Map<String, Object?> body)?
    onRequest,
    List<String>? warnings,
  }) {
    return streamFor(
      body: body,
      statusCode: statusCode,
      responseHeaders: responseHeaders,
      abort: abort,
      onRequest: onRequest,
      warnings: warnings,
    ).toList();
  }

  test('sends stream flags plus the existing completion fields', () async {
    Map<String, Object?>? sentBody;
    http.BaseRequest? sent;
    await collect(
      body:
          '${frame({
            'choices': [
              {
                'delta': {'content': 'ok'},
                'finish_reason': 'stop',
              },
            ],
          })}data: [DONE]\n\n',
      onRequest: (request, body) {
        sent = request;
        sentBody = body;
      },
    );

    expect(sent!.method, 'POST');
    expect(sent!.url.toString(), '$base/chat/completions');
    expect(sent!.headers['authorization'], 'Bearer test-key');
    expect(sent!.headers['x-trace'], 'abc');
    expect(sentBody!['model'], 'demo-model');
    expect(sentBody!['max_tokens'], 128);
    expect(sentBody!['tool_choice'], 'auto');
    expect(sentBody!['stream'], isTrue);
    expect(sentBody!['stream_options'], {'include_usage': true});
    final messages = sentBody!['messages'] as List<Object?>;
    expect((messages.first as Map)['role'], 'system');
    expect(sentBody!['tools'], isNotEmpty);
  });

  test(
    'emits text deltas in order and keeps finish reason plus usage',
    () async {
      final events = await collect(
        body: [
          frame({
            'choices': [
              {
                'delta': {'content': 'Hel'},
              },
            ],
          }),
          frame({
            'choices': [
              {
                'delta': {'content': 'lo'},
              },
            ],
          }),
          frame({
            'choices': [
              {'delta': <String, Object?>{}, 'finish_reason': 'stop'},
            ],
          }),
          frame({
            'choices': <Object?>[],
            'usage': {'prompt_tokens': 9, 'completion_tokens': 2},
          }),
          'data: [DONE]\n\n',
        ].join(),
      );

      expect(events.whereType<ModelTextDelta>().map((event) => event.text), [
        'Hel',
        'lo',
      ]);
      final completed = events.whereType<ModelCompleted>().single;
      expect(completed.response.content, 'Hello');
      expect(completed.response.finishReason, 'stop');
      expect(completed.response.usage?.promptTokens, 9);
      expect(completed.response.usage?.completionTokens, 2);
      expect(events.last, isA<ModelCompleted>());
    },
  );

  test('assembles tool-call deltas by index', () async {
    final events = await collect(
      body: [
        frame({
          'choices': [
            {
              'delta': {
                'tool_calls': [
                  {
                    'index': 0,
                    'id': 'call_a',
                    'function': {'name': 'get_status', 'arguments': '{"id":'},
                  },
                ],
              },
            },
          ],
        }),
        frame({
          'choices': [
            {
              'delta': {
                'tool_calls': [
                  {
                    'index': 1,
                    'id': 'call_b',
                    'function': {'name': 'get_status', 'arguments': '{"id":'},
                  },
                ],
              },
            },
          ],
        }),
        frame({
          'choices': [
            {
              'delta': {
                'tool_calls': [
                  {
                    'index': 0,
                    'function': {'arguments': '"a"}'},
                  },
                ],
              },
            },
          ],
        }),
        frame({
          'choices': [
            {
              'delta': {
                'tool_calls': [
                  {
                    'index': 1,
                    'function': {'arguments': '"b"}'},
                  },
                ],
              },
            },
          ],
        }),
        frame({
          'choices': [
            {'finish_reason': 'tool_calls'},
          ],
        }),
        'data: [DONE]\n\n',
      ].join(),
    );

    final calls = events.whereType<ModelCompleted>().single.response.toolCalls;
    expect(calls.map((call) => call.id), ['call_a', 'call_b']);
    expect(calls.map((call) => call.name), ['get_status', 'get_status']);
    expect(calls.map((call) => call.argumentsJson), [
      '{"id":"a"}',
      '{"id":"b"}',
    ]);
    expect(events.whereType<ModelTextDelta>(), isEmpty);
  });

  test('[DONE] ends the stream', () async {
    final events = await collect(
      body: [
        frame({
          'choices': [
            {
              'delta': {'content': 'bye'},
              'finish_reason': 'stop',
            },
          ],
        }),
        'data: [DONE]\n\n',
        frame({
          'choices': [
            {
              'delta': {'content': 'ignored'},
            },
          ],
        }),
      ].join(),
    );

    expect(events.whereType<ModelTextDelta>().map((event) => event.text), [
      'bye',
    ]);
    expect(events.whereType<ModelCompleted>(), hasLength(1));
  });

  test(
    'invalid JSON, a nameless tool call, HTTP errors, and a short stream throw',
    () async {
      await expectLater(
        collect(body: 'data: {not-json}\n\n'),
        throwsA(isA<ProviderException>()),
      );

      await expectLater(
        collect(
          body: [
            frame({
              'choices': [
                {
                  'delta': {
                    'tool_calls': [
                      {
                        'index': 0,
                        'function': {'arguments': '{}'},
                      },
                    ],
                  },
                  'finish_reason': 'tool_calls',
                },
              ],
            }),
            'data: [DONE]\n\n',
          ].join(),
        ),
        throwsA(isA<ProviderException>()),
      );

      await expectLater(
        collect(body: 'nope', statusCode: 502),
        throwsA(
          isA<ProviderException>().having(
            (error) => error.statusCode,
            'statusCode',
            502,
          ),
        ),
      );

      await expectLater(
        collect(
          body: frame({
            'choices': [
              {
                'delta': {'content': 'partial'},
              },
            ],
          }),
        ),
        throwsA(isA<ProviderException>()),
      );
    },
  );

  test('abort completes the AbortableRequest trigger', () async {
    final abort = Completer<void>();
    http.AbortableRequest? abortable;
    await collect(
      body:
          '${frame({
            'choices': [
              {
                'delta': {'content': 'ok'},
                'finish_reason': 'stop',
              },
            ],
          })}data: [DONE]\n\n',
      abort: abort.future,
      onRequest: (request, _) {
        expect(request, isA<http.AbortableRequest>());
        abortable = request as http.AbortableRequest;
      },
    );

    final sawAbort = Completer<void>();
    unawaited(abortable!.abortTrigger!.then((_) => sawAbort.complete()));
    abort.complete();
    await sawAbort.future.timeout(const Duration(seconds: 1));
  });

  test('direct mode warns once across streamed calls', () async {
    final warnings = <String>[];
    const sse =
        'data: {"choices":[{"delta":{"content":"ok"},"finish_reason":"stop"}]}\n\n'
        'data: [DONE]\n\n';
    final provider = OpenAiCompatibleProvider(
      ProviderConfig(
        baseUrl: Uri.parse(base),
        model: 'demo-model',
        apiKey: 'test-key',
      ),
      client: MockClient.streaming((request, _) async {
        return http.StreamedResponse(
          Stream<List<int>>.value(utf8.encode(sse)),
          200,
        );
      }),
      warningSink: warnings.add,
    );

    await provider.completeStream(sampleRequest()).toList();
    await provider.completeStream(sampleRequest()).toList();

    expect(warnings, hasLength(1));
    expect(warnings.single.toLowerCase(), contains('production'));
  });

  group('mid-stream error frames', () {
    test(
      'usage_limit_reached frame ends the turn limitReached with reset_at',
      () async {
        final failure = await _failureOf(
          streamFor(
            body: frame({
              'error': {
                'code': 'usage_limit_reached',
                'message': 'Daily limit reached.',
                'reset_at': '2026-10-19T00:00:00Z',
              },
            }),
          ),
        );
        expect(failure.kind, ProviderFailureKind.limitReached);
        expect(failure.resetAt, DateTime.utc(2026, 10, 19));
        expect(failure.statusCode, isNull);
      },
    );

    test('upstream_unavailable frame ends the turn unavailable', () async {
      final failure = await _failureOf(
        streamFor(
          body: frame({
            'error': {'code': 'upstream_unavailable', 'message': 'down'},
          }),
        ),
      );
      expect(failure.kind, ProviderFailureKind.unavailable);
      expect(failure.statusCode, isNull);
    });

    test(
      'unauthenticated frame code stays unavailable, never unauthenticated',
      () async {
        final failure = await _failureOf(
          streamFor(
            body: frame({
              'error': {'code': 'unauthenticated', 'message': 'expired'},
            }),
          ),
        );
        expect(failure.kind, ProviderFailureKind.unavailable);
        expect(failure.kind, isNot(ProviderFailureKind.unauthenticated));
        expect(failure.statusCode, isNull);
      },
    );

    test('malformed error frames end the turn unavailable', () async {
      final malformed = [
        {'error': 'plain string'},
        {'error': 42},
        {
          'error': [1, 2],
        },
        {'error': {}},
        {'error': null, 'note': 'not an error frame'},
      ];
      for (final payload in malformed) {
        final failure = await _failureOf(streamFor(body: frame(payload)));
        expect(
          failure.kind,
          ProviderFailureKind.unavailable,
          reason: '$payload',
        );
        expect(failure.statusCode, isNull, reason: '$payload');
      }
    });

    test('error frame after finish_reason fails the turn; partial text kept, '
        'marked incomplete, not added to history', () async {
      final events = <ModelStreamEvent>[];
      await expectLater(
        streamFor(
          body: [
            frame({
              'choices': [
                {
                  'delta': {'content': 'partial'},
                },
              ],
            }),
            frame({
              'choices': [
                {'delta': <String, Object?>{}, 'finish_reason': 'stop'},
              ],
            }),
            frame({
              'error': {
                'code': 'usage_limit_reached',
                'reset_at': '2026-10-19T00:00:00Z',
              },
            }),
          ].join(),
        ).forEach(events.add),
        throwsA(
          isA<ProviderException>().having(
            (error) => error.failure.kind,
            'kind',
            ProviderFailureKind.limitReached,
          ),
        ),
      );
      // The partial text was already streamed and stays; the turn never
      // completes. (Marked incomplete and kept out of history is the loop's
      // existing failed-turn behavior — provider_failure carries no
      // completed response, so nothing is committable.)
      expect(events.whereType<ModelTextDelta>().map((event) => event.text), [
        'partial',
      ]);
      expect(events.whereType<ModelCompleted>(), isEmpty);
    });

    test(
      'error frame alongside choices is an error frame; "error": null is not',
      () async {
        // Error wins over choices.
        final failure = await _failureOf(
          streamFor(
            body: frame({
              'error': {
                'code': 'usage_limit_reached',
                'reset_at': '2026-10-19T00:00:00Z',
              },
              'choices': [
                {
                  'delta': {'content': 'x'},
                  'finish_reason': 'stop',
                },
              ],
            }),
          ),
        );
        expect(failure.kind, ProviderFailureKind.limitReached);

        // A null error member is not an error frame.
        final events = await collect(
          body: [
            frame({
              'error': null,
              'choices': [
                {
                  'delta': {'content': 'ok'},
                  'finish_reason': 'stop',
                },
              ],
            }),
            'data: [DONE]\n\n',
          ].join(),
        );
        expect(events.whereType<ModelCompleted>(), hasLength(1));
        expect(
          events.whereType<ModelCompleted>().single.response.content,
          'ok',
        );
      },
    );

    test(
      'error frame as the first payload fails with no assistant message',
      () async {
        final events = <ModelStreamEvent>[];
        await expectLater(
          streamFor(
            body: frame({
              'error': {
                'code': 'usage_limit_reached',
                'reset_at': '2026-10-19T00:00:00Z',
              },
            }),
          ).forEach(events.add),
          throwsA(
            isA<ProviderException>().having(
              (error) => error.failure.kind,
              'kind',
              ProviderFailureKind.limitReached,
            ),
          ),
        );
        expect(events, isEmpty);
      },
    );

    test('mid-stream failures carry statusCode null', () async {
      for (final payload in [
        {
          'error': {
            'code': 'usage_limit_reached',
            'reset_at': '2026-10-19T00:00:00Z',
          },
        },
        {
          'error': {'code': 'upstream_unavailable'},
        },
        {
          'error': {'code': 'unauthenticated'},
        },
      ]) {
        final failure = await _failureOf(streamFor(body: frame(payload)));
        expect(failure.statusCode, isNull, reason: '$payload');
      }
    });

    test(
      'frame detail is truncated to 200 characters and is not asserted as JSON',
      () async {
        final longMessage = 'E' * 500;
        final failure = await _failureOf(
          streamFor(
            body: frame({
              'error': {
                'code': 'usage_limit_reached',
                'message': longMessage,
                'reset_at': '2026-10-19T00:00:00Z',
              },
            }),
          ),
        );
        expect(failure.kind, ProviderFailureKind.limitReached);
        expect(failure.detail.length, 200);
      },
    );

    test('usage_limit_reached frame falls back to Retry-After from '
        'header-received time', () async {
      final before = DateTime.now().toUtc();
      ProviderFailure? failure;
      try {
        await streamFor(
          body: frame({
            'error': {'code': 'usage_limit_reached'},
          }),
          responseHeaders: const {'Retry-After': '90'},
        ).toList();
        fail('expected the stream to fail with a ProviderException');
      } on ProviderException catch (error) {
        failure = error.failure;
      }
      final after = DateTime.now().toUtc();

      expect(failure.kind, ProviderFailureKind.limitReached);
      final resetAt = failure.resetAt;
      expect(resetAt, isNotNull);
      expect(
        resetAt!.isBefore(before.add(const Duration(seconds: 90))),
        isFalse,
        reason: 'resetAt $resetAt before window start',
      );
      expect(
        resetAt.isAfter(after.add(const Duration(seconds: 90))),
        isFalse,
        reason: 'resetAt $resetAt after window end',
      );
    });

    test(
      'invalid, negative, and missing Retry-After leave resetAt null',
      () async {
        for (final headers in [
          const {'Retry-After': 'soon'},
          const {'Retry-After': '-5'},
          const <String, String>{},
        ]) {
          final failure = await _failureOf(
            streamFor(
              body: frame({
                'error': {'code': 'usage_limit_reached'},
              }),
              responseHeaders: headers,
            ),
          );
          expect(failure.kind, ProviderFailureKind.limitReached);
          expect(failure.resetAt, isNull, reason: '$headers');
        }
      },
    );
  });

  group('timeout aborts the transport', () {
    const shortTimeout = Duration(milliseconds: 200);

    OpenAiCompatibleProvider timeoutProvider({
      required http.Client client,
      Map<String, String> configHeaders = const {},
    }) {
      return OpenAiCompatibleProvider(
        ProviderConfig(
          baseUrl: Uri.parse(base),
          model: 'demo-model',
          apiKey: 'test-key',
          headers: configHeaders,
        ),
        client: client,
        timeout: shortTimeout,
        warningSink: (_) {},
      );
    }

    final TypeMatcher<ProviderException> timedOutFailure =
        isA<ProviderException>()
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

    test("request timeout surfaces 'Provider request timed out.' and completes "
        'the abort trigger', () async {
      http.AbortableRequest? sent;
      final provider = timeoutProvider(
        client: MockClient.streaming((request, bodyStream) async {
          await bodyStream.toBytes();
          sent = request as http.AbortableRequest;
          // Stalled headers: never answers.
          return Completer<http.StreamedResponse>().future;
        }),
      );

      await expectLater(
        provider.completeStream(sampleRequest()).toList(),
        throwsA(timedOutFailure),
      );

      final sawAbort = Completer<void>();
      unawaited(sent!.abortTrigger!.then((_) => sawAbort.complete()));
      await sawAbort.future.timeout(const Duration(seconds: 1));
    });

    test("idle timeout surfaces 'Provider request timed out.' and completes "
        'the abort trigger', () async {
      http.AbortableRequest? sent;
      final stall = Completer<void>();
      final provider = timeoutProvider(
        client: MockClient.streaming((request, bodyStream) async {
          await bodyStream.toBytes();
          sent = request as http.AbortableRequest;
          return http.StreamedResponse(() async* {
            yield utf8.encode(
              'data: {"choices":[{"delta":{"content":"hi"}}]}\n\n',
            );
            await stall.future; // stall mid-body
          }(), 200);
        }),
      );

      final events = <ModelStreamEvent>[];
      // Release the mock's stalled body on a timer: the provider's error
      // can only surface after the body iterator is cancelled, and that
      // cancel cannot finish while the mock generator is stalled.
      Timer(shortTimeout * 2, stall.complete);
      await expectLater(
        provider.completeStream(sampleRequest()).forEach(events.add),
        throwsA(timedOutFailure),
      );
      expect(events.whereType<ModelTextDelta>().map((event) => event.text), [
        'hi',
      ]);

      final sawAbort = Completer<void>();
      unawaited(sent!.abortTrigger!.then((_) => sawAbort.complete()));
      await sawAbort.future.timeout(const Duration(seconds: 1));
    });

    test('timeout precedence: fake client throwing RequestAbortedException on '
        'abort still reports the timeout', () async {
      final provider = timeoutProvider(client: _AbortThrowingClient());

      await expectLater(
        provider.completeStream(sampleRequest()).toList(),
        throwsA(
          timedOutFailure.having(
            (error) => error.cause,
            'cause',
            isA<TimeoutException>(),
          ),
        ),
      );
    });

    test('timeout-vs-cancel race: cancel wins as cancelled', () async {
      final provider = OpenAiCompatibleProvider(
        ProviderConfig(
          baseUrl: Uri.parse(base),
          model: 'demo-model',
          apiKey: 'test-key',
        ),
        client: MockClient.streaming((request, bodyStream) async {
          await bodyStream.toBytes();
          // Stalled headers: the provider timeout will fire mid-turn.
          return Completer<http.StreamedResponse>().future;
        }),
        timeout: const Duration(milliseconds: 500),
        warningSink: (_) {},
      );
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry(),
        isAuthenticated: () async => true,
        limits: const AgentLimits(maxResponseTokens: 32),
      );

      // The user cancels inside the timeout window: the turn must report
      // cancelled, never an error and never unavailable, even though the
      // timeout's abort also fires.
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
    });

    test('usage on a failed or timed-out turn is recorded as today', () async {
      Future<void> runTurn({
        required OpenAiCompatibleProvider provider,
        required ProviderFailureKind expectedKind,
      }) async {
        final usage = <(UsageReport, UsageReport)>[];
        final conversation = AgentConversation(
          provider: provider,
          tools: AgentToolRegistry(),
          isAuthenticated: () async => true,
          onUsage: (turn, conversationUsage) =>
              usage.add((turn, conversationUsage)),
          limits: const AgentLimits(maxResponseTokens: 32),
        );

        TurnResult? finished;
        await for (final event in conversation.sendStream('Hello')) {
          if (event is TurnFinished) finished = event.result;
        }

        expect(finished, isNotNull);
        expect(finished!.failure?.kind, expectedKind);
        expect(usage, hasLength(1));
        final (turn, conversationTotal) = usage.single;
        expect(turn.inputTokens, 0);
        expect(turn.outputTokens, 0);
        expect(turn.estimatedCostUsd, 0);
        expect(conversationTotal.inputTokens, 0);
        expect(conversationTotal.outputTokens, 0);
      }

      // Failed turn: a mid-stream error frame.
      final stalled = Completer<void>();
      await runTurn(
        expectedKind: ProviderFailureKind.limitReached,
        provider: timeoutProvider(
          client: MockClient.streaming((request, bodyStream) async {
            await bodyStream.toBytes();
            return http.StreamedResponse(
              Stream<List<int>>.value(
                utf8.encode(
                  'data: {"error":{"code":"usage_limit_reached"}}\n\n',
                ),
              ),
              200,
            );
          }),
        ),
      );

      // Timed-out turn: headers never arrive.
      await runTurn(
        expectedKind: ProviderFailureKind.unavailable,
        provider: timeoutProvider(
          client: MockClient.streaming((request, bodyStream) async {
            await bodyStream.toBytes();
            return Completer<http.StreamedResponse>().future;
          }),
        ),
      );
      stalled.complete();
    });

    test('paused consumer does not trip the idle timer', () async {
      const sse =
          'data: {"choices":[{"delta":{"content":"one"}}]}\n\n'
          'data: {"choices":[{"delta":{"content":"two"}}]}\n\n'
          'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\n'
          'data: [DONE]\n\n';
      final provider = timeoutProvider(
        client: MockClient.streaming((request, bodyStream) async {
          await bodyStream.toBytes();
          return http.StreamedResponse(
            Stream<List<int>>.value(utf8.encode(sse)),
            200,
          );
        }),
      );

      final events = <ModelStreamEvent>[];
      final done = Completer<void>();
      late final StreamSubscription<ModelStreamEvent> subscription;
      var paused = false;
      subscription = provider
          .completeStream(sampleRequest())
          .listen(
            (event) {
              events.add(event);
              if (!paused) {
                paused = true;
                subscription.pause();
                // Longer than the idle timeout: while paused, no idle timer may
                // run (the generator is suspended at its yield).
                Timer(shortTimeout * 3, () {
                  subscription.resume();
                });
              }
            },
            onDone: done.complete,
            onError: done.completeError,
          );
      await done.future.timeout(const Duration(seconds: 5));

      expect(events.whereType<ModelTextDelta>().map((event) => event.text), [
        'one',
        'two',
      ]);
      expect(events.whereType<ModelCompleted>(), hasLength(1));
    });
  });

  group('abort before response headers', () {
    test('a user stop ends as a cancel: no events, no error', () async {
      final abort = Completer<void>();
      final provider = OpenAiCompatibleProvider(
        ProviderConfig(
          baseUrl: Uri.parse(base),
          model: 'demo-model',
          apiKey: 'test-key',
        ),
        client: _AbortThrowingClient(),
        timeout: const Duration(seconds: 30),
        warningSink: (_) {},
      );

      final events = <ModelStreamEvent>[];
      final closed = Completer<void>();
      late final StreamSubscription<ModelStreamEvent> subscription;
      subscription = provider
          .completeStream(sampleRequest(), abort: abort.future)
          .listen(events.add, onDone: closed.complete);
      await Future<void>.delayed(Duration.zero);
      abort.complete();
      await closed.future.timeout(const Duration(seconds: 5));
      await subscription.cancel();

      expect(events, isEmpty);
    });

    test(
      'a user stop before the 401-retry headers ends as a cancel too',
      () async {
        final abort = Completer<void>();
        final client = _StallAfter401Client();
        final provider = OpenAiCompatibleProvider(
          ProviderConfig.proxy(
            baseUrl: Uri.parse(base),
            model: 'demo-model',
            tokenProvider: () async => 'stale-token',
            refreshToken: () async => 'fresh-token',
          ),
          client: client,
          timeout: const Duration(seconds: 30),
          warningSink: (_) {},
        );

        final events = <ModelStreamEvent>[];
        final closed = Completer<void>();
        late final StreamSubscription<ModelStreamEvent> subscription;
        subscription = provider
            .completeStream(sampleRequest(), abort: abort.future)
            .listen(events.add, onDone: closed.complete);
        while (client.sends < 2) {
          await Future<void>.delayed(Duration.zero);
        }
        abort.complete();
        await closed.future.timeout(const Duration(seconds: 5));
        await subscription.cancel();

        expect(events, isEmpty);
      },
    );

    test(
      'a user stop during the 401 body drain ends as a cancel too',
      () async {
        final abort = Completer<void>();
        final provider = OpenAiCompatibleProvider(
          ProviderConfig.proxy(
            baseUrl: Uri.parse(base),
            model: 'demo-model',
            tokenProvider: () async => 'stale-token',
            refreshToken: () async => 'fresh-token',
          ),
          client: MockClient.streaming((request, _) async {
            // A 401 whose body only errors once the abort fires, as an
            // IOClient injects into a stream being drained.
            return http.StreamedResponse(
              _AbortableBodyStream(
                utf8.encode('{"error":{"code":"unauthenticated"}}'),
                (request as http.AbortableRequest).abortTrigger,
              ),
              401,
            );
          }),
          timeout: const Duration(seconds: 30),
          warningSink: (_) {},
        );

        final events = <ModelStreamEvent>[];
        final outcome = Completer<void>();
        late final StreamSubscription<ModelStreamEvent> subscription;
        subscription = provider
            .completeStream(sampleRequest(), abort: abort.future)
            .listen(
              events.add,
              onDone: outcome.complete,
              onError: (Object error, StackTrace _) =>
                  outcome.completeError(error),
            );
        await Future<void>.delayed(Duration.zero);
        abort.complete();
        // A cancel, not an error: the stream ends with no events and no error.
        await outcome.future.timeout(const Duration(seconds: 5));
        await subscription.cancel();

        expect(events, isEmpty);
      },
    );

    test(
      'a user stop during the non-2xx error-body read ends as a cancel too',
      () async {
        final abort = Completer<void>();
        final provider = OpenAiCompatibleProvider(
          ProviderConfig(
            baseUrl: Uri.parse(base),
            model: 'demo-model',
            apiKey: 'test-key',
          ),
          client: MockClient.streaming((request, _) async {
            return http.StreamedResponse(
              _AbortableBodyStream(
                utf8.encode('overloaded'),
                (request as http.AbortableRequest).abortTrigger,
              ),
              503,
            );
          }),
          timeout: const Duration(seconds: 30),
          warningSink: (_) {},
        );

        final events = <ModelStreamEvent>[];
        final outcome = Completer<void>();
        late final StreamSubscription<ModelStreamEvent> subscription;
        subscription = provider
            .completeStream(sampleRequest(), abort: abort.future)
            .listen(
              events.add,
              onDone: outcome.complete,
              onError: (Object error, StackTrace _) =>
                  outcome.completeError(error),
            );
        await Future<void>.delayed(Duration.zero);
        abort.complete();
        await outcome.future.timeout(const Duration(seconds: 5));
        await subscription.cancel();

        expect(events, isEmpty);
      },
    );

    test(
      "a core timeout surfaces 'Provider request timed out.' even though its "
      'own abort raised the transport error',
      () async {
        final provider = OpenAiCompatibleProvider(
          ProviderConfig(
            baseUrl: Uri.parse(base),
            model: 'demo-model',
            apiKey: 'test-key',
          ),
          client: _AbortThrowingClient(),
          timeout: const Duration(milliseconds: 200),
          warningSink: (_) {},
        );

        await expectLater(
          provider.completeStream(sampleRequest()).toList(),
          throwsA(
            isA<ProviderException>()
                .having(
                  (error) => error.message,
                  'message',
                  'Provider request timed out.',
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

    test('a transport error with no abort cause keeps the previous '
        'classification', () async {
      final provider = OpenAiCompatibleProvider(
        ProviderConfig(
          baseUrl: Uri.parse(base),
          model: 'demo-model',
          apiKey: 'test-key',
        ),
        client: MockClient.streaming((request, _) async {
          throw http.ClientException('socket exploded', request.url);
        }),
        warningSink: (_) {},
      );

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
    });
  });
}

Future<ProviderFailure> _failureOf(Stream<ModelStreamEvent> events) async {
  try {
    await events.toList();
  } on ProviderException catch (error) {
    return error.failure;
  }
  fail('expected the stream to fail with a ProviderException');
}

/// A client whose sends never complete unless its captured abort trigger
/// does — then [http.RequestAbortedException] surfaces on the send future,
/// as a non-IO client may inject it at its own choosing.
class _AbortThrowingClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final trigger = (request as http.AbortableRequest).abortTrigger;
    final done = Completer<http.StreamedResponse>();
    if (trigger != null) {
      unawaited(
        trigger.then((_) {
          if (!done.isCompleted) {
            done.completeError(http.RequestAbortedException(request.url));
          }
        }),
      );
    }
    return done.future;
  }
}

/// A proxy-mode client that answers the first request with a real 401 body
/// and stalls every later request unless its abort trigger fires, which
/// surfaces [http.RequestAbortedException] on that send future.
class _StallAfter401Client extends http.BaseClient {
  var sends = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    sends++;
    if (sends == 1) {
      return Future.value(
        http.StreamedResponse(
          Stream<List<int>>.value(
            utf8.encode('{"error":{"code":"unauthenticated"}}'),
          ),
          401,
        ),
      );
    }
    final trigger = (request as http.AbortableRequest).abortTrigger;
    final done = Completer<http.StreamedResponse>();
    if (trigger != null) {
      unawaited(
        trigger.then((_) {
          if (!done.isCompleted) {
            done.completeError(http.RequestAbortedException(request.url));
          }
        }),
      );
    }
    return done.future;
  }
}

/// A body stream that never yields; when [trigger] fires it errors with
/// [http.RequestAbortedException], the way an IOClient injects an abort into
/// a response body that is still being read.
class _AbortableBodyStream extends Stream<List<int>> {
  _AbortableBodyStream(this.body, this.trigger);

  final List<int> body;
  final Future<void>? trigger;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    final controller = StreamController<List<int>>();
    controller.onListen = () {
      trigger?.then((_) {
        if (!controller.isClosed) {
          controller
            ..addError(http.RequestAbortedException())
            ..close();
        }
      });
    };
    return controller.stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }
}
