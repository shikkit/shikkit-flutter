import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fixtures/chat_harness.dart';
import '../fixtures/sample_data.dart';

void main() {
  final strings = CommerceStrings.en;

  testWidgets(
    'a missing image collapses to the placeholder with no blank gap',
    (tester) async {
      await pumpCard(
        tester,
        ProductResultsCard(
          result: ProductSearchResult(
            products: [_shoe(imageUrl: null, description: null)],
            query: 'shoe',
          ),
        ),
      );

      expect(find.text(strings.noImage), findsOneWidget);
      expect(find.byType(ErrorWidget), findsNothing);
      expect(_networkUrls(tester), isEmpty);
      _expectNoBlankText(tester);
    },
  );

  testWidgets('a missing description collapses its row', (tester) async {
    final described = _shoe(description: 'Lightweight trainer for the coast');
    await pumpCard(
      tester,
      ProductResultsCard(
        result: ProductSearchResult(products: [described], query: 'shoe'),
      ),
    );
    final withDescription = tester
        .getSize(find.byType(ProductResultsCard))
        .height;

    await pumpCard(
      tester,
      ProductResultsCard(
        result: ProductSearchResult(
          products: [_shoe(description: null)],
          query: 'shoe',
        ),
      ),
    );

    expect(find.textContaining('Lightweight trainer'), findsNothing);
    expect(
      tester.getSize(find.byType(ProductResultsCard)).height,
      lessThan(withDescription),
    );
    _expectNoBlankText(tester);
  });

  testWidgets('a missing payment label collapses its row', (tester) async {
    await pumpCard(
      tester,
      OrderConfirmationDetail(draft: _draft(includePayment: true)),
    );
    final withPayment = tester
        .getSize(find.byType(OrderConfirmationDetail))
        .height;

    await pumpCard(
      tester,
      OrderConfirmationDetail(draft: _draft(includePayment: false)),
    );

    expect(find.text(strings.paymentWith), findsNothing);
    expect(find.textContaining(samplePayment().label), findsNothing);
    expect(
      tester.getSize(find.byType(OrderConfirmationDetail)).height,
      lessThan(withPayment),
    );
    _expectNoBlankText(tester);
  });

  testWidgets('a missing phone collapses its row', (tester) async {
    await pumpCard(
      tester,
      OrderConfirmationDetail(draft: _draft(includePhone: true)),
    );
    final withPhone = tester
        .getSize(find.byType(OrderConfirmationDetail))
        .height;

    await pumpCard(
      tester,
      OrderConfirmationDetail(draft: _draft(includePhone: false)),
    );

    expect(find.textContaining('+201000000000'), findsNothing);
    expect(
      tester.getSize(find.byType(OrderConfirmationDetail)).height,
      lessThan(withPhone),
    );
    expect(find.textContaining('Ada Lovelace'), findsOneWidget);
    _expectNoBlankText(tester);
  });
}

void _expectNoBlankText(WidgetTester tester) {
  for (final text in tester.widgetList<Text>(find.byType(Text))) {
    final data = text.data ?? text.textSpan?.toPlainText() ?? '';
    expect(data.trim(), isNotEmpty);
  }
}

List<String> _networkUrls(WidgetTester tester) {
  return [
    for (final image in tester.widgetList<Image>(find.byType(Image)))
      if (image.image is NetworkImage) (image.image as NetworkImage).url,
  ];
}

Product _shoe({String? imageUrl, String? description}) {
  return Product(
    id: 'shoe-1',
    name: 'Running Shoe',
    description: description,
    price: Money(amountMinor: 79900, currencyCode: 'EGP'),
    imageUrl: imageUrl,
    inStock: true,
  );
}

OrderDraft _draft({bool includePayment = true, bool includePhone = true}) {
  return OrderDraft(
    draftId: 'draft-1',
    checkoutKey: 'checkout-key',
    cart: sampleCart(),
    address: Address(
      recipient: sampleAddress().recipient,
      line1: sampleAddress().line1,
      city: sampleAddress().city,
      country: sampleAddress().country,
      phone: includePhone ? sampleAddress().phone : null,
    ),
    paymentMethod: includePayment ? samplePayment() : null,
    fingerprint: 'fingerprint',
    createdAt: DateTime.utc(2026, 10, 17),
  );
}
