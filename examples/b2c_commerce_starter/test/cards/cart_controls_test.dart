import 'dart:async';
import 'dart:convert';

import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fixtures/chat_harness.dart';
import '../fixtures/fake_store.dart';
import '../fixtures/sample_data.dart';
import '../fixtures/scripted_provider.dart';
import '../support/semantics_flags.dart';

typedef Step = Future<ModelResponse> Function(ModelRequest request);

/// An `update_cart_line` call the assistant makes to set the shoe to [n].
Step _setTo(int n) =>
    (request) async =>
        toolCall('u1', 'update_cart_line', {'line_id': 'c1', 'quantity': n});

void main() {
  final strings = CommerceStrings.en;

  group('plus and minus on the cart card', () {
    testWidgets(
      'plus changes the quantity and total with no model call and no new entry',
      (tester) async {
        final store = _storeWith(sampleCart());
        final chat = await _pumpCartChat(tester, store);
        final entries = chat.controller.entries.length;
        final requests = chat.provider.requests.length;
        expect(find.textContaining('EGP 799.00'), findsNWidgets(2));

        await tester.tap(_plus());
        await _flush(tester);

        expect(find.text(strings.quantityShort(2)), findsOneWidget);
        expect(find.textContaining('EGP 799.00'), findsNothing);
        expect(find.textContaining('EGP 1598.00'), findsNWidgets(2));
        expect(_updateCalls(store), hasLength(1));
        expect(_updateCalls(store).single.arguments, {
          'lineId': 'line-1',
          'quantity': 2,
        });
        expect(chat.provider.requests, hasLength(requests));
        expect(chat.controller.entries, hasLength(entries));
        expect(find.text(strings.updatingQuantity), findsNothing);
      },
    );

    testWidgets('minus lowers the quantity and is off at quantity 1', (
      tester,
    ) async {
      final store = _storeWith(_withQuantity(sampleCart(), 2));
      await _pumpCartChat(tester, store);
      expect(_on(tester, _minus()), isTrue);
      expect(find.textContaining('EGP 1598.00'), findsNWidgets(2));

      await tester.tap(_minus());
      await _flush(tester);

      expect(find.text(strings.quantityShort(1)), findsOneWidget);
      expect(find.textContaining('EGP 799.00'), findsNWidgets(2));
      expect(_updateCalls(store).single.arguments['quantity'], 1);
      expect(_on(tester, _minus()), isFalse);
      expect(_on(tester, _plus()), isTrue);

      await tester.tap(_minus());
      await _flush(tester);
      expect(_updateCalls(store), hasLength(1));
      expect(find.text(strings.quantityShort(1)), findsOneWidget);
    });

    testWidgets('plus is off at the largest quantity of one add', (
      tester,
    ) async {
      final cap = const CommerceConfig().maxQuantityPerAdd;
      final store = _storeWith(_withQuantity(sampleCart(), cap));
      await _pumpCartChat(tester, store);
      expect(_on(tester, _plus()), isFalse);
      expect(_on(tester, _minus()), isTrue);

      await tester.tap(_plus());
      await _flush(tester);
      expect(_updateCalls(store), isEmpty);

      await tester.tap(_minus());
      await _flush(tester);
      expect(find.text(strings.quantityShort(cap - 1)), findsOneWidget);
      expect(_on(tester, _plus()), isTrue);
      expect(_updateCalls(store), hasLength(1));
    });

    testWidgets(
      'a line two adds raised above the cap: plus is off and minus lowers by one',
      (tester) async {
        final store = FakeStore(products: [sampleProduct()]);
        final chat = await pumpShopChat(
          tester,
          store: store,
          provider: ScriptedProvider([
            (request) async =>
                toolCall('s1', 'search_products', {'query': 'shoe'}),
            for (final id in ['a1', 'a2'])
              (request) async => toolCall(id, 'add_to_cart', {
                'product_id': 'p1',
                'variant_id': 'v40',
              }),
            (request) async => say('Added two.'),
          ]),
          config: const CommerceConfig(maxQuantityPerAdd: 1),
          offerState: true,
        );
        await typeAndSend(tester, 'add a shoe twice');
        await untilPhase(tester, chat.controller, ChatPhase.idle);
        await tester.pump();
        final lastCard = find.byType(CartSummaryCard).last;

        expect(store.cart.lines.single.quantity, 2);
        expect(_qtyLabel(lastCard, 2), findsOneWidget);
        expect(_on(tester, _in(lastCard, Icons.add)), isFalse);
        expect(_on(tester, _in(lastCard, Icons.remove)), isTrue);

        await tester.tap(_in(lastCard, Icons.remove));
        await _flush(tester);

        expect(store.cart.lines.single.quantity, 1);
        expect(_qtyLabel(lastCard, 1), findsOneWidget);
        expect(_qtyLabel(lastCard, 2), findsNothing);
        expect(_updateCalls(store).single.arguments['quantity'], 1);
      },
    );

    testWidgets(
      'every cart card shows the same cart after a tap and after an assistant change',
      (tester) async {
        final store = _storeWith(sampleCart());
        final chat = await _pumpCartChat(
          tester,
          store,
          script: [
            (request) async => toolCall('c1', 'get_cart', const {}),
            (request) async => say('Here is your cart.'),
            (request) async => toolCall('c2', 'get_cart', const {}),
            (request) async => say('Still here.'),
            _setTo(3),
            (request) async => say('Set to three.'),
          ],
        );
        final cards = find.byType(CartSummaryCard);
        expect(cards, findsOneWidget);

        await typeAndSend(tester, 'show it again');
        await untilPhase(tester, chat.controller, ChatPhase.idle);
        await tester.pump();
        expect(cards, findsNWidgets(2));
        expect(_qtyLabel(cards.first, 1), findsOneWidget);
        expect(_qtyLabel(cards.last, 1), findsOneWidget);

        await tester.tap(_in(cards.first, Icons.add));
        await _flush(tester);

        expect(_qtyLabel(cards.first, 2), findsOneWidget);
        expect(_qtyLabel(cards.last, 2), findsOneWidget);
        expect(_qtyLabel(cards.first, 1), findsNothing);

        await typeAndSend(tester, 'make it three');
        await untilPhase(tester, chat.controller, ChatPhase.idle);
        await tester.pump();

        // The assistant's own change adds a third card.
        expect(find.byType(CartSummaryCard), findsNWidgets(3));
        final all = find.byType(CartSummaryCard);
        for (var i = 0; i < 3; i++) {
          expect(_qtyLabel(all.at(i), 3), findsOneWidget);
          expect(_qtyLabel(all.at(i), 2), findsNothing);
        }
      },
    );

    testWidgets(
      'after a tap the next request holds the pair with the new quantity',
      (tester) async {
        final store = _storeWith(sampleCart());
        final chat = await _pumpCartChat(
          tester,
          store,
          script: [
            (request) async => toolCall('c1', 'get_cart', const {}),
            (request) async => say('Here is your cart.'),
            (request) async => say('Three shoes, then.'),
          ],
        );
        final first = _statePair(chat.provider.requests.first);
        expect(_qtyOf(first), 1);

        await tester.tap(_plus());
        await tester.pump();
        await tester.tap(_plus());
        await _flush(tester);

        await typeAndSend(tester, 'how many now');
        await untilPhase(tester, chat.controller, ChatPhase.idle);
        await tester.pump();

        final request = chat.provider.requests.last;
        expect(request, isNot(same(chat.provider.requests.first)));
        final pair = _statePair(request);
        expect(_qtyOf(pair), 3);
        expect((pair['lines']! as List).single['line_id'], 'c1');
        expect(
          request.history.last.role,
          MessageRole.user,
          reason: 'the pair sits before the latest user message',
        );
        expect(_statePairs(request), 1);
      },
    );

    testWidgets(
      'a slow store disables every button, shows the updating text, and ignores a second tap',
      (tester) async {
        final store = _storeWith(_twoLines());
        await _pumpCartChat(tester, store);
        expect(_plus(), findsNWidgets(2));

        store.updateDelay = Completer<void>();
        await tester.tap(_plus().first);
        await _flush(tester);

        expect(find.text(strings.updatingQuantity), findsOneWidget);
        for (final icon in [_plus(), _minus()]) {
          expect(_on(tester, icon.first), isFalse);
          expect(_on(tester, icon.at(1)), isFalse);
        }

        await tester.tap(_plus().first);
        await tester.tap(_plus().at(1));
        await _flush(tester);
        expect(_updateCalls(store), hasLength(1));
        expect(find.text(strings.quantityShort(2)), findsNothing);

        store.updateDelay!.complete();
        await _flush(tester);

        expect(find.text(strings.updatingQuantity), findsNothing);
        expect(find.text(strings.quantityShort(2)), findsOneWidget);
        expect(find.text(strings.quantityShort(1)), findsOneWidget);
        expect(_on(tester, _plus().first), isTrue);
        expect(_on(tester, _minus().first), isTrue);
        expect(_updateCalls(store), hasLength(1));
      },
    );

    testWidgets(
      'an out-of-stock failure and another failure show their notices, keep the old cart, and clear on success',
      (tester) async {
        final store = _storeWith(sampleCart());
        await _pumpCartChat(tester, store);

        store.failNextWith(
          CommerceException(CommerceFailure.outOfStock, 'Out of stock.'),
        );
        await tester.tap(_plus());
        await _flush(tester);

        expect(find.text(strings.noticeOutOfStock), findsOneWidget);
        expect(find.text(strings.quantityShort(1)), findsOneWidget);
        expect(find.text(strings.quantityShort(2)), findsNothing);
        expect(_on(tester, _plus()), isTrue);
        expect(_updateCalls(store), hasLength(1));

        store.failNextWith(Exception('host crashed'));
        await tester.tap(_plus());
        await _flush(tester);

        expect(find.text(strings.noticeOutOfStock), findsNothing);
        expect(find.text(strings.noticeGeneric), findsOneWidget);
        expect(find.text(strings.quantityShort(1)), findsOneWidget);
        expect(_updateCalls(store), hasLength(2));

        await tester.tap(_plus());
        await _flush(tester);

        expect(find.text(strings.noticeGeneric), findsNothing);
        expect(find.text(strings.quantityShort(2)), findsOneWidget);
        expect(_updateCalls(store), hasLength(3));
      },
    );

    testWidgets('no buttons when updateCartLine is not connected', (
      tester,
    ) async {
      final store = _storeWith(sampleCart());
      final preset = EcommercePreset(
        mapping: StoreMapping(
          searchProducts: store.mapping.searchProducts,
          getCart: store.mapping.getCart,
          addToCart: store.mapping.addToCart,
          removeCartLine: store.mapping.removeCartLine,
        ),
      );
      addTearDown(preset.dispose);

      await pumpCard(
        tester,
        CartSummaryCard(cart: sampleCart(), liveCart: preset.liveCart),
      );

      expect(_plus(), findsNothing);
      expect(_minus(), findsNothing);
      expect(find.text(strings.quantityShort(1)), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('two lines with the same id still draw', (tester) async {
      final line = sampleCart().lines.single;
      final cart = _cartOf([line, _line(line, 2, 'Cap')]);
      final preset = EcommercePreset(mapping: _storeWith(cart).mapping);
      addTearDown(preset.dispose);

      await pumpCard(
        tester,
        CartSummaryCard(cart: cart, liveCart: preset.liveCart),
      );

      expect(tester.takeException(), isNull);
      expect(_plus(), findsNWidgets(2));
    });

    testWidgets('a card without a live cart shows no buttons', (tester) async {
      await pumpCard(tester, CartSummaryCard(cart: sampleCart()));

      expect(_plus(), findsNothing);
      expect(_minus(), findsNothing);
      expect(find.text(strings.quantityShort(1)), findsOneWidget);
      expect(find.text(strings.cartTotal), findsOneWidget);
    });

    testWidgets(
      'after a placed order the earlier cart cards show the cart the store now has',
      (tester) async {
        final store = _storeWith(sampleCart());
        final chat = await _pumpCartChat(
          tester,
          store,
          script: [
            (request) async => toolCall('c1', 'get_cart', const {}),
            (request) async => say('Here is your cart.'),
            (request) async => toolCall('p1', 'prepare_order', const {}),
            (request) async {
              final view =
                  jsonDecode(_lastToolBody(request)) as Map<String, Object?>;
              return toolCall('s1', 'submit_order', {
                'draft_id': view['draft_id'],
              });
            },
            (request) async => say('Order placed.'),
          ],
        );
        await typeAndSend(tester, 'check out');
        await untilPhase(
          tester,
          chat.controller,
          ChatPhase.awaitingConfirmation,
        );
        await tester.pump();
        expect(_qtyLabel(find.byType(CartSummaryCard), 1), findsOneWidget);
        final reads = _callsNamed(store, 'getCart');
        // The store empties the cart when it accepts the order.
        store.mutateCartBetweenCalls = (store) {
          if (store.calls.last.name == 'submitOrder') store.cart = _emptyCart();
        };

        await tester.tap(find.text(ShikKitStrings.en.acceptLabel));
        await untilPhase(tester, chat.controller, ChatPhase.idle);
        await _flush(tester);

        expect(store.orders, hasLength(2));
        expect(find.byType(OrderPlacedCard), findsOneWidget);
        final cartCards = find.byType(CartSummaryCard);
        expect(_qtyLabel(cartCards, 1), findsNothing);
        expect(
          find.descendant(
            of: cartCards,
            matching: find.text(strings.cartEmpty),
          ),
          findsOneWidget,
        );
        // One read when the run that submits starts, one after the order.
        expect(_callsNamed(store, 'getCart'), reads + 2);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('screen reader', () {
    const cases = [
      (
        locale: 'en',
        direction: TextDirection.ltr,
        scale: 1.0,
        raw: 'Running <b>Shoe</b>',
        shown: 'Running Shoe',
      ),
      (
        locale: 'en',
        direction: TextDirection.rtl,
        scale: 2.0,
        raw: 'Running <b>Shoe</b>',
        shown: 'Running Shoe',
      ),
      (
        locale: 'ar',
        direction: TextDirection.rtl,
        scale: 2.0,
        raw: 'حذاء <b>جري</b>',
        shown: 'حذاء جري',
      ),
    ];

    for (final c in cases) {
      final strings = c.locale == 'ar'
          ? CommerceStrings.ar
          : CommerceStrings.en;
      final title = '${c.locale}, ${c.direction.name}, scale ${c.scale}';

      testWidgets('each button is its own named node ($title)', (tester) async {
        final handle = tester.ensureSemantics();
        final store = _storeWith(_named(sampleCart(), c.raw));
        await _pumpCartChat(
          tester,
          store,
          locale: Locale(c.locale),
          textDirection: c.direction,
          textScale: c.scale,
        );
        expect(tester.takeException(), isNull);

        final increase = strings.increaseQuantity(c.shown);
        final decrease = strings.decreaseQuantity(c.shown);
        var nodes = _nodes(tester);
        final plus = nodes.singleWhere((node) => node.label == increase);
        final minus = nodes.singleWhere((node) => node.label == decrease);
        expect(semanticsIsButton(plus), isTrue);
        expect(semanticsIsButton(minus), isTrue);
        expect(semanticsEnabled(plus), isTrue, reason: 'plus is on at 1');
        expect(semanticsEnabled(minus), isFalse, reason: 'minus is off at 1');
        expect(
          nodes.where((node) => node.label.contains(c.shown)),
          hasLength(3),
          reason: 'the line node and the two buttons, nothing merged',
        );
        expect(
          nodes.any((node) => node.label.contains('<')),
          isFalse,
          reason: 'labels hold the sanitized name',
        );
        handle.dispose();
      });

      testWidgets('updating and failure texts are live regions ($title)', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        final store = _storeWith(_named(sampleCart(), c.raw));
        await _pumpCartChat(
          tester,
          store,
          locale: Locale(c.locale),
          textDirection: c.direction,
          textScale: c.scale,
        );
        final increase = strings.increaseQuantity(c.shown);
        final decrease = strings.decreaseQuantity(c.shown);

        store.updateDelay = Completer<void>();
        await tester.tap(_plus());
        await _flush(tester);
        expect(tester.takeException(), isNull);

        var nodes = _nodes(tester);
        final updating = nodes.singleWhere(
          (node) => node.label == strings.updatingQuantity,
        );
        expect(semanticsIsLiveRegion(updating), isTrue);
        expect(
          semanticsEnabled(nodes.singleWhere((n) => n.label == increase)),
          isFalse,
        );
        expect(
          semanticsEnabled(nodes.singleWhere((n) => n.label == decrease)),
          isFalse,
        );

        store.updateDelay!.complete();
        await _flush(tester);
        store.failNextWith(
          CommerceException(CommerceFailure.outOfStock, 'Out of stock.'),
        );
        await tester.tap(_plus());
        await _flush(tester);
        expect(tester.takeException(), isNull);

        nodes = _nodes(tester);
        final failed = nodes.singleWhere(
          (node) => node.label == strings.noticeOutOfStock,
        );
        expect(semanticsIsLiveRegion(failed), isTrue);
        expect(
          nodes.where((node) => node.label == strings.updatingQuantity),
          isEmpty,
        );
        expect(
          semanticsEnabled(nodes.singleWhere((n) => n.label == increase)),
          isTrue,
        );
        expect(
          semanticsEnabled(nodes.singleWhere((n) => n.label == decrease)),
          isTrue,
          reason: 'the quantity is 2',
        );
        handle.dispose();
      });
    }
  });
}

/// Pumps a chat that offers the cart as current state, asks for the cart, and
/// waits for the reply.
Future<ShopChat> _pumpCartChat(
  WidgetTester tester,
  FakeStore store, {
  List<Step>? script,
  Locale locale = const Locale('en'),
  TextDirection textDirection = TextDirection.ltr,
  double textScale = 1.0,
}) async {
  final chat = await pumpShopChat(
    tester,
    store: store,
    provider: ScriptedProvider(
      script ??
          [
            (request) async => toolCall('c1', 'get_cart', const {}),
            (request) async => say('Here is your cart.'),
          ],
    ),
    locale: locale,
    textDirection: textDirection,
    textScale: textScale,
    offerState: true,
  );
  final kitStrings = locale.languageCode == 'ar'
      ? ShikKitStrings.ar
      : ShikKitStrings.en;
  await tester.enterText(find.byType(TextField), 'show my cart');
  await tester.pump();
  await tester.tap(find.bySemanticsLabel(kitStrings.sendLabel));
  await tester.pump();
  await untilPhase(tester, chat.controller, ChatPhase.idle);
  await tester.pump();
  expect(find.byType(CartSummaryCard), findsOneWidget);
  return chat;
}

Future<void> _flush(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump();
  }
}

/// Plus buttons on every cart card.
Finder _plus() => find.byIcon(Icons.add).insideCartCards();

/// Minus buttons on every cart card.
Finder _minus() => find.byIcon(Icons.remove).insideCartCards();

extension on Finder {
  Finder insideCartCards() =>
      find.descendant(of: find.byType(CartSummaryCard), matching: this);
}

Finder _in(Finder within, IconData icon) =>
    find.descendant(of: within, matching: find.byIcon(icon));

/// The quantity label for [n] inside [within].
Finder _qtyLabel(Finder within, int n) => find.descendant(
  of: within,
  matching: find.text(CommerceStrings.en.quantityShort(n)),
);

/// Whether the [IconButton] holding [icon] has an [IconButton.onPressed].
bool _on(WidgetTester tester, Finder icon) {
  final button = tester.widget<IconButton>(
    find.ancestor(of: icon, matching: find.byType(IconButton)),
  );
  return button.onPressed != null;
}

List<StoreCall> _updateCalls(FakeStore store) =>
    store.calls.where((call) => call.name == 'updateCartLine').toList();

int _callsNamed(FakeStore store, String name) =>
    store.calls.where((call) => call.name == name).length;

/// The single `app_state` result of [request], decoded.
Map<String, Object?> _statePair(ModelRequest request) {
  expect(_statePairs(request), 1);
  final history = request.history;
  expect(history.last.role, MessageRole.user);
  final call = history[history.length - 3];
  final result = history[history.length - 2];
  expect(call.role, MessageRole.assistant);
  expect(call.toolCalls!.single.name, 'app_state');
  expect(result.role, MessageRole.tool);
  expect(result.toolCallId, 'app_state');
  return jsonDecode(result.content!) as Map<String, Object?>;
}

int _statePairs(ModelRequest request) => request.history
    .where((message) => message.toolCallId == 'app_state')
    .length;

int _qtyOf(Map<String, Object?> pair) =>
    ((pair['lines']! as List).single as Map<String, Object?>)['qty'] as int;

String _lastToolBody(ModelRequest request) => request.history
    .lastWhere((message) => message.role == MessageRole.tool)
    .content!;

/// Every labelled semantics node, in tree order.
List<SemanticsData> _nodes(WidgetTester tester) {
  // ignore: deprecated_member_use
  final root = tester.binding.pipelineOwner.semanticsOwner?.rootSemanticsNode;
  expect(root, isNotNull);
  final nodes = <SemanticsData>[];
  bool walk(SemanticsNode node) {
    if (node.label.isNotEmpty) nodes.add(node.getSemanticsData());
    node.visitChildren(walk);
    return true;
  }

  walk(root!);
  return nodes;
}

/// A store with the sample catalog, checkout options, and [cart].
FakeStore _storeWith(Cart cart) => FakeStore(
  products: [sampleProduct()],
  cart: cart,
  addresses: [sampleAddress()],
  paymentMethods: [samplePayment()],
  orders: [sampleOrder()],
);

Cart _withQuantity(Cart cart, int quantity) =>
    _withLine(cart, quantity: quantity);

Cart _named(Cart cart, String name) => _withLine(cart, name: name);

Cart _withLine(Cart cart, {int? quantity, String? name}) {
  final line = cart.lines.single;
  return _cartOf([_line(line, quantity ?? line.quantity, name ?? line.name)]);
}

Cart _twoLines() {
  final cart = sampleCart();
  final second = _line(cart.lines.single, 1, 'Cap', lineId: 'line-2');
  return _cartOf([cart.lines.single, second]);
}

/// A cart whose totals are the sum of [lines].
Cart _cartOf(List<CartLine> lines) {
  final currency = lines.first.unitPrice.currencyCode;
  final total = Money(
    amountMinor: lines.fold(0, (sum, line) => sum + line.lineTotal.amountMinor),
    currencyCode: currency,
  );
  return Cart(
    lines: lines,
    subtotal: total,
    total: total,
    currencyCode: currency,
  );
}

Cart _emptyCart() => Cart(
  lines: const [],
  subtotal: Money(amountMinor: 0, currencyCode: 'EGP'),
  total: Money(amountMinor: 0, currencyCode: 'EGP'),
  currencyCode: 'EGP',
);

CartLine _line(CartLine of, int quantity, String name, {String? lineId}) {
  final unit = of.unitPrice;
  return CartLine(
    lineId: lineId ?? of.lineId,
    productId: of.productId,
    variantId: of.variantId,
    name: name,
    variantLabel: of.variantLabel,
    quantity: quantity,
    unitPrice: unit,
    lineTotal: Money(
      amountMinor: unit.amountMinor * quantity,
      currencyCode: unit.currencyCode,
    ),
    imageUrl: of.imageUrl,
  );
}
