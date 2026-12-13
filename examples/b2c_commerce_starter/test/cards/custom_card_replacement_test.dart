import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fixtures/chat_harness.dart';
import '../fixtures/fake_store.dart';
import '../fixtures/sample_data.dart';
import '../fixtures/scripted_provider.dart';

void main() {
  testWidgets(
    'a host ActionPresentation for get_cart replaces the preset card',
    (tester) async {
      final store = FakeStore(cart: sampleCart());
      ActionResultView? seen;
      final chat = await pumpShopChat(
        tester,
        store: store,
        provider: ScriptedProvider([
          (request) async => toolCall('c1', 'get_cart', const {}),
          (request) async => say('Here is your cart.'),
        ]),
        actions: (preset) {
          expect(preset.actions.containsKey('get_cart'), isTrue);
          return {
            ...preset.actions,
            'get_cart': ActionPresentation(
              resultCard: (context, view) {
                seen = view;
                return const Text('Host cart');
              },
            ),
          };
        },
      );

      await typeAndSend(tester, 'show my cart');
      await untilPhase(tester, chat.controller, ChatPhase.idle);
      await tester.pump();

      expect(seen, isNotNull);
      expect(seen!.actionName, 'get_cart');
      expect(seen!.result, isA<Cart>());
      expect(find.text('Host cart'), findsOneWidget);
      expect(find.byType(CartSummaryCard), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
