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

void main() {
  const truncationNote =
      '\n\n[Response truncated: the model hit its output token limit.]';

  test(
    'a length finish appends a truncation note to the answer and history',
    () async {
      final provider = ScriptedProvider([
        () async => const ModelResponse(
          content: 'Partial answer',
          finishReason: 'length',
        ),
        () async => const ModelResponse(content: 'Next.'),
      ]);
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry(),
        isAuthenticated: () => true,
      );

      final result = await conversation.send('Explain');
      await conversation.send('Continue');

      expect(result.stopReason, TurnStopReason.completed);
      expect(result.finalText, 'Partial answer$truncationNote');
      expect(result.userMessage, isNull);
      final stored = provider.requests[1].history[1];
      expect(stored.role, MessageRole.assistant);
      expect(stored.content, 'Partial answer$truncationNote');
    },
  );

  test('other finish reasons keep the model text unchanged', () async {
    final provider = ScriptedProvider([
      () async =>
          const ModelResponse(content: 'Full answer', finishReason: 'stop'),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry(),
      isAuthenticated: () => true,
    );

    final result = await conversation.send('Explain');

    expect(result.finalText, 'Full answer');
  });
}
