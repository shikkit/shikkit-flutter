// GENERATED CODE - DO NOT MODIFY BY HAND
// Checked-in generator output for equivalence tests.
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';

import 'equivalence_actions.dart';

final List<AgentTool> equivalenceActionsAgentTools = [
  AgentTool(
    name: 'get_item_status',
    description: 'Look up the status of an item',
    params: [ParamSpec.string('id', 'Item id', required: true)],
    risk: Risk.read,
    handler: (args, ctx) => getItemStatus(args['id'] as String),
  ),
  AgentTool(
    name: 'submit_request',
    description: 'Submit a request',
    params: [ParamSpec.string('id', 'Request id', required: true)],
    risk: Risk.critical,
    requiresConfirmation: true,
    handler: (args, ctx) => submitRequest(args['id'] as String),
  ),
  AgentTool(
    name: 'listRecords',
    description: 'List matching records',
    params: [ParamSpec.string('query', 'Query', required: true)],
    risk: Risk.read,
    resultView: ResultView(fields: ['id'], maxItems: 2, itemsKey: 'items'),
    handler: (args, ctx) => listRecords(args['query'] as String),
  ),
  AgentTool(
    name: 'place_order_request',
    description: 'Place an order request',
    params: [ParamSpec.string('id', 'Order id', required: true)],
    risk: Risk.critical,
    requiresConfirmation: true,
    confirmationText: 'Place your order.',
    handler: (args, ctx) => placeOrderRequest(args['id'] as String),
  ),
];
