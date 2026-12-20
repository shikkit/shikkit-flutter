// GENERATED CODE - DO NOT MODIFY BY HAND
// Checked-in generator output for equivalence tests.
import 'package:shikkit_annotations/shikkit_annotations.dart' as _annotations;
import 'package:shikkit_core/shikkit_core.dart' as _core;

import 'equivalence_actions.dart';

final List<_core.AgentTool> equivalenceActionsAgentTools = [
  _core.AgentTool(
    name: 'get_item_status',
    description: 'Look up the status of an item',
    params: [_core.ParamSpec.string('id', 'Item id', required: true)],
    risk: _annotations.Risk.read,
    handler: (args, ctx) => getItemStatus(args['id'] as String),
  ),
  _core.AgentTool(
    name: 'submit_request',
    description: 'Submit a request',
    params: [_core.ParamSpec.string('id', 'Request id', required: true)],
    risk: _annotations.Risk.critical,
    requiresConfirmation: true,
    handler: (args, ctx) => submitRequest(args['id'] as String),
  ),
  _core.AgentTool(
    name: 'listRecords',
    description: 'List matching records',
    params: [_core.ParamSpec.string('query', 'Query', required: true)],
    risk: _annotations.Risk.read,
    resultView: _annotations.ResultView(
      fields: ['id'],
      maxItems: 2,
      itemsKey: 'items',
    ),
    handler: (args, ctx) => listRecords(args['query'] as String),
  ),
  _core.AgentTool(
    name: 'place_order_request',
    description: 'Place an order request',
    params: [_core.ParamSpec.string('id', 'Order id', required: true)],
    risk: _annotations.Risk.critical,
    requiresConfirmation: true,
    confirmationText: 'Place your order.',
    handler: (args, ctx) => placeOrderRequest(args['id'] as String),
  ),
];
