import 'dart:async';
import 'dart:convert';

import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_core/src/loop/agent_conversation.dart' as loop;
import 'package:test/test.dart';

import '../support/scripted_streaming_provider.dart';

void main() {
  ToolCall statusCall(String id) {
    return ToolCall(
      id: id,
      name: 'get_status',
      argumentsJson: jsonEncode({'id': 'a'}),
    );
  }

  AgentTool statusTool() {
    return AgentTool(
      name: 'get_status',
      description: 'Look up a status',
      params: [ParamSpec.string('id', 'Identifier')],
      resultView: const ResultView(fields: ['summary']),
      handler: (args, _) async => {'summary': 'ok', 'secret': 'top-secret'},
    );
  }

  test(
    'exportHistory returns an unmodifiable copy with shaped results',
    () async {
      final provider = ScriptedStreamingProvider([
        ScriptedStreamResponse(
          response: ModelResponse(
            toolCalls: [statusCall('call_1')],
            finishReason: 'tool_calls',
          ),
        ),
        const ScriptedStreamResponse(
          response: ModelResponse(content: 'Done', finishReason: 'stop'),
        ),
        const ScriptedStreamResponse(
          response: ModelResponse(content: 'More', finishReason: 'stop'),
        ),
      ]);
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry()..add(statusTool()),
        isAuthenticated: () => true,
      );
      await conversation.sendStream('Hi').toList();

      final exported = conversation.exportHistory();
      expect(exported.map((message) => message.role), [
        MessageRole.user,
        MessageRole.assistant,
        MessageRole.tool,
        MessageRole.assistant,
      ]);
      expect(exported[1].toolCalls?.single.id, 'call_1');
      expect(exported[2].toolCallId, 'call_1');
      // The model-side shaped result, never the raw handler result.
      expect(exported[2].content, '{"summary":"ok"}');
      expect(exported[2].content, isNot(contains('top-secret')));
      // Unmodifiable.
      expect(
        () => exported.add(const Message(role: MessageRole.user, content: 'x')),
        throwsUnsupportedError,
      );

      // A copy: later turns do not change an export already taken.
      await conversation.sendStream('Again').toList();
      expect(exported, hasLength(4));
      expect(conversation.exportHistory(), hasLength(6));
    },
  );

  test('partial assistant text kept after a cancel is left out', () async {
    final gate = Completer<void>();
    final provider = ScriptedStreamingProvider([
      ScriptedStreamResponse(
        chunks: const ['Hello!!!', 'more'],
        gates: [null, gate],
        response: const ModelResponse(
          content: 'Hello!!!more',
          finishReason: 'stop',
        ),
      ),
      const ScriptedStreamResponse(
        response: ModelResponse(content: 'after', finishReason: 'stop'),
      ),
    ]);
    final token = TurnCancellation();
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry(),
      isAuthenticated: () => true,
    );
    final sawDelta = Completer<void>();
    final subscription = conversation
        .sendStream('Hi', cancellation: token)
        .listen((event) {
          if (event is TextDelta && !sawDelta.isCompleted) {
            sawDelta.complete();
          }
        });
    await sawDelta.future.timeout(const Duration(seconds: 2));
    token.cancel();
    await subscription.asFuture<void>();

    var exported = conversation.exportHistory();
    expect(exported.map((message) => message.role), [MessageRole.user]);
    expect(exported.single.content, 'Hi');

    // Still left out after a later turn compacted the history.
    await conversation.sendStream('next').toList();
    exported = conversation.exportHistory();
    expect(exported.map((message) => message.role), [
      MessageRole.user,
      MessageRole.user,
      MessageRole.assistant,
    ]);
    expect(exported.any((message) => message.content == 'Hello!!!'), isFalse);
  });

  test('an empty import clears the history for the next request', () async {
    final provider = ScriptedStreamingProvider([
      const ScriptedStreamResponse(
        response: ModelResponse(content: 'one', finishReason: 'stop'),
      ),
      const ScriptedStreamResponse(
        response: ModelResponse(content: 'two', finishReason: 'stop'),
      ),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry(),
      isAuthenticated: () => true,
    );
    await conversation.sendStream('first').toList();
    expect(conversation.exportHistory(), isNotEmpty);

    conversation.importHistory(const [], from: DateTime.utc(2026, 12, 21));
    expect(conversation.exportHistory(), isEmpty);

    await conversation.sendStream('second').toList();
    final history = provider.requests.last.history;
    expect(history.map((message) => message.role), [MessageRole.user]);
    expect(history.single.content, 'second');
  });

  test('importHistory refuses a streamed run in progress', () async {
    final gate = Completer<void>();
    final provider = ScriptedStreamingProvider([
      ScriptedStreamResponse(
        chunks: const ['Hi'],
        gates: [gate],
        response: const ModelResponse(content: 'Hi', finishReason: 'stop'),
      ),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry(),
      isAuthenticated: () => true,
    );
    final subscription = conversation.sendStream('Hi').listen((_) {});
    await Future<void>.delayed(Duration.zero);

    expect(
      () => conversation.importHistory(
        const [],
        from: DateTime.utc(2026, 12, 21),
      ),
      throwsStateError,
    );
    // The failed import changed nothing.
    expect(conversation.exportHistory(), isNotEmpty);

    gate.complete();
    await subscription.asFuture<void>();
    conversation.importHistory(const [], from: DateTime.utc(2026, 12, 21));
    expect(conversation.exportHistory(), isEmpty);
  });

  test(
    'the run-settling helper completes at once when no run is active',
    () async {
      final provider = ScriptedStreamingProvider(const []);
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry(),
        isAuthenticated: () => true,
      );
      var settled = false;
      unawaited(
        loop
            .whenConversationRunSettled(conversation)
            .then((_) => settled = true),
      );
      await Future<void>.delayed(Duration.zero);
      expect(settled, isTrue);
    },
  );

  test('the run-settling helper completes when the active run ends', () async {
    final gate = Completer<void>();
    final provider = ScriptedStreamingProvider([
      ScriptedStreamResponse(
        chunks: const ['Hi'],
        gates: [gate],
        response: const ModelResponse(content: 'Hi', finishReason: 'stop'),
      ),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry(),
      isAuthenticated: () => true,
    );
    final subscription = conversation.sendStream('Hi').listen((_) {});
    await Future<void>.delayed(Duration.zero);

    var settled = false;
    unawaited(
      loop.whenConversationRunSettled(conversation).then((_) => settled = true),
    );
    await Future<void>.delayed(Duration.zero);
    expect(settled, isFalse);

    gate.complete();
    await subscription.asFuture<void>();
    await loop.whenConversationRunSettled(conversation);
    expect(settled, isTrue);
  });
}
