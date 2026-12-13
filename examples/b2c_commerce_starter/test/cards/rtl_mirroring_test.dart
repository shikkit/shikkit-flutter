import 'dart:io';

import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fixtures/chat_harness.dart';
import '../fixtures/sample_data.dart';

void main() {
  testWidgets('the product image and price swap ends with direction', (
    tester,
  ) async {
    final ltr = await _ends(tester, TextDirection.ltr);
    final rtl = await _ends(tester, TextDirection.rtl);

    expect(ltr.image, lessThan(ltr.price));
    expect(rtl.image, greaterThan(rtl.price));
    expect(rtl.image, greaterThan(ltr.image));
    expect(ltr.price, greaterThan(rtl.price));
  });

  testWidgets('a mixed Arabic and Latin name keeps run order', (tester) async {
    const mixed = 'حذاء Nike Air 270';
    await pumpCard(
      tester,
      ProductResultsCard(
        result: ProductSearchResult(
          products: [_shoe(name: mixed)],
          query: 'حذاء',
        ),
      ),
      textDirection: TextDirection.rtl,
      locale: const Locale('ar'),
    );

    final text = tester.widget<Text>(find.text(mixed));
    expect(text.data, mixed);
    expect(text.textDirection, TextDirection.rtl);
    expect(text.data!.indexOf('حذاء'), lessThan(text.data!.indexOf('Nike')));
    expect(text.data!.indexOf('Nike'), lessThan(text.data!.indexOf('Air')));
    expect(text.data!.indexOf('Air'), lessThan(text.data!.indexOf('270')));
  });

  testWidgets('amounts and order references are isolated left-to-right runs', (
    tester,
  ) async {
    const reference = 'A-1042';
    final order = Order(
      reference: reference,
      lines: sampleCart().lines,
      total: sampleCart().total,
      address: const Address(
        recipient: 'ليلى',
        line1: 'شارع النيل',
        city: 'القاهرة',
        country: 'EG',
      ),
      paymentMethod: samplePayment(),
    );
    await pumpCard(
      tester,
      OrderPlacedCard(order: order),
      locale: const Locale('ar'),
      textDirection: TextDirection.rtl,
    );

    final amount = tester.widget<Text>(
      find.textContaining(order.total.displayText),
    );
    expect(amount.data, contains('\u2066'));
    expect(amount.data, contains(order.total.displayText));
    expect(amount.data, contains('\u2069'));
    expect(
      amount.data!.indexOf('\u2066'),
      lessThan(amount.data!.indexOf(order.total.displayText)),
    );
    expect(
      amount.data!.indexOf(order.total.displayText),
      lessThan(amount.data!.indexOf('\u2069')),
    );
    expect(amount.data, isNot(contains('\u202A')));
    expect(amount.data, isNot(contains('\u202E')));

    final selectable = tester.widget<SelectableText>(
      find.byWidgetPredicate((widget) {
        if (widget is! SelectableText) return false;
        final data = widget.data ?? widget.textSpan?.toPlainText() ?? '';
        return data.contains(reference);
      }),
    );
    final referenceText = selectable.data ?? selectable.textSpan!.toPlainText();
    expect(referenceText, contains('\u2066'));
    expect(referenceText, contains(reference));
    expect(referenceText, contains('\u2069'));
    expect(
      referenceText.indexOf('\u2066'),
      lessThan(referenceText.indexOf(reference)),
    );
    expect(
      referenceText.indexOf(reference),
      lessThan(referenceText.indexOf('\u2069')),
    );
  });

  test('card sources avoid physical left and right geometry', () {
    final directory = _cardsDirectory();
    const patterns = <String>[
      'EdgeInsets.only(left',
      'EdgeInsets.only(right',
      'Alignment.centerLeft',
      'Alignment.centerRight',
      'TextAlign.left',
      'TextAlign.right',
    ];
    final hits = <String>[];
    for (final entity in directory.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final text = entity.readAsStringSync();
      for (final pattern in patterns) {
        if (text.contains(pattern)) {
          hits.add('${entity.path}: $pattern');
        }
      }
    }
    expect(hits, isEmpty);
  });
}

Future<({double image, double price})> _ends(
  WidgetTester tester,
  TextDirection direction,
) async {
  await pumpCard(
    tester,
    ProductResultsCard(
      result: ProductSearchResult(
        products: [_shoe(imageUrl: 'https://example.com/shoe.png')],
        query: 'shoe',
      ),
    ),
    textDirection: direction,
  );
  return (
    image: tester.getTopLeft(find.byType(Image)).dx,
    price: tester.getTopLeft(find.textContaining('EGP 799.00')).dx,
  );
}

Product _shoe({String name = 'Running Shoe', String? imageUrl}) {
  return Product(
    id: 'shoe-1',
    name: name,
    price: Money(amountMinor: 79900, currencyCode: 'EGP'),
    imageUrl: imageUrl,
    inStock: true,
    options: [
      ProductOption(name: 'Size', values: ['40', '41', '42']),
    ],
  );
}

Directory _cardsDirectory() {
  const candidates = [
    'lib/src/cards',
    'examples/b2c_commerce_starter/lib/src/cards',
  ];
  for (final path in candidates) {
    final directory = Directory(path);
    if (directory.existsSync()) return directory;
  }
  fail('Could not find lib/src/cards from ${Directory.current.path}');
}
