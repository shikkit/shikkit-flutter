// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';
import 'package:b2c_commerce_starter/src/tools/tool_results.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/fake_store.dart';
import 'fixtures/sample_data.dart';

const _ctx = ActionContext(toolCallId: 'call-1', idempotencyKey: 'call-1');

/// What `submit_order` reports about the value it returned. The model is
/// told an earlier call succeeded only when an order was placed.
void main() {
  late List<AgentTool> tools;

  setUp(() {
    final store = FakeStore(
      cart: sampleCart(),
      addresses: [sampleAddress()],
      paymentMethods: [samplePayment()],
    );
    tools = EcommercePreset(
      mapping: StoreMapping(
        getCart: store.getCart,
        loadCheckoutOptions: () async => CheckoutOptions(
          addresses: [sampleAddress()],
          paymentMethods: [samplePayment()],
        ),
        submitOrder: store.submitOrder,
      ),
    ).tools;
  });

  AgentTool tool(String name) => tools.singleWhere((t) => t.name == name);

  test('submit_order declares the outcome of what it returns', () {
    final outcomeOf = tool('submit_order').outcomeOf;
    expect(outcomeOf, isNotNull);

    final rows = <(String name, Object? value, ReturnedOutcome outcome)>[
      ('an order', sampleOrder(), ReturnedOutcome.succeeded),
      (
        'a notice that the order was placed before',
        const ToolNotice(status: 'placed', data: {'order_reference': 'o-1'}),
        ReturnedOutcome.succeeded,
      ),
      (
        'a notice of an unknown outcome',
        const ToolNotice(status: 'unknown_outcome'),
        ReturnedOutcome.unknown,
      ),
      for (final status in [
        'rejected',
        'stale',
        'draft_not_found',
        'out_of_stock',
        'invalid',
        'declined',
        'unavailable',
      ])
        (
          'a $status notice',
          ToolNotice(status: status),
          ReturnedOutcome.failed,
        ),
      ('nothing', null, ReturnedOutcome.unknown),
      ('a text', 'placed', ReturnedOutcome.unknown),
      (
        'a map that is not a notice',
        {'status': 'placed'},
        ReturnedOutcome.unknown,
      ),
    ];
    for (final row in rows) {
      expect(outcomeOf!(row.$2), row.$3, reason: '${row.$1} is ${row.$3.name}');
    }
  });

  test('an order the checkout placed is succeeded', () async {
    final prepared = await tool('prepare_order').handler(const {}, _ctx);
    final draft = prepared! as OrderDraft;

    final placed = await tool(
      'submit_order',
    ).handler({'draft_id': draft.draftId}, _ctx);

    expect(placed, isA<Order>());
    expect(tool('submit_order').outcomeOf!(placed), ReturnedOutcome.succeeded);
  });

  test('a submission that places nothing is failed', () async {
    final missing = await tool(
      'submit_order',
    ).handler(const {'draft_id': 'missing'}, _ctx);

    expect((missing as ToolNotice).status, 'draft_not_found');
    expect(tool('submit_order').outcomeOf!(missing), ReturnedOutcome.failed);
  });

  test('no other action declares an outcome', () {
    expect(
      tools
          .where((tool) => tool.name != 'submit_order')
          .where((tool) => tool.outcomeOf != null),
      isEmpty,
    );
  });
}
