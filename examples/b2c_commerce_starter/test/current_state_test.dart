import 'dart:async';
import 'dart:convert';

// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/chat_harness.dart';
import 'fixtures/fake_store.dart';
import 'fixtures/sample_data.dart';
import 'fixtures/scripted_provider.dart';

const _ctx = ActionContext(toolCallId: 'call-1', idempotencyKey: 'call-1');

void main() {
  group('EcommercePreset.currentState', () {
    test(
      'returns the shape get_cart sends the model, with opaque refs only',
      () async {
        final store = FakeStore(cart: _cartWithLines(35));
        final preset = EcommercePreset(mapping: store.mapping);
        final getCart = preset.tools.firstWhere(
          (tool) => tool.name == 'get_cart',
        );

        final raw = await getCart.handler(const {}, _ctx);
        final view = getCart.resultMapper!(raw) as Map<String, Object?>;
        final state = await preset.currentState();

        expect(state, isA<Map<String, Object?>>());
        final map = state! as Map<String, Object?>;
        expect(map.keys, unorderedEquals(['status', 'lines', 'more', 'total']));
        expect(map['status'], 'ok');
        expect((map['lines']! as List), hasLength(30));
        expect(map['more'], 5);
        expect(map['total'], store.cart.total.displayText);
        expect(jsonEncode(map), jsonEncode(view));
        final encoded = jsonEncode(map);
        expect(encoded, isNot(contains('line-')));
        expect(encoded, isNot(contains('shoe-')));
        expect(encoded, contains('"line_id":"c1"'));
      },
    );

    test('is null when the mapping has no getCart', () async {
      final preset = EcommercePreset(
        mapping: StoreMapping(
          searchProducts: (query) async =>
              ProductSearchResult(products: const [], query: query.text),
        ),
      );

      expect(await preset.currentState(), isNull);
    });

    test('throws when the store read fails', () async {
      final store = sampleStore();
      final preset = EcommercePreset(mapping: store.mapping);
      store.failNextWith(Exception('store down'));

      await expectLater(preset.currentState(), throwsStateError);
      expect(preset.liveCart.cart, isNull);
    });

    testWidgets(
      'a call made while a plus tap is held completes after it, with the new quantity',
      (tester) async {
        final store = sampleStore();
        final chat = await _pumpCartChat(tester, store);
        store.updateDelay = Completer<void>();
        // One read for the reply that showed the card, one for `get_cart`.
        final reads = _calls(store, 'getCart');
        Object? state;
        var answered = false;

        await tester.tap(_plus());
        await tester.pump();
        unawaited(
          chat.preset.currentState().then((value) {
            state = value;
            answered = true;
          }),
        );
        await _flush(tester);

        expect(answered, isFalse);
        expect(_calls(store, 'getCart'), reads);

        store.updateDelay!.complete();
        await _flush(tester);

        expect(answered, isTrue);
        expect(_quantity(state), 2);
        expect(_calls(store, 'getCart'), reads + 1);
      },
    );

    test(
      'a read started before a newer cart was shown does not overwrite it',
      () async {
        final gate = Completer<Cart>();
        var started = false;
        final preset = EcommercePreset(
          mapping: StoreMapping(
            getCart: () {
              started = true;
              return gate.future;
            },
          ),
        );
        final read = preset.currentState();
        await Future<void>.value();
        expect(started, isTrue);

        preset.liveCart.show(_withQuantity(sampleCart(), 4));
        gate.complete(sampleCart());

        final state = await read;
        expect(_quantity(state), 4);
        expect(preset.liveCart.cart!.lines.single.quantity, 4);
      },
    );

    test(
      'after dispose a late read is ignored and nothing is thrown',
      () async {
        final gate = Completer<Cart>();
        final preset = EcommercePreset(
          mapping: StoreMapping(getCart: () => gate.future),
        );
        var notifications = 0;
        preset.liveCart.addListener(() => notifications++);
        final read = preset.currentState();
        await Future<void>.value();

        preset.dispose();
        gate.complete(sampleCart());

        expect(await read, isNull);
        expect(preset.liveCart.cart, isNull);
        expect(notifications, 0);
      },
    );

    test(
      'after dispose a late tap answer is ignored and nothing is thrown',
      () async {
        final store = sampleStore();
        final gate = Completer<void>();
        final preset = EcommercePreset(mapping: store.mapping);
        preset.liveCart.show(sampleCart());
        var notifications = 0;
        preset.liveCart.addListener(() => notifications++);
        store.updateDelay = gate;
        preset.liveCart.setQuantity('line-1', 2);
        await Future<void>.value();
        final started = notifications;
        expect(started, greaterThan(0), reason: 'the tap was announced');

        preset.dispose();
        gate.complete();
        await _settle();

        expect(notifications, started, reason: 'the late answer is silent');
        expect(preset.liveCart.cart, isNull);
        expect(preset.liveCart.pendingLineId, isNull);
        expect(preset.liveCart.failure, isNull);
      },
    );
  });
}

Finder _plus() => find.descendant(
  of: find.byType(CartSummaryCard),
  matching: find.byIcon(Icons.add),
);

/// Pumps a chat that offers the cart as current state and shows one cart card.
Future<ShopChat> _pumpCartChat(WidgetTester tester, FakeStore store) async {
  final chat = await pumpShopChat(
    tester,
    store: store,
    provider: ScriptedProvider([
      (request) async => toolCall('c1', 'get_cart', const {}),
      (request) async => say('Here is your cart.'),
    ]),
    offerState: true,
  );
  await typeAndSend(tester, 'show my cart');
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

Future<void> _settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.value();
  }
}

int _calls(FakeStore store, String name) =>
    store.calls.where((call) => call.name == name).length;

int _quantity(Object? state) {
  final lines = (state! as Map<String, Object?>)['lines']! as List;
  return ((lines.single as Map<String, Object?>)['qty']! as num).toInt();
}

Cart _withQuantity(Cart cart, int quantity) {
  final line = cart.lines.single;
  return Cart(
    lines: [
      CartLine(
        lineId: line.lineId,
        productId: line.productId,
        variantId: line.variantId,
        name: line.name,
        variantLabel: line.variantLabel,
        quantity: quantity,
        unitPrice: line.unitPrice,
        lineTotal: line.unitPrice,
        imageUrl: line.imageUrl,
      ),
    ],
    subtotal: cart.subtotal,
    total: cart.total,
    currencyCode: cart.currencyCode,
  );
}

Cart _cartWithLines(int count) {
  final price = Money(amountMinor: 100, currencyCode: 'USD');
  return Cart(
    lines: [
      for (var i = 1; i <= count; i++)
        CartLine(
          lineId: 'line-$i',
          productId: 'shoe-$i',
          variantId: 'v40',
          name: 'Shoe $i',
          variantLabel: '40',
          quantity: 1,
          unitPrice: price,
          lineTotal: price,
        ),
    ],
    subtotal: price,
    total: price,
    currencyCode: 'USD',
  );
}
