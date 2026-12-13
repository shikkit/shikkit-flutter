import 'dart:async';
import 'dart:convert';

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

  test(
    'onActionCompleted runs once per executed action on both paths',
    () async {
      final fixture = ChatFixture(
        responses: [
          _lookupResponse(),
          _reply('Ready'),
          _submitResponse(),
          _reply('Submitted'),
        ],
      );
      final seen = <ActionOutcome>[];
      final controller = AgentChatController(
        conversation: fixture.conversation,
        onActionCompleted: seen.add,
      );
      addTearDown(controller.dispose);
      await untilPhase(controller, ChatPhase.idle);

      await controller.send('Look up 42');
      await controller.runQuickReply(lookup);
      final pending = controller.send('Submit it');
      await untilPhase(controller, ChatPhase.awaitingConfirmation);
      controller.resolveConfirmation(_pending(controller).id, approve: true);
      await pending.timeout(const Duration(seconds: 2));

      expect(seen, hasLength(3));
      expect(seen[0].actionName, 'lookup_status');
      expect(seen[0].arguments, {'id': '42'});
      expect(seen[0].status, ActionStatus.succeeded);
      expect(seen[0].origin, ActionOrigin.assistant);
      expect(seen[0].result, {'id': '42', 'status': 'ready'});
      expect(seen[0].error, isNull);

      expect(seen[1].actionName, 'lookup_status');
      expect(seen[1].toolCallId, 'quickreply-1');
      expect(seen[1].arguments, {'id': '42'});
      expect(seen[1].status, ActionStatus.succeeded);
      expect(seen[1].origin, ActionOrigin.quickReply);
      expect(seen[1].result, {'id': '42', 'status': 'ready'});

      expect(seen[2].actionName, 'submit_request');
      expect(seen[2].arguments, {'id': 'abc123', 'note': 'hello'});
      expect(seen[2].status, ActionStatus.succeeded);
      expect(seen[2].origin, ActionOrigin.assistant);
      expect(seen[2].result, {'submitted': true});
      expect(fixture.submitExecutions, hasLength(1));
    },
  );

  test('quick reply completion is reported once with its outcome', () async {
    final fixture = ChatFixture();
    final seen = <ActionOutcome>[];
    final controller = AgentChatController(
      conversation: fixture.conversation,
      onActionCompleted: seen.add,
    );
    addTearDown(controller.dispose);
    await untilPhase(controller, ChatPhase.idle);

    final pending = controller.runQuickReply(submit);
    await untilPhase(controller, ChatPhase.awaitingConfirmation);
    expect(seen, isEmpty);
    controller.resolveConfirmation(_pending(controller).id, approve: true);
    await pending.timeout(const Duration(seconds: 2));

    expect(seen, hasLength(1));
    expect(seen.single.actionName, 'submit_request');
    expect(seen.single.origin, ActionOrigin.quickReply);
    expect(seen.single.status, ActionStatus.succeeded);
    expect(seen.single.arguments, {'id': 'abc123', 'note': 'hello'});
    expect(seen.single.result, {'submitted': true});
  });

  test('rejected, not-approved, and invalid runs do not notify', () async {
    final fixture = ChatFixture(
      responses: [_submitResponse(), _reply('Declined'), _submitResponse()],
    );
    final seen = <ActionOutcome>[];
    final controller = AgentChatController(
      conversation: fixture.conversation,
      onActionCompleted: seen.add,
    );
    addTearDown(controller.dispose);
    await untilPhase(controller, ChatPhase.idle);

    final rejected = controller.send('Submit it');
    await untilPhase(controller, ChatPhase.awaitingConfirmation);
    controller.resolveConfirmation(_pending(controller).id, approve: false);
    await rejected.timeout(const Duration(seconds: 2));

    final stopped = controller.send('Submit again');
    await untilPhase(controller, ChatPhase.awaitingConfirmation);
    controller.stop();
    await stopped.timeout(const Duration(seconds: 2));

    await controller.runQuickReply(
      const QuickReply(
        id: 'bad',
        label: 'Bad lookup',
        actionName: 'lookup_status',
        arguments: {},
      ),
    );

    expect(seen, isEmpty);
    expect(fixture.submitExecutions, isEmpty);
    expect(controller.phase, ChatPhase.error);
  });

  test(
    'a thrown handler reports failed and the user still sees the error',
    () async {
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
      final seen = <ActionOutcome>[];
      final controller = AgentChatController(
        conversation: conversation,
        onActionCompleted: seen.add,
      );
      addTearDown(controller.dispose);
      await untilPhase(controller, ChatPhase.idle);

      await controller.runQuickReply(lookup);

      expect(seen, hasLength(1));
      expect(seen.single.status, ActionStatus.failed);
      expect(seen.single.origin, ActionOrigin.quickReply);
      expect(seen.single.result, isNull);
      expect(seen.single.error, StateError('disk full').toString());
      expect(controller.phase, ChatPhase.error);
      expect(
        controller.entries.whereType<NoticeEntry>().map((entry) => entry.kind),
        contains(NoticeKind.error),
      );
      expect(
        controller.entries.whereType<ActionEntry>().single.status,
        ActionEntryStatus.failed,
      );
    },
  );

  test(
    'a throwing callback is reported and the conversation continues',
    () async {
      final fixture = ChatFixture(
        responses: [_lookupResponse(), _reply('Ready'), _reply('Next')],
      );
      final diagnostics = <Object>[];
      final controller = AgentChatController(
        conversation: fixture.conversation,
        onActionCompleted: (_) => throw StateError('refresh failed'),
        onDiagnostic: (error, stackTrace) => diagnostics.add(error),
      );
      addTearDown(controller.dispose);
      await untilPhase(controller, ChatPhase.idle);

      await controller.send('Look up 42');
      expect(diagnostics.single, isA<StateError>());
      expect(controller.phase, ChatPhase.idle);

      await controller.send('Next').timeout(const Duration(seconds: 2));
      expect(controller.phase, ChatPhase.idle);
      expect(
        controller.entries.whereType<AssistantMessageEntry>().last.text,
        'Next',
      );
    },
  );

  test(
    'a future error from the callback is reported to onDiagnostic',
    () async {
      final fixture = ChatFixture(
        responses: [_lookupResponse(), _reply('Ready')],
      );
      final diagnostics = <Object>[];
      final controller = AgentChatController(
        conversation: fixture.conversation,
        onActionCompleted: (_) async =>
            throw StateError('async refresh failed'),
        onDiagnostic: (error, stackTrace) => diagnostics.add(error),
      );
      addTearDown(controller.dispose);
      await untilPhase(controller, ChatPhase.idle);

      await controller.send('Look up 42');
      await _flushEvents();

      expect(diagnostics.single, isA<StateError>());
      expect(controller.phase, ChatPhase.idle);
    },
  );

  test('a never-completing callback does not block the next send', () async {
    final fixture = ChatFixture(
      responses: [_lookupResponse(), _reply('Ready'), _reply('Next')],
    );
    final controller = AgentChatController(
      conversation: fixture.conversation,
      onActionCompleted: (_) => Completer<void>().future,
    );
    addTearDown(controller.dispose);
    await untilPhase(controller, ChatPhase.idle);

    await controller.send('Look up 42').timeout(const Duration(seconds: 2));
    expect(controller.phase, ChatPhase.idle);

    await controller.send('Next').timeout(const Duration(seconds: 2));
    expect(controller.phase, ChatPhase.idle);
    expect(fixture.provider.requests, hasLength(3));
  });

  test('no callback registered completes the action without error', () async {
    final fixture = ChatFixture();
    final controller = AgentChatController(conversation: fixture.conversation);
    addTearDown(controller.dispose);
    await untilPhase(controller, ChatPhase.idle);

    await controller.runQuickReply(lookup);

    expect(controller.phase, ChatPhase.idle);
    expect(
      controller.entries.whereType<ActionEntry>().single.status,
      ActionEntryStatus.succeeded,
    );
  });

  test(
    'dispose during an approved handler still delivers that outcome once',
    () async {
      final started = Completer<void>();
      final release = Completer<void>();
      final provider = ScriptedStreamingProvider([
        _submitResponse(),
        _reply('Submitted'),
      ]);
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry()
          ..add(
            AgentTool(
              name: 'submit_request',
              description: 'Submit a request for one item.',
              params: [
                ParamSpec.string('id', 'Item id.'),
                ParamSpec.string('note', 'Note to attach.'),
              ],
              risk: Risk.write,
              requiresConfirmation: true,
              handler: (args, _) async {
                started.complete();
                await release.future;
                return {'submitted': true};
              },
            ),
          ),
        isAuthenticated: () => true,
      );
      final seen = <ActionOutcome>[];
      final controller = AgentChatController(
        conversation: conversation,
        onActionCompleted: seen.add,
      );
      await untilPhase(controller, ChatPhase.idle);

      final pending = controller.send('Submit it');
      await untilPhase(controller, ChatPhase.awaitingConfirmation);
      controller.resolveConfirmation(_pending(controller).id, approve: true);
      await started.future.timeout(const Duration(seconds: 2));
      expect(seen, isEmpty);

      controller.dispose();
      release.complete();
      await pending.timeout(const Duration(seconds: 2));
      await _flushEvents();

      expect(seen, hasLength(1));
      expect(seen.single.status, ActionStatus.succeeded);
      expect(seen.single.actionName, 'submit_request');
      expect(seen.single.origin, ActionOrigin.assistant);
      expect(seen.single.result, {'submitted': true});
    },
  );
}

ScriptedStreamResponse _lookupResponse() {
  return ScriptedStreamResponse(
    response: ModelResponse(
      toolCalls: [
        ToolCall(
          id: 'call-lookup',
          name: 'lookup_status',
          argumentsJson: jsonEncode({'id': '42'}),
        ),
      ],
      finishReason: 'tool_calls',
    ),
  );
}

ScriptedStreamResponse _submitResponse() {
  return ScriptedStreamResponse(
    response: ModelResponse(
      toolCalls: [
        ToolCall(
          id: 'call-submit',
          name: 'submit_request',
          argumentsJson: jsonEncode({'id': 'abc123', 'note': 'hello'}),
        ),
      ],
      finishReason: 'tool_calls',
    ),
  );
}

ScriptedStreamResponse _reply(String text) {
  return ScriptedStreamResponse(
    chunks: [text],
    response: ModelResponse(content: text, finishReason: 'stop'),
  );
}

ConfirmationEntry _pending(AgentChatController controller) {
  return controller.entries.whereType<ConfirmationEntry>().singleWhere(
    (entry) => entry.status == ConfirmationStatus.pending,
  );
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
