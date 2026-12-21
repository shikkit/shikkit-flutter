import 'dart:async';
import 'dart:collection';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';

void main() {
  group('stop', () {
    test('stop during thinking cancels the run and returns to idle', () async {
      final hold = Completer<void>();
      final fixture = ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: ['Late'],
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

      final pending = controller.send('Hello');
      await untilPhase(controller, ChatPhase.thinking);
      expect(controller.canStop, isTrue);

      controller.stop();
      await pending.timeout(const Duration(seconds: 2));

      expect(controller.phase, ChatPhase.idle);
      expect(controller.canStop, isFalse);
      expect(controller.canSend, isTrue);
      expect(controller.entries.whereType<AssistantMessageEntry>(), isEmpty);
      expect(
        controller.entries.whereType<UserMessageEntry>().single.text,
        'Hello',
      );
      expect(fixture.provider.aborted, isTrue);
      hold.complete();
    });

    test('stop during responding keeps partial text marked stopped', () async {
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
      addTearDown(controller.dispose);

      final pending = controller.send('Hello');
      await untilPhase(controller, ChatPhase.responding);
      final reply = controller.entries
          .whereType<AssistantMessageEntry>()
          .single;
      expect(reply.text, 'Partial');
      expect(controller.canStop, isTrue);

      controller.stop();
      await pending.timeout(const Duration(seconds: 2));

      expect(controller.phase, ChatPhase.idle);
      expect(controller.canStop, isFalse);
      expect(reply.text, 'Partial');
      expect(reply.status, AssistantMessageStatus.stopped);
      expect(fixture.provider.aborted, isTrue);
      hold.complete();
    });

    test('canStop is false while an action is running', () async {
      final beforeTool = Completer<void>();
      final fixture = ChatFixture(
        responses: [
          ScriptedStreamResponse(
            gates: [beforeTool],
            response: const ModelResponse(
              toolCalls: [
                ToolCall(
                  id: 'call-1',
                  name: 'lookup_status',
                  argumentsJson: '{"id":"3"}',
                ),
              ],
              finishReason: 'tool_calls',
            ),
          ),
          const ScriptedStreamResponse(
            chunks: ['Done'],
            response: ModelResponse(content: 'Done', finishReason: 'stop'),
          ),
        ],
      );
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      addTearDown(controller.dispose);
      bool? canStopWhileRunning;
      controller.addListener(() {
        if (controller.phase == ChatPhase.runningAction) {
          canStopWhileRunning = controller.canStop;
        }
      });

      final pending = controller.send('Check 3');
      await untilPhase(controller, ChatPhase.thinking);
      beforeTool.complete();
      await pending;

      expect(canStopWhileRunning, isFalse);
      expect(controller.phase, ChatPhase.idle);
    });
  });

  group('retry', () {
    test(
      'retry after providerError continues without a duplicate user message',
      () async {
        final fixture = ChatFixture(
          responses: [
            ScriptedStreamResponse(
              chunks: _ChunksThatFailAfterFirst('Partial'),
              response: const ModelResponse(
                content: 'Partial',
                finishReason: 'stop',
              ),
            ),
            const ScriptedStreamResponse(
              chunks: ['Recovered'],
              response: ModelResponse(
                content: 'Recovered',
                finishReason: 'stop',
              ),
            ),
          ],
        );
        final controller = AgentChatController(
          conversation: fixture.conversation,
        );
        addTearDown(controller.dispose);

        await controller.send('Hello');
        expect(controller.phase, ChatPhase.error);
        expect(controller.canRetry, isTrue);
        expect(
          controller.entries.whereType<AssistantMessageEntry>().single.status,
          AssistantMessageStatus.incomplete,
        );

        await controller.retry();

        expect(controller.phase, ChatPhase.idle);
        expect(controller.canRetry, isFalse);
        final replies = controller.entries
            .whereType<AssistantMessageEntry>()
            .toList();
        expect(replies, hasLength(1));
        expect(replies.single.text, 'Recovered');
        expect(replies.single.status, AssistantMessageStatus.complete);
        expect(
          controller.entries.whereType<AssistantMessageEntry>().where(
            (entry) => entry.status == AssistantMessageStatus.incomplete,
          ),
          isEmpty,
        );

        expect(fixture.provider.requests, hasLength(2));
        final retried = fixture.provider.requests[1].history.where(
          (message) => message.role == MessageRole.user,
        );
        expect(retried, hasLength(1));
        expect(retried.single.content, 'Hello');
      },
    );

    test('retry is unavailable after budgetExceeded', () async {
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

      await controller.send('Hello');
      expect(controller.phase, ChatPhase.budgetExceeded);
      expect(controller.canRetry, isFalse);
      final calls = fixture.provider.requests.length;

      await controller.retry();

      expect(controller.phase, ChatPhase.budgetExceeded);
      expect(controller.canRetry, isFalse);
      expect(controller.canSend, isFalse);
      expect(fixture.provider.requests, hasLength(calls));
    });

    test('retry is unavailable after maxSteps', () async {
      final fixture = ChatFixture(
        limits: const AgentLimits(maxSteps: 1),
        responses: const [
          ScriptedStreamResponse(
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
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      addTearDown(controller.dispose);

      await controller.send('Hi');
      expect(controller.phase, ChatPhase.error);
      expect(controller.canRetry, isFalse);
      final calls = fixture.provider.requests.length;

      await controller.retry();

      expect(controller.canRetry, isFalse);
      expect(controller.phase, ChatPhase.error);
      expect(fixture.provider.requests, hasLength(calls));
    });

    test(
      'retry after a second failed turn removes only that turn\'s entries',
      () async {
        final fixture = ChatFixture(
          responses: [
            ScriptedStreamResponse(
              chunks: _ChunksThatFailAfterFirst('First partial'),
              response: const ModelResponse(
                content: 'First partial',
                finishReason: 'stop',
              ),
            ),
            ScriptedStreamResponse(
              chunks: _ChunksThatFailAfterFirst('Second partial'),
              response: const ModelResponse(
                content: 'Second partial',
                finishReason: 'stop',
              ),
            ),
            const ScriptedStreamResponse(
              chunks: ['Recovered'],
              response: ModelResponse(
                content: 'Recovered',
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

        await controller.send('One');
        expect(controller.phase, ChatPhase.error);

        await controller.send('Two');
        expect(controller.phase, ChatPhase.error);
        expect(controller.canRetry, isTrue);

        await controller.retry();

        expect(controller.phase, ChatPhase.idle);
        // The first turn's partial reply and error notice stay; the retry
        // removed only the second turn's.
        final replies = controller.entries
            .whereType<AssistantMessageEntry>()
            .toList();
        expect(replies.map((entry) => entry.text), [
          'First partial',
          'Recovered',
        ]);
        expect(replies.first.status, AssistantMessageStatus.incomplete);
        expect(replies.last.status, AssistantMessageStatus.complete);
        expect(
          _noticeKinds(controller).where((kind) => kind == NoticeKind.error),
          hasLength(1),
        );
        // The retry reached the provider and continues the second turn.
        expect(fixture.provider.requests, hasLength(3));
        final retried = fixture.provider.requests[2].history.where(
          (message) => message.role == MessageRole.user,
        );
        expect(retried.map((message) => message.content), ['One', 'Two']);
      },
    );
  });

  test('refreshAuth returns to idle and the unsent text is not lost', () async {
    final fixture = ChatFixture(
      signedIn: false,
      responses: const [
        ScriptedStreamResponse(
          chunks: ['Welcome'],
          response: ModelResponse(content: 'Welcome', finishReason: 'stop'),
        ),
      ],
    );
    final controller = AgentChatController(conversation: fixture.conversation);
    addTearDown(controller.dispose);
    await untilPhase(controller, ChatPhase.signedOut);

    const draft = 'still here';
    await controller.send(draft);
    expect(controller.phase, ChatPhase.signedOut);
    expect(
      controller.entries.whereType<UserMessageEntry>().map(
        (entry) => entry.text,
      ),
      isNot(contains(draft)),
    );

    fixture.signedIn = true;
    await controller.refreshAuth();
    await untilPhase(controller, ChatPhase.idle);
    expect(controller.canSend, isTrue);

    await controller.send(draft);
    expect(controller.entries.whereType<UserMessageEntry>().single.text, draft);
    expect(
      controller.entries.whereType<AssistantMessageEntry>().single.text,
      'Welcome',
    );
    expect(fixture.provider.requests, hasLength(1));
  });
}

Future<void> untilPhase(AgentChatController controller, ChatPhase phase) async {
  for (var i = 0; i < 30 && controller.phase != phase; i++) {
    await pumpEventQueue();
  }
  expect(controller.phase, phase);
}

List<NoticeKind> _noticeKinds(AgentChatController controller) {
  return [
    for (final entry in controller.entries)
      if (entry is NoticeEntry) entry.kind,
  ];
}

class _ChunksThatFailAfterFirst with ListMixin<String> {
  _ChunksThatFailAfterFirst(this.opening);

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
