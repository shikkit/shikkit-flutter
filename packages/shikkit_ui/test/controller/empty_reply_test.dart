import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
// The done-action name accessor is hidden from the package export.
// ignore: implementation_imports
import 'package:shikkit_ui/src/controller/agent_chat_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const emptyReply = ScriptedStreamResponse(
    chunks: [],
    response: ModelResponse(content: '', finishReason: 'stop'),
  );

  const lookupCall = ScriptedStreamResponse(
    response: ModelResponse(
      toolCalls: [
        ToolCall(
          id: 'call-1',
          name: 'lookup_status',
          argumentsJson: '{"id": "1"}',
        ),
      ],
      finishReason: 'tool_calls',
    ),
  );

  test(
    'an empty reply shows the error with Retry and no assistant bubble',
    () async {
      final fixture = ChatFixture(responses: const [emptyReply]);
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      addTearDown(controller.dispose);
      await phase(controller, ChatPhase.idle);

      await controller.send('Hi');
      await phase(controller, ChatPhase.error);

      expect(controller.phase, ChatPhase.error);
      expect(controller.canRetry, isTrue);
      expect(controller.canSend, isTrue);
      expect(controller.lastStop?.reason, TurnStopReason.providerError);
      expect(controller.entries.whereType<AssistantMessageEntry>(), isEmpty);
      expect(
        controller.entries.whereType<NoticeEntry>().map((entry) => entry.kind),
        contains(NoticeKind.error),
      );
      expect(chatLastDoneAction(controller), isNull);
    },
  );

  test(
    'after a finished action the banner names it and Retry is offered',
    () async {
      final fixture = ChatFixture(responses: const [lookupCall, emptyReply]);
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      addTearDown(controller.dispose);
      await phase(controller, ChatPhase.idle);

      await controller.send('Look it up');
      await phase(controller, ChatPhase.error);

      expect(controller.phase, ChatPhase.error);
      expect(controller.canRetry, isTrue);
      expect(controller.lastStop?.reason, TurnStopReason.providerError);
      expect(chatLastDoneAction(controller), 'lookup_status');
      expect(
        controller.entries.whereType<ActionEntry>().single.status,
        ActionEntryStatus.succeeded,
      );
      expect(controller.entries.whereType<AssistantMessageEntry>(), isEmpty);
    },
  );

  test(
    'Retry gets an answer and does not run the finished action again',
    () async {
      final fixture = ChatFixture(
        responses: const [
          lookupCall,
          emptyReply,
          ScriptedStreamResponse(
            chunks: ['Recovered'],
            response: ModelResponse(content: 'Recovered', finishReason: 'stop'),
          ),
        ],
      );
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      addTearDown(controller.dispose);
      await phase(controller, ChatPhase.idle);

      await controller.send('Look it up');
      await phase(controller, ChatPhase.error);
      await controller.retry();
      await phase(controller, ChatPhase.idle);

      expect(controller.phase, ChatPhase.idle);
      expect(controller.canRetry, isFalse);
      expect(
        controller.entries.whereType<AssistantMessageEntry>().single.text,
        'Recovered',
      );
      expect(controller.entries.whereType<ActionEntry>(), hasLength(1));
      expect(fixture.provider.requests, hasLength(3));
      final retryHistory = fixture.provider.requests[2].history;
      expect(
        retryHistory.where((message) => message.role == MessageRole.tool),
        hasLength(1),
      );
      expect(
        retryHistory.where(
          (message) =>
              message.role == MessageRole.assistant &&
              (message.toolCalls?.isNotEmpty ?? false),
        ),
        hasLength(1),
      );
    },
  );

  group('empty reply cause', () {
    const cases = [
      (
        'length',
        ModelResponse(content: '', finishReason: 'length'),
        EmptyReplyReason.cut,
      ),
      (
        'content_filter',
        ModelResponse(content: '', finishReason: 'content_filter'),
        EmptyReplyReason.filtered,
      ),
      (
        'stop',
        ModelResponse(content: '', finishReason: 'stop'),
        EmptyReplyReason.other,
      ),
      ('none', ModelResponse(content: ''), EmptyReplyReason.other),
    ];

    for (final (name, response, expected) in cases) {
      test('$name is read as ${expected.name}', () async {
        final fixture = ChatFixture(
          responses: [ScriptedStreamResponse(response: response)],
        );
        final controller = AgentChatController(
          conversation: fixture.conversation,
        );
        addTearDown(controller.dispose);
        await phase(controller, ChatPhase.idle);

        await controller.send('Hi');
        await phase(controller, ChatPhase.error);

        expect(controller.lastStop!.failure!.emptyReply, expected);
        expect(controller.canRetry, isTrue);
      });
    }

    test('ChatStopDetails differs when only failure.emptyReply differs', () {
      const cut = ChatStopDetails(
        reason: TurnStopReason.providerError,
        failure: ProviderFailure(
          ProviderFailureKind.unavailable,
          emptyReply: EmptyReplyReason.cut,
        ),
      );
      const filtered = ChatStopDetails(
        reason: TurnStopReason.providerError,
        failure: ProviderFailure(
          ProviderFailureKind.unavailable,
          emptyReply: EmptyReplyReason.filtered,
        ),
      );
      expect(cut, isNot(filtered));
    });
  });
}

Future<void> phase(AgentChatController controller, ChatPhase phase) async {
  for (var i = 0; i < 60 && controller.phase != phase; i++) {
    await pumpEventQueue();
  }
  expect(controller.phase, phase);
}
