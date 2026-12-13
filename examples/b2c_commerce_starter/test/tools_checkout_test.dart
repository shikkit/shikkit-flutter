import 'dart:convert';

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
  group('prepare_order', () {
    test('empty cart returns cart_empty and stores no draft', () async {
      final store = FakeStore();
      final tools = _checkout(store);

      final raw = await tools.prepare.handler(const {}, _ctx);

      expect(_view(raw, tools.prepare), {'status': 'cart_empty'});
      expect(raw, isA<ToolNotice>());
      final again = await tools.submit.handler(const {
        'draft_id': 'missing',
      }, _ctx);
      expect(_view(again, tools.submit)['status'], 'draft_not_found');
      expect(store.calls.where((call) => call.name == 'submitOrder'), isEmpty);
    });

    test('needs_details lists saved address labels', () async {
      final home = _address('a1', 'Home, Cairo');
      final work = _address('a2', 'Work, Giza');
      final visa = samplePayment();
      final cash = _cash();

      final none = _custom(addresses: const [], payments: [visa]);
      final noAddress = await none.prepare.handler(const {}, _ctx);
      expect(_view(noAddress, none.prepare), {
        'status': 'needs_details',
        'missing': ['delivery_address'],
        'saved_addresses': <Object?>[],
        'saved_payment_methods': [
          {'id': visa.id, 'label': visa.label},
        ],
      });

      final several = _custom(addresses: [home, work], payments: [visa]);
      final ambiguous = await several.prepare.handler(const {}, _ctx);
      expect(_view(ambiguous, several.prepare)['missing'], [
        'delivery_address',
      ]);
      expect(_view(ambiguous, several.prepare)['saved_addresses'], [
        {'id': 'a1', 'label': 'Home, Cairo'},
        {'id': 'a2', 'label': 'Work, Giza'},
      ]);

      final inline = _checkout(
        FakeStore(
          cart: sampleCart(),
          addresses: [sampleAddress()],
          paymentMethods: [visa],
        ),
      );
      final partial = await inline.prepare.handler(const {
        'recipient': 'Ada',
        'city': 'Cairo',
        'country': 'EG',
      }, _ctx);
      expect(_view(partial, inline.prepare)['status'], 'needs_details');
      expect(_view(partial, inline.prepare)['missing'], ['delivery_address']);

      final payments = _custom(addresses: [home], payments: [visa, cash]);
      final pay = await payments.prepare.handler(const {}, _ctx);
      expect(_view(pay, payments.prepare)['missing'], ['payment_method']);
      expect(_view(pay, payments.prepare)['saved_payment_methods'], [
        {'id': visa.id, 'label': visa.label},
        {'id': cash.id, 'label': cash.label},
      ]);
    });

    test(
      'resolves explicit id, then inline, then default, then only choice',
      () async {
        final home = sampleAddress();
        final work = _address(
          'addr-work',
          'Work, Giza',
          city: 'Giza',
          line1: '2 Office',
        );
        final visa = samplePayment();
        final cash = _cash();

        final explicit = _custom(
          addresses: [home, work],
          payments: [visa, cash],
          defaultAddressId: home.id,
          defaultPaymentMethodId: visa.id,
        );
        final chosen = await explicit.prepare.handler({
          'address_id': work.id,
          'payment_method_id': cash.id,
          'recipient': 'Someone Else',
          'line1': '9 Other Road',
          'city': 'Alexandria',
          'country': 'EG',
        }, _ctx);
        final explicitDraft = chosen! as OrderDraft;
        expect(explicitDraft.address.id, work.id);
        expect(explicitDraft.address.line1, '2 Office');
        expect(explicitDraft.paymentMethod!.id, cash.id);

        final inline = _checkout(
          FakeStore(
            cart: sampleCart(),
            addresses: [home],
            paymentMethods: [visa],
          ),
        );
        final typed = await inline.prepare.handler(const {
          'recipient': 'Grace Hopper',
          'line1': '9 Other Road',
          'city': 'Giza',
          'country': 'EG',
        }, _ctx);
        final inlineDraft = typed! as OrderDraft;
        expect(inlineDraft.address.id, isNull);
        expect(inlineDraft.address.city, 'Giza');
        expect(inlineDraft.address.line1, '9 Other Road');
        expect(inlineDraft.paymentMethod!.id, visa.id);

        final fallback = _custom(
          addresses: [home, work],
          payments: [visa, cash],
          defaultAddressId: work.id,
          defaultPaymentMethodId: cash.id,
        );
        final byDefault =
            (await fallback.prepare.handler(const {}, _ctx))! as OrderDraft;
        expect(byDefault.address.id, work.id);
        expect(byDefault.paymentMethod!.id, cash.id);

        final only = _custom(addresses: [home], payments: [visa]);
        final single =
            (await only.prepare.handler(const {}, _ctx))! as OrderDraft;
        expect(single.address.id, home.id);
        expect(single.paymentMethod!.id, visa.id);
      },
    );

    test('inline address without checkout options has no payment', () async {
      final store = FakeStore(cart: sampleCart());
      final tools = _harness(
        StoreMapping(getCart: store.getCart, submitOrder: store.submitOrder),
      );

      final raw = await tools.prepare.handler(const {
        'recipient': 'Ada Lovelace',
        'line1': '1 Harbor Road',
        'city': 'Cairo',
        'country': 'EG',
      }, _ctx);
      final draft = raw! as OrderDraft;
      expect(draft.paymentMethod, isNull);

      final submitted = await tools.submit.handler({
        'draft_id': draft.draftId,
      }, _ctx);
      expect(submitted, isA<Order>());
      final request =
          store.calls
                  .where((call) => call.name == 'submitOrder')
                  .single
                  .arguments['request']!
              as OrderRequest;
      expect(request.paymentMethod, isNull);
      expect(request.checkoutKey, draft.checkoutKey);
    });

    test('ready view hides the full address, phone, and image', () async {
      final store = FakeStore(
        cart: sampleCart(),
        addresses: [sampleAddress()],
        paymentMethods: [samplePayment()],
      );
      final tools = _checkout(store);
      final raw = await tools.prepare.handler(const {}, _ctx);
      final draft = raw! as OrderDraft;
      expect(draft.checkoutKey, matches(RegExp(r'^[0-9a-f]{32}$')));

      final view = _view(raw, tools.prepare);
      expect(view['status'], 'ready');
      expect(view['draft_id'], draft.draftId);
      expect(view['items'], 1);
      expect(view['total'], 'EGP 799.00');
      expect(view['address'], 'Home, Cairo');
      expect(view['payment'], 'Visa ending 4242');
      expect(view['next'], contains('submit_order'));
      final encoded = jsonEncode(view);
      expect(encoded, isNot(contains('1 Harbor Road')));
      expect(encoded, isNot(contains('+201000000000')));
      expect(encoded, isNot(contains('https://example.com/shoe.png')));

      final inline = _harness(
        StoreMapping(
          getCart: () async => sampleCart(),
          submitOrder: (request) async => sampleOrder(),
        ),
      );
      final typed = await inline.prepare.handler(const {
        'recipient': 'Ada Lovelace',
        'line1': '1 Harbor Road',
        'city': 'Cairo',
        'country': 'EG',
        'phone': '+201000000000',
      }, _ctx);
      final inlineView = _view(typed, inline.prepare);
      expect(inlineView['address'], 'Cairo');
      expect(inlineView.containsKey('payment'), isFalse);
      final inlineJson = jsonEncode(inlineView);
      expect(inlineJson, isNot(contains('1 Harbor Road')));
      expect(inlineJson, isNot(contains('+201000000000')));
      expect(inlineJson, isNot(contains('Ada Lovelace')));
    });

    test('inline address fields are sanitized before the draft', () async {
      final tools = _harness(
        StoreMapping(
          getCart: () async => sampleCart(),
          loadCheckoutOptions: () async =>
              CheckoutOptions(paymentMethods: [samplePayment()]),
          submitOrder: (request) async => sampleOrder(),
        ),
      );

      final raw = await tools.prepare.handler({
        'recipient': 'Ada\u0001\u202E Lovelace',
        'line1': '1\u200B Harbor\nRoad',
        'city': 'Cairo',
        'country': 'EG',
      }, _ctx);

      final draft = raw! as OrderDraft;
      expect(draft.address.recipient, 'Ada Lovelace');
      expect(draft.address.line1, '1 Harbor Road');
    });

    test('allowInlineAddress false omits inline parameters', () {
      final store = FakeStore(
        cart: sampleCart(),
        addresses: [sampleAddress()],
        paymentMethods: [samplePayment()],
      );
      final tools = _harness(
        store.mapping,
        config: const CommerceConfig(allowInlineAddress: false),
      );

      expect(tools.prepare.params.map((param) => param.name), [
        'address_id',
        'payment_method_id',
      ]);
      expect(
        tools.prepare.params.every((param) => param.required == false),
        isTrue,
      );
    });
  });

  group('submit_order', () {
    test('schema is critical confirmation of draft_id only', () {
      final tools = _checkout(
        FakeStore(
          cart: sampleCart(),
          addresses: [sampleAddress()],
          paymentMethods: [samplePayment()],
        ),
      );

      expect(tools.prepare.risk, Risk.read);
      expect(tools.prepare.requiresConfirmation, isFalse);
      expect(tools.submit.params.map((param) => param.name), ['draft_id']);
      expect(tools.submit.params.single.required, isTrue);
      expect(tools.submit.risk, Risk.critical);
      expect(tools.submit.requiresConfirmation, isTrue);
      final names = [
        ...tools.prepare.params.map((param) => param.name),
        ...tools.submit.params.map((param) => param.name),
      ];
      expect(names, isNot(contains('card_number')));
      expect(names, isNot(contains('cvv')));
      expect(names, isNot(contains('cvc')));
      expect(names, isNot(contains('pan')));
      expect(tools.prepare.description.toLowerCase(), contains('saved'));
      expect(tools.submit.description.toLowerCase(), contains('confirm'));
    });

    test('unknown or expired draft returns draft_not_found', () async {
      final clock = _Clock();
      final store = FakeStore(
        cart: sampleCart(),
        addresses: [sampleAddress()],
        paymentMethods: [samplePayment()],
      );
      final tools = _checkout(store, clock: () => clock.now);

      final missing = await tools.submit.handler(const {
        'draft_id': 'nope',
      }, _ctx);
      expect(_view(missing, tools.submit), {'status': 'draft_not_found'});

      final raw = await tools.prepare.handler(const {}, _ctx);
      final draft = raw! as OrderDraft;
      clock.now = clock.now.add(const Duration(minutes: 30, seconds: 1));
      final expired = await tools.submit.handler({
        'draft_id': draft.draftId,
      }, _ctx);
      expect(_view(expired, tools.submit), {'status': 'draft_not_found'});
      expect(store.orders, isEmpty);
      expect(store.calls.where((call) => call.name == 'submitOrder'), isEmpty);
    });

    test('definitive host failures mark the draft failed', () async {
      for (final failure in [
        (CommerceFailure.declined, 'declined', 'Card declined'),
        (CommerceFailure.rejected, 'rejected', 'Cannot deliver'),
        (CommerceFailure.outOfStock, 'out_of_stock', 'Out of stock'),
      ]) {
        final store = FakeStore(
          cart: sampleCart(),
          addresses: [sampleAddress()],
          paymentMethods: [samplePayment()],
        );
        final tools = _checkout(store);
        final draft =
            (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;
        final lines = store.cart.lines.length;
        store.failNextSubmitWith(CommerceException(failure.$1, failure.$3));

        final raw = await tools.submit.handler({
          'draft_id': draft.draftId,
        }, _ctx);

        expect(_view(raw, tools.submit), {
          'status': failure.$2,
          'message': failure.$3,
        });
        expect(store.orders, isEmpty);
        expect(store.cart.lines, hasLength(lines));
        expect(draft.state, CommitPhase.failed);
      }
    });

    test('success returns placed and the order', () async {
      final store = FakeStore(
        cart: sampleCart(),
        addresses: [sampleAddress()],
        paymentMethods: [samplePayment()],
      );
      final tools = _checkout(store);
      final draft =
          (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;

      final raw = await tools.submit.handler({'draft_id': draft.draftId}, _ctx);

      expect(raw, isA<Order>());
      final order = raw! as Order;
      expect(order.reference, 'ord-1');
      expect(_view(raw, tools.submit), {
        'status': 'placed',
        'order_reference': 'ord-1',
        'total': 'EGP 799.00',
      });
      expect(draft.state, CommitPhase.committed);
      expect(store.orders, [order]);
      final request =
          store.calls
                  .lastWhere((call) => call.name == 'submitOrder')
                  .arguments['request']!
              as OrderRequest;
      expect(request.checkoutKey, draft.checkoutKey);
      expect(request.cart.total.amountMinor, sampleCart().total.amountMinor);
    });
  });

  test('submitOrder without an address source throws StateError', () {
    expect(
      () => EcommercePreset(
        mapping: StoreMapping(
          getCart: () async => sampleCart(),
          submitOrder: (request) async => sampleOrder(),
        ),
        config: const CommerceConfig(allowInlineAddress: false),
      ),
      throwsA(isA<StateError>()),
    );
  });

  test('dispose clears drafts', () async {
    final store = FakeStore(
      cart: sampleCart(),
      addresses: [sampleAddress()],
      paymentMethods: [samplePayment()],
    );
    final tools = _checkout(store);
    final draft = (await tools.prepare.handler(const {}, _ctx))! as OrderDraft;

    tools.preset.dispose();

    final raw = await tools.submit.handler({'draft_id': draft.draftId}, _ctx);
    expect(_view(raw, tools.submit), {'status': 'draft_not_found'});
  });

  test('checkout tools are registered only together with submitOrder', () {
    final searchOnly = EcommercePreset(
      mapping: StoreMapping(
        searchProducts: (query) async =>
            ProductSearchResult(products: const [], query: query.text),
      ),
    );
    expect(searchOnly.tools.map((tool) => tool.name), ['search_products']);

    final ordering = EcommercePreset(
      mapping: FakeStore(
        cart: sampleCart(),
        addresses: [sampleAddress()],
        paymentMethods: [samplePayment()],
      ).mapping,
    );
    expect(ordering.tools.map((tool) => tool.name), [
      'search_products',
      'get_cart',
      'add_to_cart',
      'update_cart_line',
      'remove_cart_line',
      'prepare_order',
      'submit_order',
    ]);
  });
}

class _Clock {
  DateTime now = DateTime.utc(2026, 1, 1);
}

class _Checkout {
  _Checkout(this.preset, this.prepare, this.submit);

  final EcommercePreset preset;
  final AgentTool prepare;
  final AgentTool submit;
}

_Checkout _checkout(FakeStore store, {DateTime Function()? clock}) {
  return _harness(store.mapping, clock: clock);
}

_Checkout _harness(
  StoreMapping mapping, {
  CommerceConfig config = const CommerceConfig(),
  DateTime Function()? clock,
}) {
  final preset = EcommercePreset(
    mapping: mapping,
    config: config,
    clock: clock,
  );
  return _Checkout(
    preset,
    preset.tools.singleWhere((tool) => tool.name == 'prepare_order'),
    preset.tools.singleWhere((tool) => tool.name == 'submit_order'),
  );
}

_Checkout _custom({
  required List<Address> addresses,
  required List<PaymentMethod> payments,
  String? defaultAddressId,
  String? defaultPaymentMethodId,
}) {
  final store = FakeStore(cart: sampleCart());
  return _harness(
    StoreMapping(
      getCart: store.getCart,
      loadCheckoutOptions: () async => CheckoutOptions(
        addresses: addresses,
        paymentMethods: payments,
        defaultAddressId: defaultAddressId,
        defaultPaymentMethodId: defaultPaymentMethodId,
      ),
      submitOrder: store.submitOrder,
    ),
  );
}

Address _address(String id, String label, {String? city, String? line1}) {
  return Address(
    id: id,
    label: label,
    recipient: 'Ada Lovelace',
    line1: line1 ?? '1 Harbor Road',
    city: city ?? 'Cairo',
    country: 'EG',
  );
}

PaymentMethod _cash() {
  return const PaymentMethod(
    id: 'pm-cash',
    label: 'Cash on delivery',
    kind: PaymentKind.cashOnDelivery,
  );
}

Map<String, Object?> _view(Object? raw, AgentTool tool) {
  return tool.resultMapper!(raw) as Map<String, Object?>;
}
