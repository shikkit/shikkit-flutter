import 'package:shikkit_annotations/shikkit_annotations.dart';

/// How many times [getItemStatus] has run.
int itemStatusRuns = 0;

/// How many times [submitRequest] has run.
int submitRequestRuns = 0;

/// How many times [listRecords] has run.
int listRecordsRuns = 0;

/// How many times [placeOrderRequest] has run.
int placeOrderRequestRuns = 0;

/// Looks up an item status.
@AgentAction(
  description: 'Look up the status of an item',
  name: 'get_item_status',
)
Future<String> getItemStatus(@Param('Item id') String id) async {
  itemStatusRuns++;
  return 'open:$id';
}

/// Submits a request. Critical actions require confirmation.
@AgentAction(
  description: 'Submit a request',
  risk: Risk.critical,
  requiresConfirmation: true,
  name: 'submit_request',
)
Future<String> submitRequest(@Param('Request id') String id) async {
  submitRequestRuns++;
  return 'submitted:$id';
}

/// Lists matching records. The view keeps two ids from `items`.
@AgentAction(
  description: 'List matching records',
  resultView: ResultView(fields: ['id'], maxItems: 2, itemsKey: 'items'),
)
Future<Map<String, Object?>> listRecords(@Param('Query') String query) async {
  listRecordsRuns++;
  return {
    'items': [
      {'id': 'a', 'detail': 'one'},
      {'id': 'b', 'detail': 'two'},
      {'id': 'c', 'detail': 'three'},
    ],
  };
}

/// Places an order request. Critical actions require confirmation.
@AgentAction(
  description: 'Place an order request',
  risk: Risk.critical,
  requiresConfirmation: true,
  confirmationText: 'Place your order.',
  name: 'place_order_request',
)
Future<String> placeOrderRequest(@Param('Order id') String id) async {
  placeOrderRequestRuns++;
  return 'ordered:$id';
}
