import 'dart:async';

// Risk is declared in shikkit_annotations and is not exported by
// shikkit_core. This package does not depend on annotations directly.
// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const lookup = QuickReply(
    id: 'lookup',
    label: 'Look up',
    actionName: 'lookup_status',
    arguments: {'id': '42'},
  );
  const submit = QuickReply(
    id: 'submit',
    label: 'Submit',
    actionName: 'submit_request',
    arguments: {'id': 'abc123', 'note': 'hello'},
  );

  group('runQuickReply', () {
    test(
      'runs preset values and shows an action with no provider request',
      () async {
        final fixture = ChatFixture();
        final controller = AgentChatController(
          conversation: fixture.conversation,
        );
        addTearDown(controller.dispose);
        await untilPhase(controller, ChatPhase.idle);
        final phases = <ChatPhase>[];
        controller.addListener(() => phases.add(controller.phase));

        await controller.runQuickReply(lookup);

        expect(fixture.provider.requests, isEmpty);
        final action = controller.entries.whereType<ActionEntry>().single;
        expect(action.actionName, 'lookup_status');
        expect(action.arguments, {'id': '42'});
        expect(action.status, ActionEntryStatus.succeeded);
        expect(action.result, {'id': '42', 'status': 'ready'});
        expect(phases, contains(ChatPhase.runningAction));
        expect(controller.phase, ChatPhase.idle);
        expect(controller.entries.whereType<UserMessageEntry>(), isEmpty);
      },
    );

    test('a confirmation-required reply waits and honors the gate', () async {
      final fixture = ChatFixture();
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      addTearDown(controller.dispose);
      await untilPhase(controller, ChatPhase.idle);
      final phases = <ChatPhase>[];
      controller.addListener(() => phases.add(controller.phase));

      final pending = controller.runQuickReply(submit);
      await untilPhase(controller, ChatPhase.awaitingConfirmation);

      final entry = _pending(controller);
      expect(controller.entries.whereType<ConfirmationEntry>(), hasLength(1));
      expect(entry.status, ConfirmationStatus.pending);
      expect(entry.request.actionName, 'submit_request');
      expect(entry.request.arguments, {'id': 'abc123', 'note': 'hello'});
      expect(fixture.submitExecutions, isEmpty);
      expect(fixture.provider.requests, isEmpty);
      expect(controller.entries.whereType<ActionEntry>(), isEmpty);

      controller.runQuickReply(lookup);
      await _flushEvents();
      expect(controller.entries.whereType<ConfirmationEntry>(), hasLength(1));
      expect(fixture.submitExecutions, isEmpty);

      controller.resolveConfirmation(entry.id, approve: true);
      controller.resolveConfirmation(entry.id, approve: true);
      await pending.timeout(const Duration(seconds: 2));

      expect(fixture.submitExecutions, [
        {'id': 'abc123', 'note': 'hello'},
      ]);
      expect(entry.status, ConfirmationStatus.approved);
      expect(entry.action, isNotNull);
      expect(
        entry.action,
        same(controller.entries.whereType<ActionEntry>().single),
      );
      expect(entry.action!.status, ActionEntryStatus.succeeded);
      expect(phases, contains(ChatPhase.awaitingConfirmation));
      expect(phases, contains(ChatPhase.runningAction));
      expect(controller.phase, ChatPhase.idle);
    });

    test('reject marks the card rejected and never runs the handler', () async {
      final fixture = ChatFixture();
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      addTearDown(controller.dispose);
      await untilPhase(controller, ChatPhase.idle);

      final pending = controller.runQuickReply(submit);
      await untilPhase(controller, ChatPhase.awaitingConfirmation);
      final entry = _pending(controller);

      controller.resolveConfirmation(entry.id, approve: false);
      await pending.timeout(const Duration(seconds: 2));

      expect(entry.status, ConfirmationStatus.rejected);
      expect(entry.action, isNull);
      expect(fixture.submitExecutions, isEmpty);
      expect(controller.phase, ChatPhase.idle);
    });

    test('resolving an already-terminal entry is ignored', () async {
      final fixture = ChatFixture();
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      addTearDown(controller.dispose);
      await untilPhase(controller, ChatPhase.idle);

      final pending = controller.runQuickReply(submit);
      await untilPhase(controller, ChatPhase.awaitingConfirmation);
      final entry = _pending(controller);
      controller.resolveConfirmation(entry.id, approve: false);
      await pending.timeout(const Duration(seconds: 2));

      final phase = controller.phase;
      final entries = controller.entries.length;
      controller.resolveConfirmation(entry.id, approve: true);
      await _flushEvents();

      expect(entry.status, ConfirmationStatus.rejected);
      expect(fixture.submitExecutions, isEmpty);
      expect(controller.phase, phase);
      expect(controller.entries, hasLength(entries));
    });

    test(
      'stop rejects a pending quick reply before the handler runs',
      () async {
        final fixture = ChatFixture();
        final controller = AgentChatController(
          conversation: fixture.conversation,
        );
        addTearDown(controller.dispose);
        await untilPhase(controller, ChatPhase.idle);

        final pending = controller.runQuickReply(submit);
        await untilPhase(controller, ChatPhase.awaitingConfirmation);
        final entry = _pending(controller);

        controller.stop();
        await pending.timeout(const Duration(seconds: 2));

        expect(entry.status, ConfirmationStatus.notApproved);
        expect(fixture.submitExecutions, isEmpty);
        expect(controller.phase, ChatPhase.idle);
      },
    );

    test('failures show the same error notice as other failures', () async {
      final provider = ScriptedStreamingProvider(const []);
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry()
          ..add(
            AgentTool(
              name: 'lookup_status',
              description: 'Look up the status of one item.',
              params: [ParamSpec.string('id', 'Item id.')],
              risk: Risk.read,
              handler: (args, _) => throw StateError('disk full'),
            ),
          ),
        isAuthenticated: () => true,
      );
      final controller = AgentChatController(conversation: conversation);
      addTearDown(controller.dispose);
      await untilPhase(controller, ChatPhase.idle);

      await controller.runQuickReply(lookup);

      expect(provider.requests, isEmpty);
      expect(_noticeKinds(controller), contains(NoticeKind.error));
      expect(controller.phase, ChatPhase.error);
      final action = controller.entries.whereType<ActionEntry>().single;
      expect(action.status, ActionEntryStatus.failed);
    });

    test(
      'invalid arguments show a generic failure and report the validation text',
      () async {
        final diagnostics = <Object>[];
        final fixture = ChatFixture();
        final controller = AgentChatController(
          conversation: fixture.conversation,
          onDiagnostic: (error, stackTrace) => diagnostics.add(error),
        );
        addTearDown(controller.dispose);
        await untilPhase(controller, ChatPhase.idle);

        await controller.runQuickReply(
          const QuickReply(
            id: 'bad',
            label: 'Bad lookup',
            actionName: 'lookup_status',
            arguments: {},
          ),
        );

        expect(fixture.provider.requests, isEmpty);
        expect(_noticeKinds(controller), [NoticeKind.error]);
        expect(controller.phase, ChatPhase.error);
        expect(controller.entries.whereType<ActionEntry>(), isEmpty);
        expect(diagnostics, hasLength(1));
        expect(
          diagnostics.single,
          contains("Missing required parameter 'id'."),
        );
        expect(controller.entries.whereType<AssistantMessageEntry>(), isEmpty);
      },
    );

    test('the next send includes the quick-reply call and result', () async {
      final fixture = ChatFixture(
        responses: const [
          ScriptedStreamResponse(
            chunks: ['Noted'],
            response: ModelResponse(content: 'Noted', finishReason: 'stop'),
          ),
        ],
      );
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      addTearDown(controller.dispose);
      await untilPhase(controller, ChatPhase.idle);

      await controller.runQuickReply(lookup);
      expect(fixture.provider.requests, isEmpty);

      await controller.send('What happened?');

      final history = fixture.provider.requests.single.history;
      expect(history[0].role, MessageRole.assistant);
      expect(history[0].toolCalls!.single.name, 'lookup_status');
      expect(history[1].role, MessageRole.tool);
      expect(history[1].toolCallId, history[0].toolCalls!.single.id);
      expect(history[1].content, contains('ready'));
      expect(history[2].role, MessageRole.user);
      expect(history[2].content, 'What happened?');
    });

    test('runQuickReply is ignored while a turn is busy', () async {
      final hold = Completer<void>();
      final fixture = ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: ['Hi'],
            gates: [hold],
            response: const ModelResponse(content: 'Hi', finishReason: 'stop'),
          ),
        ],
      );
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      addTearDown(controller.dispose);
      await untilPhase(controller, ChatPhase.idle);

      final pending = controller.send('Hello');
      await untilPhase(controller, ChatPhase.thinking);
      final entries = controller.entries.length;

      await controller.runQuickReply(lookup);
      expect(controller.entries.whereType<ActionEntry>(), isEmpty);
      expect(controller.entries, hasLength(entries));
      expect(controller.phase, ChatPhase.thinking);

      hold.complete();
      await pending.timeout(const Duration(seconds: 2));
    });

    test('a quick reply still runs when the budget is exceeded', () async {
      final fixture = ChatFixture(
        budget: _AllowOnce(),
        responses: const [
          ScriptedStreamResponse(
            chunks: ['Saved'],
            response: ModelResponse(content: 'Saved', finishReason: 'stop'),
          ),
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

      await controller.send('First');
      await controller.send('Second');
      expect(controller.phase, ChatPhase.budgetExceeded);
      final requests = fixture.provider.requests.length;

      await controller.runQuickReply(lookup);

      expect(controller.phase, ChatPhase.budgetExceeded);
      expect(fixture.provider.requests, hasLength(requests));
      expect(
        controller.entries.whereType<ActionEntry>().single.status,
        ActionEntryStatus.succeeded,
      );
    });

    test('a failed quick reply in budgetExceeded keeps the phase, retry off, '
        'and one error notice', () async {
      final fixture = ChatFixture(
        budget: _AllowOnce(),
        responses: const [
          ScriptedStreamResponse(
            chunks: ['Saved'],
            response: ModelResponse(content: 'Saved', finishReason: 'stop'),
          ),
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

      await controller.send('First');
      await controller.send('Second');
      expect(controller.phase, ChatPhase.budgetExceeded);

      await controller.runQuickReply(
        const QuickReply(id: 'missing', label: 'Missing', actionName: 'nope'),
      );

      // The trailing TurnFinished(providerError) must not _failProvider:
      // the budgetExceeded phase stays, retry stays off, and the notice
      // the action failure added is the only one.
      expect(controller.phase, ChatPhase.budgetExceeded);
      expect(controller.canRetry, isFalse);
      expect(
        _noticeKinds(controller).where((kind) => kind == NoticeKind.error),
        hasLength(1),
      );
      expect(controller.lastStop?.reason, TurnStopReason.providerError);
    });
  });
}

ConfirmationEntry _pending(AgentChatController controller) {
  return controller.entries.whereType<ConfirmationEntry>().singleWhere(
    (entry) => entry.status == ConfirmationStatus.pending,
  );
}

List<NoticeKind> _noticeKinds(AgentChatController controller) {
  return [
    for (final entry in controller.entries)
      if (entry is NoticeEntry) entry.kind,
  ];
}

Future<void> untilPhase(AgentChatController controller, ChatPhase phase) async {
  await _until(() => controller.phase == phase);
  expect(controller.phase, phase);
}

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 40 && !done(); i++) {
    await _flushEvents();
  }
  expect(done(), isTrue);
}

/// Widget tests run under fake async, where [pumpEventQueue]'s zero-duration
/// timers never fire. Pump the test binding there; plain tests keep the queue.
Future<void> _flushEvents() async {
  final binding = WidgetsBinding.instance;
  if (binding is TestWidgetsFlutterBinding && binding.inTest) {
    await binding.pump(Duration.zero);
    return;
  }
  await pumpEventQueue();
}

class _AllowOnce implements BudgetGuard {
  var _checks = 0;

  @override
  bool check(double projectedCostUsd) {
    _checks += 1;
    return _checks == 1;
  }

  @override
  void record(UsageReport usage) {}

  @override
  double get spentUsd => 0;
}
