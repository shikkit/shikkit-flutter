// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:b2c_commerce_starter/src/tools/tool_results.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/fake_store.dart';
import 'fixtures/sample_data.dart';

const _ctx = ActionContext(toolCallId: 'call-1', idempotencyKey: 'call-1');

void main() {
  test(
    'quantity, price, items, address, and payment changes go stale',
    () async {
      await _stale('quantity', ['items'], (store) {
        store.cart = _cart(quantity: 2, totalMinor: 79900);
      });
      await _stale('unit price', ['items'], (store) {
        store.cart = _cart(unitMinor: 80000, totalMinor: 79900);
      });
      await _stale('total', ['total'], (store) {
        store.cart = _cart(totalMinor: 100);
      });
      await _stale('added line', ['items'], (store) {
        final price = Money(amountMinor: 79900, currencyCode: 'EGP');
        final extra = CartLine(
          lineId: 'line-2',
          productId: 'hat-1',
          name: 'Hat',
          variantLabel: '',
          quantity: 1,
          unitPrice: price,
          lineTotal: price,
        );
        store.cart = Cart(
          lines: [...sampleCart().lines, extra],
          subtotal: price,
          total: price,
          currencyCode: 'EGP',
        );
      });
      await _stale('address', ['address'], (store) {
        store.addresses[0] = const Address(
          id: 'addr-home',
          label: 'Home, Cairo',
          recipient: 'Ada Lovelace',
          line1: '99 Other Road',
          city: 'Cairo',
          country: 'EG',
          phone: '+201000000000',
        );
      });
      await _stale('payment', ['payment'], (store) {
        final cash = store.paymentMethods[1];
        final visa = store.paymentMethods[0];
        store.paymentMethods
          ..clear()
          ..addAll([cash, visa]);
      }, payments: [_visa(), _cash()]);
    },
  );

  test('a later prepare creates a fresh draft with the new cart', () async {
    final store = _store();
    final tools = _tools(store);
    final first = (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;
    store.cart = _cart(quantity: 2);

    final stale = await tools.submit.handler({'draft_id': first.draftId}, _ctx);
    expect(_view(stale, tools.submit)['status'], 'stale');
    expect(first.state, CommitPhase.changesDetected);

    final second = (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;
    expect(second.draftId, isNot(first.draftId));
    expect(second.checkoutKey, isNot(first.checkoutKey));
    expect(second.cart.lines.single.quantity, 2);
    expect(second.state, CommitPhase.ready);

    final placed = await tools.submit.handler({
      'draft_id': second.draftId,
    }, _ctx);
    expect(placed, isA<Order>());
    expect(store.orders, hasLength(1));
  });

  test('an unchanged cart submits and each submit reads once', () async {
    final store = _store();
    final tools = _tools(store);
    final draft = (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;
    final carts = _count(store, 'getCart');
    final options = _count(store, 'loadCheckoutOptions');
    final submits = _count(store, 'submitOrder');

    final raw = await tools.submit.handler({'draft_id': draft.draftId}, _ctx);

    expect(raw, isA<Order>());
    expect(_count(store, 'getCart'), carts + 1);
    expect(_count(store, 'loadCheckoutOptions'), options + 1);
    expect(_count(store, 'submitOrder'), submits + 1);
    expect(draft.state, CommitPhase.committed);
  });
}

Future<void> _stale(
  String label,
  List<String> changed,
  void Function(FakeStore store) mutate, {
  List<PaymentMethod>? payments,
}) async {
  final store = _store(payments: payments);
  final tools = _tools(store);
  final draft = (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;
  mutate(store);
  final carts = _count(store, 'getCart');
  final options = _count(store, 'loadCheckoutOptions');
  final submits = _count(store, 'submitOrder');

  final raw = await tools.submit.handler({'draft_id': draft.draftId}, _ctx);

  expect(_view(raw, tools.submit), {
    'status': 'stale',
    'changed': changed,
  }, reason: label);
  expect(raw, isA<ToolNotice>());
  expect(
    store.calls.where((call) => call.name == 'submitOrder'),
    hasLength(submits),
  );
  expect(_count(store, 'getCart'), carts + 1, reason: label);
  expect(_count(store, 'loadCheckoutOptions'), options + 1, reason: label);
  expect(draft.state, CommitPhase.changesDetected, reason: label);
  expect(store.orders, isEmpty, reason: label);
}

FakeStore _store({List<PaymentMethod>? payments}) {
  return FakeStore(
    cart: sampleCart(),
    addresses: [sampleAddress()],
    paymentMethods: payments ?? [samplePayment()],
  );
}

_Checkout _tools(FakeStore store) {
  final preset = EcommercePreset(mapping: store.mapping);
  return _Checkout(
    preset.tools.singleWhere((tool) => tool.name == 'prepare_order'),
    preset.tools.singleWhere((tool) => tool.name == 'submit_order'),
  );
}

class _Checkout {
  _Checkout(this.prepare, this.submit);

  final AgentTool prepare;
  final AgentTool submit;
}

Cart _cart({int quantity = 1, int unitMinor = 79900, int? totalMinor}) {
  final unit = Money(amountMinor: unitMinor, currencyCode: 'EGP');
  final lineTotal = Money(
    amountMinor: unitMinor * quantity,
    currencyCode: 'EGP',
  );
  final total = Money(
    amountMinor: totalMinor ?? lineTotal.amountMinor,
    currencyCode: 'EGP',
  );
  return Cart(
    lines: [
      CartLine(
        lineId: 'line-1',
        productId: 'shoe-1',
        variantId: 'v40',
        name: 'Running Shoe',
        variantLabel: '40',
        quantity: quantity,
        unitPrice: unit,
        lineTotal: lineTotal,
        imageUrl: 'https://example.com/shoe.png',
      ),
    ],
    subtotal: total,
    total: total,
    currencyCode: 'EGP',
  );
}

PaymentMethod _visa() => samplePayment();

PaymentMethod _cash() {
  return const PaymentMethod(
    id: 'pm-cash',
    label: 'Cash on delivery',
    kind: PaymentKind.cashOnDelivery,
  );
}

int _count(FakeStore store, String name) {
  return store.calls.where((call) => call.name == name).length;
}

Map<String, Object?> _view(Object? raw, AgentTool tool) {
  return tool.resultMapper!(raw) as Map<String, Object?>;
}
