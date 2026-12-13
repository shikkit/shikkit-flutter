import 'dart:async';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';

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
