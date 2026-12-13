import 'dart:convert';

import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';
import 'package:b2c_commerce_starter/src/tools/tool_results.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fixtures/chat_harness.dart';
import '../fixtures/fake_store.dart';
import '../fixtures/sample_data.dart';
import '../fixtures/scripted_provider.dart';

void main() {
  testWidgets(
    'search, add, and checkout show cards, and Accept places one order',
    (tester) async {
      final store = _store();
      final chat = await pumpShopChat(
        tester,
        store: store,
        provider: _checkoutScript(),
      );

      await typeAndSend(tester, 'find shoes and check out');
      await untilPhase(tester, chat.controller, ChatPhase.awaitingConfirmation);
      await tester.pump();

      expect(find.byType(ProductResultsCard), findsOneWidget);
      expect(find.textContaining('Running Shoe'), findsWidgets);
      expect(find.byType(CartSummaryCard), findsOneWidget);
      expect(find.byType(OrderConfirmationDetail), findsOneWidget);
      expect(find.textContaining(sampleAddress().recipient!), findsOneWidget);
      expect(find.textContaining(samplePayment().label), findsOneWidget);
      expect(find.textContaining(sampleCart().total.displayText), findsWidgets);
      expect(find.text(ShikKitStrings.en.acceptLabel), findsOneWidget);
      expect(find.text(ShikKitStrings.en.rejectLabel), findsOneWidget);
      expect(store.orders, isEmpty);

      await tester.tap(find.text(ShikKitStrings.en.acceptLabel));
      await untilPhase(tester, chat.controller, ChatPhase.idle);
      await tester.pump();

      expect(store.orders, hasLength(1));
      expect(
        store.calls.where((call) => call.name == 'submitOrder'),
        hasLength(1),
      );
      expect(find.byType(OrderPlacedCard), findsOneWidget);
      expect(find.textContaining(store.orders.single.reference), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Reject creates no order', (tester) async {
    final store = _store();
    final chat = await pumpShopChat(
      tester,
      store: store,
      provider: _checkoutScript(),
    );

    await typeAndSend(tester, 'check out');
    await untilPhase(tester, chat.controller, ChatPhase.awaitingConfirmation);
    await tester.pump();
    expect(store.orders, isEmpty);

    await tester.tap(find.text(ShikKitStrings.en.rejectLabel));
    await untilPhase(tester, chat.controller, ChatPhase.idle);
    await tester.pump();

    expect(store.orders, isEmpty);
    expect(store.calls.where((call) => call.name == 'submitOrder'), isEmpty);
    expect(find.byType(OrderPlacedCard), findsNothing);
    expect(find.text(ShikKitStrings.en.statusRejected), findsOneWidget);
  });

  testWidgets(
    'a ToolNotice from submit_order falls back to the default presentation',
    (tester) async {
      final store = _store();
      final results = <Object?>[];
      final chat = await pumpShopChat(
        tester,
        store: store,
        provider: _checkoutScript(),
        onActionCompleted: (outcome) {
          if (outcome.actionName == 'submit_order') {
            results.add(outcome.result);
          }
        },
      );

      await typeAndSend(tester, 'check out');
      await untilPhase(tester, chat.controller, ChatPhase.awaitingConfirmation);
      await tester.pump();
      store.failNextSubmitWith(
        CommerceException(CommerceFailure.declined, 'Card was declined.'),
      );

      await tester.tap(find.text(ShikKitStrings.en.acceptLabel));
      await untilPhase(tester, chat.controller, ChatPhase.idle);
      await tester.pump();

      expect(results, hasLength(1));
      expect(results.single, isA<ToolNotice>());
      expect(store.orders, isEmpty);
      expect(find.byType(OrderPlacedCard), findsNothing);
      expect(
        find.text(ShikKitStrings.en.actionDone('Submit order')),
        findsOneWidget,
      );
      expect(find.byType(ErrorWidget), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Accept after a cart change shows the stale notice and places no order',
    (tester) async {
      final store = _store();
      final chat = await pumpShopChat(
        tester,
        store: store,
        provider: _checkoutScript(),
      );

      await typeAndSend(tester, 'check out');
      await untilPhase(tester, chat.controller, ChatPhase.awaitingConfirmation);
      await tester.pump();

      final line = store.cart.lines.single;
      store.cart = Cart(
        lines: [
          CartLine(
            lineId: line.lineId,
            productId: line.productId,
            variantId: line.variantId,
            name: line.name,
            variantLabel: line.variantLabel,
            quantity: line.quantity + 1,
            unitPrice: line.unitPrice,
            lineTotal: line.lineTotal,
            imageUrl: line.imageUrl,
          ),
        ],
        subtotal: store.cart.subtotal,
        total: store.cart.total,
        currencyCode: store.cart.currencyCode,
      );

      await tester.tap(find.text(ShikKitStrings.en.acceptLabel));
      await untilPhase(tester, chat.controller, ChatPhase.idle);
      await tester.pump();

      expect(store.orders, isEmpty);
      expect(store.calls.where((call) => call.name == 'submitOrder'), isEmpty);
      expect(find.byType(OrderPlacedCard), findsNothing);
      expect(find.text(CommerceStrings.en.noticeStale), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

FakeStore _store() {
  return FakeStore(
    products: [_catalogShoe()],
    addresses: [sampleAddress()],
    paymentMethods: [samplePayment()],
  );
}

Product _catalogShoe() {
  final sample = sampleProduct();
  return Product(
    id: sample.id,
    name: sample.name,
    description: sample.description,
    price: sample.price,
    inStock: sample.inStock,
    options: sample.options,
    variants: sample.variants,
  );
}

ScriptedProvider _checkoutScript() {
  return ScriptedProvider([
    (request) async => toolCall('c1', 'search_products', {'query': 'shoe'}),
    (request) async => toolCall('c2', 'add_to_cart', {
      'product_id': 'p1',
      'variant_id': 'v40',
    }),
    (request) async => toolCall('c3', 'prepare_order', const {}),
    (request) async {
      final view = jsonDecode(_toolBody(request)) as Map<String, Object?>;
      return toolCall('c4', 'submit_order', {'draft_id': view['draft_id']});
    },
    (request) async => say('Done.'),
  ]);
}

String _toolBody(ModelRequest request) {
  return request.history
      .lastWhere((message) => message.role == MessageRole.tool)
      .content!;
}
