import 'dart:convert';

// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/sample_data.dart';
import 'fixtures/scripted_provider.dart';

const _ctx = ActionContext(toolCallId: 'call-1', idempotencyKey: 'call-1');
const _generic = 'The store could not complete that request.';
const _costPrice = 8675309;

void main() {
  test(
    'a non-CommerceException becomes a generic failure and a diagnostic',
    () async {
      const secret = 'host-only-sql-state-9f3a';
      final thrown = Exception(secret);
      Object? reported;
      StackTrace? reportedStack;
      final preset = EcommercePreset(
        mapping: StoreMapping(searchProducts: (query) async => throw thrown),
        config: CommerceConfig(
          onDiagnostic: (error, stack) {
            reported = error;
            reportedStack = stack;
          },
        ),
      );
      final search = preset.tools.single;

      await expectLater(
        search.handler({'query': 'mug'}, _ctx),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            _generic,
          ),
        ),
      );
      expect(reported, same(thrown));
      expect(reportedStack, isNotNull);
      expect(reportedStack.toString(), contains('mapping_failures_test.dart'));
      expect(_generic, isNot(contains(secret)));
      expect(_generic, isNot(contains('Exception')));
    },
  );

  test(
    'invalid shapes fail at the tool boundary and the next step still runs',
    () async {
      final diagnostics = <Object>[];
      final catalog = EcommercePreset(
        mapping: StoreMapping(
          searchProducts: (query) async => ProductSearchResult(
            products: [
              Product(
                id: '',
                name: 'Broken Mug',
                price: Money(amountMinor: 100, currencyCode: 'EGP'),
                inStock: true,
              ),
            ],
            query: query.text,
          ),
          getCart: () async => Cart(
            lines: [
              CartLine(
                lineId: 'line-1',
                productId: 'mug',
                name: 'Mug',
                variantLabel: '',
                quantity: 0,
                unitPrice: Money(amountMinor: 100, currencyCode: 'EGP'),
                lineTotal: Money(amountMinor: 100, currencyCode: 'EGP'),
              ),
            ],
            subtotal: Money(amountMinor: 100, currencyCode: 'EGP'),
            total: Money(amountMinor: 100, currencyCode: 'EGP'),
            currencyCode: 'EGP',
          ),
        ),
        config: CommerceConfig(
          onDiagnostic: (error, _) => diagnostics.add(error),
        ),
      );
      final catalogRegistry = AgentToolRegistry()..addAll(catalog.tools);
      final catalogProvider = ScriptedProvider([
        (request) async => toolCall('s1', 'search_products', {'query': 'mug'}),
        (request) async {
          expect(_toolBody(request), '{"error":"tool_execution_failed"}');
          return toolCall('g1', 'get_cart', const {});
        },
        (request) async {
          expect(_toolBody(request), '{"error":"tool_execution_failed"}');
          return say('Still here.');
        },
      ]);
      final catalogTalk = AgentConversation(
        provider: catalogProvider,
        tools: catalogRegistry,
        isAuthenticated: () => true,
      );

      final catalogResult = await catalogTalk.send('find a mug');

      expect(catalogResult.finalText, 'Still here.');
      expect(diagnostics, hasLength(2));
      expect(diagnostics[0], isA<ArgumentError>());
      expect(diagnostics[1], isA<ArgumentError>());

      final orders = <Object?>[];
      final checkout = EcommercePreset(
        mapping: StoreMapping(
          getCart: () async => sampleCart(),
          loadCheckoutOptions: () async => CheckoutOptions(
            addresses: [sampleAddress()],
            paymentMethods: [samplePayment()],
            defaultAddressId: sampleAddress().id,
            defaultPaymentMethodId: samplePayment().id,
          ),
          submitOrder: (request) async => Order(
            reference: '',
            lines: request.cart.lines,
            total: request.cart.total,
            address: request.address,
            paymentMethod: request.paymentMethod,
          ),
        ),
        config: CommerceConfig(
          onDiagnostic: (error, _) => diagnostics.add(error),
        ),
      );
      final checkoutRegistry = AgentToolRegistry()..addAll(checkout.tools);
      final checkoutProvider = ScriptedProvider([
        (request) async => toolCall('p1', 'prepare_order', const {}),
        (request) async {
          final view = jsonDecode(_toolBody(request)) as Map<String, Object?>;
          return toolCall('o1', 'submit_order', {'draft_id': view['draft_id']});
        },
        (request) async {
          final body = _toolBody(request);
          expect(body, isNot(contains('ArgumentError')));
          expect(body, isNot(contains('must be non-empty')));
          // Handler-thrown text stays host-side; the model gets the safe payload.
          expect(
            body,
            anyOf(
              contains(_generic),
              contains('unknown_outcome'),
              contains('tool_execution_failed'),
            ),
          );
          return say('Still here.');
        },
      ]);
      final checkoutTalk = AgentConversation(
        provider: checkoutProvider,
        tools: checkoutRegistry,
        isAuthenticated: () => true,
        onConfirm: (request) async => true,
      );
      checkoutTalk.actionOutcomes.listen(
        (outcome) => orders.add(outcome.result),
      );

      final checkoutResult = await checkoutTalk.send('check out');

      expect(checkoutResult.finalText, 'Still here.');
      expect(orders.whereType<Order>(), isEmpty);
      expect(diagnostics.last, isA<ArgumentError>());
    },
  );

  test('a host costPrice mapped away never reaches the model', () async {
    final item = ShopItem(
      sku: 'mug-1',
      title: 'Stoneware Mug',
      priceMinor: 4500,
      costPrice: _costPrice,
    );
    final shop = _Shop(items: [item]);
    final preset = EcommercePreset(mapping: shop.mapping());
    final registry = AgentToolRegistry()..addAll(preset.tools);
    final provider = ScriptedProvider([
      (request) async => toolCall('s1', 'search_products', {'query': 'mug'}),
      (request) async => say('One mug.'),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: registry,
      isAuthenticated: () => true,
      systemPrompt: preset.systemPrompt,
    );

    await conversation.send('find a mug');

    final bodies = provider.requests.map(_requestBody).join('\n');
    expect(bodies, contains('Stoneware Mug'));
    expect(bodies, isNot(contains('costPrice')));
    expect(bodies, isNot(contains('$_costPrice')));
  });

  test('Product.extra is shared only for configured keys', () async {
    const care = 'hand wash only';
    const warehouse = 'dock-9-secret';
    Future<ProductSearchResult> search(ProductQuery query) async {
      return ProductSearchResult(
        products: [
          Product(
            id: 'mug-1',
            name: 'Stoneware Mug',
            price: Money(amountMinor: 4500, currencyCode: 'EGP'),
            inStock: true,
            extra: const {'care': care, 'warehouse': warehouse},
          ),
        ],
        query: query.text,
      );
    }

    final hidden = await _searchBody(
      StoreMapping(searchProducts: search),
      const CommerceConfig(),
    );
    expect(hidden, isNot(contains(care)));
    expect(hidden, isNot(contains(warehouse)));
    expect(hidden, isNot(contains('care')));
    expect(hidden, isNot(contains('warehouse')));

    final shared = await _searchBody(
      StoreMapping(searchProducts: search),
      const CommerceConfig(shareExtraAttributes: {'care'}),
    );
    expect(shared, contains(care));
    expect(shared, contains('"care"'));
    expect(shared, isNot(contains(warehouse)));
    expect(shared, isNot(contains('warehouse')));
  });

  test(
    'a host ShopItem and ShopCart drive search, add, and checkout',
    () async {
      final shop = _Shop(
        items: [
          const ShopItem(
            sku: 'mug-1',
            title: 'Stoneware Mug',
            priceMinor: 4500,
            costPrice: _costPrice,
          ),
        ],
      );
      final preset = EcommercePreset(mapping: shop.mapping(checkout: true));
      final registry = AgentToolRegistry()..addAll(preset.tools);
      String? draftId;
      final provider = ScriptedProvider([
        (request) async => toolCall('s1', 'search_products', {'query': 'mug'}),
        (request) async =>
            toolCall('a1', 'add_to_cart', {'product_id': 'p1', 'quantity': 1}),
        (request) async => toolCall('p1', 'prepare_order', const {}),
        (request) async {
          final view = jsonDecode(_toolBody(request)) as Map<String, Object?>;
          draftId = view['draft_id']! as String;
          expect(view['status'], 'ready');
          return toolCall('o1', 'submit_order', {'draft_id': draftId});
        },
        (request) async {
          final view = jsonDecode(_toolBody(request)) as Map<String, Object?>;
          expect(view['status'], 'placed');
          expect(view['order_reference'], 'shop-100');
          return say('Order placed.');
        },
      ]);
      final conversation = AgentConversation(
        provider: provider,
        tools: registry,
        isAuthenticated: () => true,
        systemPrompt: preset.systemPrompt,
        onConfirm: (request) async => true,
      );

      final result = await conversation.send('buy a mug');

      expect(result.finalText, 'Order placed.');
      expect(draftId, isNotNull);
      expect(shop.orders, hasLength(1));
      expect(shop.orders.single, 'shop-100');
      expect(shop.cart.lines.single.quantity, 1);
      final bodies = provider.requests.map(_requestBody).join('\n');
      expect(bodies, isNot(contains('costPrice')));
      expect(bodies, isNot(contains('$_costPrice')));
    },
  );
}

Future<String> _searchBody(StoreMapping mapping, CommerceConfig config) async {
  final preset = EcommercePreset(mapping: mapping, config: config);
  final registry = AgentToolRegistry()..addAll(preset.tools);
  final provider = ScriptedProvider([
    (request) async => toolCall('s1', 'search_products', {'query': 'mug'}),
    (request) async => say('Done.'),
  ]);
  final conversation = AgentConversation(
    provider: provider,
    tools: registry,
    isAuthenticated: () => true,
  );
  await conversation.send('find a mug');
  return provider.requests.map(_requestBody).join('\n');
}

String _toolBody(ModelRequest request) {
  return request.history
      .lastWhere((message) => message.role == MessageRole.tool)
      .content!;
}

String _requestBody(ModelRequest request) {
  final buffer = StringBuffer()..writeln(request.system);
  for (final tool in request.tools) {
    buffer
      ..writeln(tool.name)
      ..writeln(tool.description);
    for (final param in tool.params) {
      buffer
        ..writeln(param.name)
        ..writeln(param.description);
    }
  }
  for (final message in request.history) {
    buffer.writeln(message.content);
    final calls = message.toolCalls;
    if (calls == null) continue;
    for (final call in calls) {
      buffer
        ..writeln(call.name)
        ..writeln(call.argumentsJson);
    }
  }
  return buffer.toString();
}

/// Host catalog row. [costPrice] stays in the host app.
class ShopItem {
  /// Creates a shop item.
  const ShopItem({
    required this.sku,
    required this.title,
    required this.priceMinor,
    required this.costPrice,
  });

  /// Host sku.
  final String sku;

  /// Host title.
  final String title;

  /// Selling price in minor units.
  final int priceMinor;

  /// Internal cost. Never mapped into the preset.
  final int costPrice;
}

/// One line in the host cart.
class ShopLine {
  /// Creates a line.
  ShopLine({required this.item, required this.quantity});

  /// Item on the line.
  final ShopItem item;

  /// Quantity in the host cart.
  int quantity;
}

/// Host cart. Not a preset [Cart].
class ShopCart {
  /// Lines in insertion order.
  final List<ShopLine> lines = [];
}

class _Shop {
  _Shop({required this.items});

  final List<ShopItem> items;
  final ShopCart cart = ShopCart();
  final List<String> orders = [];

  StoreMapping mapping({bool checkout = false}) {
    if (!checkout) {
      return StoreMapping(
        searchProducts: _search,
        getCart: () async => _toCart(),
        addToCart: _add,
      );
    }
    return StoreMapping(
      searchProducts: _search,
      getCart: () async => _toCart(),
      addToCart: _add,
      loadCheckoutOptions: _options,
      submitOrder: _submit,
    );
  }

  Future<ProductSearchResult> _search(ProductQuery query) async {
    final matches = [
      for (final item in items)
        if (item.title.toLowerCase().contains(query.text.toLowerCase()) ||
            item.sku.contains(query.text))
          _toProduct(item),
    ];
    return ProductSearchResult(products: matches, query: query.text);
  }

  Future<Cart> _add(AddToCartRequest request) async {
    final item = items.singleWhere(
      (candidate) => candidate.sku == request.productId,
    );
    cart.lines.add(ShopLine(item: item, quantity: request.quantity));
    return _toCart();
  }

  Future<CheckoutOptions> _options() async {
    return CheckoutOptions(
      addresses: [sampleAddress()],
      paymentMethods: [samplePayment()],
      defaultAddressId: sampleAddress().id,
      defaultPaymentMethodId: samplePayment().id,
    );
  }

  Future<Order> _submit(OrderRequest request) async {
    orders.add('shop-100');
    return Order(
      reference: 'shop-100',
      lines: request.cart.lines,
      total: request.cart.total,
      address: request.address,
      paymentMethod: request.paymentMethod,
    );
  }

  Product _toProduct(ShopItem item) {
    return Product(
      id: item.sku,
      name: item.title,
      price: Money(amountMinor: item.priceMinor, currencyCode: 'EGP'),
      inStock: true,
    );
  }

  Cart _toCart() {
    final lines = [
      for (var index = 0; index < cart.lines.length; index++)
        CartLine(
          lineId: 'shop-line-$index',
          productId: cart.lines[index].item.sku,
          name: cart.lines[index].item.title,
          variantLabel: '',
          quantity: cart.lines[index].quantity,
          unitPrice: Money(
            amountMinor: cart.lines[index].item.priceMinor,
            currencyCode: 'EGP',
          ),
          lineTotal: Money(
            amountMinor:
                cart.lines[index].item.priceMinor * cart.lines[index].quantity,
            currencyCode: 'EGP',
          ),
        ),
    ];
    final totalMinor = lines.fold<int>(
      0,
      (sum, line) => sum + line.lineTotal.amountMinor,
    );
    final total = Money(amountMinor: totalMinor, currencyCode: 'EGP');
    return Cart(
      lines: lines,
      subtotal: total,
      total: total,
      currencyCode: 'EGP',
    );
  }
}
