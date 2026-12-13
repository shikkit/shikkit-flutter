import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fixtures/chat_harness.dart';
import '../fixtures/sample_data.dart';

void main() {
  final strings = CommerceStrings.en;

  testWidgets(
    'confirmation detail shows items, total, address, phone, and payment',
    (tester) async {
      final draft = _draft();
      await pumpCard(tester, OrderConfirmationDetail(draft: draft));

      final line = draft.cart.lines.single;
      expect(find.textContaining(line.name), findsWidgets);
      expect(find.textContaining(line.variantLabel), findsWidgets);
      expect(find.text(strings.quantityShort(line.quantity)), findsOneWidget);
      expect(find.textContaining(line.lineTotal.displayText), findsWidgets);
      expect(find.text(strings.orderTotal), findsOneWidget);
      expect(find.textContaining(draft.cart.total.displayText), findsWidgets);
      expect(find.text(strings.deliveryTo), findsOneWidget);
      expect(find.textContaining(draft.address.recipient!), findsOneWidget);
      expect(find.textContaining(draft.address.line1!), findsOneWidget);
      expect(find.textContaining(draft.address.city!), findsOneWidget);
      expect(find.textContaining(draft.address.country!), findsOneWidget);
      expect(find.textContaining(draft.address.phone!), findsOneWidget);
      expect(find.text(strings.paymentWith), findsOneWidget);
      expect(find.textContaining(draft.paymentMethod!.label), findsOneWidget);
    },
  );

  testWidgets('the payment row is omitted when the draft has no payment', (
    tester,
  ) async {
    final draft = _draft(omitPayment: true);
    await pumpCard(tester, OrderConfirmationDetail(draft: draft));

    expect(find.text(strings.paymentWith), findsNothing);
    expect(find.textContaining('Visa'), findsNothing);
    expect(find.textContaining(draft.address.recipient!), findsOneWidget);
    expect(find.text(strings.orderTotal), findsOneWidget);
  });

  testWidgets(
    'many items scroll inside a bounded height while the total stays visible',
    (tester) async {
      final lines = [
        for (var i = 1; i <= 12; i++)
          _line(
            lineId: 'line-$i',
            name: 'Item $i${i == 1 ? ' wrapped name ' * 8 : ''}',
          ),
      ];
      final total = Money(amountMinor: 123456, currencyCode: 'EGP');
      final draft = _draft(cart: _cart(lines, total));
      await pumpCard(
        tester,
        SizedBox(
          height: 240,
          width: 360,
          child: OrderConfirmationDetail(draft: draft),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.byType(Scrollable), findsWidgets);
      expect(
        find.textContaining(total.displayText).hitTestable(),
        findsOneWidget,
      );
      expect(find.text('Item 12').hitTestable(), findsNothing);
      final totalTop = tester.getTopLeft(find.text(strings.orderTotal)).dy;
      final box = tester.getRect(find.byType(OrderConfirmationDetail));
      expect(totalTop, lessThan(box.bottom));
      expect(totalTop, greaterThan(box.top));
    },
  );

  testWidgets('visible text comes from the draft and fixed labels only', (
    tester,
  ) async {
    final draft = _draft();
    await pumpCard(tester, OrderConfirmationDetail(draft: draft));

    expect(find.textContaining('not-in-the-draft'), findsNothing);
    final shown = tester
        .widgetList<Text>(find.byType(Text))
        .map((text) => text.data ?? text.textSpan?.toPlainText() ?? '')
        .join('\n');
    expect(shown, contains(draft.cart.lines.single.name));
    expect(shown, contains(draft.address.recipient));
    expect(shown, contains(draft.paymentMethod!.label));
    expect(shown, isNot(contains(draft.fingerprint)));
    expect(shown, isNot(contains(draft.checkoutKey)));
    expect(shown, isNot(contains(draft.draftId)));
  });

  testWidgets(
    'the placed card shows a success header, selectable reference, and the submitted order',
    (tester) async {
      final order = sampleOrder();
      await pumpCard(tester, OrderPlacedCard(order: order));

      expect(find.text(strings.orderPlacedTitle), findsOneWidget);
      expect(find.text(strings.orderReference), findsOneWidget);
      final selectable = find.byWidgetPredicate((widget) {
        if (widget is! SelectableText) return false;
        final data = widget.data ?? widget.textSpan?.toPlainText() ?? '';
        return data.contains(order.reference);
      });
      expect(selectable, findsOneWidget);
      final line = order.lines.single;
      expect(find.textContaining(line.name), findsWidgets);
      expect(find.textContaining(line.variantLabel), findsWidgets);
      expect(find.textContaining(order.total.displayText), findsWidgets);
      expect(find.textContaining(order.address.recipient!), findsOneWidget);
      expect(find.textContaining(order.address.line1!), findsOneWidget);
      expect(find.textContaining(order.address.city!), findsOneWidget);
      expect(find.textContaining(order.address.country!), findsOneWidget);
      expect(find.textContaining(order.paymentMethod!.label), findsOneWidget);
    },
  );
}

OrderDraft _draft({Cart? cart, bool omitPayment = false}) {
  return OrderDraft(
    draftId: 'draft-1',
    checkoutKey: 'checkout-key-secret',
    cart: cart ?? sampleCart(),
    address: sampleAddress(),
    paymentMethod: omitPayment ? null : samplePayment(),
    fingerprint: 'fingerprint-secret',
    createdAt: DateTime.utc(2026, 10, 17),
  );
}

CartLine _line({required String lineId, required String name}) {
  final price = Money(amountMinor: 100, currencyCode: 'EGP');
  return CartLine(
    lineId: lineId,
    productId: 'shoe-1',
    name: name,
    variantLabel: 'Blue',
    quantity: 1,
    unitPrice: price,
    lineTotal: price,
  );
}

Cart _cart(List<CartLine> lines, Money total) {
  return Cart(lines: lines, subtotal: total, total: total, currencyCode: 'EGP');
}
