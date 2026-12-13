import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fixtures/chat_harness.dart';

void main() {
  testWidgets('explicit strings win over the delegate and the built-in table', (
    tester,
  ) async {
    final explicit = CommerceStrings.en.copyWith(cartEmpty: 'Explicit empty');
    final overridden = CommerceStrings.en.copyWith(cartEmpty: 'Delegate empty');

    await pumpCard(
      tester,
      CartSummaryCard(cart: _emptyCart()),
      locale: const Locale('ar'),
      textDirection: TextDirection.rtl,
      strings: explicit,
      stringsDelegate: CommerceLocalizations.withOverrides({
        'ar': overridden,
        'en': overridden,
      }),
    );

    expect(find.text('Explicit empty'), findsOneWidget);
    expect(find.text('Delegate empty'), findsNothing);
    expect(find.text(CommerceStrings.ar.cartEmpty), findsNothing);
    expect(find.text(CommerceStrings.en.cartEmpty), findsNothing);
    expect(_read(tester).cartEmpty, 'Explicit empty');
  });

  testWidgets('withOverrides wins over the built-in table', (tester) async {
    final french = CommerceStrings.en.copyWith(cartEmpty: 'Panier vide');
    final arabic = CommerceStrings.en.copyWith(cartEmpty: 'Override Arabic');

    await pumpCard(
      tester,
      CartSummaryCard(cart: _emptyCart()),
      locale: const Locale('fr'),
      stringsDelegate: CommerceLocalizations.withOverrides({
        'fr': french,
        'ar': arabic,
      }),
    );

    expect(find.text('Panier vide'), findsOneWidget);
    expect(find.text(CommerceStrings.en.cartEmpty), findsNothing);

    await pumpCard(
      tester,
      CartSummaryCard(cart: _emptyCart()),
      locale: const Locale('ar'),
      textDirection: TextDirection.rtl,
      stringsDelegate: CommerceLocalizations.withOverrides({'ar': arabic}),
    );

    expect(find.text('Override Arabic'), findsOneWidget);
    expect(find.text(CommerceStrings.ar.cartEmpty), findsNothing);
    expect(find.text(CommerceStrings.en.cartEmpty), findsNothing);
  });

  testWidgets('the built-in table matches the language code', (tester) async {
    await pumpCard(
      tester,
      CartSummaryCard(cart: _emptyCart()),
      locale: const Locale('ar'),
      textDirection: TextDirection.rtl,
      stringsDelegate: CommerceLocalizations.delegate,
    );

    expect(find.text(CommerceStrings.ar.cartEmpty), findsOneWidget);
    expect(find.text(CommerceStrings.en.cartEmpty), findsNothing);
    expect(_read(tester).cartHeading, CommerceStrings.ar.cartHeading);
  });

  testWidgets('an unsupported locale shows English with no blank labels', (
    tester,
  ) async {
    await pumpCard(
      tester,
      CartSummaryCard(cart: _emptyCart()),
      locale: const Locale('fr'),
      stringsDelegate: CommerceLocalizations.delegate,
    );

    expect(find.text(CommerceStrings.en.cartEmpty), findsOneWidget);
    expect(find.text(CommerceStrings.ar.cartEmpty), findsNothing);

    final texts = tester.widgetList<Text>(find.byType(Text));
    expect(texts, isNotEmpty);
    for (final text in texts) {
      final data = text.data ?? text.textSpan?.toPlainText() ?? '';
      expect(data.trim(), isNotEmpty);
      expect(data, isNot(contains('{')));
      expect(data.toLowerCase(), isNot(contains('todo')));
      expect(data.toLowerCase(), isNot(contains('placeholder')));
    }
  });

  test('every English and Arabic member is non-empty and parameterized', () {
    expect(_resolved(CommerceStrings.en), hasLength(27));
    expect(_resolved(CommerceStrings.ar), hasLength(27));

    for (final strings in [CommerceStrings.en, CommerceStrings.ar]) {
      for (final member in _resolved(strings)) {
        expect(member.value.trim(), isNotEmpty, reason: member.name);
        expect(member.value, isNot(contains('{')), reason: member.name);
      }
      expect(strings.productsHeading('sandals'), contains('sandals'));
      expect(strings.productsHeading('sandals'), isNot('sandals'));
      expect(strings.showingOfTotal(3, 40), contains('3'));
      expect(strings.showingOfTotal(3, 40), contains('40'));
      expect(strings.showingOfTotal(3, 40), isNot('3'));
      expect(strings.showingOfTotal(3, 40), isNot('40'));
      expect(strings.optionsSummary('Size', '40, 41, 42'), contains('Size'));
      expect(
        strings.optionsSummary('Size', '40, 41, 42'),
        contains('40, 41, 42'),
      );
      expect(strings.quantityShort(4), contains('4'));
      expect(strings.quantityShort(4), isNot('4'));
      expect(strings.moreLines(2), contains('2'));
      expect(strings.moreLines(2), isNot('2'));
      expect(strings.semanticsProduct('Shoe', 'EGP 10.00'), contains('Shoe'));
      expect(
        strings.semanticsProduct('Shoe', 'EGP 10.00'),
        contains('EGP 10.00'),
      );
      expect(
        strings.semanticsCartLine('Shoe', '40', '2', 'EGP 20.00'),
        contains('Shoe'),
      );
      expect(
        strings.semanticsCartLine('Shoe', '40', '2', 'EGP 20.00'),
        contains('40'),
      );
      expect(
        strings.semanticsCartLine('Shoe', '40', '2', 'EGP 20.00'),
        contains('2'),
      );
      expect(
        strings.semanticsCartLine('Shoe', '40', '2', 'EGP 20.00'),
        contains('EGP 20.00'),
      );
      expect(strings.semanticsOrderPlaced('A-1042'), contains('A-1042'));
      expect(strings.semanticsOrderPlaced('A-1042'), isNot('A-1042'));
    }
  });

  test('Arabic differs from English', () {
    final english = _resolved(CommerceStrings.en);
    final arabic = _resolved(CommerceStrings.ar);
    expect(arabic, hasLength(english.length));
    for (var i = 0; i < english.length; i++) {
      expect(arabic[i].name, english[i].name);
      expect(arabic[i].value, isNot(english[i].value), reason: english[i].name);
    }
  });

  testWidgets(
    'changing the locale rebuilds a card in the new language without losing it',
    (tester) async {
      final result = ProductSearchResult(
        products: [_shoe()],
        totalCount: 4,
        query: 'sandals',
      );
      final host = GlobalKey<_HostState>();
      await tester.pumpWidget(_Host(key: host, result: result));
      await tester.pump();

      expect(find.byType(ProductResultsCard), findsOneWidget);
      expect(find.text('Running Shoe'), findsOneWidget);
      expect(
        find.text(CommerceStrings.en.productsHeading('sandals')),
        findsOneWidget,
      );
      expect(
        find.text(CommerceStrings.en.showingOfTotal(1, 4)),
        findsOneWidget,
      );

      host.currentState!.show(const Locale('ar'));
      await tester.pump();

      expect(find.byType(ProductResultsCard), findsOneWidget);
      expect(find.text('Running Shoe'), findsOneWidget);
      expect(
        find.text(CommerceStrings.ar.productsHeading('sandals')),
        findsOneWidget,
      );
      expect(
        find.text(CommerceStrings.ar.showingOfTotal(1, 4)),
        findsOneWidget,
      );
      expect(
        find.text(CommerceStrings.en.productsHeading('sandals')),
        findsNothing,
      );
      expect(find.text(CommerceStrings.en.showingOfTotal(1, 4)), findsNothing);
    },
  );
}

List<({String name, String value})> _resolved(CommerceStrings strings) {
  return [
    (name: 'productsHeading', value: strings.productsHeading('sandals')),
    (name: 'showingOfTotal', value: strings.showingOfTotal(3, 40)),
    (name: 'inStock', value: strings.inStock),
    (name: 'outOfStock', value: strings.outOfStock),
    (name: 'optionsSummary', value: strings.optionsSummary('Size', '40, 41')),
    (name: 'noImage', value: strings.noImage),
    (name: 'cartHeading', value: strings.cartHeading),
    (name: 'cartEmpty', value: strings.cartEmpty),
    (name: 'quantityShort', value: strings.quantityShort(4)),
    (name: 'moreLines', value: strings.moreLines(2)),
    (name: 'cartTotal', value: strings.cartTotal),
    (name: 'orderItems', value: strings.orderItems),
    (name: 'orderTotal', value: strings.orderTotal),
    (name: 'deliveryTo', value: strings.deliveryTo),
    (name: 'paymentWith', value: strings.paymentWith),
    (name: 'orderPlacedTitle', value: strings.orderPlacedTitle),
    (name: 'orderReference', value: strings.orderReference),
    (name: 'orderDetailsUnavailable', value: strings.orderDetailsUnavailable),
    (name: 'noticeOutOfStock', value: strings.noticeOutOfStock),
    (name: 'noticeChooseOption', value: strings.noticeChooseOption),
    (name: 'noticeNeedsDetails', value: strings.noticeNeedsDetails),
    (name: 'noticeStale', value: strings.noticeStale),
    (name: 'noticeUnknownOutcome', value: strings.noticeUnknownOutcome),
    (name: 'noticeGeneric', value: strings.noticeGeneric),
    (
      name: 'semanticsProduct',
      value: strings.semanticsProduct('Shoe', 'EGP 10.00'),
    ),
    (
      name: 'semanticsCartLine',
      value: strings.semanticsCartLine('Shoe', '40', '2', 'EGP 20.00'),
    ),
    (
      name: 'semanticsOrderPlaced',
      value: strings.semanticsOrderPlaced('A-1042'),
    ),
  ];
}

CommerceStrings _read(WidgetTester tester) {
  return CommerceLocalizations.of(tester.element(find.byType(CartSummaryCard)));
}

Cart _emptyCart() {
  final zero = Money(amountMinor: 0, currencyCode: 'EGP');
  return Cart(
    lines: const <CartLine>[],
    subtotal: zero,
    total: zero,
    currencyCode: 'EGP',
  );
}

Product _shoe() {
  return Product(
    id: 'shoe-1',
    name: 'Running Shoe',
    price: Money(amountMinor: 79900, currencyCode: 'EGP'),
    inStock: true,
    options: [
      ProductOption(name: 'Size', values: ['40', '41', '42']),
    ],
  );
}

class _Host extends StatefulWidget {
  const _Host({super.key, required this.result});

  final ProductSearchResult result;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  Locale locale = const Locale('en');

  void show(Locale value) {
    setState(() => locale = value);
  }

  @override
  Widget build(BuildContext context) {
    final direction = locale.languageCode == 'ar'
        ? TextDirection.rtl
        : TextDirection.ltr;
    return MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('en'), Locale('ar'), Locale('fr')],
      localizationsDelegates: const [
        CommerceLocalizations.delegate,
        _HostWidgetsDelegate(),
        _HostMaterialDelegate(),
        _HostCupertinoDelegate(),
      ],
      debugShowCheckedModeBanner: false,
      home: Directionality(
        textDirection: direction,
        child: Scaffold(body: ProductResultsCard(result: widget.result)),
      ),
    );
  }
}

class _HostWidgetsDelegate extends LocalizationsDelegate<WidgetsLocalizations> {
  const _HostWidgetsDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<WidgetsLocalizations> load(Locale locale) {
    return DefaultWidgetsLocalizations.load(locale);
  }

  @override
  bool shouldReload(_HostWidgetsDelegate old) => false;
}

class _HostMaterialDelegate
    extends LocalizationsDelegate<MaterialLocalizations> {
  const _HostMaterialDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<MaterialLocalizations> load(Locale locale) {
    return DefaultMaterialLocalizations.load(locale);
  }

  @override
  bool shouldReload(_HostMaterialDelegate old) => false;
}

class _HostCupertinoDelegate
    extends LocalizationsDelegate<CupertinoLocalizations> {
  const _HostCupertinoDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<CupertinoLocalizations> load(Locale locale) {
    return DefaultCupertinoLocalizations.load(locale);
  }

  @override
  bool shouldReload(_HostCupertinoDelegate old) => false;
}
