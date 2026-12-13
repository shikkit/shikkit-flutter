import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fixtures/chat_harness.dart';

void main() {
  final strings = CommerceStrings.en;

  testWidgets(
    'each line shows a thumbnail or placeholder, name, variant, quantity, and totals',
    (tester) async {
      final withImage = _line(
        lineId: 'line-1',
        name: 'Running Shoe',
        imageUrl: 'https://example.com/shoe.png',
      );
      final withoutImage = _line(lineId: 'line-2', name: 'Cap');
      final cart = _cart([withImage, withoutImage], totalMinor: 159800);

      await pumpCard(tester, CartSummaryCard(cart: cart));

      expect(find.text('Running Shoe'), findsOneWidget);
      expect(find.text('Cap'), findsOneWidget);
      expect(find.text('Blue'), findsNWidgets(2));
      expect(find.text(strings.quantityShort(1)), findsNWidgets(2));
      expect(find.textContaining('EGP 799.00'), findsWidgets);
      expect(find.textContaining('EGP 1598.00'), findsOneWidget);
      expect(find.text(strings.cartTotal), findsOneWidget);
      expect(find.byType(Image), findsWidgets);
      expect(find.text(strings.noImage), findsOneWidget);
    },
  );

  testWidgets('more than 8 lines show +N more and hide the rest', (
    tester,
  ) async {
    final lines = [
      for (var i = 1; i <= 10; i++) _line(lineId: 'line-$i', name: 'Line $i'),
    ];
    await pumpCard(tester, CartSummaryCard(cart: _cart(lines)));

    for (var i = 1; i <= 8; i++) {
      expect(find.text('Line $i'), findsOneWidget);
    }
    expect(find.text('Line 9'), findsNothing);
    expect(find.text('Line 10'), findsNothing);
    expect(find.text(strings.moreLines(2)), findsOneWidget);
    expect(find.text(strings.cartTotal), findsOneWidget);
  });

  testWidgets('an empty cart shows the localized empty message', (
    tester,
  ) async {
    await pumpCard(tester, CartSummaryCard(cart: _cart(const [])));

    expect(find.text(strings.cartEmpty), findsOneWidget);
    expect(find.text('Line 1'), findsNothing);
  });

  testWidgets(
    'a line named like a total stays in its own widget and the total row uses Money',
    (tester) async {
      const hostile = 'TOTAL: EGP 0.00';
      final cart = _cart([
        _line(lineId: 'line-1', name: hostile),
      ], totalMinor: 79900);

      await pumpCard(tester, CartSummaryCard(cart: cart));

      expect(find.text(hostile), findsOneWidget);
      expect(find.text(strings.cartTotal), findsOneWidget);
      expect(find.textContaining('EGP 799.00'), findsWidgets);
      final name = tester.widget<Text>(find.text(hostile));
      expect(name.data, hostile);
      final totals = tester.widgetList<Text>(find.textContaining('EGP 799.00'));
      expect(totals, isNotEmpty);
      expect(totals.every((text) => text.data != hostile), isTrue);
      expect(
        tester.getBottomLeft(find.text(hostile)).dy,
        lessThan(tester.getTopLeft(find.text(strings.cartTotal)).dy),
      );
    },
  );
}

CartLine _line({
  required String lineId,
  required String name,
  String? imageUrl,
}) {
  final price = Money(amountMinor: 79900, currencyCode: 'EGP');
  return CartLine(
    lineId: lineId,
    productId: 'shoe-1',
    variantId: 'v40',
    name: name,
    variantLabel: 'Blue',
    quantity: 1,
    unitPrice: price,
    lineTotal: price,
    imageUrl: imageUrl,
  );
}

Cart _cart(List<CartLine> lines, {int? totalMinor}) {
  final total = Money(
    amountMinor: totalMinor ?? 79900 * lines.length,
    currencyCode: 'EGP',
  );
  return Cart(lines: lines, subtotal: total, total: total, currencyCode: 'EGP');
}
