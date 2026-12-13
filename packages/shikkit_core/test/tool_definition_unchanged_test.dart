import 'dart:convert';

import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

import 'support/scripted_provider.dart';

AgentTool lookup({String? confirmationText}) {
  return AgentTool(
    name: 'lookup_status',
    description: 'Look up the status of one item.',
    params: [ParamSpec.string('id', 'Item id.')],
    risk: Risk.read,
    confirmationText: confirmationText,
    handler: (args, _) => {'status': 'ready'},
  );
}

String encodeRequest(ModelRequest request) {
  return jsonEncode({
    'system': request.system,
    'tools': [for (final tool in request.tools) tool.toToolDefinition()],
    'history': [
      for (final message in request.promptMessages)
        {
          'role': message.role.name,
          'content': message.content,
          'toolCallId': message.toolCallId,
        },
    ],
    'maxTokens': request.maxTokens,
  });
}

void main() {
  test(
    'confirmationText never reaches the tool definition or the wire',
    () async {
      final withText = lookup(confirmationText: 'Check your item status.');
      final withoutText = lookup();

      expect(withText.toToolDefinition(), withoutText.toToolDefinition());

      const responses = [
        ModelResponse(
          toolCalls: [
            ToolCall(
              id: 'call_1',
              name: 'lookup_status',
              argumentsJson: '{"id":"a"}',
            ),
          ],
          finishReason: 'tool_calls',
        ),
        ModelResponse(content: 'Done.', finishReason: 'stop'),
      ];
      final withProvider = ScriptedProvider(responses);
      final withoutProvider = ScriptedProvider(responses);

      Future<ModelRequest> firstRequest(
        ScriptedProvider provider,
        AgentTool tool,
      ) async {
        final conversation = AgentConversation(
          provider: provider,
          tools: AgentToolRegistry()..add(tool),
          isAuthenticated: () => true,
        );
        await conversation.send('Check a');
        return provider.requests.first;
      }

      final requestWith = await firstRequest(withProvider, withText);
      final requestWithout = await firstRequest(withoutProvider, withoutText);

      final bodyWith = encodeRequest(requestWith);
      final bodyWithout = encodeRequest(requestWithout);
      expect(bodyWith, bodyWithout);
      expect(bodyWith, isNot(contains('confirmationText')));
      expect(bodyWith, isNot(contains('Check your item status')));
    },
  );
}
