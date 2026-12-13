// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/fake_store.dart';
import 'fixtures/sample_data.dart';

const _ctx = ActionContext(toolCallId: 'call-1', idempotencyKey: 'call-1');

void main() {
  test('only searchProducts registers search_products', () {
    final preset = EcommercePreset(
      mapping: StoreMapping(
        searchProducts: (query) async =>
            ProductSearchResult(products: const [], query: query.text),
      ),
    );

    expect(preset.tools.map((tool) => tool.name).toList(), ['search_products']);
    expect(preset.connectedCapabilities, {'search_products'});
    expect(preset.actions.keys.toSet(), preset.connectedCapabilities);
  });

  test('search, getCart, and addToCart register exactly those tools', () {
    final preset = EcommercePreset(mapping: _searchCartAdd());

    expect(preset.tools.map((tool) => tool.name).toList(), [
      'search_products',
      'get_cart',
      'add_to_cart',
    ]);
    expect(preset.connectedCapabilities, {
      'search_products',
      'get_cart',
      'add_to_cart',
    });
    expect(preset.actions.keys.toSet(), preset.connectedCapabilities);
  });

  test('without removeCartLine the other cart tools still work', () async {
    final store = FakeStore(products: [sampleProduct()]);
    final preset = EcommercePreset(
      mapping: StoreMapping(
        searchProducts: store.searchProducts,
        getCart: store.getCart,
        addToCart: store.addToCart,
        updateCartLine: store.updateCartLine,
      ),
    );
    final names = preset.tools.map((tool) => tool.name).toList();

    expect(names, isNot(contains('remove_cart_line')));
    expect(names, containsAll(['get_cart', 'add_to_cart', 'update_cart_line']));
    expect(preset.actions.keys, isNot(contains('remove_cart_line')));
    expect(preset.actions.keys.toSet(), preset.connectedCapabilities);

    final search = _tool(preset, 'search_products');
    await search.handler({'query': 'shoe'}, _ctx);
    final add = _tool(preset, 'add_to_cart');
    final added = await add.handler({
      'product_id': 'p1',
      'variant_id': 'v40',
    }, _ctx);
    expect(added, isA<Cart>());
    final addedView = add.resultMapper!(added) as Map<String, Object?>;
    final lineId = ((addedView['lines']! as List).single as Map)['line_id'];

    final updated = await _tool(
      preset,
      'update_cart_line',
    ).handler({'line_id': lineId, 'quantity': 2}, _ctx);
    expect(updated, isA<Cart>());
    expect((updated! as Cart).lines.single.quantity, 2);

    final current = await _tool(preset, 'get_cart').handler(const {}, _ctx);
    expect(current, isA<Cart>());
    expect((current! as Cart).lines.single.quantity, 2);
  });

  test('without submitOrder both order tools are absent', () {
    final store = FakeStore(products: [sampleProduct()]);
    final preset = EcommercePreset(
      mapping: StoreMapping(
        searchProducts: store.searchProducts,
        getCart: store.getCart,
        addToCart: store.addToCart,
        updateCartLine: store.updateCartLine,
        removeCartLine: store.removeCartLine,
        loadCheckoutOptions: store.loadCheckoutOptions,
      ),
    );
    final names = preset.tools.map((tool) => tool.name).toSet();

    expect(names, isNot(contains('prepare_order')));
    expect(names, isNot(contains('submit_order')));
    expect(preset.actions.keys, isNot(contains('prepare_order')));
    expect(preset.actions.keys, isNot(contains('submit_order')));
    expect(preset.connectedCapabilities, names);
  });

  test('connectedCapabilities lists exactly the registered tool names', () {
    final preset = EcommercePreset(mapping: _searchCartAdd());
    final registry = AgentToolRegistry()..addAll(preset.tools);

    expect(
      preset.connectedCapabilities,
      registry.tools.map((tool) => tool.name).toSet(),
    );
  });

  test('tools order is stable across two builds', () {
    final preset = EcommercePreset(
      mapping: StoreMapping(
        searchProducts: (query) async =>
            ProductSearchResult(products: const [], query: query.text),
        getCart: () async => _emptyCart(),
        addToCart: (request) async => _emptyCart(),
        updateCartLine: (lineId, quantity) async => _emptyCart(),
        removeCartLine: (lineId) async => _emptyCart(),
        loadCheckoutOptions: () async => CheckoutOptions(
          addresses: [sampleAddress()],
          defaultAddressId: sampleAddress().id,
        ),
        submitOrder: (request) async => sampleOrder(),
      ),
    );

    final first = preset.tools;
    final second = preset.tools;

    expect(second, first);
    expect(second.map((tool) => tool.name).toList(), [
      'search_products',
      'get_cart',
      'add_to_cart',
      'update_cart_line',
      'remove_cart_line',
      'prepare_order',
      'submit_order',
    ]);
  });

  test('an empty StoreMapping throws ArgumentError', () {
    expect(
      () => EcommercePreset(mapping: const StoreMapping()),
      throwsArgumentError,
    );
  });

  test('a cart tool without getCart throws ArgumentError', () {
    final mappings = [
      StoreMapping(addToCart: (request) async => _emptyCart()),
      StoreMapping(updateCartLine: (lineId, quantity) async => _emptyCart()),
      StoreMapping(removeCartLine: (lineId) async => _emptyCart()),
    ];

    for (final mapping in mappings) {
      expect(() => EcommercePreset(mapping: mapping), throwsArgumentError);
    }
  });

  test('submitOrder without getCart throws ArgumentError', () {
    expect(
      () => EcommercePreset(
        mapping: StoreMapping(
          loadCheckoutOptions: () async => CheckoutOptions(),
          submitOrder: (request) async => sampleOrder(),
        ),
      ),
      throwsArgumentError,
    );
  });

  test(
    'submitOrder with no address source and inline addresses off throws StateError',
    () {
      expect(
        () => EcommercePreset(
          mapping: StoreMapping(
            getCart: () async => _emptyCart(),
            submitOrder: (request) async => sampleOrder(),
          ),
          config: const CommerceConfig(allowInlineAddress: false),
        ),
        throwsA(isA<StateError>()),
      );
    },
  );
}

StoreMapping _searchCartAdd() {
  return StoreMapping(
    searchProducts: (query) async =>
        ProductSearchResult(products: const [], query: query.text),
    getCart: () async => _emptyCart(),
    addToCart: (request) async => _emptyCart(),
  );
}

Cart _emptyCart() {
  return Cart(
    lines: const [],
    subtotal: Money(amountMinor: 0, currencyCode: 'EGP'),
    total: Money(amountMinor: 0, currencyCode: 'EGP'),
    currencyCode: 'EGP',
  );
}

AgentTool _tool(EcommercePreset preset, String name) {
  return preset.tools.singleWhere((tool) => tool.name == name);
}
