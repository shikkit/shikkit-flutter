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
  test('stops once the step limit is reached', () async {
    const maxSteps = 2;
    final provider = ScriptedProvider([
      for (var i = 0; i < maxSteps + 2; i++)
        () async => ModelResponse(
          toolCalls: [
            ToolCall(
              id: 'call_$i',
              name: 'get_status',
              argumentsJson: '{"id":"abc"}',
            ),
          ],
        ),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry()..add(statusTool()),
      isAuthenticated: () => true,
      limits: const AgentLimits(maxSteps: maxSteps),
    );

    final result = await conversation.send('Keep going');

    expect(result.stopReason, TurnStopReason.maxSteps);
    expect(result.steps, lessThanOrEqualTo(maxSteps));
    expect(result.steps, maxSteps);
    expect(result.finalText, isNull);
    expect(
      result.userMessage,
      'The assistant reached its step limit for this request.',
    );
    expect(provider.requests, hasLength(maxSteps));
  });

  test('every provider request uses maxResponseTokens', () async {
    const maxResponseTokens = 17;
    final provider = ScriptedProvider([
      () async => const ModelResponse(
        toolCalls: [
          ToolCall(
            id: 'call_1',
            name: 'get_status',
            argumentsJson: '{"id":"a"}',
          ),
        ],
      ),
      () async => const ModelResponse(content: 'Done.'),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry()..add(statusTool()),
      isAuthenticated: () => true,
      limits: const AgentLimits(
        maxSteps: 4,
        maxResponseTokens: maxResponseTokens,
      ),
    );

    final result = await conversation.send('Look up a');

    expect(result.stopReason, TurnStopReason.completed);
    expect(provider.requests, isNotEmpty);
    for (final request in provider.requests) {
      expect(request.maxTokens, maxResponseTokens);
    }
  });

  test('defaults match the public limits', () {
    const limits = AgentLimits();
    expect(limits.maxSteps, 5);
    expect(limits.maxResponseTokens, 1024);
  });

  test('maxSteps and maxResponseTokens must be at least 1', () {
    expect(() => AgentLimits(maxSteps: 0), throwsA(isA<AssertionError>()));
    expect(() => AgentLimits(maxSteps: -3), throwsA(isA<AssertionError>()));
    expect(
      () => AgentLimits(maxResponseTokens: 0),
      throwsA(isA<AssertionError>()),
    );
    expect(
      () => AgentLimits(maxResponseTokens: -1),
      throwsA(isA<AssertionError>()),
    );
  });
}
