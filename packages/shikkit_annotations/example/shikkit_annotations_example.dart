import 'package:shikkit_annotations/shikkit_annotations.dart';

enum ItemState { open, closed }

@AgentAction(description: 'Look up the status of an item', risk: Risk.read)
Future<Map<String, Object?>> getItemStatus(@Param('Item id') String id) async {
  return {'id': id, 'status': 'open'};
}

@AgentAction(
  description: 'Submit a request',
  risk: Risk.critical,
  requiresConfirmation: true,
)
Future<Map<String, Object?>> submitRequest(
  @Param('Request id') String id,
  ActionContext ctx,
) async {
  return {'id': id, 'idempotencyKey': ctx.idempotencyKey};
}

@AgentAction(
  description: 'Search records',
  risk: Risk.read,
  resultView: ResultView(
    fields: ['id', 'label'],
    maxItems: 5,
    itemsKey: 'entries',
    maxChars: 2000,
  ),
)
Future<Map<String, Object?>> searchRecords(@Param('Query') String query) async {
  return {
    'query': query,
    'entries': [
      {'id': '1', 'label': 'alpha', 'detail': 'kept by the host'},
    ],
  };
}

@AgentAction(description: 'Tag an item', risk: Risk.read)
Future<String> tagItem(
  @Param('Item state') ItemState state,
  @Param('Labels') List<String> labels, {
  @Param('Optional note') String? note,
}) async {
  return '${state.name}:${labels.join(',')}:${note ?? ''}';
}

/// Calls the annotated actions with local data.
Future<void> main() async {
  final status = await getItemStatus('abc');
  final tagged = await tagItem(ItemState.open, const ['alpha', 'beta']);
  final submitted = await submitRequest(
    'abc',
    const ActionContext(idempotencyKey: 'key-1', toolCallId: 'call-1'),
  );
  final records = await searchRecords('alpha');
  if (status['id'] != 'abc' || tagged.isEmpty || submitted['id'] != 'abc') {
    throw StateError('Example actions returned unexpected data.');
  }
  final entries = records['entries'];
  if (records['query'] != 'alpha' || entries is! List || entries.isEmpty) {
    throw StateError('Example search returned unexpected data.');
  }
}
