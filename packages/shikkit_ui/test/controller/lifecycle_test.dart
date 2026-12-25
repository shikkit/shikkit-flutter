import 'dart:async';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/fake_conversation_store.dart';
import '../support/fake_relay.dart';

void main() {
  test(
    'dispose cancels the run and later events never mutate entries',
    () async {
      final hold = Completer<void>();
      final fixture = ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: ['Partial', ' more'],
            gates: [null, hold],
            response: const ModelResponse(
              content: 'Partial more',
              finishReason: 'stop',
            ),
          ),
        ],
      );
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      final pending = controller.send('Hi');
      await untilPhase(controller, ChatPhase.responding);
      final reply = controller.entries
          .whereType<AssistantMessageEntry>()
          .single;
      expect(reply.text, 'Partial');

      controller.dispose();
      await pumpEventQueue();

      expect(fixture.provider.aborted, isTrue);
      expect(reply.status, AssistantMessageStatus.stopped);
      final text = reply.text;
      final status = reply.status;
      var mutations = 0;
      reply.addListener(() => mutations++);

      hold.complete();
      await pumpEventQueue();

      expect(mutations, 0);
      expect(reply.text, text);
      expect(reply.status, status);
      expect(reply.text, 'Partial');
      await pending.timeout(const Duration(seconds: 2));
    },
  );

  testWidgets('detaching one of two views does not cancel', (tester) async {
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
    final controller = AgentChatController(conversation: fixture.conversation);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            Expanded(child: AgentChatView(controller: controller)),
            Expanded(child: AgentChatView(controller: controller)),
          ],
        ),
      ),
    );
    final pending = controller.send('Hello');
    await untilPhase(controller, ChatPhase.thinking);

    await tester.pumpWidget(
      MaterialApp(home: AgentChatView(controller: controller)),
    );
    await tester.pump();

    expect(controller.phase, ChatPhase.thinking);
    expect(fixture.provider.aborted, isFalse);

    hold.complete();
    await pending.timeout(const Duration(seconds: 2));
    expect(controller.phase, ChatPhase.idle);
    expect(
      controller.entries.whereType<AssistantMessageEntry>().single.status,
      AssistantMessageStatus.complete,
    );
  });

  testWidgets('detaching the last view cancels like stop after a microtask', (
    tester,
  ) async {
    final hold = Completer<void>();
    final fixture = ChatFixture(
      responses: [
        ScriptedStreamResponse(
          chunks: ['Partial', ' more'],
          gates: [null, hold],
          response: const ModelResponse(
            content: 'Partial more',
            finishReason: 'stop',
          ),
        ),
      ],
    );
    final controller = AgentChatController(conversation: fixture.conversation);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(home: AgentChatView(controller: controller)),
    );
    final pending = controller.send('Hello');
    await untilPhase(controller, ChatPhase.responding);
    final reply = controller.entries.whereType<AssistantMessageEntry>().single;
    expect(reply.text, 'Partial');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    expect(controller.phase, ChatPhase.idle);
    expect(reply.text, 'Partial');
    expect(reply.status, AssistantMessageStatus.stopped);
    expect(controller.canStop, isFalse);
    expect(fixture.provider.aborted, isTrue);
    hold.complete();
    await pending.timeout(const Duration(seconds: 2));
  });

  testWidgets('reparenting within the same frame does not cancel', (
    tester,
  ) async {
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
    final controller = AgentChatController(conversation: fixture.conversation);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(home: AgentChatView(controller: controller)),
    );
    final pending = controller.send('Hello');
    await untilPhase(controller, ChatPhase.thinking);

    await tester.pumpWidget(
      MaterialApp(
        home: ColoredBox(
          color: const Color(0xFFFFFFFF),
          child: AgentChatView(controller: controller),
        ),
      ),
    );
    await tester.pump();

    expect(controller.phase, ChatPhase.thinking);
    expect(fixture.provider.aborted, isFalse);

    hold.complete();
    await pending.timeout(const Duration(seconds: 2));
    expect(controller.phase, ChatPhase.idle);
  });

  testWidgets('a running action is allowed to finish after detach', (
    tester,
  ) async {
    final fixture = ChatFixture(
      responses: const [
        ScriptedStreamResponse(
          response: ModelResponse(
            toolCalls: [
              ToolCall(
                id: 'call-1',
                name: 'lookup_status',
                argumentsJson: '{"id":"9"}',
              ),
            ],
            finishReason: 'tool_calls',
          ),
        ),
        ScriptedStreamResponse(
          chunks: ['should not run'],
          response: ModelResponse(
            content: 'should not run',
            finishReason: 'stop',
          ),
        ),
      ],
    );
    final controller = AgentChatController(conversation: fixture.conversation);
    addTearDown(controller.dispose);
    var detached = false;
    controller.addListener(() {
      if (!detached && controller.phase == ChatPhase.runningAction) {
        detached = true;
        controller.detach();
      }
    });

    await tester.pumpWidget(
      MaterialApp(home: AgentChatView(controller: controller)),
    );
    await controller.send('Look up 9').timeout(const Duration(seconds: 2));

    expect(detached, isTrue);
    final action = controller.entries.whereType<ActionEntry>().single;
    expect(action.status, ActionEntryStatus.succeeded);
    expect(action.actionName, 'lookup_status');
    expect(fixture.provider.requests, hasLength(1));
    expect(
      controller.entries.whereType<AssistantMessageEntry>().map(
        (entry) => entry.text,
      ),
      isNot(contains('should not run')),
    );
  });

  // CR-0037 (US4): a new chat and the sign-out call end the reports of the
  // chat before, because the user may have changed. Nothing of that chat is
  // posted from then on; the actions themselves end as before.
  group('activity reports of a chat that is left', () {
    /// An action whose handler waits for [release] before it answers.
    AgentTool slowTool(
      Completer<void> started,
      Completer<void> release, {
      void Function()? onRun,
    }) {
      return AgentTool(
        name: 'slow',
        description: 'Takes its time.',
        params: const [],
        handler: (args, _) {
          onRun?.call();
          if (!started.isCompleted) started.complete();
          return release.future.then((_) => {'done': true});
        },
      );
    }

    const slowReply = QuickReply(id: 'slow', label: 'Slow', actionName: 'slow');

    /// A relay whose first sign-in call waits for [gate].
    FakeRelay gatedRelay(Completer<void> gate, {List<Object> chat = const []}) {
      var signIns = 0;
      return FakeRelay(chat: chat)
        ..signIn = () async {
          if (++signIns == 1) await gate.future;
          return 'user-token';
        };
    }

    test(
      'a new chat drops the reports that wait, and the new chat is reported',
      () async {
        final gate = Completer<void>();
        final relay = gatedRelay(gate);
        final conversation = relayConversation(relay);
        final controller = AgentChatController(conversation: conversation);
        addTearDown(controller.dispose);

        // Two runs end; their report waits for its sign-in call.
        await controller.runQuickReply(lookupReply);
        await controller.runQuickReply(lookupReply);
        await pumpEventQueue();
        expect(relay.reports, isEmpty);
        final oldId = conversation.conversationId;

        await controller.startNewChat();
        gate.complete();
        await pumpEventQueue();

        // The report whose sign-in had not arrived was not sent.
        expect(relay.reports, isEmpty);

        // The new chat is reported, under its own id.
        await controller.runQuickReply(lookupReply);
        await pumpEventQueue();
        expect(relay.types, ['action', 'turn']);
        expect(conversation.conversationId, isNot(oldId));
        expect(relay.conversationIds, {conversation.conversationId});
      },
    );

    test('a run that is still ending when a new chat starts reports nothing '
        'afterwards', () async {
      final hold = Completer<void>();
      final relay = FakeRelay(
        chat: [() => hold.future.then((_) => relayText('Too late'))],
      );
      final conversation = relayConversation(relay);
      final controller = AgentChatController(conversation: conversation);
      addTearDown(controller.dispose);

      final sending = controller.send('Hi');
      await untilPhase(controller, ChatPhase.thinking);
      final newChat = controller.startNewChat();
      hold.complete();
      await sending;
      await newChat;
      await pumpEventQueue();

      // The cancelled run ended after the new chat began, and said
      // nothing to the relay.
      expect(controller.phase, ChatPhase.idle);
      expect(relay.reports, isEmpty);

      // The new chat is reported.
      await controller.runQuickReply(lookupReply);
      await pumpEventQueue();
      expect(relay.types, ['action', 'turn']);
      expect(relay.conversationIds, {conversation.conversationId});
    });

    test('an action still running at a new chat finishes normally, reaches the '
        'app and is never posted', () async {
      final started = Completer<void>();
      final release = Completer<void>();
      var ran = 0;
      final outcomes = <ActionOutcome>[];
      final relay = FakeRelay(
        chat: [relayCall('call_1', 'slow'), relayText('Done.')],
      );
      final conversation = relayConversation(
        relay,
        tools: [slowTool(started, release, onRun: () => ran++)],
      );
      final controller = AgentChatController(
        conversation: conversation,
        onActionCompleted: outcomes.add,
      );
      addTearDown(controller.dispose);

      final sending = controller.send('Go');
      await started.future;
      expect(controller.phase, ChatPhase.runningAction);

      final newChat = controller.startNewChat();
      release.complete();
      await sending;
      await newChat;
      await pumpEventQueue();

      // The action ran to its end as before, and the app heard of it.
      expect(ran, 1);
      expect(outcomes, hasLength(1));
      expect(outcomes.single.status, ActionStatus.succeeded);
      expect(outcomes.single.result, {'done': true});
      expect(relay.reports, isEmpty);

      // The chat goes on, and the new chat is reported.
      expect(controller.phase, ChatPhase.idle);
      await controller.runQuickReply(slowReply);
      await pumpEventQueue();
      expect(ran, 2);
      expect(relay.types, ['action', 'turn']);
      expect(relay.conversationIds, {conversation.conversationId});
    });

    test('an action still running at the sign-out call finishes normally, '
        'reaches the app and is never posted', () async {
      final started = Completer<void>();
      final release = Completer<void>();
      var ran = 0;
      final outcomes = <ActionOutcome>[];
      final relay = FakeRelay(
        chat: [relayCall('call_1', 'slow'), relayText('Done.')],
      );
      final conversation = relayConversation(
        relay,
        tools: [slowTool(started, release, onRun: () => ran++)],
      );
      final controller = AgentChatController(
        conversation: conversation,
        onActionCompleted: outcomes.add,
      );
      addTearDown(controller.dispose);

      final sending = controller.send('Go');
      await started.future;
      expect(controller.phase, ChatPhase.runningAction);

      // The user signs out while the action runs, and the next visit
      // starts on the same conversation: its chat waits for the action.
      await controller.forgetConversation();
      final next = AgentChatController(
        conversation: conversation,
        persistence: ChatPersistence(
          store: FakeConversationStore(),
          key: 'u1',
          mode: ConversationRestore.resume,
        ),
      );
      addTearDown(next.dispose);
      release.complete();
      await sending;
      await pumpEventQueue();

      // The action ran to its end as before, and the app heard of it.
      expect(ran, 1);
      expect(outcomes, hasLength(1));
      expect(outcomes.single.actionName, 'slow');
      expect(outcomes.single.status, ActionStatus.succeeded);
      expect(outcomes.single.result, {'done': true});
      expect(relay.reports, isEmpty);

      // The chat of the next visit is reported, and only it.
      expect(next.phase, ChatPhase.idle);
      await next.runQuickReply(slowReply);
      await pumpEventQueue();
      expect(ran, 2);
      expect(relay.types, ['action', 'turn']);
      expect(relay.conversationIds, {conversation.conversationId});
    });

    test('an action still running at the sign-out call is never posted, also '
        'while the sign-in call of a report is pending', () async {
      final gate = Completer<void>();
      final started = Completer<void>();
      final release = Completer<void>();
      final outcomes = <ActionOutcome>[];
      final relay = gatedRelay(gate);
      final conversation = relayConversation(
        relay,
        tools: [lookupStatusTool(), slowTool(started, release)],
      );
      final controller = AgentChatController(
        conversation: conversation,
        onActionCompleted: outcomes.add,
      );
      addTearDown(controller.dispose);

      // A report of an earlier run waits for its sign-in call.
      await controller.runQuickReply(lookupReply);
      await pumpEventQueue();
      // And an action is running.
      final running = controller.runQuickReply(slowReply);
      await started.future;
      expect(relay.reports, isEmpty);

      await controller.forgetConversation();
      gate.complete();
      await pumpEventQueue();
      release.complete();
      await running;
      await pumpEventQueue();

      // Neither the waiting report nor the action was posted, while the
      // action itself ended as before.
      expect(outcomes, hasLength(2));
      final slow = outcomes.last;
      expect(slow.actionName, 'slow');
      expect(slow.status, ActionStatus.succeeded);
      expect(relay.reports, isEmpty);

      // Nothing goes out until the next new chat.
      await controller.runQuickReply(lookupReply);
      await pumpEventQueue();
      expect(relay.reports, isEmpty);

      await controller.startNewChat();
      await controller.runQuickReply(lookupReply);
      await pumpEventQueue();
      expect(relay.types, ['action', 'turn']);
    });

    test('the sign-out call ends the reports without persistence, and after '
        'dispose', () async {
      for (final disposed in [false, true]) {
        final gate = Completer<void>();
        final relay = gatedRelay(gate);
        final controller = AgentChatController(
          conversation: relayConversation(relay),
        );
        await controller.runQuickReply(lookupReply);
        await pumpEventQueue();
        expect(relay.reports, isEmpty);

        if (disposed) controller.dispose();
        await controller.forgetConversation();
        gate.complete();
        await pumpEventQueue();

        expect(relay.reports, isEmpty, reason: 'disposed=$disposed');
        if (!disposed) controller.dispose();
      }
    });

    test(
      'a new chat asked of a disposed controller ends the reports',
      () async {
        final gate = Completer<void>();
        final relay = gatedRelay(gate);
        final controller = AgentChatController(
          conversation: relayConversation(relay),
        );
        await controller.runQuickReply(lookupReply);
        await pumpEventQueue();

        controller.dispose();
        await controller.startNewChat();
        gate.complete();
        await pumpEventQueue();

        expect(relay.reports, isEmpty);
      },
    );

    test('dispose alone does not end the reports', () async {
      // A report waiting for its sign-in call goes out.
      final gate = Completer<void>();
      final relay = gatedRelay(gate);
      final controller = AgentChatController(
        conversation: relayConversation(relay),
      );
      await controller.runQuickReply(lookupReply);
      await pumpEventQueue();
      controller.dispose();
      gate.complete();
      await pumpEventQueue();
      expect(relay.types, ['action', 'turn']);

      // An action still running when the screen closes is reported too.
      final started = Completer<void>();
      final release = Completer<void>();
      final later = FakeRelay(chat: [relayCall('call_1', 'slow')]);
      final closed = AgentChatController(
        conversation: relayConversation(
          later,
          tools: [slowTool(started, release)],
        ),
      );
      final sending = closed.send('Go');
      await started.future;
      closed.dispose();
      release.complete();
      await sending;
      await pumpEventQueue();
      expect(later.types, ['action', 'turn']);
    });

    test('reports work again after the next restored chat', () async {
      final relay = FakeRelay(chat: [relayText('Hi there')]);
      final conversation = relayConversation(relay);
      final now = DateTime.now();
      final store = FakeConversationStore(
        initial: {
          'u2': StoredConversation(
            savedAt: now,
            lastActivityAt: now,
            history: const [
              Message(role: MessageRole.user, content: 'earlier'),
            ],
            conversationId: 'saved-chat-id',
          ),
        },
      );
      final first = AgentChatController(conversation: conversation);
      await first.forgetConversation();

      // Nothing is reported until a chat is restored.
      await first.runQuickReply(lookupReply);
      await pumpEventQueue();
      expect(relay.reports, isEmpty);
      first.dispose();

      // The next visit resumes a saved chat on the same conversation.
      final second = AgentChatController(
        conversation: conversation,
        persistence: ChatPersistence(
          store: store,
          key: 'u2',
          mode: ConversationRestore.resume,
        ),
      );
      addTearDown(second.dispose);
      await pumpEventQueue();
      expect(conversation.conversationId, 'saved-chat-id');

      await second.runQuickReply(lookupReply);
      await pumpEventQueue();
      expect(relay.types, ['action', 'turn']);
      expect(relay.conversationIds, {'saved-chat-id'});
    });
  });
}

Future<void> untilPhase(AgentChatController controller, ChatPhase phase) async {
  for (var i = 0; i < 30 && controller.phase != phase; i++) {
    await _flushEvents();
  }
  expect(controller.phase, phase);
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
