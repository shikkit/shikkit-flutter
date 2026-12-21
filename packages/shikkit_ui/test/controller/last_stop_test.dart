import 'dart:async';
import 'dart:collection';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';

void main() {
  final limitResetAt = DateTime.utc(2026, 10, 19);

  ScriptedStreamResponse limitTurn() => ScriptedStreamResponse(
    chunks: const ['Some'],
    response: const ModelResponse(content: 'Some', finishReason: 'stop'),
    failure: ProviderFailure(
      ProviderFailureKind.limitReached,
      resetAt: limitResetAt,
    ),
  );

  ScriptedStreamResponse unavailableTurn() => ScriptedStreamResponse(
    chunks: const ['Part'],
    response: const ModelResponse(content: 'Part', finishReason: 'stop'),
    failure: const ProviderFailure(ProviderFailureKind.unavailable),
  );

  ScriptedStreamResponse unauthenticatedTurn() => ScriptedStreamResponse(
    chunks: const ['Hi'],
    response: const ModelResponse(content: 'Hi', finishReason: 'stop'),
    failure: const ProviderFailure(ProviderFailureKind.unauthenticated),
  );

  const completedTurn = ScriptedStreamResponse(
    chunks: ['Hello'],
    response: ModelResponse(content: 'Hello', finishReason: 'stop'),
  );

  const toolCallTurn = ScriptedStreamResponse(
    response: ModelResponse(
      toolCalls: [
        ToolCall(
          id: 'call-1',
          name: 'lookup_status',
          argumentsJson: '{"id":"1"}',
        ),
      ],
      finishReason: 'tool_calls',
    ),
  );

  group('exposes each stop reason with failure details', () {
    test('completed', () async {
      final fixture = ChatFixture(responses: const [completedTurn]);
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      addTearDown(controller.dispose);
      await untilPhase(controller, ChatPhase.idle);

      await controller.send('Hi');

      expect(controller.phase, ChatPhase.idle);
      expect(controller.lastStop?.reason, TurnStopReason.completed);
      expect(controller.lastStop?.failure, isNull);
      expect(controller.lastStop?.resetAt, isNull);
    });

    test('maxSteps', () async {
      final fixture = ChatFixture(
        limits: const AgentLimits(maxSteps: 1),
        responses: const [
          toolCallTurn,
          ScriptedStreamResponse(
            chunks: ['should not run'],
            response: ModelResponse(content: 'x', finishReason: 'stop'),
          ),
        ],
      );
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      addTearDown(controller.dispose);
      await untilPhase(controller, ChatPhase.idle);

      await controller.send('Hi');

      expect(controller.phase, ChatPhase.error);
      expect(controller.lastStop?.reason, TurnStopReason.maxSteps);
      expect(controller.lastStop?.failure, isNull);
    });

    test('budgetExceeded', () async {
      final fixture = ChatFixture(
        budget: ConversationBudgetGuard(
          0,
          const Pricing(inputPerMillionTokens: 1, outputPerMillionTokens: 1),
        ),
        responses: const [
          ScriptedStreamResponse(
            chunks: ['nope'],
            response: ModelResponse(content: 'nope', finishReason: 'stop'),
          ),
        ],
      );
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      addTearDown(controller.dispose);
      await untilPhase(controller, ChatPhase.idle);

      await controller.send('Hi');

      expect(controller.phase, ChatPhase.budgetExceeded);
      expect(controller.lastStop?.reason, TurnStopReason.budgetExceeded);
      expect(controller.lastStop?.failure, isNull);
    });

    test('providerError with a classified unavailable failure', () async {
      final fixture = ChatFixture(responses: [unavailableTurn()]);
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      addTearDown(controller.dispose);
      await untilPhase(controller, ChatPhase.idle);

      await controller.send('Hi');

      expect(controller.phase, ChatPhase.error);
      expect(controller.lastStop?.reason, TurnStopReason.providerError);
      expect(
        controller.lastStop?.failure?.kind,
        ProviderFailureKind.unavailable,
      );
      expect(controller.lastStop?.failure?.statusCode, isNull);
    });

    test('providerError without a failure carries failure null', () async {
      final fixture = ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: _ChunksThatThrowAfterFirst('Partial'),
            response: const ModelResponse(
              content: 'Partial',
              finishReason: 'stop',
            ),
          ),
        ],
      );
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      addTearDown(controller.dispose);
      await untilPhase(controller, ChatPhase.idle);

      await controller.send('Hi');

      expect(controller.lastStop?.reason, TurnStopReason.providerError);
      expect(controller.lastStop?.failure, isNull);
    });
  });

  test('limitReached exposes resetAt', () async {
    final fixture = ChatFixture(responses: [limitTurn()]);
    final controller = AgentChatController(conversation: fixture.conversation);
    addTearDown(controller.dispose);
    await untilPhase(controller, ChatPhase.idle);

    await controller.send('Hi');

    expect(controller.lastStop?.reason, TurnStopReason.limitReached);
    expect(
      controller.lastStop?.failure?.kind,
      ProviderFailureKind.limitReached,
    );
    expect(controller.lastStop?.resetAt, limitResetAt);
  });

  test(
    'relay 401 vs local sign-out are distinguishable, retry touches neither',
    () async {
      // Relay rejection: a mid-stream unauthenticated failure.
      final relay = ChatFixture(responses: [unauthenticatedTurn()]);
      final relayController = AgentChatController(
        conversation: relay.conversation,
      );
      addTearDown(relayController.dispose);
      await untilPhase(relayController, ChatPhase.idle);
      await relayController.send('Hi');

      expect(relayController.phase, ChatPhase.signedOut);
      expect(relayController.lastStop?.reason, TurnStopReason.unauthenticated);
      expect(
        relayController.lastStop?.failure?.kind,
        ProviderFailureKind.unauthenticated,
      );

      // Local sign-out: no provider failure anywhere.
      final local = ChatFixture(signedIn: false);
      final localController = AgentChatController(
        conversation: local.conversation,
      );
      addTearDown(localController.dispose);
      await untilPhase(localController, ChatPhase.signedOut);

      expect(localController.lastStop?.reason, TurnStopReason.unauthenticated);
      expect(localController.lastStop?.failure, isNull);

      // retry() is unavailable in both states and must not clobber lastStop.
      expect(relayController.canRetry, isFalse);
      await relayController.retry();
      expect(
        relayController.lastStop?.failure?.kind,
        ProviderFailureKind.unauthenticated,
      );
      await localController.retry();
      expect(localController.lastStop?.failure, isNull);
    },
  );

  test('sign-in checks without a turn overwrite a stale relay 401', () async {
    // A stale relay 401 first.
    final stale = ChatFixture(responses: [unauthenticatedTurn()]);
    final controller = AgentChatController(conversation: stale.conversation);
    addTearDown(controller.dispose);
    await untilPhase(controller, ChatPhase.idle);
    await controller.send('Hi');
    expect(controller.lastStop?.failure?.kind, isNotNull);

    // send() while signed out overwrites it with the local sign-out value.
    stale.signedIn = false;
    await controller.send('Hello again');
    expect(controller.lastStop?.reason, TurnStopReason.unauthenticated);
    expect(controller.lastStop?.failure, isNull);

    // runQuickReply does the same.
    stale.signedIn = false;
    await controller.runQuickReply(
      const QuickReply(
        id: 'q1',
        label: 'Q',
        actionName: 'lookup_status',
        arguments: {'id': '1'},
      ),
    );
    expect(controller.lastStop?.failure, isNull);

    // refreshAuth does the same.
    await controller.refreshAuth();
    expect(controller.lastStop?.reason, TurnStopReason.unauthenticated);
    expect(controller.lastStop?.failure, isNull);

    // A fresh controller whose constructor refreshAuth reports signed out
    // starts with the local sign-out value.
    final fresh = ChatFixture(signedIn: false);
    final freshController = AgentChatController(
      conversation: fresh.conversation,
    );
    addTearDown(freshController.dispose);
    await untilPhase(freshController, ChatPhase.signedOut);
    expect(freshController.lastStop?.reason, TurnStopReason.unauthenticated);
    expect(freshController.lastStop?.failure, isNull);
  });

  test(
    'lastStop is null until the first turn ends or a check reports signed out',
    () async {
      final hold = Completer<void>();
      final fixture = ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: const ['Slow'],
            gates: [hold],
            response: const ModelResponse(
              content: 'Slow',
              finishReason: 'stop',
            ),
          ),
        ],
      );
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      addTearDown(controller.dispose);
      await untilPhase(controller, ChatPhase.idle);

      expect(controller.lastStop, isNull);

      final pending = controller.send('Hi');
      await untilPhase(controller, ChatPhase.thinking);
      expect(controller.lastStop, isNull);

      hold.complete();
      await pending;
      expect(controller.lastStop?.reason, TurnStopReason.completed);
    },
  );

  test('cleared when a send, quick reply, or retry can start a turn; ignored '
      'sends leave it (budgetExceeded)', () async {
    // Cleared at send entry after a completed turn.
    final hold = Completer<void>();
    final fixture = ChatFixture(
      responses: [
        completedTurn,
        ScriptedStreamResponse(
          chunks: const ['Second'],
          gates: [hold],
          response: const ModelResponse(
            content: 'Second',
            finishReason: 'stop',
          ),
        ),
      ],
    );
    final controller = AgentChatController(conversation: fixture.conversation);
    addTearDown(controller.dispose);
    await untilPhase(controller, ChatPhase.idle);
    await controller.send('First');
    expect(controller.lastStop?.reason, TurnStopReason.completed);

    final pending = controller.send('Second');
    await untilPhase(controller, ChatPhase.thinking);
    expect(controller.lastStop, isNull);
    hold.complete();
    await pending;
    expect(controller.lastStop?.reason, TurnStopReason.completed);

    // A quick reply from idle clears it too.
    await controller.runQuickReply(
      const QuickReply(
        id: 'q1',
        label: 'Q',
        actionName: 'lookup_status',
        arguments: {'id': '1'},
      ),
    );
    expect(controller.lastStop?.reason, TurnStopReason.completed);

    // A retry that can start a turn flows through the same rules: the
    // retried turn's outcome becomes the new value.
    final failing = ChatFixture(responses: [unavailableTurn(), completedTurn]);
    final failingController = AgentChatController(
      conversation: failing.conversation,
    );
    addTearDown(failingController.dispose);
    await untilPhase(failingController, ChatPhase.idle);
    await failingController.send('Hi');
    final errorStop = failingController.lastStop;
    expect(failingController.phase, ChatPhase.error);
    expect(errorStop?.reason, TurnStopReason.providerError);
    await failingController.retry();
    expect(failingController.lastStop?.reason, TurnStopReason.completed);

    // Ignored send in budgetExceeded leaves it untouched.
    final budget = ChatFixture(
      budget: ConversationBudgetGuard(
        0,
        const Pricing(inputPerMillionTokens: 1, outputPerMillionTokens: 1),
      ),
      responses: const [
        ScriptedStreamResponse(
          chunks: ['nope'],
          response: ModelResponse(content: 'nope', finishReason: 'stop'),
        ),
      ],
    );
    final budgetController = AgentChatController(
      conversation: budget.conversation,
    );
    addTearDown(budgetController.dispose);
    await untilPhase(budgetController, ChatPhase.idle);
    await budgetController.send('Hi');
    final budgetStop = budgetController.lastStop;
    expect(budgetStop?.reason, TurnStopReason.budgetExceeded);
    await budgetController.send('ignored');
    expect(budgetController.lastStop, budgetStop);
    // refreshAuth's budgetExceeded early return changes nothing.
    await budgetController.refreshAuth();
    expect(budgetController.lastStop, budgetStop);

    // A send from the error phase is accepted: the failure value is cleared
    // while the new turn is in flight and describes that turn once it ends,
    // not the earlier error.
    final gate = Completer<void>();
    final errored = ChatFixture(
      responses: [
        unavailableTurn(),
        ScriptedStreamResponse(
          chunks: const ['Back'],
          gates: [gate],
          response: const ModelResponse(content: 'Back', finishReason: 'stop'),
        ),
      ],
    );
    final erroredController = AgentChatController(
      conversation: errored.conversation,
    );
    addTearDown(erroredController.dispose);
    await untilPhase(erroredController, ChatPhase.idle);
    await erroredController.send('Hi');
    expect(erroredController.phase, ChatPhase.error);
    expect(erroredController.lastStop?.reason, TurnStopReason.providerError);

    final inFlight = erroredController.send('Again');
    await untilPhase(erroredController, ChatPhase.thinking);
    expect(erroredController.lastStop, isNull);
    gate.complete();
    await inFlight;
    expect(erroredController.lastStop?.reason, TurnStopReason.completed);
  });

  test(
    'stop() with a turn in flight sets cancelled with failure null',
    () async {
      final hold = Completer<void>();
      final fixture = ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: const ['Late'],
            gates: [hold],
            response: const ModelResponse(
              content: 'Late',
              finishReason: 'stop',
            ),
          ),
        ],
      );
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      addTearDown(controller.dispose);
      await untilPhase(controller, ChatPhase.idle);

      final pending = controller.send('Hi');
      await untilPhase(controller, ChatPhase.thinking);
      controller.stop();
      await pending.timeout(const Duration(seconds: 2));
      hold.complete();

      expect(controller.lastStop?.reason, TurnStopReason.cancelled);
      expect(controller.lastStop?.failure, isNull);
      expect(
        controller.lastStop?.failure?.kind,
        isNot(ProviderFailureKind.unavailable),
      );
    },
  );

  test(
    'stop() and detach() with no active turn leave lastStop unchanged',
    () async {
      final fixture = ChatFixture(responses: const [completedTurn]);
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      addTearDown(controller.dispose);
      await untilPhase(controller, ChatPhase.idle);
      await controller.send('Hi');
      final stop = controller.lastStop;
      expect(stop, isNotNull);

      controller.stop();
      expect(controller.lastStop, stop);

      controller.detach();
      await pumpEventQueue();
      expect(controller.lastStop, stop);

      // Attached view detaching with no turn running: the scheduled stop() has
      // nothing to cancel and must not touch lastStop.
      controller.attach();
      controller.detach();
      await pumpEventQueue();
      expect(controller.lastStop, stop);
    },
  );

  test('quick reply sets lastStop from TurnFinished; sync throw maps to '
      'providerError', () async {
    final fixture = ChatFixture();
    final controller = AgentChatController(conversation: fixture.conversation);
    addTearDown(controller.dispose);
    await untilPhase(controller, ChatPhase.idle);

    await controller.runQuickReply(
      const QuickReply(
        id: 'q1',
        label: 'Look up',
        actionName: 'lookup_status',
        arguments: {'id': '1'},
      ),
    );
    expect(controller.lastStop?.reason, TurnStopReason.completed);
    expect(controller.lastStop?.failure, isNull);

    // A quick reply while the conversation itself is mid-run (outside the
    // controller's knowledge): runActionStream throws synchronously and
    // maps to providerError.
    final hold = Completer<void>();
    final busy = ChatFixture(
      responses: [
        ScriptedStreamResponse(
          chunks: const ['Busy'],
          gates: [hold],
          response: const ModelResponse(content: 'Busy', finishReason: 'stop'),
        ),
      ],
    );
    final busyController = AgentChatController(conversation: busy.conversation);
    addTearDown(busyController.dispose);
    await untilPhase(busyController, ChatPhase.idle);
    final rawRun = busy.conversation
        .sendStream('Hi', cancellation: TurnCancellation())
        .listen((_) {}, onError: (_) {});
    await pumpEventQueue();

    await busyController.runQuickReply(
      const QuickReply(
        id: 'q2',
        label: 'Q',
        actionName: 'lookup_status',
        arguments: {'id': '1'},
      ),
    );
    expect(busyController.lastStop?.reason, TurnStopReason.providerError);
    expect(busyController.lastStop?.failure, isNull);

    await rawRun.cancel();
    hold.complete();
  });

  test('one notification per change shared with the phase change; none on '
      'equal values; none after dispose', () async {
    final fixture = ChatFixture(responses: const [completedTurn]);
    final controller = AgentChatController(conversation: fixture.conversation);
    var disposed = false;
    addTearDown(() {
      if (!disposed) controller.dispose();
    });
    await untilPhase(controller, ChatPhase.idle);

    // Every notification observes a consistent pair: when the phase lands on
    // idle for a completed turn, lastStop is already set in that same
    // notification.
    final observed = <(ChatPhase, ChatStopDetails?)>[];
    controller.addListener(() {
      observed.add((controller.phase, controller.lastStop));
    });

    await controller.send('Hi');
    expect(observed, isNotEmpty);
    expect(observed.last.$1, ChatPhase.idle);
    expect(observed.last.$2?.reason, TurnStopReason.completed);

    // Equal values: repeating a local sign-out twice notifies only once.
    fixture.signedIn = false;
    var notifications = 0;
    controller.addListener(() => notifications++);
    await controller.refreshAuth();
    final afterFirst = notifications;
    expect(afterFirst, greaterThan(0));
    await controller.refreshAuth();
    expect(notifications, afterFirst);

    // No notification after dispose.
    notifications = 0;
    disposed = true;
    controller.dispose();
    await controller.refreshAuth();
    await pumpEventQueue();
    expect(notifications, 0);
  });

  group('quick-reply stop and failure own lastStop', () {
    test(
      'stop() during a confirmation-gated quick reply ends cancelled',
      () async {
        final fixture = ChatFixture();
        final controller = AgentChatController(
          conversation: fixture.conversation,
        );
        addTearDown(controller.dispose);
        await untilPhase(controller, ChatPhase.idle);

        final pending = controller.runQuickReply(
          const QuickReply(
            id: 'q1',
            label: 'Submit',
            actionName: 'submit_request',
            arguments: {'id': '1', 'note': 'n'},
          ),
        );
        await untilPhase(controller, ChatPhase.awaitingConfirmation);
        controller.stop();
        await pending;

        expect(controller.lastStop?.reason, TurnStopReason.cancelled);
        expect(controller.lastStop?.failure, isNull);
        expect(fixture.submitExecutions, isEmpty);
      },
    );

    test('stop() during a running quick-reply action ends cancelled', () async {
      final gate = Completer<void>();
      final conversation = AgentConversation(
        provider: ScriptedStreamingProvider(const []),
        tools: AgentToolRegistry()
          ..add(
            AgentTool(
              name: 'slow_action',
              description: 'Runs slowly.',
              params: [ParamSpec.string('id', 'Item id.')],
              handler: (args, _) async {
                await gate.future;
                return {'ok': true};
              },
            ),
          ),
        isAuthenticated: () async => true,
      );
      final controller = AgentChatController(conversation: conversation);
      addTearDown(controller.dispose);
      await untilPhase(controller, ChatPhase.idle);

      final pending = controller.runQuickReply(
        const QuickReply(
          id: 'q1',
          label: 'Slow',
          actionName: 'slow_action',
          arguments: {'id': '1'},
        ),
      );
      await untilPhase(controller, ChatPhase.runningAction);
      controller.stop();
      gate.complete();
      await pending;

      expect(controller.lastStop?.reason, TurnStopReason.cancelled);
      expect(controller.lastStop?.failure, isNull);
    });

    test(
      'a failed quick reply reports providerError, never (completed, null)',
      () async {
        // Unknown action.
        final fixture = ChatFixture();
        final controller = AgentChatController(
          conversation: fixture.conversation,
        );
        addTearDown(controller.dispose);
        await untilPhase(controller, ChatPhase.idle);

        await controller.runQuickReply(
          const QuickReply(id: 'q1', label: 'Q', actionName: 'missing'),
        );
        expect(controller.phase, ChatPhase.error);
        expect(controller.lastStop?.reason, TurnStopReason.providerError);
        expect(controller.lastStop?.failure, isNull);
        expect(controller.canRetry, isFalse);

        // Invalid arguments (note missing), on a fresh controller so the
        // assertion cannot pass on the unknown-action case's leftover value.
        final invalid = ChatFixture();
        final invalidController = AgentChatController(
          conversation: invalid.conversation,
        );
        addTearDown(invalidController.dispose);
        await untilPhase(invalidController, ChatPhase.idle);
        await invalidController.runQuickReply(
          const QuickReply(
            id: 'q2',
            label: 'Q',
            actionName: 'submit_request',
            arguments: {'id': '1'},
          ),
        );
        expect(invalidController.phase, ChatPhase.error);
        expect(
          invalidController.lastStop?.reason,
          TurnStopReason.providerError,
        );
        expect(invalidController.lastStop?.failure, isNull);

        // Handler failure.
        final failing = AgentConversation(
          provider: ScriptedStreamingProvider(const []),
          tools: AgentToolRegistry()
            ..add(
              AgentTool(
                name: 'boom',
                description: 'Always fails.',
                params: const [],
                handler: (args, _) => throw StateError('disk full'),
              ),
            ),
          isAuthenticated: () async => true,
        );
        final failingController = AgentChatController(conversation: failing);
        addTearDown(failingController.dispose);
        await untilPhase(failingController, ChatPhase.idle);
        await failingController.runQuickReply(
          const QuickReply(id: 'q1', label: 'Boom', actionName: 'boom'),
        );
        expect(failingController.phase, ChatPhase.error);
        expect(
          failingController.lastStop?.reason,
          TurnStopReason.providerError,
        );
        expect(failingController.lastStop?.failure, isNull);
      },
    );

    test(
      'a quick reply signed out inside the core ends in the signedOut phase',
      () async {
        // The controller's own check passes, then the conversation's check
        // inside the run reports signed out (a sign-out raced the reply).
        var checks = 0;
        final fixture = ChatFixture();
        final raced = AgentConversation(
          provider: fixture.provider,
          tools: AgentToolRegistry()
            ..add(
              AgentTool(
                name: 'lookup_status',
                description: 'Look up the status of one item.',
                params: [ParamSpec.string('id', 'Item id.')],
                handler: (args, _) => {'id': args['id'], 'status': 'ready'},
              ),
            ),
          isAuthenticated: () async => ++checks <= 2,
        );
        final controller = AgentChatController(conversation: raced);
        addTearDown(controller.dispose);
        await untilPhase(controller, ChatPhase.idle);
        expect(checks, 1); // the constructor's refreshAuth

        await controller.runQuickReply(
          const QuickReply(
            id: 'q1',
            label: 'Look up',
            actionName: 'lookup_status',
            arguments: {'id': '1'},
          ),
        );

        expect(controller.phase, ChatPhase.signedOut);
        expect(controller.lastStop?.reason, TurnStopReason.unauthenticated);
        expect(controller.lastStop?.failure, isNull);
        expect(controller.canRetry, isFalse);
      },
    );
  });

  test('retry clears lastStop at start and notifies exactly once', () async {
    final hold = Completer<void>();
    final fixture = ChatFixture(
      responses: [
        unavailableTurn(),
        ScriptedStreamResponse(
          chunks: const ['Again'],
          gates: [hold],
          response: const ModelResponse(content: 'Again', finishReason: 'stop'),
        ),
      ],
    );
    final controller = AgentChatController(conversation: fixture.conversation);
    addTearDown(controller.dispose);
    await untilPhase(controller, ChatPhase.idle);
    await controller.send('Hi');
    expect(controller.phase, ChatPhase.error);
    expect(controller.lastStop?.reason, TurnStopReason.providerError);

    var notifications = 0;
    controller.addListener(() => notifications++);
    final pending = controller.retry();
    // The retry turn is in flight with lastStop cleared, and the start was
    // covered by exactly one notification (entries, lastStop, and phase).
    expect(controller.lastStop, isNull);
    expect(notifications, 1);

    hold.complete();
    await pending;
    expect(controller.lastStop?.reason, TurnStopReason.completed);
  });

  test('phase transitions unchanged per reason', () async {
    // Relay 401 signs the controller out.
    final relay = ChatFixture(responses: [unauthenticatedTurn()]);
    final relayController = AgentChatController(
      conversation: relay.conversation,
    );
    addTearDown(relayController.dispose);
    await untilPhase(relayController, ChatPhase.idle);
    await relayController.send('Hi');
    expect(relayController.phase, ChatPhase.signedOut);

    // Local sign-out also lands on signedOut.
    final local = ChatFixture(signedIn: false);
    final localController = AgentChatController(
      conversation: local.conversation,
    );
    addTearDown(localController.dispose);
    await untilPhase(localController, ChatPhase.signedOut);
    expect(localController.phase, ChatPhase.signedOut);

    // limitReached lands on error and is not retryable: a retry could only
    // hit the same limit again.
    final limit = ChatFixture(responses: [limitTurn()]);
    final limitController = AgentChatController(
      conversation: limit.conversation,
    );
    addTearDown(limitController.dispose);
    await untilPhase(limitController, ChatPhase.idle);
    await limitController.send('Hi');
    expect(limitController.phase, ChatPhase.error);
    expect(limitController.canRetry, isFalse);
  });
}

Future<void> untilPhase(AgentChatController controller, ChatPhase phase) async {
  for (var i = 0; i < 30 && controller.phase != phase; i++) {
    await pumpEventQueue();
  }
  expect(controller.phase, phase);
}

class _ChunksThatThrowAfterFirst with ListMixin<String> {
  _ChunksThatThrowAfterFirst(this.opening);

  final String opening;

  @override
  int get length => 2;

  @override
  set length(int newLength) => throw UnsupportedError('fixed');

  @override
  String operator [](int index) {
    if (index == 0) return opening;
    throw StateError('provider down');
  }

  @override
  void operator []=(int index, String value) => throw UnsupportedError('fixed');
}
