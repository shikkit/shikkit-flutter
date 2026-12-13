import 'dart:convert';

import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/semantics_flags.dart';
import '../fixtures/chat_harness.dart';
import '../fixtures/fake_store.dart';
import '../fixtures/sample_data.dart';
import '../fixtures/scripted_provider.dart';

void main() {
  final strings = CommerceStrings.en;

  testWidgets('every card lays out at 200% text scale without overflow', (
    tester,
  ) async {
    final cards = <Widget>[
      ProductResultsCard(
        result: ProductSearchResult(
          products: [_shoe(name: 'Lightweight trainer ' * 4)],
          totalCount: 8,
          query: 'very long search query for sandals',
        ),
      ),
      CartSummaryCard(cart: sampleCart()),
      OrderConfirmationDetail(draft: _draft()),
      OrderPlacedCard(order: sampleOrder()),
    ];

    for (final card in cards) {
      await pumpCard(tester, card, textScale: 2);
      expect(tester.takeException(), isNull, reason: '$card');
    }
  });

  testWidgets(
    'each product row is one semantics node with name, price, and availability',
    (tester) async {
      final handle = tester.ensureSemantics();
      final product = _shoe();

      await pumpCard(
        tester,
        ProductResultsCard(
          result: ProductSearchResult(products: [product], query: 'shoe'),
          onProductTap: (_) {},
        ),
      );

      final node = tester.getSemantics(
        find.bySemanticsLabel(RegExp(product.name)),
      );
      final data = node.getSemanticsData();
      expect(find.bySemanticsLabel(RegExp(product.name)), findsOneWidget);
      expect(data.label, contains(product.name));
      expect(data.label, contains(product.price.displayText));
      expect(data.label, contains(strings.inStock));
      expect(semanticsIsButton(data), isTrue);
      expect(data.hint.trim(), isNotEmpty);

      await pumpCard(
        tester,
        ProductResultsCard(
          result: ProductSearchResult(products: [product], query: 'shoe'),
        ),
      );
      final plain = tester
          .getSemantics(find.bySemanticsLabel(RegExp(product.name)))
          .getSemanticsData();
      expect(semanticsIsButton(plain), isFalse);
      handle.dispose();
    },
  );

  testWidgets(
    'a cart line is read as name, variant, quantity, and line total',
    (tester) async {
      final handle = tester.ensureSemantics();
      final cart = sampleCart();
      final line = cart.lines.single;

      await pumpCard(tester, CartSummaryCard(cart: cart));

      final data = tester
          .getSemantics(find.bySemanticsLabel(RegExp(line.name)))
          .getSemanticsData();
      expect(find.bySemanticsLabel(RegExp(line.name)), findsOneWidget);
      expect(data.label, contains(line.name));
      expect(data.label, contains(line.variantLabel));
      expect(data.label, contains('${line.quantity}'));
      expect(data.label, contains(line.lineTotal.displayText));
      handle.dispose();
    },
  );

  testWidgets('the confirmation detail is read before the accept control', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final store = FakeStore(
      products: [_shoe()],
      cart: sampleCart(),
      addresses: [sampleAddress()],
      paymentMethods: [samplePayment()],
    );
    final chat = await pumpShopChat(
      tester,
      store: store,
      provider: _untilSubmit(),
    );

    await typeAndSend(tester, 'check out');
    await untilPhase(tester, chat.controller, ChatPhase.awaitingConfirmation);
    await tester.pump();

    final labels = _labels(tester);
    final detail = labels.indexWhere(
      (label) => label.contains(sampleAddress().recipient!),
    );
    final accept = labels.indexOf(ShikKitStrings.en.acceptLabel);
    expect(detail, isNonNegative);
    expect(accept, isNonNegative);
    expect(detail, lessThan(accept));
    handle.dispose();
  });

  testWidgets('totals are announced as one phrase', (tester) async {
    final handle = tester.ensureSemantics();
    final cart = sampleCart();

    await pumpCard(tester, CartSummaryCard(cart: cart));
    expect(
      _labels(tester).any(
        (label) =>
            label.contains(strings.cartTotal) &&
            label.contains(cart.total.displayText),
      ),
      isTrue,
    );

    await pumpCard(tester, OrderConfirmationDetail(draft: _draft()));
    expect(
      _labels(tester).any(
        (label) =>
            label.contains(strings.orderTotal) &&
            label.contains(sampleCart().total.displayText),
      ),
      isTrue,
    );
    handle.dispose();
  });

  testWidgets('an order placed card announces its reference once', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final order = sampleOrder();

    await pumpCard(tester, OrderPlacedCard(order: order));

    expect(
      find.bySemanticsLabel(RegExp(RegExp.escape(order.reference))),
      findsOneWidget,
    );
    expect(_liveRegionsContaining(tester, order.reference), 1);
    expect(
      tester
          .getSemantics(
            find.bySemanticsLabel(RegExp(RegExp.escape(order.reference))),
          )
          .getSemanticsData()
          .label,
      contains(strings.semanticsOrderPlaced(order.reference)),
    );
    handle.dispose();
  });
}

List<String> _labels(WidgetTester tester) {
  // ignore: deprecated_member_use
  final root = tester.binding.pipelineOwner.semanticsOwner?.rootSemanticsNode;
  expect(root, isNotNull);
  final labels = <String>[];
  bool walk(SemanticsNode node) {
    if (node.label.isNotEmpty) labels.add(node.label);
    node.visitChildren(walk);
    return true;
  }

  walk(root!);
  return labels;
}

int _liveRegionsContaining(WidgetTester tester, String needle) {
  // ignore: deprecated_member_use
  final root = tester.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!;
  var count = 0;
  bool walk(SemanticsNode node) {
    final data = node.getSemanticsData();
    if (semanticsIsLiveRegion(data) && data.label.contains(needle)) {
      count++;
    }
    node.visitChildren(walk);
    return true;
  }

  walk(root);
  return count;
}

Product _shoe({String name = 'Running Shoe'}) {
  return Product(
    id: 'shoe-1',
    name: name,
    description: 'Lightweight trainer',
    price: Money(amountMinor: 79900, currencyCode: 'EGP'),
    inStock: true,
    options: [
      ProductOption(name: 'Size', values: ['40', '41', '42']),
    ],
    variants: [
      ProductVariant(
        id: 'v40',
        optionValues: const {'Size': '40'},
        inStock: true,
      ),
    ],
  );
}

OrderDraft _draft() {
  return OrderDraft(
    draftId: 'draft-1',
    checkoutKey: 'checkout-key',
    cart: sampleCart(),
    address: sampleAddress(),
    paymentMethod: samplePayment(),
    fingerprint: 'fingerprint',
    createdAt: DateTime.utc(2026, 10, 17),
  );
}

ScriptedProvider _untilSubmit() {
  return ScriptedProvider([
    (request) async => toolCall('c1', 'prepare_order', const {}),
    (request) async {
      final view = jsonDecode(_toolBody(request)) as Map<String, Object?>;
      return toolCall('c2', 'submit_order', {'draft_id': view['draft_id']});
    },
  ]);
}

String _toolBody(ModelRequest request) {
  return request.history
      .lastWhere((message) => message.role == MessageRole.tool)
      .content!;
}
