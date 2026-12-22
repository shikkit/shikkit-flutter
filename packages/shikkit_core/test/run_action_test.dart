import 'dart:async';
import 'dart:convert';

import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

import 'support/scripted_streaming_provider.dart';

/// A UI-started run key: the tool-call id plus a random 32-hex-character
/// suffix, so every new run is treated as new.
final quickReplyKeyShape = RegExp(r'^quickreply-\d+-[0-9a-f]{32}$');

void main() {
  const followUp = ScriptedStreamResponse(
    response: ModelResponse(content: 'Noted', finishReason: 'stop'),
  );

  AgentTool lookup({
    FutureOr<Object?> Function(Map<String, Object?> args, ActionContext ctx)?
    handler,
    Object? Function(Object? result)? resultMapper,
  }) {
    return AgentTool(
      name: 'lookup_status',
      description: 'Look up the status of one item.',
      params: [ParamSpec.string('id', 'Item id.')],
      risk: Risk.read,
      resultMapper: resultMapper,
      handler: handler ?? ((args, _) => {'id': args['id'], 'status': 'ready'}),
    );
  }

  AgentTool submit({
    required FutureOr<Object?> Function(
      Map<String, Object?> args,
      ActionContext ctx,
    )
    handler,
  }) {
    return AgentTool(
      name: 'submit_request',
      description: 'Submit a request for one item.',
      params: [
        ParamSpec.string('id', 'Item id.'),
        ParamSpec.string('note', 'Note to attach.'),
      ],
      risk: Risk.critical,
      handler: handler,
    );
  }

  AgentConversation conversation({
    required ScriptedStreamingProvider provider,
    required AgentToolRegistry tools,
    FutureOr<bool> Function()? isAuthenticated,
    UsageCallback? onUsage,
    BudgetGuard? budget,
    ConfirmationHandler? onConfirm,
  }) {
    return AgentConversation(
      provider: provider,
      tools: tools,
      isAuthenticated: isAuthenticated ?? () => true,
      onUsage: onUsage,
      budget: budget,
      onConfirm: onConfirm,
      limits: const AgentLimits(maxSteps: 1),
    );
  }

  Future<ConfirmationRequested> firstConfirmation(Stream<AgentEvent> stream) {
    final seen = Completer<ConfirmationRequested>();
    stream.listen((event) {
      if (event is ConfirmationRequested && !seen.isCompleted) {
        seen.complete(event);
      }
    });
    return seen.future.timeout(const Duration(seconds: 2));
  }

  test('argument mismatch finishes invalid and appends nothing', () async {
    var runs = 0;
    final provider = ScriptedStreamingProvider([followUp]);
    final conversationUnderTest = conversation(
      provider: provider,
      tools: AgentToolRegistry()
        ..add(
          lookup(
            handler: (args, _) {
              runs++;
              return {'id': args['id'], 'status': 'ready'};
            },
          ),
        ),
    );

    final events = await conversationUnderTest.runActionStream(
      'lookup_status',
      const {'id': 7},
    ).toList();

    expect(runs, 0);
    expect(provider.requests, isEmpty);
    final finished = events.whereType<ActionFinished>().single;
    expect(finished.outcome.status, ActionStatus.invalidArguments);
    expect(finished.outcome.origin, ActionOrigin.quickReply);
    expect(
      finished.outcome.error,
      contains("Parameter 'id' must be a string."),
    );
    expect(events.whereType<ActionStarted>(), isEmpty);
    expect(events.whereType<ThinkingStarted>(), isEmpty);
    // The action path ends with a trailing TurnFinished reporting the same
    // stop reason an equivalent failed send would.
    expect(
      events.whereType<TurnFinished>().single.result.stopReason,
      TurnStopReason.providerError,
    );

    final follow = await conversationUnderTest.sendStream('Next').toList();
    expect(
      follow.whereType<TurnFinished>().single.result.stopReason,
      isNotNull,
    );
    expect(provider.requests.single.history, [
      isA<Message>()
          .having((message) => message.role, 'role', MessageRole.user)
          .having((message) => message.content, 'content', 'Next'),
    ]);
  });

  test('an unknown action name finishes invalid and appends nothing', () async {
    var runs = 0;
    final provider = ScriptedStreamingProvider([followUp]);
    final conversationUnderTest = conversation(
      provider: provider,
      tools: AgentToolRegistry()
        ..add(
          lookup(
            handler: (args, _) {
              runs++;
              return 'ran';
            },
          ),
        ),
    );

    final events = await conversationUnderTest.runActionStream(
      'missing_action',
      const {'id': '1'},
    ).toList();

    expect(runs, 0);
    expect(events.whereType<ActionStarted>(), isEmpty);
    final finished = events.whereType<ActionFinished>().single;
    expect(finished.outcome.status, ActionStatus.invalidArguments);
    expect(finished.outcome.origin, ActionOrigin.quickReply);
    expect(finished.outcome.actionName, 'missing_action');

    await conversationUnderTest.sendStream('Next').toList();
    expect(provider.requests.single.history.map((message) => message.role), [
      MessageRole.user,
    ]);
  });

  test(
    'a read-only action uses a unique quickreply key and skips the model',
    () async {
      final keys = <String>[];
      var usageCalls = 0;
      final provider = ScriptedStreamingProvider([followUp]);
      final conversationUnderTest = conversation(
        provider: provider,
        budget: ConversationBudgetGuard(
          0,
          const Pricing(inputPerMillionTokens: 1, outputPerMillionTokens: 1),
        ),
        onUsage: (turn, total) => usageCalls++,
        tools: AgentToolRegistry()
          ..add(
            lookup(
              handler: (args, ctx) {
                keys.add(ctx.idempotencyKey);
                expect(ctx.toolCallId, 'quickreply-${keys.length}');
                expect(ctx.idempotencyKey, matches(quickReplyKeyShape));
                expect(ctx.idempotencyKey, startsWith('${ctx.toolCallId}-'));
                expect(args, {'id': '42'});
                return {'id': '42', 'status': 'ready'};
              },
            ),
          ),
      );

      final events = await conversationUnderTest.runActionStream(
        'lookup_status',
        const {'id': '42'},
      ).toList();

      expect(keys, hasLength(1));
      expect(keys.single, matches(quickReplyKeyShape));
      expect(keys.single, startsWith('quickreply-1-'));
      expect(provider.requests, isEmpty);
      expect(usageCalls, 0);
      expect(events.whereType<ThinkingStarted>(), isEmpty);
      expect(
        events.whereType<TurnFinished>().single.result.stopReason,
        TurnStopReason.completed,
      );
      final started = events.whereType<ActionStarted>().single;
      final finished = events.whereType<ActionFinished>().single;
      expect(started.origin, ActionOrigin.quickReply);
      expect(started.toolCallId, 'quickreply-1');
      expect(started.actionName, 'lookup_status');
      expect(started.arguments, {'id': '42'});
      expect(events.indexOf(started), lessThan(events.indexOf(finished)));
      expect(finished.outcome.status, ActionStatus.succeeded);
      expect(finished.outcome.origin, ActionOrigin.quickReply);
      expect(finished.outcome.toolCallId, 'quickreply-1');
      expect(finished.outcome.result, {'id': '42', 'status': 'ready'});

      final second = await conversationUnderTest.runActionStream(
        'lookup_status',
        const {'id': '42'},
      ).toList();
      // Two runs in one conversation never share an idempotency key.
      expect(keys, hasLength(2));
      expect(keys[0], isNot(keys[1]));
      expect(keys[1], matches(quickReplyKeyShape));
      expect(keys[1], startsWith('quickreply-2-'));
      expect(
        second.whereType<ActionFinished>().single.outcome.toolCallId,
        'quickreply-2',
      );
      expect(provider.requests, isEmpty);
      expect(usageCalls, 0);
    },
  );

  test(
    'confirmation is requested first and approve runs the handler once',
    () async {
      var runs = 0;
      var confirmCalls = 0;
      String? key;
      final provider = ScriptedStreamingProvider([followUp]);
      final conversationUnderTest = conversation(
        provider: provider,
        onConfirm: (request) async {
          confirmCalls++;
          return true;
        },
        tools: AgentToolRegistry()
          ..add(
            submit(
              handler: (args, ctx) {
                runs++;
                key = ctx.idempotencyKey;
                return {'submitted': true};
              },
            ),
          ),
      );

      final events = <AgentEvent>[];
      final requested = Completer<ConfirmationRequested>();
      final subscription = conversationUnderTest
          .runActionStream('submit_request', const {
            'id': 'abc',
            'note': 'hello',
          })
          .listen((event) {
            events.add(event);
            if (event is ConfirmationRequested && !requested.isCompleted) {
              requested.complete(event);
            }
          });
      final confirmation = await requested.future;
      await Future<void>.delayed(Duration.zero);
      expect(runs, 0);
      expect(confirmCalls, 0);
      expect(events.whereType<ActionStarted>(), isEmpty);
      expect(confirmation.request.actionName, 'submit_request');
      expect(confirmation.request.arguments, {'id': 'abc', 'note': 'hello'});
      expect(confirmation.request.toolCallId, 'quickreply-1');
      expect(confirmation.request.idempotencyKey, matches(quickReplyKeyShape));
      expect(
        confirmation.request.idempotencyKey,
        startsWith('${confirmation.request.toolCallId}-'),
      );

      confirmation.decision.approve();
      confirmation.decision.approve();
      await subscription.asFuture<void>();

      expect(runs, 1);
      expect(confirmCalls, 0);
      expect(key, confirmation.request.idempotencyKey);
      expect(
        events.whereType<ActionFinished>().single.outcome.status,
        ActionStatus.succeeded,
      );
      expect(
        events.indexWhere((event) => event is ConfirmationRequested),
        lessThan(events.indexWhere((event) => event is ActionStarted)),
      );
    },
  );

  test(
    'the first run of two separate conversations gets different keys',
    () async {
      Future<String> firstKey() async {
        final keys = <String>[];
        final conversationUnderTest = conversation(
          provider: ScriptedStreamingProvider([followUp]),
          tools: AgentToolRegistry()
            ..add(
              lookup(
                handler: (args, ctx) {
                  keys.add(ctx.idempotencyKey);
                  return {'id': '1', 'status': 'ready'};
                },
              ),
            ),
        );
        await conversationUnderTest.runActionStream('lookup_status', const {
          'id': '1',
        }).toList();
        expect(keys, hasLength(1));
        return keys.single;
      }

      // Both conversations number their first run quickreply-1, yet the
      // keys must differ.
      final first = await firstKey();
      final second = await firstKey();
      expect(first, startsWith('quickreply-1-'));
      expect(second, startsWith('quickreply-1-'));
      expect(first, matches(quickReplyKeyShape));
      expect(second, matches(quickReplyKeyShape));
      expect(first, isNot(second));
    },
  );

  test(
    'a run after a declined one does not reuse the declined run key',
    () async {
      var runs = 0;
      final keys = <String>[];
      final provider = ScriptedStreamingProvider([followUp]);
      final conversationUnderTest = conversation(
        provider: provider,
        tools: AgentToolRegistry()
          ..add(
            submit(
              handler: (args, ctx) {
                runs++;
                keys.add(ctx.idempotencyKey);
                return {'submitted': true};
              },
            ),
          ),
      );

      final declined = await firstConfirmation(
        conversationUnderTest.runActionStream('submit_request', const {
          'id': 'abc',
          'note': 'hello',
        }),
      );
      final declinedKey = declined.request.idempotencyKey;
      expect(declinedKey, matches(quickReplyKeyShape));
      declined.decision.reject();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(runs, 0);

      final requested = Completer<ConfirmationRequested>();
      final subscription = conversationUnderTest
          .runActionStream('submit_request', const {
            'id': 'abc',
            'note': 'hello',
          })
          .listen((event) {
            if (event is ConfirmationRequested && !requested.isCompleted) {
              requested.complete(event);
            }
          });
      final confirmation = await requested.future;
      expect(confirmation.request.toolCallId, 'quickreply-2');
      expect(confirmation.request.idempotencyKey, isNot(declinedKey));
      confirmation.decision.approve();
      await subscription.asFuture<void>();

      expect(runs, 1);
      expect(keys.single, matches(quickReplyKeyShape));
      expect(keys.single, isNot(declinedKey));
      expect(keys.single, confirmation.request.idempotencyKey);
    },
  );

  test('reject records the decline and does not run the handler', () async {
    var runs = 0;
    final provider = ScriptedStreamingProvider([followUp]);
    final conversationUnderTest = conversation(
      provider: provider,
      tools: AgentToolRegistry()
        ..add(submit(handler: (args, _) async => runs++)),
    );

    final confirmation = await firstConfirmation(
      conversationUnderTest.runActionStream('submit_request', const {
        'id': 'abc',
        'note': 'hello',
      }),
    );
    confirmation.decision.reject();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(runs, 0);

    await conversationUnderTest.sendStream('Next').toList();
    final history = provider.requests.single.history;
    expect(history[0].role, MessageRole.assistant);
    expect(history[0].toolCalls, hasLength(1));
    expect(history[1].role, MessageRole.tool);
    expect(history[1].toolCallId, history[0].toolCalls!.single.id);
    expect(history[1].content, 'The user declined this action.');
    expect(history[2].content, 'Next');
  });

  test(
    'cancelling the subscription declines without running the handler',
    () async {
      var runs = 0;
      final provider = ScriptedStreamingProvider([followUp]);
      final conversationUnderTest = conversation(
        provider: provider,
        tools: AgentToolRegistry()
          ..add(submit(handler: (args, _) async => runs++)),
      );

      final requested = Completer<ConfirmationRequested>();
      final subscription = conversationUnderTest
          .runActionStream('submit_request', const {
            'id': 'abc',
            'note': 'hello',
          })
          .listen((event) {
            if (event is ConfirmationRequested && !requested.isCompleted) {
              requested.complete(event);
            }
          });
      final confirmation = await requested.future;
      await subscription.cancel();
      expect(await confirmation.decision.future, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(runs, 0);

      await conversationUnderTest.sendStream('Next').toList();
      expect(
        provider.requests.single.history.map((message) => message.content),
        contains('The user declined this action.'),
      );
    },
  );

  test('a cancel that lands before approve does not run the handler', () async {
    var runs = 0;
    final provider = ScriptedStreamingProvider([followUp]);
    final token = TurnCancellation();
    final conversationUnderTest = conversation(
      provider: provider,
      tools: AgentToolRegistry()
        ..add(submit(handler: (args, _) async => runs++)),
    );

    final confirmation = await firstConfirmation(
      conversationUnderTest.runActionStream('submit_request', const {
        'id': 'abc',
        'note': 'hello',
      }, cancellation: token),
    );
    token.cancel();
    confirmation.decision.approve();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(runs, 0);
    expect(token.isCancelled, isTrue);
  });

  test('a handler throw finishes failed and appends the error pair', () async {
    final provider = ScriptedStreamingProvider([followUp]);
    final conversationUnderTest = conversation(
      provider: provider,
      tools: AgentToolRegistry()
        ..add(lookup(handler: (args, _) => throw StateError('disk full'))),
    );

    final events = await conversationUnderTest.runActionStream(
      'lookup_status',
      const {'id': '9'},
    ).toList();
    final finished = events.whereType<ActionFinished>().single;
    expect(finished.outcome.status, ActionStatus.failed);
    expect(finished.outcome.origin, ActionOrigin.quickReply);
    expect(finished.outcome.error, contains('disk full'));
    expect(events.whereType<ActionStarted>(), hasLength(1));

    await conversationUnderTest.sendStream('Next').toList();
    final history = provider.requests.single.history;
    expect(history[0].role, MessageRole.assistant);
    expect(history[0].toolCalls!.single.name, 'lookup_status');
    expect(history[0].toolCalls!.single.id, finished.outcome.toolCallId);
    expect(history[1].role, MessageRole.tool);
    expect(history[1].toolCallId, finished.outcome.toolCallId);
    expect(history[1].content, '{"error":"tool_execution_failed"}');
    expect(history[2].role, MessageRole.user);
  });

  test(
    'succeeded and mapped results are paired for the next request',
    () async {
      final provider = ScriptedStreamingProvider([followUp]);
      final conversationUnderTest = conversation(
        provider: provider,
        tools: AgentToolRegistry()
          ..add(
            lookup(
              resultMapper: (result) => {'status': 'ready'},
              handler: (args, _) => {
                'id': args['id'],
                'status': 'ready',
                'detail': 'secret',
              },
            ),
          ),
      );

      final events = await conversationUnderTest.runActionStream(
        'lookup_status',
        const {'id': '7'},
      ).toList();
      final outcome = events.whereType<ActionFinished>().single.outcome;
      expect(outcome.status, ActionStatus.succeeded);
      expect(outcome.result, {
        'id': '7',
        'status': 'ready',
        'detail': 'secret',
      });

      await conversationUnderTest.sendStream('Next').toList();
      final history = provider.requests.single.history;
      final call = history[0].toolCalls!.single;
      expect(history[0].role, MessageRole.assistant);
      expect(call.name, 'lookup_status');
      expect(jsonDecode(call.argumentsJson), {'id': '7'});
      expect(history[1].role, MessageRole.tool);
      expect(history[1].toolCallId, call.id);
      expect(history[1].content, jsonEncode({'status': 'ready'}));
      expect(history[2].content, 'Next');
      expect(provider.requests, hasLength(1));
    },
  );

  test('a signed-out user finishes failed without execution', () async {
    var runs = 0;
    var signedIn = false;
    var usageCalls = 0;
    final provider = ScriptedStreamingProvider([followUp]);
    final conversationUnderTest = conversation(
      provider: provider,
      isAuthenticated: () => signedIn,
      onUsage: (turn, total) => usageCalls++,
      tools: AgentToolRegistry()
        ..add(
          lookup(
            handler: (args, _) {
              runs++;
              return 'ran';
            },
          ),
        ),
    );

    final events = await conversationUnderTest.runActionStream(
      'lookup_status',
      const {'id': '1'},
    ).toList();

    expect(runs, 0);
    expect(usageCalls, 0);
    expect(provider.requests, isEmpty);
    expect(events.whereType<ActionStarted>(), isEmpty);
    final finished = events.whereType<ActionFinished>().single;
    expect(finished.outcome.status, ActionStatus.failed);
    expect(finished.outcome.origin, ActionOrigin.quickReply);

    signedIn = true;
    await conversationUnderTest.sendStream('Next').toList();
    expect(provider.requests.single.history.map((message) => message.role), [
      MessageRole.user,
    ]);
  });

  test('overlapping runs throw StateError', () async {
    final provider = ScriptedStreamingProvider([followUp]);
    final conversationUnderTest = conversation(
      provider: provider,
      tools: AgentToolRegistry()
        ..add(submit(handler: (args, _) async => 'saved')),
    );

    final started = Completer<void>();
    final subscription = conversationUnderTest
        .runActionStream('submit_request', const {'id': 'abc', 'note': 'hello'})
        .listen((event) {
          if (event is ConfirmationRequested && !started.isCompleted) {
            started.complete();
          }
        });
    await started.future.timeout(const Duration(seconds: 2));

    expect(
      () => conversationUnderTest.runActionStream('lookup_status', const {
        'id': '1',
      }),
      throwsStateError,
    );
    expect(() => conversationUnderTest.sendStream('two'), throwsStateError);
    await subscription.cancel();
  });
}
