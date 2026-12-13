import 'dart:convert';

// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';
import 'package:b2c_commerce_starter/src/tools/tool_results.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/fake_store.dart';
import 'fixtures/sample_data.dart';
import 'fixtures/scripted_provider.dart';

void main() {
  test(
    'search and cart conversation keeps compact results and an empty cart',
    () async {
      final store = FakeStore(products: [sampleProduct()]);
      final preset = EcommercePreset(mapping: store.mapping);
      final registry = AgentToolRegistry();
      preset.registerInto(registry);
      expect(preset.connectedCapabilities, {
        'search_products',
        'get_cart',
        'add_to_cart',
        'update_cart_line',
        'remove_cart_line',
        'prepare_order',
        'submit_order',
      });

      final outcomes = <ActionOutcome>[];
      String? productRef;
      final provider = ScriptedProvider([
        (request) async => toolCall('c1', 'search_products', {'query': 'shoe'}),
        (request) async {
          final body = _toolBody(request);
          expect(body, contains('"status":"ok"'));
          expect(body, contains('"shown"'));
          expect(body, contains('"desc"'));
          expect(body, isNot(contains('https://example.com/shoe.png')));
          expect(body, isNot(contains('"imageUrl"')));
          expect(body, isNot(contains('"description"')));
          expect(body, isNot(contains('shoe-1')));
          final view = jsonDecode(body) as Map<String, Object?>;
          productRef =
              ((view['products']! as List).single as Map)['id']! as String;
          expect(productRef, 'p1');
          return toolCall('c2', 'add_to_cart', {'product_id': productRef});
        },
        (request) async {
          expect(_toolBody(request), contains('variant_required'));
          return say('Which size would you like?');
        },
        (request) async => toolCall('c3', 'add_to_cart', {
          'product_id': productRef,
          'variant_id': 'v40',
        }),
        (request) async {
          expect(store.cart.lines, hasLength(1));
          final lineId = _lineId(request);
          return toolCall('c4', 'update_cart_line', {
            'line_id': lineId,
            'quantity': 2,
          });
        },
        (request) async {
          final lineId = _lineId(request);
          return toolCall('c5', 'remove_cart_line', {'line_id': lineId});
        },
        (request) async {
          final view = jsonDecode(_toolBody(request)) as Map<String, Object?>;
          expect(view['lines'], isEmpty);
          return say('Your cart is empty.');
        },
      ]);
      final conversation = AgentConversation(
        provider: provider,
        tools: registry,
        isAuthenticated: () => true,
      );
      conversation.actionOutcomes.listen(outcomes.add);

      final asked = await conversation.send('find shoes');
      expect(asked.finalText, 'Which size would you like?');

      final finished = await conversation.send('40');
      expect(finished.finalText, 'Your cart is empty.');
      expect(store.cart.lines, isEmpty);
      expect(
        store.calls.where((call) => call.name == 'addToCart'),
        hasLength(1),
      );

      expect(outcomes[0].result, isA<ProductSearchResult>());
      expect(outcomes[1].result, isA<ToolNotice>());
      expect((outcomes[1].result! as ToolNotice).status, 'variant_required');
      expect(outcomes[2].result, isA<Cart>());
      expect((outcomes[2].result! as Cart).lines, hasLength(1));
      expect((outcomes[2].result! as Cart).lines.single.quantity, 1);
      expect(outcomes[3].result, isA<Cart>());
      expect((outcomes[3].result! as Cart).lines.single.quantity, 2);
      expect(outcomes[4].result, isA<Cart>());
      expect((outcomes[4].result! as Cart).lines, isEmpty);
    },
  );

  test('dispose clears products remembered by search', () async {
    final store = FakeStore(products: [sampleProduct()]);
    final preset = EcommercePreset(mapping: store.mapping);
    final search = preset.tools.singleWhere(
      (tool) => tool.name == 'search_products',
    );
    final add = preset.tools.singleWhere((tool) => tool.name == 'add_to_cart');
    const ctx = ActionContext(toolCallId: 'c', idempotencyKey: 'c');

    await search.handler({'query': 'shoe'}, ctx);
    preset.dispose();

    final raw = await add.handler({
      'product_id': 'p1',
      'variant_id': 'v40',
    }, ctx);
    expect(raw, isA<ToolNotice>());
    expect((raw! as ToolNotice).status, 'not_seen');
    expect(store.calls.where((call) => call.name == 'addToCart'), isEmpty);
  });

  test('full checkout places one order after confirmation', () async {
    final store = FakeStore(
      products: [sampleProduct()],
      cart: sampleCart(),
      addresses: [sampleAddress()],
      paymentMethods: [samplePayment()],
    );
    final preset = EcommercePreset(mapping: store.mapping);
    final registry = AgentToolRegistry();
    preset.registerInto(registry);
    ConfirmationRequest? confirmation;
    final provider = ScriptedProvider([
      (request) async => toolCall('p1', 'prepare_order', const {}),
      (request) async {
        final view = jsonDecode(_toolBody(request)) as Map<String, Object?>;
        expect(view['status'], 'ready');
        expect(view['address'], 'Home, Cairo');
        return toolCall('s1', 'submit_order', {'draft_id': view['draft_id']});
      },
      (request) async {
        final view = jsonDecode(_toolBody(request)) as Map<String, Object?>;
        expect(view['status'], 'placed');
        expect(view['order_reference'], 'ord-1');
        return say('Your order is placed.');
      },
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: registry,
      isAuthenticated: () => true,
      onConfirm: (request) async {
        confirmation = request;
        return true;
      },
    );

    final result = await conversation.send('check out');

    expect(result.finalText, 'Your order is placed.');
    expect(confirmation!.arguments.keys.toList(), ['draft_id']);
    expect(store.orders, hasLength(1));
    expect(
      store.calls.where((call) => call.name == 'submitOrder'),
      hasLength(1),
    );
  });
}

String _toolBody(ModelRequest request) {
  return request.history
      .lastWhere((message) => message.role == MessageRole.tool)
      .content!;
}

String _lineId(ModelRequest request) {
  final view = jsonDecode(_toolBody(request)) as Map<String, Object?>;
  final lines = view['lines']! as List;
  return (lines.first as Map)['line_id']! as String;
}
