import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

/// Provider that returns scripted responses in order.
class ScriptedProvider implements AgentProvider {
  ScriptedProvider(this._steps);

  final List<Future<ModelResponse> Function()> _steps;

  @override
  Future<ModelResponse> complete(ModelRequest request) => _steps.removeAt(0)();
}

void main() {
  test(
    'idempotency keys are non-empty, stable per tool call id, and distinct',
    () async {
      final handlerKeys = <String, List<String>>{};
      final confirmKeys = <String, List<String>>{};
      final registry = AgentToolRegistry()
        ..add(
          AgentTool(
            name: 'submit_order',
            description: 'Submit an order',
            params: [ParamSpec.string('id', 'Identifier')],
            requiresConfirmation: true,
            handler: (args, ctx) async {
              handlerKeys
                  .putIfAbsent(ctx.toolCallId, () => [])
                  .add(ctx.idempotencyKey);
              expect(ctx.idempotencyKey, isNotEmpty);
              return {'id': args['id']};
            },
          ),
        );
      final provider = ScriptedProvider([
        () async => const ModelResponse(
          toolCalls: [
            ToolCall(
              id: 'call_a',
              name: 'submit_order',
              argumentsJson: '{"id":"1"}',
            ),
            ToolCall(
              id: 'call_b',
              name: 'submit_order',
              argumentsJson: '{"id":"2"}',
            ),
          ],
        ),
        () async => const ModelResponse(
          toolCalls: [
            ToolCall(
              id: 'call_a',
              name: 'submit_order',
              argumentsJson: '{"id":"1"}',
            ),
          ],
        ),
        () async => const ModelResponse(content: 'Done.'),
      ]);
      final conversation = AgentConversation(
        provider: provider,
        tools: registry,
        isAuthenticated: () => true,
        onConfirm: (request) async {
          confirmKeys
              .putIfAbsent(request.toolCallId, () => [])
              .add(request.idempotencyKey);
          expect(request.idempotencyKey, isNotEmpty);
          return true;
        },
      );

      await conversation.send('Submit, then retry the first call');

      expect(handlerKeys['call_a'], hasLength(2));
      expect(handlerKeys['call_a']!.first, handlerKeys['call_a']!.last);
      expect(handlerKeys['call_a']!.first, isNotEmpty);
      expect(handlerKeys['call_b'], hasLength(1));
      expect(
        handlerKeys['call_b']!.single,
        isNot(handlerKeys['call_a']!.first),
      );
      expect(confirmKeys['call_a'], handlerKeys['call_a']);
      expect(confirmKeys['call_b'], handlerKeys['call_b']);
      expect(handlerKeys['call_a']!.first, 'call_a');
      expect(handlerKeys['call_b']!.single, 'call_b');
    },
  );
}
