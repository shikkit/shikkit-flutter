import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fixtures/chat_harness.dart';

void main() {
  final strings = CommerceStrings.en;

  testWidgets(
    'heading includes the query and showing N of M only when totalCount is known',
    (tester) async {
      await pumpCard(
        tester,
        ProductResultsCard(
          result: ProductSearchResult(
            products: [_shoe()],
            totalCount: 40,
            query: 'sandals',
          ),
        ),
      );

      expect(find.text(strings.productsHeading('sandals')), findsOneWidget);
      expect(find.text(strings.showingOfTotal(1, 40)), findsOneWidget);

      await pumpCard(
        tester,
        ProductResultsCard(
          result: ProductSearchResult(products: [_shoe()], query: 'sandals'),
        ),
      );

      expect(find.text(strings.productsHeading('sandals')), findsOneWidget);
      expect(find.text(strings.showingOfTotal(1, 40)), findsNothing);
      expect(find.text(strings.showingOfTotal(1, 1)), findsNothing);
    },
  );

  testWidgets(
    'each product shows a two-line name, displayText price, availability, and one-line options',
    (tester) async {
      final priced = _shoe(
        name: 'Lightweight trainer for long runs on the coast',
        formatted: 'EGP 1,598.00',
        amountMinor: 159800,
      );
      final unavailable = _shoe(
        id: 'shoe-2',
        name: 'Trail Shoe',
        inStock: false,
      );

      await pumpCard(
        tester,
        ProductResultsCard(
          result: ProductSearchResult(
            products: [priced, unavailable],
            query: 'shoe',
          ),
        ),
      );

      final name = tester.widget<Text>(
        find.text('Lightweight trainer for long runs on the coast'),
      );
      expect(name.maxLines, 2);

      expect(find.textContaining('EGP 1,598.00'), findsWidgets);
      expect(find.textContaining('EGP 1598.00'), findsNothing);
      expect(find.text(strings.inStock), findsOneWidget);
      expect(find.text(strings.outOfStock), findsOneWidget);

      final summaries = tester.widgetList<Text>(
        find.text(strings.optionsSummary('Size', '40, 41, 42')),
      );
      expect(summaries, isNotEmpty);
      for (final summary in summaries) {
        expect(summary.maxLines, 1);
      }
    },
  );

  testWidgets(
    'a missing, unsafe, or failing image shows the placeholder and no network image',
    (tester) async {
      await pumpCard(
        tester,
        ProductResultsCard(
          result: ProductSearchResult(
            products: [_shoe(imageUrl: null)],
            query: 'shoe',
          ),
        ),
      );
      expect(find.text(strings.noImage), findsOneWidget);
      expect(_networkUrls(tester), isEmpty);

      for (final url in ['javascript:alert(1)', 'data:image/png;base64,aaaa']) {
        await pumpCard(
          tester,
          ProductResultsCard(
            result: ProductSearchResult(
              products: [_shoe(imageUrl: url)],
              query: 'shoe',
            ),
          ),
        );
        expect(find.text(strings.noImage), findsOneWidget);
        expect(_networkUrls(tester), isEmpty);
        expect(find.textContaining(url), findsNothing);
      }

      await pumpCard(
        tester,
        ProductResultsCard(
          result: ProductSearchResult(
            products: [_shoe(imageUrl: 'https://example.com/missing.png')],
            query: 'shoe',
          ),
        ),
      );
      final image = tester.widget<Image>(find.byType(Image));
      expect(image.errorBuilder, isNotNull);
      final placeholder = image.errorBuilder!(
        tester.element(find.byType(Image)),
        Exception('failed'),
        StackTrace.empty,
      );
      await pumpCard(tester, placeholder);
      expect(find.text(strings.noImage), findsOneWidget);
    },
  );

  testWidgets('tapping a product calls onProductTap and opens no URL', (
    tester,
  ) async {
    final first = _shoe();
    final second = _shoe(id: 'shoe-2', name: 'Trail Shoe');
    final tapped = <Product>[];

    await pumpCard(
      tester,
      ProductResultsCard(
        result: ProductSearchResult(products: [first, second], query: 'shoe'),
        onProductTap: tapped.add,
      ),
    );

    await tester.tap(find.text('Trail Shoe'));
    await tester.pump();

    expect(tapped, [second]);
    expect(find.textContaining('https://'), findsNothing);
    expect(find.textContaining('javascript:'), findsNothing);
    for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
      rich.text.visitChildren((span) {
        if (span is TextSpan) {
          expect(span.recognizer, isNull);
        }
        return true;
      });
    }
  });

  testWidgets('HTML and markdown render as plain text', (tester) async {
    await pumpCard(
      tester,
      ProductResultsCard(
        result: ProductSearchResult(
          products: [
            _shoe(
              name: '<b>Running</b> Shoe',
              description: '**bold** [Open](http://evil.test)',
            ),
          ],
          query: 'shoe',
        ),
      ),
    );

    expect(find.textContaining('<b>'), findsNothing);
    expect(find.textContaining('</b>'), findsNothing);
    expect(find.textContaining('Running Shoe'), findsWidgets);
    expect(find.textContaining('**bold**'), findsOneWidget);
    expect(find.textContaining('[Open](http://evil.test)'), findsOneWidget);
    for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
      rich.text.visitChildren((span) {
        if (span is TextSpan) {
          expect(
            span.recognizer,
            anyOf(isNull, isNot(isA<TapGestureRecognizer>())),
          );
        }
        return true;
      });
    }
  });

  testWidgets('bidi override characters are removed before display', (
    tester,
  ) async {
    const overrides = '\u202A\u202B\u202C\u202D\u202E\u2066\u2067\u2068\u2069';
    await pumpCard(
      tester,
      ProductResultsCard(
        result: ProductSearchResult(
          products: [_shoe(name: 'Sale${overrides}Shoe')],
          query: 'shoe',
        ),
      ),
    );

    expect(find.textContaining('\u202E'), findsNothing);
    expect(find.textContaining('\u202A'), findsNothing);
    expect(find.textContaining('\u2066'), findsNothing);
    expect(find.textContaining('Sale'), findsWidgets);
    expect(find.textContaining('Shoe'), findsWidgets);
    final shown = tester
        .widgetList<Text>(find.byType(Text))
        .map((text) => text.data ?? '');
    expect(shown.any((data) => data.contains(overrides)), isFalse);
  });
}

List<String> _networkUrls(WidgetTester tester) {
  return [
    for (final image in tester.widgetList<Image>(find.byType(Image)))
      if (image.image is NetworkImage) (image.image as NetworkImage).url,
  ];
}

Product _shoe({
  String id = 'shoe-1',
  String name = 'Running Shoe',
  String? description,
  String? imageUrl,
  bool inStock = true,
  int amountMinor = 79900,
  String? formatted,
}) {
  return Product(
    id: id,
    name: name,
    description: description,
    price: Money(
      amountMinor: amountMinor,
      currencyCode: 'EGP',
      formatted: formatted,
    ),
    imageUrl: imageUrl,
    inStock: inStock,
    options: [
      ProductOption(name: 'Size', values: ['40', '41', '42']),
    ],
  );
}
