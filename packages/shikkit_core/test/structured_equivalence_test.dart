import 'dart:convert';

import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

import 'structured_actions.dart';
import 'structured_actions.shikkit.dart';
import 'structured_models.dart';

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

/// The `lines` argument received by the last hand-written create_order call.
Object? receivedLines;

List<ParamSpec> lineFields() => [
  ParamSpec.string('productId', 'Product id'),
  ParamSpec.integer('quantity', 'Quantity'),
  ParamSpec.string('note', 'Note', required: false, nullable: true),
];

AgentToolRegistry createOrderTools() {
  return AgentToolRegistry()..add(
    AgentTool(
      name: 'create_order',
      description: 'Create an order',
      params: [
        ParamSpec.list(
          'lines',
          'Order lines',
          'object',
          properties: lineFields(),
        ),
      ],
      risk: Risk.critical,
      requiresConfirmation: true,
      handler: (args, ctx) {
        createOrderRuns++;
        receivedLines = args['lines'];
        return 'created';
      },
    ),
  );
}

void main() {
  test('an invalid nested argument stops the action before it runs', () async {
    createOrderRuns = 0;
    final finished = <ActionFinished>[];
    final provider = ScriptedProvider([
      () async => ModelResponse(
        toolCalls: [
          ToolCall(
            id: 'call_bad',
            name: 'create_order',
            argumentsJson:
                '{"lines":[{"productId":"P1","quantity":2},'
                '{"productId":"P2","quantity":"3"}]}',
          ),
        ],
      ),
      () async => const ModelResponse(content: 'Done.'),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: createOrderTools(),
      isAuthenticated: () => true,
      onConfirm: (_) async => true,
    );
    conversation.observedEvents.listen((event) {
      if (event is ActionFinished) finished.add(event);
    });

    final result = await conversation.send('Go');

    expect(result.finalText, 'Done.');
    expect(result.stopReason, TurnStopReason.completed);
    expect(createOrderRuns, 0);
    expect(finished, hasLength(1));
    expect(finished.single.outcome.status, ActionStatus.invalidArguments);
    expect(finished.single.outcome.actionName, 'create_order');
    final toolMessage = provider.requests[1].history[2];
    expect(toolMessage.role, MessageRole.tool);
    expect(
      toolMessage.content,
      "Parameter 'lines' item at index 1 property 'quantity' must be an "
      'integer.',
    );
  });

  test('an invalid call never asks for confirmation', () async {
    createOrderRuns = 0;
    var confirmations = 0;
    final requested = <ConfirmationRequested>[];
    final provider = ScriptedProvider([
      () async => ModelResponse(
        toolCalls: [
          ToolCall(
            id: 'call_no_confirm',
            name: 'create_order',
            argumentsJson: '{"lines":[{"productId":"P1"}]}',
          ),
        ],
      ),
      () async => const ModelResponse(content: 'Done.'),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: createOrderTools(),
      isAuthenticated: () => true,
      onConfirm: (_) async {
        confirmations++;
        return true;
      },
    );
    conversation.observedEvents.listen((event) {
      if (event is ConfirmationRequested) requested.add(event);
    });

    final result = await conversation.send('Go');

    expect(result.finalText, 'Done.');
    expect(confirmations, 0);
    expect(requested, isEmpty);
    expect(createOrderRuns, 0);
  });

  test('a valid call runs the handler once with the values as sent', () async {
    createOrderRuns = 0;
    receivedLines = null;
    final provider = ScriptedProvider([
      () async => ModelResponse(
        toolCalls: [
          ToolCall(
            id: 'call_ok',
            name: 'create_order',
            argumentsJson:
                '{"lines":[{"productId":"P1","quantity":2,"note":"fragile"},'
                '{"productId":"P2","quantity":3}]}',
          ),
        ],
      ),
      () async => const ModelResponse(content: 'Done.'),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: createOrderTools(),
      isAuthenticated: () => true,
      onConfirm: (_) async => true,
    );

    final result = await conversation.send('Go');

    expect(result.finalText, 'Done.');
    expect(createOrderRuns, 1);
    expect(receivedLines, [
      {'productId': 'P1', 'quantity': 2, 'note': 'fragile'},
      {'productId': 'P2', 'quantity': 3},
    ]);
  });

  test('generated tool definitions equal hand-written ones', () {
    final handWritten = [
      AgentTool(
        name: 'create_order',
        description: 'Create an order',
        params: [
          ParamSpec.list(
            'lines',
            'Order lines',
            'object',
            properties: lineFields(),
            required: true,
          ),
        ],
        risk: Risk.critical,
        requiresConfirmation: true,
        handler: (args, ctx) async => 'created',
      ),
      AgentTool(
        name: 'send_delivery',
        description: 'Send a delivery',
        params: [
          ParamSpec.object('delivery', 'Delivery', [
            ParamSpec.object('shipment', 'Shipment', [
              ParamSpec.string('carrier', 'Carrier', required: true),
              ParamSpec.number('price', 'Price', required: true),
              ParamSpec.enumeration('priority', 'Priority', [
                'low',
                'high',
              ], required: false),
            ], required: true),
            ParamSpec.list(
              'lines',
              'Lines',
              'object',
              properties: lineFields(),
              required: true,
            ),
          ], required: true),
        ],
        risk: Risk.write,
        handler: (args, ctx) async => 'sent',
      ),
      AgentTool(
        name: 'schedule_pickup',
        description: 'Schedule a pickup',
        params: [
          ParamSpec.string(
            'pickupAt',
            'Pickup time',
            required: true,
            format: 'date-time',
          ),
          ParamSpec.string('expiry', 'Expiry', required: true, format: 'date'),
          ParamSpec.string(
            'promoEnds',
            'Promo ends',
            required: true,
            format: 'date',
          ),
          ParamSpec(
            name: 'alternates',
            description: 'Alternate times',
            type: 'list',
            itemType: 'string',
            format: 'date-time',
            required: false,
            nullable: true,
          ),
        ],
        risk: Risk.write,
        handler: (args, ctx) async => 'scheduled',
      ),
    ];
    final generated = structuredActionsAgentTools;
    expect(generated, hasLength(3));
    for (final tool in handWritten) {
      final match = generated.singleWhere(
        (candidate) => candidate.name == tool.name,
      );
      expect(match.toToolDefinition(), tool.toToolDefinition());
      expect(match.risk, tool.risk);
      expect(match.requiresConfirmation, tool.requiresConfirmation);
      expect(match.needsConfirmation, tool.needsConfirmation);
    }
  });

  test('the generated create_order delivers typed records', () async {
    createOrderRuns = 0;
    receivedOrderLines = null;
    final message = await _runGenerated(
      name: 'create_order',
      argumentsJson:
          '{"lines":[{"productId":"P1","quantity":2,"note":"fragile"},'
          '{"productId":"P2","quantity":3}]}',
      callId: 'call_gen_ok',
      onConfirm: (_) async => true,
    );
    expect(message.content, jsonEncode('created'));
    expect(createOrderRuns, 1);
    expect(receivedOrderLines, isA<List<OrderLine>>());
    expect(
      receivedOrderLines!
          .map((line) => (line.productId, line.quantity, line.note))
          .toList(),
      [('P1', 2, 'fragile'), ('P2', 3, null)],
    );
  });

  test('the generated send_delivery receives the nested record', () async {
    deliveryRuns = 0;
    receivedDelivery = null;
    final message = await _runGenerated(
      name: 'send_delivery',
      argumentsJson:
          '{"delivery":{"shipment":{"carrier":"DHL","price":5},'
          '"lines":[{"productId":"P1","quantity":1}]}}',
      callId: 'call_delivery',
    );
    expect(message.content, jsonEncode('sent'));
    expect(deliveryRuns, 1);
    final delivery = receivedDelivery!;
    expect(delivery.shipment.carrier, 'DHL');
    // A whole number arrives as int and still fills the double field.
    expect(delivery.shipment.price, 5.0);
    // An absent optional field keeps its constructor default.
    expect(delivery.shipment.priority, Priority.low);
    expect(delivery.lines.single.productId, 'P1');
    expect(delivery.lines.single.quantity, 1);
  });

  test('the generated schedule_pickup receives DateTime values', () async {
    pickupRuns = 0;
    await _runGenerated(
      name: 'schedule_pickup',
      argumentsJson:
          '{"pickupAt":"2026-12-14t09:30:00.5z","expiry":"2026-12-20",'
          '"promoEnds":"2026-12-31",'
          '"alternates":["2026-12-14T09:30:00+02:00"]}',
      callId: 'call_pickup',
    );
    expect(pickupRuns, 1);
    // A lowercase t and z still parse, and the fraction survives.
    expect(receivedPickupAt, DateTime.utc(2026, 12, 14, 9, 30, 0, 500));
    // A marked date arrives as local midnight of that day.
    expect(receivedExpiry, DateTime(2026, 12, 20));
    expect(receivedPromoEnds, '2026-12-31');
    // A date-time with an offset arrives as the UTC instant.
    expect(receivedAlternates!.single, DateTime.utc(2026, 12, 14, 7, 30));
  });

  test('an invalid nested argument on a generated tool is rejected', () async {
    createOrderRuns = 0;
    final message = await _runGenerated(
      name: 'create_order',
      argumentsJson: '{"lines":[{"productId":"P1","quantity":"2"}]}',
      callId: 'call_gen_bad',
      onConfirm: (_) async => true,
    );
    expect(createOrderRuns, 0);
    expect(
      message.content,
      "Parameter 'lines' item at index 0 property 'quantity' must be an "
      'integer.',
    );
  });
}

/// Runs one tool call against the generated tools and returns the tool
/// message sent back to the model.
Future<Message> _runGenerated({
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
    tools: AgentToolRegistry()..addAll(structuredActionsAgentTools),
    isAuthenticated: () => true,
    onConfirm: onConfirm,
  ).send('Go');
  expect(result.finalText, 'Done.');
  expect(result.stopReason, TurnStopReason.completed);
  return provider.requests[1].history[2];
}
