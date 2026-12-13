import 'dart:convert';

import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

import 'equivalence_actions.shikkit.dart';
import 'equivalence_actions.dart';

/// Provider that returns scripted responses in order.
class ScriptedProvider implements AgentProvider {
  ScriptedProvider(this._steps);

  final List<Future<ModelResponse> Function()> _steps;

  /// Requests in call order.
  final List<ModelRequest> requests = [];

  @override
  Future<ModelResponse> complete(ModelRequest request) {
    requests.add(request);
    return _steps.removeAt(0)();
  }
}

void main() {
  test('manual and generated tool definitions match', () {
    final manual = _manual();
    final generated = _generated();
    for (final name in [
      'get_item_status',
      'submit_request',
      'place_order_request',
    ]) {
      final left = _tool(manual, name);
      final right = _tool(generated, name);
      expect(right.toToolDefinition(), left.toToolDefinition());
      expect(right.risk, left.risk);
      expect(right.requiresConfirmation, left.requiresConfirmation);
      expect(right.needsConfirmation, left.needsConfirmation);
      expect(right.confirmationText, left.confirmationText);
    }
  });

  test(
    'both paths deliver confirmationText to the confirmation handler',
    () async {
      for (final tools in [_manual, _generated]) {
        ConfirmationRequest? seen;
        placeOrderRequestRuns = 0;
        final denied = await _run(
          tools: tools(),
          name: 'place_order_request',
          argumentsJson: '{"id":"abc"}',
          callId: 'call_text',
          onConfirm: (request) async {
            seen = request;
            return false;
          },
        );
        expect(seen, isNotNull);
        expect(seen!.confirmationText, 'Place your order.');
        expect(seen!.description, 'Place an order request');
        expect(placeOrderRequestRuns, 0);
        expect(denied.content, contains('user declined'));
      }
    },
  );

  test('manual and generated loop behavior match', () async {
    for (final tools in [_manual, _generated]) {
      itemStatusRuns = 0;
      final valid = await _run(
        tools: tools(),
        name: 'get_item_status',
        argumentsJson: '{"id":"abc"}',
        callId: 'call_ok',
      );
      expect(itemStatusRuns, 1);
      expect(valid.content, jsonEncode('open:abc'));

      itemStatusRuns = 0;
      final invalid = await _run(
        tools: tools(),
        name: 'get_item_status',
        argumentsJson: '{}',
        callId: 'call_bad',
      );
      expect(itemStatusRuns, 0);
      expect(invalid.content, "Missing required parameter 'id'.");

      submitRequestRuns = 0;
      final denied = await _run(
        tools: tools(),
        name: 'submit_request',
        argumentsJson: '{"id":"abc"}',
        callId: 'call_no',
        onConfirm: (_) async => false,
      );
      expect(submitRequestRuns, 0);
      expect(denied.content, contains('user declined'));

      submitRequestRuns = 0;
      final approved = await _run(
        tools: tools(),
        name: 'submit_request',
        argumentsJson: '{"id":"abc"}',
        callId: 'call_yes',
        onConfirm: (_) async => true,
      );
      expect(submitRequestRuns, 1);
      expect(approved.content, jsonEncode('submitted:abc'));
    }
  });

  test('manual and generated result views match', () async {
    final manual = _listRecordsTool();
    final generated = _generatedListRecords();
    expect(generated.toToolDefinition(), manual.toToolDefinition());
    expect(generated.risk, manual.risk);
    expect(generated.requiresConfirmation, manual.requiresConfirmation);
    expect(generated.needsConfirmation, manual.needsConfirmation);
    expect(generated.resultView?.fields, manual.resultView?.fields);
    expect(generated.resultView?.maxItems, manual.resultView?.maxItems);
    expect(generated.resultView?.itemsKey, manual.resultView?.itemsKey);
    expect(generated.resultView?.maxChars, manual.resultView?.maxChars);

    final expected = jsonEncode({
      'items': [
        {'id': 'a'},
        {'id': 'b'},
      ],
      'omittedItems': 1,
    });

    listRecordsRuns = 0;
    final manualMessage = await _run(
      tools: AgentToolRegistry()..add(manual),
      name: 'listRecords',
      argumentsJson: '{"query":"alpha"}',
      callId: 'call_list',
    );
    expect(listRecordsRuns, 1);
    expect(manualMessage.content, expected);

    listRecordsRuns = 0;
    final generatedMessage = await _run(
      tools: AgentToolRegistry()..add(generated),
      name: 'listRecords',
      argumentsJson: '{"query":"alpha"}',
      callId: 'call_list_generated',
    );
    expect(listRecordsRuns, 1);
    expect(generatedMessage.content, expected);
  });
}

AgentToolRegistry _manual() {
  return AgentToolRegistry()
    ..add(
      AgentTool(
        name: 'get_item_status',
        description: 'Look up the status of an item',
        params: [ParamSpec.string('id', 'Item id', required: true)],
        handler: (args, ctx) => getItemStatus(args['id'] as String),
      ),
    )
    ..add(
      AgentTool(
        name: 'submit_request',
        description: 'Submit a request',
        params: [ParamSpec.string('id', 'Request id', required: true)],
        risk: Risk.critical,
        requiresConfirmation: true,
        handler: (args, ctx) => submitRequest(args['id'] as String),
      ),
    )
    ..add(
      AgentTool(
        name: 'place_order_request',
        description: 'Place an order request',
        params: [ParamSpec.string('id', 'Order id', required: true)],
        risk: Risk.critical,
        requiresConfirmation: true,
        confirmationText: 'Place your order.',
        handler: (args, ctx) => placeOrderRequest(args['id'] as String),
      ),
    );
}

AgentToolRegistry _generated() {
  return AgentToolRegistry()..addAll(equivalenceActionsAgentTools);
}

AgentTool _listRecordsTool() {
  return AgentTool(
    name: 'listRecords',
    description: 'List matching records',
    params: [ParamSpec.string('query', 'Query', required: true)],
    resultView: const ResultView(
      fields: ['id'],
      maxItems: 2,
      itemsKey: 'items',
    ),
    handler: (args, ctx) => listRecords(args['query'] as String),
  );
}

AgentTool _generatedListRecords() {
  for (final tool in equivalenceActionsAgentTools) {
    if (tool.name == 'listRecords') return tool;
  }
  fail('Generated actions do not include listRecords.');
}

AgentTool _tool(AgentToolRegistry registry, String name) {
  return registry.tools.singleWhere((tool) => tool.name == name);
}

Future<Message> _run({
  required AgentToolRegistry tools,
  required String name,
  required String argumentsJson,
  required String callId,
  Future<bool> Function(ConfirmationRequest request)? onConfirm,
}) async {
  final provider = ScriptedProvider([
    () async => ModelResponse(
      toolCalls: [
        ToolCall(id: callId, name: name, argumentsJson: argumentsJson),
      ],
    ),
    () async => const ModelResponse(content: 'Done.'),
  ]);
  final result = await AgentConversation(
    provider: provider,
    tools: tools,
    isAuthenticated: () => true,
    onConfirm: onConfirm,
  ).send('Go');
  expect(result.finalText, 'Done.');
  expect(result.stopReason, TurnStopReason.completed);
  return provider.requests[1].history[2];
}
