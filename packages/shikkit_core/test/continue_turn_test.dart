import 'dart:convert';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

import 'support/scripted_streaming_provider.dart';

void main() {
  ToolCall toolCall(String id) {
    return ToolCall(
      id: id,
      name: 'get_status',
      argumentsJson: jsonEncode({'id': 'a'}),
    );
  }

  AgentTool lookup() {
    return AgentTool(
      name: 'get_status',
      description: 'Look up a status',
      params: [ParamSpec.string('id', 'Identifier')],
      handler: (args, _) async => 'ok',
    );
  }

  test(
    'continueTurn retries a provider error without a new user message',
    () async {
      final provider = ScriptedProvider([
        () async => throw ProviderException('down'),
        () async =>
            const ModelResponse(content: 'recovered', finishReason: 'stop'),
      ]);
      var usageCalls = 0;
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry(),
        isAuthenticated: () => true,
        onUsage: (turn, total) => usageCalls++,
      );

      final failed = await conversation.sendStream('Hello').toList();
      expect(
        failed.whereType<TurnFinished>().single.result.stopReason,
        TurnStopReason.providerError,
      );
      expect(provider.requests.single.history, hasLength(1));

      final continued = await conversation.continueTurn().toList();
      expect(
        continued.whereType<TurnFinished>().single.result.stopReason,
        TurnStopReason.completed,
      );
      expect(
        continued.whereType<TurnFinished>().single.result.finalText,
        'recovered',
      );
      expect(provider.requests, hasLength(2));
      expect(
        provider.requests[1].history.length,
        provider.requests[0].history.length,
      );
      expect(provider.requests[1].history.single.content, 'Hello');
      expect(usageCalls, 2);
    },
  );

  test('continueTurn works when the last message is a tool message', () async {
    final provider = ScriptedProvider([
      () async => ModelResponse(
        toolCalls: [toolCall('call_1')],
        finishReason: 'tool_calls',
      ),
      () async => throw ProviderException('down'),
      () async =>
          const ModelResponse(content: 'after tool', finishReason: 'stop'),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry()..add(lookup()),
      isAuthenticated: () => true,
    );

    final failed = await conversation.sendStream('Look up a').toList();
    expect(
      failed.whereType<TurnFinished>().single.result.stopReason,
      TurnStopReason.providerError,
    );
    expect(provider.requests[1].history.last.role, MessageRole.tool);

    final continued = await conversation.continueTurn().toList();
    expect(
      continued.whereType<TurnFinished>().single.result.finalText,
      'after tool',
    );
    expect(
      provider.requests[2].history.length,
      provider.requests[1].history.length,
    );
  });

  test('continueTurn throws when history is empty', () {
    final empty = AgentConversation(
      provider: ScriptedProvider([]),
      tools: AgentToolRegistry(),
      isAuthenticated: () => true,
    );
    expect(empty.continueTurn, throwsStateError);
  });

  test('continueTurn throws after an assistant reply', () async {
    final conversation = AgentConversation(
      provider: ScriptedProvider([
        () async => const ModelResponse(content: 'done', finishReason: 'stop'),
      ]),
      tools: AgentToolRegistry(),
      isAuthenticated: () => true,
    );
    await conversation.sendStream('Hi').toList();
    expect(conversation.continueTurn, throwsStateError);
  });

  test('budget and step limits apply to continueTurn', () async {
    final provider = ScriptedProvider([
      () async => throw ProviderException('down'),
      () async =>
          const ModelResponse(content: 'should not run', finishReason: 'stop'),
    ]);
    final blocked = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry(),
      isAuthenticated: () => true,
      budget: ConversationBudgetGuard(
        0,
        const Pricing(inputPerMillionTokens: 1, outputPerMillionTokens: 1),
      ),
    );
    final first = await blocked.sendStream('Hi').toList();
    expect(
      first.whereType<TurnFinished>().single.result.stopReason,
      TurnStopReason.budgetExceeded,
    );
    final second = await blocked.continueTurn().toList();
    expect(
      second.whereType<TurnFinished>().single.result.stopReason,
      TurnStopReason.budgetExceeded,
    );
    expect(provider.requests, isEmpty);
  });

  test('a step limit stops continueTurn', () async {
    final provider = ScriptedProvider([
      () async => ModelResponse(
        toolCalls: [toolCall('call_1')],
        finishReason: 'tool_calls',
      ),
      () async => ModelResponse(
        toolCalls: [toolCall('call_2')],
        finishReason: 'tool_calls',
      ),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry()..add(lookup()),
      isAuthenticated: () => true,
      limits: const AgentLimits(maxSteps: 1),
    );

    final first = await conversation.sendStream('Hi').toList();
    expect(
      first.whereType<TurnFinished>().single.result.stopReason,
      TurnStopReason.maxSteps,
    );
    final second = await conversation.continueTurn().toList();
    expect(
      second.whereType<TurnFinished>().single.result.stopReason,
      TurnStopReason.maxSteps,
    );
    expect(provider.requests, hasLength(2));
  });

  test('isSignedIn returns the authentication callback result', () async {
    final syncSignedIn = AgentConversation(
      provider: ScriptedProvider([]),
      tools: AgentToolRegistry(),
      isAuthenticated: () => true,
    );
    final asyncSignedOut = AgentConversation(
      provider: ScriptedProvider([]),
      tools: AgentToolRegistry(),
      isAuthenticated: () async => false,
    );

    expect(await syncSignedIn.isSignedIn(), isTrue);
    expect(await asyncSignedOut.isSignedIn(), isFalse);
  });
}
