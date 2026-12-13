import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

/// Provider that returns scripted responses, or throws, in order.
class ScriptedProvider implements AgentProvider {
  ScriptedProvider(this._steps);

  final List<Future<ModelResponse> Function()> _steps;

  /// Requests in call order. History is the list the loop passed in.
  final List<ModelRequest> requests = [];

  @override
  Future<ModelResponse> complete(ModelRequest request) {
    requests.add(request);
    return _steps.removeAt(0)();
  }
}

AgentTool statusTool() {
  return AgentTool(
    name: 'get_status',
    description: 'Look up a status',
    params: [ParamSpec.string('id', 'Identifier')],
    handler: (args, _) async => args['id'],
  );
}

void main() {
  const pricing = Pricing(inputPerMillionTokens: 3, outputPerMillionTokens: 15);

  test('onUsage fires once per send and totals accumulate', () async {
    final reports = <(UsageReport, UsageReport)>[];
    final provider = ScriptedProvider([
      () async => const ModelResponse(
        content: 'First.',
        usage: ModelUsage(promptTokens: 1000, completionTokens: 40),
      ),
      () async => const ModelResponse(
        content: 'Second.',
        usage: ModelUsage(promptTokens: 250, completionTokens: 10),
      ),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry(),
      isAuthenticated: () => true,
      budget: ConversationBudgetGuard(100, pricing),
      onUsage: (turn, total) => reports.add((turn, total)),
    );

    final first = await conversation.send('One');
    final second = await conversation.send('Two');

    expect(reports, hasLength(2));
    expect(first.usage.inputTokens, 1000);
    expect(first.usage.outputTokens, 40);
    expect(first.usage.source, UsageSource.provider);
    expect(reports[0].$1.inputTokens, first.usage.inputTokens);
    expect(reports[0].$1.outputTokens, first.usage.outputTokens);
    expect(reports[0].$1.estimatedCostUsd, first.usage.estimatedCostUsd);
    expect(second.usage.inputTokens, 250);
    expect(second.usage.outputTokens, 10);
    expect(reports[1].$2.inputTokens, 1250);
    expect(reports[1].$2.outputTokens, 50);
    expect(
      reports[1].$2.estimatedCostUsd,
      closeTo(pricing.costOf(inputTokens: 1250, outputTokens: 50), 0.0000001),
    );
    expect(reports[0].$2.inputTokens, first.usage.inputTokens);
  });

  test('onUsage fires once when the step limit stops the turn', () async {
    var calls = 0;
    final provider = ScriptedProvider([
      () async => const ModelResponse(
        toolCalls: [
          ToolCall(
            id: 'call_1',
            name: 'get_status',
            argumentsJson: '{"id":"a"}',
          ),
        ],
        usage: ModelUsage(promptTokens: 20, completionTokens: 5),
      ),
      () async => const ModelResponse(content: 'should not run'),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry()..add(statusTool()),
      isAuthenticated: () => true,
      limits: const AgentLimits(maxSteps: 1),
      budget: ConversationBudgetGuard(100, pricing),
      onUsage: (turn, total) {
        calls++;
        expect(turn.inputTokens, 20);
        expect(turn.outputTokens, 5);
        expect(total.inputTokens, 20);
      },
    );

    final result = await conversation.send('Go');

    expect(result.stopReason, TurnStopReason.maxSteps);
    expect(calls, 1);
    expect(provider.requests, hasLength(1));
  });

  test('onUsage fires once when the provider fails', () async {
    var calls = 0;
    final provider = ScriptedProvider([
      () async => throw ProviderException('timeout token=secret'),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry(),
      isAuthenticated: () => true,
      onUsage: (turn, total) => calls++,
    );

    final result = await conversation.send('Hello');

    expect(result.stopReason, TurnStopReason.providerError);
    expect(calls, 1);
    expect(result.usage.inputTokens, 0);
    expect(result.usage.outputTokens, 0);
  });

  test('a signed-out send throws and does not report usage', () async {
    var calls = 0;
    final provider = ScriptedProvider([
      () async => const ModelResponse(content: 'nope'),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry(),
      isAuthenticated: () => false,
      onUsage: (turn, total) => calls++,
    );

    await expectLater(
      conversation.send('Hello'),
      throwsA(isA<AgentUnauthenticatedException>()),
    );
    expect(calls, 0);
    expect(provider.requests, isEmpty);
  });

  test('missing provider usage is estimated from the projection', () async {
    final provider = ScriptedProvider([
      () async => const ModelResponse(content: 'No usage attached.'),
    ]);
    final guard = ConversationBudgetGuard(100, pricing);
    UsageReport? turn;
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry(),
      isAuthenticated: () => true,
      limits: const AgentLimits(maxResponseTokens: 64),
      budget: guard,
      onUsage: (reported, total) => turn = reported,
    );

    final result = await conversation.send('Hello');

    expect(result.usage.source, UsageSource.estimated);
    expect(turn!.source, UsageSource.estimated);
    expect(result.usage.outputTokens, 64);
    expect(result.usage.inputTokens, greaterThan(0));
    final recomputed = pricing.costOf(
      inputTokens: result.usage.inputTokens,
      outputTokens: result.usage.outputTokens,
    );
    final tolerance = recomputed * 0.05;
    expect(result.usage.estimatedCostUsd, closeTo(recomputed, tolerance));
    expect(guard.spentUsd, closeTo(recomputed, tolerance));
  });

  test('no provider call is made after the guard blocks', () async {
    var calls = 0;
    final provider = ScriptedProvider([
      () async => const ModelResponse(
        toolCalls: [
          ToolCall(
            id: 'call_1',
            name: 'get_status',
            argumentsJson: '{"id":"a"}',
          ),
        ],
        usage: ModelUsage(promptTokens: 10000, completionTokens: 10),
      ),
      () async => const ModelResponse(content: 'should not run'),
      () async => const ModelResponse(content: 'should not run either'),
    ]);
    const expensive = Pricing(
      inputPerMillionTokens: 1000,
      outputPerMillionTokens: 1000,
    );
    final guard = ConversationBudgetGuard(2, expensive);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry()..add(statusTool()),
      isAuthenticated: () => true,
      limits: const AgentLimits(maxSteps: 4, maxResponseTokens: 100),
      budget: guard,
      onUsage: (turn, total) => calls++,
    );

    final blocked = await conversation.send('Look up a');
    final again = await conversation.send('Try once more');

    expect(blocked.stopReason, TurnStopReason.budgetExceeded);
    expect(
      blocked.userMessage,
      'The assistant stopped because the spending limit for this conversation was reached.',
    );
    expect(provider.requests, hasLength(1));
    expect(again.stopReason, TurnStopReason.budgetExceeded);
    expect(provider.requests, hasLength(1));
    expect(calls, 2);
    expect(guard.spentUsd, closeTo(10.01, 0.000001));
    expect(again.usage.inputTokens, 0);
    expect(again.usage.outputTokens, 0);
  });

  test('a zero limit blocks before any provider call', () async {
    var calls = 0;
    final provider = ScriptedProvider([
      () async => const ModelResponse(content: 'should not run'),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry(),
      isAuthenticated: () => true,
      budget: ConversationBudgetGuard(0, pricing),
      onUsage: (turn, total) => calls++,
    );

    final result = await conversation.send('Hello');

    expect(result.stopReason, TurnStopReason.budgetExceeded);
    expect(provider.requests, isEmpty);
    expect(calls, 1);
  });
}
