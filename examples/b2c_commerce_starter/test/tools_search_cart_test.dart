import 'dart:convert';

// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';
import 'package:b2c_commerce_starter/src/tools/commerce_tools.dart';
import 'package:b2c_commerce_starter/src/tools/tool_results.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/fake_store.dart';
import 'fixtures/sample_data.dart';

const _ctx = ActionContext(toolCallId: 'call-1', idempotencyKey: 'call-1');

void main() {
  group('search and cart tools', () {
    test(
      'search view is capped, sanitized, and remembers returned ids',
      () async {
        final seen = _productRefs();
        final products = [for (var i = 0; i < 50; i++) _bulkyProduct(i)];
        final store = FakeStore(products: [sampleProduct(), ...products]);
        final mapping = StoreMapping(
          searchProducts: (query) async {
            store.calls.add(
              StoreCall(name: 'searchProducts', arguments: {'query': query}),
            );
            return ProductSearchResult(
              products: products,
              totalCount: 50,
              query: query.text,
            );
          },
          getCart: store.mapping.getCart,
          addToCart: store.mapping.addToCart,
          updateCartLine: store.mapping.updateCartLine,
          removeCartLine: store.mapping.removeCartLine,
        );
        final tools = buildCommerceTools(
          mapping: mapping,
          config: const CommerceConfig(maxSearchResults: 10),
          products: seen,
          cartLines: _cartRefs(),
        );
        final search = _tool(tools, 'search_products');

        final raw = await search.handler({'query': 'shoe'}, _ctx);
        expect(raw, isA<ProductSearchResult>());
        final result = raw! as ProductSearchResult;
        expect(result.products, hasLength(50));
        expect(result.products.first.imageUrl, contains('https://'));
        expect(result.products.first.description, hasLength(200));

        final view = search.resultMapper!(raw) as Map<String, Object?>;
        final shown = view['products']! as List;
        expect(view['status'], 'ok');
        expect(view['shown'], 10);
        expect(view['total'], 50);
        expect(shown, hasLength(10));
        final encoded = jsonEncode(view);
        expect(encoded, isNot(contains('https://')));
        expect(encoded, isNot(contains('imageUrl')));
        expect(encoded, isNot(contains('"description"')));

        final first = shown.first as Map<String, Object?>;
        expect((first['name']! as String).length, lessThanOrEqualTo(80));
        expect(first['name'], endsWith('…'));
        expect((first['desc']! as String).length, lessThanOrEqualTo(160));
        expect(first['desc'], endsWith('…'));
        final variants = first['variants']! as List;
        expect(variants, hasLength(8));
        expect(first['variants_more'], 4);
        final options = first['options']! as Map;
        final sizeValues = options['Size']! as List;
        expect((sizeValues.single as String).length, lessThanOrEqualTo(40));
        expect(sizeValues.single, endsWith('…'));

        expect(seen.refFor('p0'), 'p1');
        expect(seen.refFor('p49'), isNotNull);
        expect(seen.refFor('shoe-1'), isNull);
        expect(first['id'], 'p1');
        expect(encoded, isNot(contains('"id":"p0"')));

        final tighter = buildCommerceTools(
          mapping: mapping,
          config: const CommerceConfig(maxSearchResults: 5),
          products: _productRefs(),
          cartLines: _cartRefs(),
        );
        final tightRaw = await _tool(
          tighter,
          'search_products',
        ).handler({'query': 'shoe'}, _ctx);
        final tightView =
            _tool(tighter, 'search_products').resultMapper!(tightRaw)
                as Map<String, Object?>;
        expect(tightView['shown'], 5);
        expect((tightView['products']! as List), hasLength(5));
      },
    );

    test('empty search is a compact ok result', () async {
      final store = FakeStore();
      final tools = _tools(store);
      final search = _tool(tools, 'search_products');

      final raw = await search.handler({'query': 'missing'}, _ctx);

      expect(raw, isA<ProductSearchResult>());
      expect((raw! as ProductSearchResult).products, isEmpty);
      expect(search.resultMapper!(raw), {
        'status': 'ok',
        'shown': 0,
        'products': <Object?>[],
      });
    });

    test('search passes the query and remembers sample ids', () async {
      final store = FakeStore(products: [sampleProduct()]);
      final seen = _productRefs();
      final tools = buildCommerceTools(
        mapping: store.mapping,
        config: const CommerceConfig(),
        products: seen,
        cartLines: _cartRefs(),
      );
      final search = _tool(tools, 'search_products');

      final raw = await search.handler({
        'query': 'shoe',
        'max_price': 900,
      }, _ctx);

      final query = store.calls.single.arguments['query']! as ProductQuery;
      expect(query.text, 'shoe');
      expect(query.maxPrice, 900);
      expect(query.limit, 5);
      expect(raw, isA<ProductSearchResult>());
      expect(seen.refFor('shoe-1'), 'p1');
      final view = search.resultMapper!(raw) as Map<String, Object?>;
      expect(view['shown'], 1);
      expect(view['total'], 1);
      final product = (view['products']! as List).single as Map;
      expect(product['id'], 'p1');
      expect(jsonEncode(view), isNot(contains('shoe-1')));
      expect(product['name'], 'Running Shoe');
      expect(product['price'], 'EGP 799.00');
      expect(product['in_stock'], isTrue);
      expect(product['desc'], 'Lightweight trainer');
      expect(product['options'], {
        'Size': ['40', '41', '42'],
      });
      expect(product['variants'], [
        {'id': 'v40', 'opts': '40', 'in_stock': true},
        {'id': 'v41', 'opts': '41', 'in_stock': true},
        {'id': 'v42', 'opts': '42', 'in_stock': false},
      ]);
      expect(product.containsKey('variants_more'), isFalse);
      expect(jsonEncode(view), isNot(contains('https://example.com/shoe.png')));
    });

    test('cart view caps lines and keeps the store total', () async {
      final lines = [
        for (var i = 0; i < 31; i++)
          CartLine(
            lineId: 'l$i',
            productId: 'p',
            name: i == 0 ? 'N' * 120 : 'Hat',
            variantLabel: 'M / Black',
            quantity: 1,
            unitPrice: Money(amountMinor: 100, currencyCode: 'EGP'),
            lineTotal: Money(amountMinor: 100, currencyCode: 'EGP'),
            imageUrl: 'https://cdn.example/line.png',
          ),
      ];
      final total = Money(
        amountMinor: 1,
        currencyCode: 'EGP',
        formatted: 'EGP 1,598.00',
      );
      final store = FakeStore(
        cart: Cart(
          lines: lines,
          subtotal: total,
          total: total,
          currencyCode: 'EGP',
        ),
      );
      final cartTool = _tool(_tools(store), 'get_cart');

      final raw = await cartTool.handler(const {}, _ctx);

      expect(raw, same(store.cart));
      final view = cartTool.resultMapper!(raw) as Map<String, Object?>;
      final shown = view['lines']! as List;
      expect(shown, hasLength(30));
      expect(view['more'], 1);
      expect(view['total'], 'EGP 1,598.00');
      expect(view['status'], 'ok');
      final first = shown.first as Map;
      expect((first['name']! as String).length, lessThanOrEqualTo(80));
      expect(first['variant'], 'M / Black');
      expect(first['qty'], 1);
      expect(jsonEncode(view), isNot(contains('https://cdn.example/line.png')));
    });

    test('empty cart view uses the supplied total', () async {
      final total = Money(amountMinor: 0, currencyCode: 'EGP');
      final store = FakeStore(
        cart: Cart(
          lines: const [],
          subtotal: total,
          total: total,
          currencyCode: 'EGP',
        ),
      );
      final cartTool = _tool(_tools(store), 'get_cart');

      final raw = await cartTool.handler(const {}, _ctx);

      expect(cartTool.resultMapper!(raw), {
        'status': 'ok',
        'lines': <Object?>[],
        'total': 'EGP 0.00',
      });
    });

    test('add_to_cart checks run in contract order', () async {
      final store = FakeStore(products: [sampleProduct()]);
      final seen = _productRefs();
      final tools = buildCommerceTools(
        mapping: store.mapping,
        config: const CommerceConfig(),
        products: seen,
        cartLines: _cartRefs(),
      );
      final add = _tool(tools, 'add_to_cart');

      final unseen = await add.handler({
        'product_id': 'shoe-1',
        'quantity': 99,
      }, _ctx);
      expect(_notice(unseen, add), {
        'status': 'not_seen',
        'message': 'Search for the product first.',
      });
      expect(store.calls, isEmpty);

      seen.register([sampleProduct()]);
      final shoe = seen.refFor('shoe-1')!;

      final tooMany = await add.handler({
        'product_id': shoe,
        'quantity': 11,
      }, _ctx);
      expect(_notice(tooMany, add), {
        'status': 'quantity_too_large',
        'max': 10,
      });
      expect(store.calls, isEmpty);

      final needsVariant = await add.handler({'product_id': shoe}, _ctx);
      expect(_notice(needsVariant, add), {
        'status': 'variant_required',
        'options': {
          'Size': ['40', '41', '42'],
        },
      });
      expect(store.calls, isEmpty);

      final badVariant = await add.handler({
        'product_id': shoe,
        'variant_id': 'missing',
        'quantity': 1,
      }, _ctx);
      expect(_notice(badVariant, add), {'status': 'invalid_variant'});
      expect(store.calls, isEmpty);

      final stock = await add.handler({
        'product_id': shoe,
        'variant_id': 'v42',
      }, _ctx);
      expect(_notice(stock, add), {
        'status': 'out_of_stock',
        'alternatives': [
          {'id': 'v40', 'opts': '40'},
          {'id': 'v41', 'opts': '41'},
        ],
      });
      expect(store.calls, isEmpty);

      final added = await add.handler({
        'product_id': shoe,
        'variant_id': 'v40',
      }, _ctx);
      expect(added, isA<Cart>());
      expect(
        store.calls.where((call) => call.name == 'addToCart'),
        hasLength(1),
      );
      final request =
          store.calls.single.arguments['request']! as AddToCartRequest;
      expect(request.productId, 'shoe-1');
      expect(request.quantity, 1);
      expect(request.variantId, 'v40');
      final view = add.resultMapper!(added) as Map<String, Object?>;
      expect(view['status'], 'ok');
      expect((view['lines']! as List), hasLength(1));
      expect(((view['lines']! as List).single as Map)['line_id'], 'c1');
    });

    test(
      'requireSeenProducts false skips unseen and unknown variant checks',
      () async {
        final store = FakeStore(products: [sampleProduct()]);
        final seen = _productRefs();
        final tools = buildCommerceTools(
          mapping: store.mapping,
          config: const CommerceConfig(requireSeenProducts: false),
          products: seen,
          cartLines: _cartRefs(),
        );
        final add = _tool(tools, 'add_to_cart');

        final unknown = await add.handler({'product_id': 'shoe-1'}, _ctx);
        expect(store.calls.map((call) => call.name), ['addToCart']);
        expect(_notice(unknown, add)['status'], isNot('not_seen'));
        expect(_notice(unknown, add)['status'], isNot('variant_required'));

        store.calls.clear();
        seen.register([sampleProduct()]);
        final known = await add.handler({'product_id': 'shoe-1'}, _ctx);
        expect(_notice(known, add)['status'], 'variant_required');
        expect(store.calls, isEmpty);
      },
    );

    test(
      'update and remove refuse a missing line and an oversized quantity',
      () async {
        final store = sampleStore();
        final tools = _tools(store);
        final update = _tool(tools, 'update_cart_line');
        final remove = _tool(tools, 'remove_cart_line');

        final cartTool = _tool(tools, 'get_cart');
        final cartRaw = await cartTool.handler(const {}, _ctx);
        final cartView =
            cartTool.resultMapper!(cartRaw) as Map<String, Object?>;
        final lineRef = ((cartView['lines']! as List).single as Map)['line_id'];
        expect(lineRef, 'c1');
        store.calls.clear();

        final missing = await update.handler({
          'line_id': 'missing',
          'quantity': 2,
        }, _ctx);
        expect(_notice(missing, update), {'status': 'line_not_found'});
        expect(store.calls, isEmpty);

        final tooMany = await update.handler({
          'line_id': lineRef,
          'quantity': 11,
        }, _ctx);
        expect(_notice(tooMany, update), {
          'status': 'quantity_too_large',
          'max': 10,
        });
        expect(
          store.calls.where((call) => call.name == 'updateCartLine'),
          isEmpty,
        );

        store.calls.clear();
        final removed = await remove.handler({'line_id': 'missing'}, _ctx);
        expect(_notice(removed, remove), {'status': 'line_not_found'});
        expect(store.calls, isEmpty);
        expect(store.cart.lines, isNotEmpty);
      },
    );

    test(
      'a host CommerceException becomes its status and user message',
      () async {
        final store = FakeStore(products: [sampleProduct()]);
        final seen = _productRefs()..register([sampleProduct()]);
        final tools = buildCommerceTools(
          mapping: store.mapping,
          config: const CommerceConfig(),
          products: seen,
          cartLines: _cartRefs(),
        );
        final add = _tool(tools, 'add_to_cart');
        store.failNextWith(
          const CommerceException(CommerceFailure.outOfStock, 'Only two left.'),
        );

        final raw = await add.handler({
          'product_id': seen.refFor('shoe-1'),
          'variant_id': 'v40',
        }, _ctx);

        expect(raw, isA<ToolNotice>());
        expect(_notice(raw, add), {
          'status': 'out_of_stock',
          'message': 'Only two left.',
        });
      },
    );

    test('unexpected host errors become a generic failure', () async {
      const secret = 'host-only-detail-xyz';
      final cases = [
        'search_products',
        'get_cart',
        'add_to_cart',
        'update_cart_line',
        'remove_cart_line',
      ];
      for (final name in cases) {
        final captured = <Object>[];
        final store = FakeStore(
          products: [sampleProduct()],
          cart: sampleCart(),
        );
        final seen = _productRefs()..register([sampleProduct()]);
        final lines = _cartRefs();
        final tools = buildCommerceTools(
          mapping: store.mapping,
          config: CommerceConfig(
            onDiagnostic: (error, stack) {
              captured.add(error);
              expect(stack, isA<StackTrace>());
            },
          ),
          products: seen,
          cartLines: lines,
        );
        String? lineRef;
        if (name == 'update_cart_line' || name == 'remove_cart_line') {
          final cartTool = _tool(tools, 'get_cart');
          final cartRaw = await cartTool.handler(const {}, _ctx);
          final cartView =
              cartTool.resultMapper!(cartRaw) as Map<String, Object?>;
          lineRef =
              ((cartView['lines']! as List).single as Map)['line_id'] as String;
          store.calls.clear();
        }
        store.failNextWith(Exception(secret));
        final tool = _tool(tools, name);
        final args = switch (name) {
          'search_products' => {'query': 'shoe'},
          'add_to_cart' => {
            'product_id': seen.refFor('shoe-1'),
            'variant_id': 'v40',
          },
          'update_cart_line' => {'line_id': lineRef, 'quantity': 2},
          'remove_cart_line' => {'line_id': lineRef},
          _ => <String, Object?>{},
        };

        await expectLater(
          tool.handler(args, _ctx),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              'The store could not complete that request.',
            ),
          ),
        );
        expect(captured.single.toString(), contains(secret));
        expect(
          'The store could not complete that request.',
          isNot(contains(secret)),
        );
      }
    });

    test('schemas match the contract and quantity defaults to 1', () async {
      final hat = Product(
        id: 'hat',
        name: 'Hat',
        price: Money(amountMinor: 2500, currencyCode: 'EGP'),
        inStock: true,
      );
      final store = FakeStore(products: [hat]);
      final seen = _productRefs()..register([hat]);
      final tools = buildCommerceTools(
        mapping: store.mapping,
        config: const CommerceConfig(),
        products: seen,
        cartLines: _cartRefs(),
      );

      expect(tools.map((tool) => tool.name), [
        'search_products',
        'get_cart',
        'add_to_cart',
        'update_cart_line',
        'remove_cart_line',
      ]);
      expect(_tool(tools, 'search_products').risk.name, 'read');
      expect(_tool(tools, 'get_cart').risk.name, 'read');
      for (final name in [
        'add_to_cart',
        'update_cart_line',
        'remove_cart_line',
      ]) {
        expect(_tool(tools, name).risk.name, 'write');
        expect(_tool(tools, name).requiresConfirmation, isFalse);
      }
      expect(_tool(tools, 'get_cart').params, isEmpty);

      final search = _tool(tools, 'search_products');
      expect(
        search.params.singleWhere((param) => param.name == 'query').required,
        isTrue,
      );
      expect(
        search.params
            .singleWhere((param) => param.name == 'max_price')
            .required,
        isFalse,
      );
      final add = _tool(tools, 'add_to_cart');
      expect(add.params.map((param) => param.name), [
        'product_id',
        'variant_id',
        'quantity',
      ]);
      expect(
        add.params.where((param) => param.required).map((param) => param.name),
        ['product_id'],
      );

      final raw = await add.handler({'product_id': seen.refFor('hat')}, _ctx);
      expect(raw, isA<Cart>());
      final request =
          store.calls.single.arguments['request']! as AddToCartRequest;
      expect(request.productId, 'hat');
      expect(request.quantity, 1);

      final searchOnly = buildCommerceTools(
        mapping: StoreMapping(searchProducts: store.mapping.searchProducts),
        config: const CommerceConfig(),
        products: _productRefs(),
        cartLines: _cartRefs(),
      );
      expect(searchOnly.map((tool) => tool.name), ['search_products']);
    });
  });
}

List<AgentTool> _tools(FakeStore store) {
  return buildCommerceTools(
    mapping: store.mapping,
    config: const CommerceConfig(),
    products: _productRefs(),
    cartLines: _cartRefs(),
  );
}

OpaqueRefRegistry<Product> _productRefs() {
  return OpaqueRefRegistry<Product>('p', keyOf: (product) => product.id);
}

OpaqueRefRegistry<CartLine> _cartRefs() {
  return OpaqueRefRegistry<CartLine>('c', keyOf: (line) => line.lineId);
}

AgentTool _tool(List<AgentTool> tools, String name) {
  return tools.singleWhere((tool) => tool.name == name);
}

Map<String, Object?> _notice(Object? raw, AgentTool tool) {
  expect(raw, isA<ToolNotice>());
  return tool.resultMapper!(raw) as Map<String, Object?>;
}

Product _bulkyProduct(int index) {
  return Product(
    id: 'p$index',
    name: 'Name $index ${'N' * 100}',
    description: 'D' * 200,
    price: Money(amountMinor: 100, currencyCode: 'EGP'),
    imageUrl: 'https://cdn.example/p$index.png',
    inStock: true,
    options: [
      ProductOption(name: 'Size', values: ['V' * 50]),
    ],
    variants: [
      for (var variant = 0; variant < 12; variant++)
        ProductVariant(
          id: 'p${index}v$variant',
          optionValues: {'Size': '$variant'},
          inStock: variant.isEven,
        ),
    ],
  );
}
