import 'dart:async';
import 'dart:collection';

// Risk is declared in shikkit_annotations and is not exported by
// shikkit_core. This package does not depend on annotations directly.
// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';

/// English [TurnResult.userMessage] strings and the history truncation suffix.
///
/// The controller must choose localized copy from [TurnStopReason] instead.
const _englishLoopText = <String>[
  'The assistant service is unavailable right now. Please try again later.',
  'The assistant reached its step limit for this request.',
  'The assistant stopped because the spending limit for this conversation was reached.',
  'Sign in to use the assistant.',
  '\n\n[Response truncated: the model hit its output token limit.]',
];

void main() {
  group('phase transitions', () {
    test(
      'send adds the user message and becomes thinking before any text',
      () async {
        final hold = Completer<void>();
        final fixture = ChatFixture(
          responses: [
            ScriptedStreamResponse(
              chunks: ['Hello'],
              gates: [hold],
              response: const ModelResponse(
                content: 'Hello',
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

        expect(
          controller.entries.whereType<UserMessageEntry>().single.text,
          'Hello',
        );
        expect(controller.entries.whereType<AssistantMessageEntry>(), isEmpty);
        expect(controller.canSend, isFalse);
        expect(controller.canStop, isTrue);
        expect(hold.isCompleted, isFalse);

        hold.complete();
        await pending;
      },
    );

    test(
      'the first text delta streams one reply and the turn completes idle',
      () async {
        final beforeText = Completer<void>();
        final beforeDone = Completer<void>();
        final fixture = ChatFixture(
          responses: [
            ScriptedStreamResponse(
              chunks: ['Hel', 'lo'],
              gates: [beforeText, null, beforeDone],
              response: const ModelResponse(
                content: 'Hello',
                finishReason: 'stop',
              ),
            ),
          ],
        );
        final controller = AgentChatController(
          conversation: fixture.conversation,
        );
        addTearDown(controller.dispose);
        final phases = <ChatPhase>[];
        final streamed = <String>[];
        controller.addListener(() {
          phases.add(controller.phase);
          for (final entry
              in controller.entries.whereType<AssistantMessageEntry>()) {
            entry.addListener(() => streamed.add(entry.text));
          }
        });

        final pending = controller.send('Hi');
        await untilPhase(controller, ChatPhase.thinking);
        beforeText.complete();
        await untilPhase(controller, ChatPhase.responding);

        final streaming = controller.entries
            .whereType<AssistantMessageEntry>()
            .single;
        expect(streaming.status, AssistantMessageStatus.streaming);
        // The chunk after "Hel" has a null gate. untilPhase drains that gate
        // inside one pumpEventQueue, so the entry has already grown to "Hello"
        // while it is still streaming. The entry listener records the first delta.
        expect(streamed, contains('Hel'));
        expect(streaming.text, 'Hello');
        expect(streamingCount(controller), 1);

        beforeDone.complete();
        await pending;

        expect(controller.phase, ChatPhase.idle);
        expect(streaming.status, AssistantMessageStatus.complete);
        expect(streaming.text, 'Hello');
        expect(streaming.truncated, isFalse);
        expect(streamingCount(controller), 0);
        expect(controller.canSend, isTrue);
        expect(controller.canStop, isFalse);
        expect(controller.canRetry, isFalse);
        expect(phases, contains(ChatPhase.thinking));
        expect(phases, contains(ChatPhase.responding));
        expect(
          phases.indexOf(ChatPhase.thinking),
          lessThan(phases.indexOf(ChatPhase.responding)),
        );
        expectNoEnglishLoopText(controller.entries);
      },
    );

    test(
      'an action start moves to runningAction and ends idle when the reply completes',
      () async {
        final beforeTool = Completer<void>();
        final beforeReply = Completer<void>();
        final fixture = ChatFixture(
          responses: [
            ScriptedStreamResponse(
              gates: [beforeTool],
              response: const ModelResponse(
                toolCalls: [
                  ToolCall(
                    id: 'call-1',
                    name: 'lookup_status',
                    argumentsJson: '{"id":"42"}',
                  ),
                ],
                finishReason: 'tool_calls',
              ),
            ),
            ScriptedStreamResponse(
              chunks: ['Ready'],
              gates: [beforeReply],
              response: const ModelResponse(
                content: 'Ready',
                finishReason: 'stop',
              ),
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

        final pending = controller.send('Check 42');
        await untilPhase(controller, ChatPhase.thinking);
        beforeTool.complete();
        // untilPhase returns immediately while the phase is already thinking,
        // so flush the tool turn before waiting to land on thinking again.
        await pumpEventQueue();
        await untilPhase(controller, ChatPhase.thinking);

        expect(canStopWhileRunning, isFalse);
        final action = controller.entries.whereType<ActionEntry>().single;
        expect(action.actionName, 'lookup_status');
        expect(action.status, ActionEntryStatus.succeeded);

        beforeReply.complete();
        await pending;

        expect(controller.phase, ChatPhase.idle);
        expect(
          controller.entries.whereType<AssistantMessageEntry>().single.status,
          AssistantMessageStatus.complete,
        );
        expectNoEnglishLoopText(controller.entries);
      },
    );

    test('at most one assistant entry is streaming at a time', () async {
      final beforeFirst = Completer<void>();
      final beforeTools = Completer<void>();
      final beforeSecond = Completer<void>();
      final fixture = ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: ['Hello'],
            gates: [beforeFirst, beforeTools],
            response: const ModelResponse(
              content: 'Hello',
              toolCalls: [
                ToolCall(
                  id: 'call-1',
                  name: 'lookup_status',
                  argumentsJson: '{"id":"7"}',
                ),
              ],
              finishReason: 'tool_calls',
            ),
          ),
          ScriptedStreamResponse(
            chunks: ['Done'],
            gates: [beforeSecond],
            response: const ModelResponse(
              content: 'Done',
              finishReason: 'stop',
            ),
          ),
        ],
      );
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      addTearDown(controller.dispose);
      var maxStreaming = 0;
      controller.addListener(() {
        final count = streamingCount(controller);
        if (count > maxStreaming) maxStreaming = count;
      });

      final pending = controller.send('Look up 7');
      await untilPhase(controller, ChatPhase.thinking);
      beforeFirst.complete();
      await untilPhase(controller, ChatPhase.responding);
      expect(streamingCount(controller), 1);

      beforeTools.complete();
      await pumpEventQueue();
      expect(streamingCount(controller), 0);
      final first = controller.entries
          .whereType<AssistantMessageEntry>()
          .single;
      expect(first.status, AssistantMessageStatus.complete);
      expect(first.text, 'Hello');

      beforeSecond.complete();
      await pending;

      final replies = controller.entries
          .whereType<AssistantMessageEntry>()
          .toList();
      expect(replies, hasLength(2));
      expect(replies.first.status, AssistantMessageStatus.complete);
      expect(replies.last.status, AssistantMessageStatus.complete);
      expect(replies.last.text, 'Done');
      expect(maxStreaming, lessThanOrEqualTo(1));
      expect(streamingCount(controller), 0);
    });
  });

  group('stop reasons', () {
    test('providerError keeps partial text incomplete and can retry', () async {
      final fixture = ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: _ChunksThatFailAfterFirst('Partial'),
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

      await controller.send('Hello');

      expect(controller.phase, ChatPhase.error);
      expect(controller.canRetry, isTrue);
      final reply = controller.entries
          .whereType<AssistantMessageEntry>()
          .single;
      expect(reply.text, 'Partial');
      expect(reply.status, AssistantMessageStatus.incomplete);
      expect(noticeKinds(controller), contains(NoticeKind.error));
      expectNoEnglishLoopText(controller.entries);
    });

    test(
      'providerError with no text still notices the error and can retry',
      () async {
        final fixture = ChatFixture();
        final controller = AgentChatController(
          conversation: fixture.conversation,
        );
        addTearDown(controller.dispose);

        await controller.send('Hello');

        expect(controller.phase, ChatPhase.error);
        expect(controller.canRetry, isTrue);
        expect(controller.entries.whereType<AssistantMessageEntry>(), isEmpty);
        expect(noticeKinds(controller), contains(NoticeKind.error));
        expect(
          controller.entries.whereType<UserMessageEntry>().single.text,
          'Hello',
        );
        expectNoEnglishLoopText(controller.entries);
      },
    );

    test('maxSteps ends in error and cannot retry', () async {
      final fixture = ChatFixture(
        limits: const AgentLimits(maxSteps: 1),
        responses: [
          const ScriptedStreamResponse(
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
          const ScriptedStreamResponse(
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
      expect(fixture.provider.requests, hasLength(1));
      expect(noticeKinds(controller), contains(NoticeKind.maxSteps));
      expect(
        controller.entries.whereType<AssistantMessageEntry>().map(
          (entry) => entry.text,
        ),
        isNot(contains('should not run')),
      );
      expectNoEnglishLoopText(controller.entries);
    });

    test(
      'budgetExceeded sticks and the existing transcript stays readable',
      () async {
        final fixture = ChatFixture(
          budget: _AllowOnce(),
          responses: [
            const ScriptedStreamResponse(
              chunks: ['Saved'],
              response: ModelResponse(content: 'Saved', finishReason: 'stop'),
            ),
            const ScriptedStreamResponse(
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
        expect(controller.phase, ChatPhase.idle);
        final before = controller.entries.map((entry) => entry.id).toList();

        await controller.send('Second');
        expect(controller.phase, ChatPhase.budgetExceeded);
        expect(controller.canSend, isFalse);
        expect(noticeKinds(controller), contains(NoticeKind.budgetExceeded));
        expect(
          controller.entries.whereType<AssistantMessageEntry>().single.text,
          'Saved',
        );

        await controller.send('Third');
        expect(controller.phase, ChatPhase.budgetExceeded);
        expect(controller.canSend, isFalse);
        expect(
          controller.entries.map((entry) => entry.id).toList(),
          containsAll(before),
        );
        expect(
          controller.entries.whereType<UserMessageEntry>().map(
            (entry) => entry.text,
          ),
          isNot(contains('Third')),
        );
        expectNoEnglishLoopText(controller.entries);
      },
    );

    test('unauthenticated moves to signedOut', () async {
      final fixture = ChatFixture(
        responses: const [
          ScriptedStreamResponse(
            chunks: ['secret'],
            response: ModelResponse(content: 'secret', finishReason: 'stop'),
          ),
        ],
      );
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      addTearDown(controller.dispose);
      await untilPhase(controller, ChatPhase.idle);

      fixture.signedIn = false;
      await controller.send('secret');

      expect(controller.phase, ChatPhase.signedOut);
      expect(controller.canSend, isFalse);
      expect(fixture.provider.requests, isEmpty);
      expectNoEnglishLoopText(controller.entries);
    });

    test(
      'a truncated completion sets the truncated flag without the English suffix',
      () async {
        final fixture = ChatFixture(
          responses: const [
            ScriptedStreamResponse(
              chunks: ['cut short'],
              response: ModelResponse(
                content: 'cut short',
                finishReason: 'length',
              ),
            ),
          ],
        );
        final controller = AgentChatController(
          conversation: fixture.conversation,
        );
        addTearDown(controller.dispose);

        await controller.send('Hi');

        final reply = controller.entries
            .whereType<AssistantMessageEntry>()
            .single;
        expect(controller.phase, ChatPhase.idle);
        expect(reply.status, AssistantMessageStatus.complete);
        expect(reply.truncated, isTrue);
        expect(reply.text, 'cut short');
        expectNoEnglishLoopText(controller.entries);
      },
    );
  });

  group('send guards', () {
    test('blank text is ignored', () async {
      final fixture = ChatFixture(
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

      await controller.send('');
      await controller.send('   ');
      await controller.send('\n');

      expect(controller.phase, ChatPhase.idle);
      expect(controller.entries, isEmpty);
      expect(fixture.provider.requests, isEmpty);
    });

    test('send is ignored while canSend is false', () async {
      final hold = Completer<void>();
      final fixture = ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: ['Hello'],
            gates: [hold],
            response: const ModelResponse(
              content: 'Hello',
              finishReason: 'stop',
            ),
          ),
          const ScriptedStreamResponse(
            chunks: ['second'],
            response: ModelResponse(content: 'second', finishReason: 'stop'),
          ),
        ],
      );
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      addTearDown(controller.dispose);

      final pending = controller.send('First');
      await untilPhase(controller, ChatPhase.thinking);
      expect(controller.canSend, isFalse);
      final requests = fixture.provider.requests.length;

      await controller.send('Second');

      expect(
        controller.entries.whereType<UserMessageEntry>().map(
          (entry) => entry.text,
        ),
        ['First'],
      );
      expect(fixture.provider.requests, hasLength(requests));
      hold.complete();
      await pending;
    });
  });

  group('send after an error', () {
    test('a send after a failed quick reply is answered', () async {
      final provider = ScriptedStreamingProvider(const [
        ScriptedStreamResponse(
          chunks: ['Back online'],
          response: ModelResponse(content: 'Back online', finishReason: 'stop'),
        ),
      ]);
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

      await controller.runQuickReply(
        const QuickReply(
          id: 'lookup',
          label: 'Look up',
          actionName: 'lookup_status',
          arguments: {'id': '42'},
        ),
      );

      expect(controller.phase, ChatPhase.error);
      expect(controller.canSend, isTrue);
      final failedAction = controller.entries.whereType<ActionEntry>().single;
      expect(failedAction.status, ActionEntryStatus.failed);

      await controller.send('Still there?');

      expect(controller.phase, ChatPhase.idle);
      expect(provider.requests, hasLength(1));
      final reply = controller.entries
          .whereType<AssistantMessageEntry>()
          .single;
      expect(reply.text, 'Back online');
      expect(reply.status, AssistantMessageStatus.complete);
      // The failed action and its notice stay on screen.
      expect(controller.entries, contains(failedAction));
      expect(noticeKinds(controller), contains(NoticeKind.error));
    });

    test(
      'a send after a refused quick reply of a withdrawn action is answered',
      () async {
        final provider = ScriptedStreamingProvider(const [
          ScriptedStreamResponse(
            chunks: ['Back online'],
            response: ModelResponse(
              content: 'Back online',
              finishReason: 'stop',
            ),
          ),
        ]);
        final conversation = AgentConversation(
          provider: provider,
          tools: AgentToolRegistry()
            ..add(
              AgentTool(
                name: 'lookup_status',
                description: 'Look up the status of one item.',
                params: [ParamSpec.string('id', 'Item id.')],
                risk: Risk.read,
                availableWhen: () => false,
                handler: (args, _) => throw StateError('handler ran'),
              ),
            ),
          isAuthenticated: () => true,
        );
        final controller = AgentChatController(conversation: conversation);
        addTearDown(controller.dispose);
        await untilPhase(controller, ChatPhase.idle);

        await controller.runQuickReply(
          const QuickReply(
            id: 'lookup',
            label: 'Look up',
            actionName: 'lookup_status',
            arguments: {'id': '42'},
          ),
        );

        expect(controller.phase, ChatPhase.error);
        expect(controller.canSend, isTrue);
        expect(controller.entries.whereType<ActionEntry>(), isEmpty);

        await controller.send('Still there?');

        expect(controller.phase, ChatPhase.idle);
        expect(provider.requests, hasLength(1));
        expect(
          controller.entries.whereType<AssistantMessageEntry>().single.text,
          'Back online',
        );
        expect(noticeKinds(controller), contains(NoticeKind.error));
      },
    );

    test(
      'a send after a refused quick reply with invalid arguments is answered',
      () async {
        final fixture = ChatFixture(
          responses: const [
            ScriptedStreamResponse(
              chunks: ['Back online'],
              response: ModelResponse(
                content: 'Back online',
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

        await controller.runQuickReply(
          const QuickReply(
            id: 'bad',
            label: 'Bad lookup',
            actionName: 'lookup_status',
            arguments: {},
          ),
        );

        expect(controller.phase, ChatPhase.error);
        expect(controller.canSend, isTrue);

        await controller.send('Still there?');

        expect(controller.phase, ChatPhase.idle);
        expect(fixture.provider.requests, hasLength(1));
        expect(
          controller.entries.whereType<AssistantMessageEntry>().single.text,
          'Back online',
        );
      },
    );

    test(
      'a send after maxSteps starts a new turn with a paired history',
      () async {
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
              chunks: ['Fresh'],
              response: ModelResponse(content: 'Fresh', finishReason: 'stop'),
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
        expect(controller.canRetry, isFalse);
        expect(controller.canSend, isTrue);

        await controller.send('Again');

        expect(controller.phase, ChatPhase.idle);
        expect(fixture.provider.requests, hasLength(2));
        expectToolCallsAnswered(fixture.provider.requests.last.history);
        expect(
          controller.entries.whereType<UserMessageEntry>().map(
            (entry) => entry.text,
          ),
          ['Hi', 'Again'],
        );
        expect(
          controller.entries.whereType<AssistantMessageEntry>().single.text,
          'Fresh',
        );
        expect(noticeKinds(controller), contains(NoticeKind.maxSteps));
      },
    );

    test(
      'a send after a retryable provider error keeps the earlier partial',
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
        await untilPhase(controller, ChatPhase.idle);

        await controller.send('Hello');

        expect(controller.phase, ChatPhase.error);
        expect(controller.canRetry, isTrue);
        expect(controller.canSend, isTrue);

        await controller.send('Try again');

        expect(controller.phase, ChatPhase.idle);
        expect(controller.canRetry, isFalse);
        final replies = controller.entries
            .whereType<AssistantMessageEntry>()
            .toList();
        expect(replies, hasLength(2));
        expect(replies.first.text, 'Partial');
        expect(replies.first.status, AssistantMessageStatus.incomplete);
        expect(replies.last.text, 'Recovered');
        expect(replies.last.status, AssistantMessageStatus.complete);
        expect(noticeKinds(controller), contains(NoticeKind.error));
        expect(controller.lastStop?.reason, TurnStopReason.completed);
        expect(fixture.provider.requests, hasLength(2));
        expectToolCallsAnswered(fixture.provider.requests.last.history);
      },
    );

    test(
      'a send from the error phase with a signed-out user moves to signedOut',
      () async {
        final fixture = ChatFixture(
          responses: [
            ScriptedStreamResponse(
              chunks: const ['Part'],
              response: const ModelResponse(
                content: 'Part',
                finishReason: 'stop',
              ),
              failure: const ProviderFailure(ProviderFailureKind.unavailable),
            ),
            const ScriptedStreamResponse(
              chunks: ['never'],
              response: ModelResponse(content: 'never', finishReason: 'stop'),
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

        fixture.signedIn = false;
        await controller.send('Nope');

        expect(controller.phase, ChatPhase.signedOut);
        expect(controller.canSend, isFalse);
        expect(fixture.provider.requests, hasLength(1));
        expect(
          controller.entries.whereType<UserMessageEntry>().map(
            (entry) => entry.text,
          ),
          ['Hi'],
        );
      },
    );

    test(
      'a retry while a sign-in check of a send from error is pending does nothing',
      () async {
        final gate = Completer<bool>();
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
              chunks: ['Back online'],
              response: ModelResponse(
                content: 'Back online',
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

        await controller.send('Hello');
        expect(controller.phase, ChatPhase.error);
        expect(controller.canRetry, isTrue);

        fixture.authGate = gate;
        final pending = controller.send('More');
        await pumpEventQueue();
        // The send is submitted from the error phase: the offer to retry ends
        // before the sign-in check answers.
        expect(controller.canRetry, isFalse);

        await controller.retry();
        expect(fixture.provider.requests, hasLength(1));

        gate.complete(true);
        await pending;

        expect(controller.phase, ChatPhase.idle);
        expect(fixture.provider.requests, hasLength(2));
        expect(
          controller.entries.whereType<UserMessageEntry>().map(
            (entry) => entry.text,
          ),
          ['Hello', 'More'],
        );
        expect(
          controller.entries.whereType<AssistantMessageEntry>().last.text,
          'Back online',
        );
      },
    );
  });
}

int streamingCount(AgentChatController controller) {
  return controller.entries
      .whereType<AssistantMessageEntry>()
      .where((entry) => entry.status == AssistantMessageStatus.streaming)
      .length;
}

List<NoticeKind> noticeKinds(AgentChatController controller) {
  return [
    for (final entry in controller.entries)
      if (entry is NoticeEntry) entry.kind,
  ];
}

/// Every tool call in [history] is answered by exactly one tool message with
/// the same id, and no tool message answers an unknown call.
void expectToolCallsAnswered(List<Message> history) {
  final calls = <String, int>{};
  for (final message in history) {
    for (final call in message.toolCalls ?? const <ToolCall>[]) {
      calls[call.id] = (calls[call.id] ?? 0) + 1;
    }
  }
  final results = <String, int>{};
  for (final message in history) {
    if (message.role != MessageRole.tool) continue;
    final id = message.toolCallId!;
    results[id] = (results[id] ?? 0) + 1;
  }
  expect(results.keys.toSet(), equals(calls.keys.toSet()));
  for (final entry in calls.entries) {
    expect(
      results[entry.key],
      entry.value,
      reason: 'tool messages for call ${entry.key}',
    );
  }
}

void expectNoEnglishLoopText(Iterable<Object?> entries) {
  for (final entry in entries) {
    final text = entry is UserMessageEntry
        ? entry.text
        : entry is AssistantMessageEntry
        ? entry.text
        : '';
    for (final phrase in _englishLoopText) {
      expect(text.contains(phrase), isFalse, reason: phrase);
    }
  }
}

Future<void> untilPhase(AgentChatController controller, ChatPhase phase) async {
  for (var i = 0; i < 30 && controller.phase != phase; i++) {
    await pumpEventQueue();
  }
  expect(controller.phase, phase);
}

/// Yields [first], then throws so the model stream fails after a partial.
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

/// Allows the first model-call check and blocks every later one.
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
