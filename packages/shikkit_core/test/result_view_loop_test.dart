import 'dart:convert';

import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

import 'support/scripted_provider.dart';

void main() {
  test(
    'the next request holds the reduced view and the handler result is unchanged',
    () async {
      final rows = <Map<String, Object?>>[
        {'id': 'a', 'note': 'secret-a'},
        {'id': 'b', 'note': 'secret-b'},
        {'id': 'c', 'note': 'secret-c'},
      ];
      final returned = <String, Object?>{'total': 3, 'items': rows};
      final sent = await _send(
        tool: AgentTool(
          name: 'list_records',
          description: 'List matching records',
          params: const [],
          resultView: const ResultView(
            fields: ['id'],
            maxItems: 2,
            itemsKey: 'items',
          ),
          handler: (args, ctx) => returned,
        ),
      );

      expect(returned['total'], 3);
      expect(rows, hasLength(3));
      expect(rows[2]['note'], 'secret-c');
      expect(sent.message.role, MessageRole.tool);
      expect(sent.message.toolCallId, 'call_1');
      expect(
        sent.message.content,
        jsonEncode({
          'total': 3,
          'items': [
            {'id': 'a'},
            {'id': 'b'},
          ],
          'omittedItems': 1,
        }),
      );
    },
  );

  test('a view is applied when costControls is null', () async {
    final sent = await _send(
      tool: AgentTool(
        name: 'lookup_record',
        description: 'Look up a record',
        params: const [],
        resultView: const ResultView(fields: ['id']),
        handler: (args, ctx) => {'id': 'a', 'note': 'secret-note'},
      ),
    );
    expect(sent.message.content, jsonEncode({'id': 'a'}));
  });

  test('a handler exception is sent as the safe payload', () async {
    final detail = 'e' * 200;
    final sent = await _send(
      tool: AgentTool(
        name: 'lookup_record',
        description: 'Look up a record',
        params: const [],
        handler: (args, ctx) => throw StateError(detail),
      ),
      costControls: const CostControls(defaultResultMaxChars: 8),
    );
    expect(sent.message.content, '{"error":"tool_execution_failed"}');
    expect(sent.message.content, isNot(contains(detail)));
    expect(sent.message.content, isNot(contains('…[truncated')));
  });

  test('invalid arguments are sent unreduced', () async {
    var handlerCalls = 0;
    final sent = await _send(
      tool: AgentTool(
        name: 'lookup_record',
        description: 'Look up a record',
        params: [ParamSpec.string('id', 'Record id')],
        handler: (args, ctx) {
          handlerCalls++;
          return 'ran';
        },
      ),
      argumentsJson: '{}',
      costControls: const CostControls(defaultResultMaxChars: 8),
    );
    expect(handlerCalls, 0);
    expect(sent.message.content, "Missing required parameter 'id'.");
    expect(sent.message.content, isNot(contains('…[truncated')));
  });

  test('a tool without a view matches Baseline', () async {
    final result = {'id': 'a', 'note': 'full note'};
    final sent = await _send(
      tool: AgentTool(
        name: 'lookup_record',
        description: 'Look up a record',
        params: const [],
        handler: (args, ctx) => result,
      ),
    );
    expect(sent.message.content, jsonEncode(result));
  });

  test('the default ceiling applies with and without costControls', () async {
    final value = 'x' * 8500;
    final full = jsonEncode(value);
    expect(full.length, greaterThan(8000));
    final tool = AgentTool(
      name: 'lookup_record',
      description: 'Look up a record',
      params: const [],
      handler: (args, ctx) => value,
    );

    final open = await _send(tool: tool);
    expect(open.message.content, _bounded(full, 8000));
    expect(open.message.content, contains('…[truncated'));

    final capped = await _send(tool: tool, costControls: const CostControls());
    expect(capped.message.content, _bounded(full, 8000));
  });

  test('scripted input tokens are lower with a view than without', () async {
    final payload = {'id': 'a', 'note': 'n' * 500};
    AgentTool tool({ResultView? resultView}) {
      return AgentTool(
        name: 'lookup_record',
        description: 'Look up a record',
        params: const [],
        resultView: resultView,
        handler: (args, ctx) => payload,
      );
    }

    ModelUsage usageFor(ModelRequest request) {
      var chars = 0;
      for (final message in request.history) {
        chars += message.content?.length ?? 0;
      }
      return ModelUsage(promptTokens: chars ~/ 4, completionTokens: 1);
    }

    final without = await _send(tool: tool(), usageFor: usageFor);
    final withView = await _send(
      tool: tool(resultView: const ResultView(fields: ['id'])),
      usageFor: usageFor,
    );
    expect(
      withView.turn.usage.inputTokens,
      lessThan(without.turn.usage.inputTokens),
    );
  });

  test('the truncation notice is in the tool message the model sees', () async {
    final value = 'x' * 80;
    final full = jsonEncode(value);
    final sent = await _send(
      tool: AgentTool(
        name: 'lookup_record',
        description: 'Look up a record',
        params: const [],
        resultView: const ResultView(maxChars: 24),
        handler: (args, ctx) => value,
      ),
    );
    expect(sent.message.role, MessageRole.tool);
    expect(sent.message.content, _bounded(full, 24));
    expect(sent.message.content, contains('…[truncated'));
    expect(sent.message.content, contains(' characters]'));
  });
}

Future<({Message message, TurnResult turn})> _send({
  required AgentTool tool,
  CostControls? costControls,
  String argumentsJson = '{}',
  ModelUsage? Function(ModelRequest request)? usageFor,
}) async {
  final provider = ScriptedProvider([
    ModelResponse(
      toolCalls: [
        ToolCall(id: 'call_1', name: tool.name, argumentsJson: argumentsJson),
      ],
    ),
    const ModelResponse(content: 'Done.'),
  ], usageFor: usageFor);
  final turn = await AgentConversation(
    provider: provider,
    tools: AgentToolRegistry()..add(tool),
    isAuthenticated: () => true,
    costControls: costControls,
  ).send('Go');
  expect(turn.stopReason, TurnStopReason.completed);
  expect(turn.finalText, 'Done.');
  expect(provider.requests, hasLength(2));
  final message = provider.requests[1].history[2];
  expect(message.role, MessageRole.tool);
  return (message: message, turn: turn);
}

String _bounded(String json, int maxChars) {
  if (json.length <= maxChars) return json;
  final omitted = json.length - maxChars;
  return '${json.substring(0, maxChars)}…[truncated $omitted characters]';
}
