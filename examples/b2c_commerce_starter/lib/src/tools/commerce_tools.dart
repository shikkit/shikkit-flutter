// Risk is provided by shikkit_core's dependency. This package does not
// depend on annotations directly.
// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';

import '../checkout/checkout_service.dart';
import '../mapping/commerce_exception.dart';
import '../mapping/mapping_boundary.dart';
import '../mapping/store_mapping.dart';
import '../models/cart.dart';
import '../models/order.dart';
import '../models/order_draft.dart';
import '../models/product.dart';
import '../preset/commerce_config.dart';
import 'model_views.dart';
import 'tool_results.dart';

/// The registered action names of the commerce tools, in tool order.
///
/// Passed to `InjectionScreen` (via `safeField`) so untrusted store text
/// naming one of this app's own actions is flagged. The kit itself ships no
/// fixed names.
const List<String> commerceActionNames = [
  'search_products',
  'get_cart',
  'add_to_cart',
  'update_cart_line',
  'remove_cart_line',
  'prepare_order',
  'submit_order',
];

/// Search and cart tools whose mapping closures are present, in a stable order.
///
/// When [onCart] is set it receives every [Cart] a tool returns, and when
/// [onOrderPlaced] is set it runs after a tool returns an [Order]. Both run
/// while the result is mapped, before any card is built.
List<AgentTool> buildCommerceTools({
  required StoreMapping mapping,
  required CommerceConfig config,
  required OpaqueRefRegistry<Product> products,
  required OpaqueRefRegistry<CartLine> cartLines,
  CheckoutService? checkout,
  void Function(Cart cart)? onCart,
  void Function()? onOrderPlaced,
}) {
  final tools = <AgentTool>[];
  final feed = _ResultFeed(
    config: config,
    products: products,
    cartLines: cartLines,
    onCart: onCart,
    onOrderPlaced: onOrderPlaced,
  );
  final searchProducts = mapping.searchProducts;
  if (searchProducts != null) {
    tools.add(_searchProducts(searchProducts, feed));
  }
  final getCart = mapping.getCart;
  if (getCart != null) {
    tools.add(_getCart(getCart, feed));
  }
  final addToCart = mapping.addToCart;
  if (addToCart != null) {
    tools.add(_addToCart(addToCart, feed));
  }
  final updateCartLine = mapping.updateCartLine;
  if (updateCartLine != null) {
    tools.add(_updateCartLine(mapping, updateCartLine, feed));
  }
  final removeCartLine = mapping.removeCartLine;
  if (removeCartLine != null) {
    tools.add(_removeCartLine(mapping, removeCartLine, feed));
  }
  if (checkout != null && mapping.submitOrder != null) {
    tools.add(_prepareOrder(checkout, feed));
    tools.add(_submitOrder(checkout, feed));
  }
  return tools;
}

AgentTool _searchProducts(
  Future<ProductSearchResult> Function(ProductQuery query) searchProducts,
  _ResultFeed feed,
) {
  return AgentTool(
    name: 'search_products',
    description: 'Search the catalog for products.',
    risk: Risk.read,
    params: [
      ParamSpec.string('query', 'What the shopper is looking for'),
      ParamSpec.number(
        'max_price',
        "Upper price limit in the store's currency",
        required: false,
      ),
    ],
    resultMapper: feed.map,
    handler: (args, ctx) async {
      final rawPrice = args['max_price'];
      final query = ProductQuery(
        text: args['query']! as String,
        maxPrice: rawPrice is num ? rawPrice.toDouble() : null,
        limit: _searchLimit(feed.config),
      );
      try {
        final result = await guardMapping(
          feed.config,
          () => searchProducts(query),
        );
        feed.products.register(result.products);
        return result;
      } on CommerceException catch (error) {
        return _fromCommerce(error);
      }
    },
  );
}

AgentTool _getCart(Future<Cart> Function() getCart, _ResultFeed feed) {
  return AgentTool(
    name: 'get_cart',
    description: "Read the shopper's cart.",
    risk: Risk.read,
    params: const [],
    resultMapper: feed.map,
    handler: (args, ctx) async {
      try {
        return await guardMapping(feed.config, getCart);
      } on CommerceException catch (error) {
        return _fromCommerce(error);
      }
    },
  );
}

AgentTool _addToCart(
  Future<Cart> Function(AddToCartRequest request) addToCart,
  _ResultFeed feed,
) {
  return AgentTool(
    name: 'add_to_cart',
    description: 'Add a product to the cart.',
    risk: Risk.write,
    params: [
      ParamSpec.string('product_id', 'Opaque ref from a search result'),
      ParamSpec.string(
        'variant_id',
        'Required when the product has several variants',
        required: false,
      ),
      ParamSpec.integer(
        'quantity',
        'How many to add. Defaults to 1.',
        required: false,
      ),
    ],
    resultMapper: feed.map,
    handler: (args, ctx) async {
      final rawRef = args['product_id']! as String;
      final variantId = _variantId(args['variant_id']);
      final quantity = _quantity(args['quantity']);
      final product = _resolveProduct(feed.products, rawRef, feed.config);
      if (feed.config.requireSeenProducts && product == null) {
        return const ToolNotice(
          status: 'not_seen',
          message: 'Search for the product first.',
        );
      }
      final tooLarge = _quantityNotice(quantity, feed.config);
      if (tooLarge != null) return tooLarge;

      if (product != null) {
        final refusal = _variantNotice(product, variantId);
        if (refusal != null) return refusal;
      }

      try {
        return await guardMapping(
          feed.config,
          () => addToCart(
            AddToCartRequest(
              productId: product?.id ?? rawRef,
              variantId: variantId,
              quantity: quantity,
            ),
          ),
        );
      } on CommerceException catch (error) {
        return _fromCommerce(error);
      }
    },
  );
}

AgentTool _updateCartLine(
  StoreMapping mapping,
  Future<Cart> Function(String lineId, int quantity) updateCartLine,
  _ResultFeed feed,
) {
  return AgentTool(
    name: 'update_cart_line',
    description: "Set a cart line's quantity.",
    risk: Risk.write,
    params: [
      ParamSpec.string('line_id', 'Opaque ref from the cart'),
      ParamSpec.integer('quantity', 'New quantity, at least 1'),
    ],
    resultMapper: feed.map,
    handler: (args, ctx) async {
      final rawRef = args['line_id']! as String;
      final line = feed.cartLines.resolve(rawRef);
      if (line == null) return const ToolNotice(status: 'line_not_found');
      final quantity = _quantity(args['quantity']);
      final tooLarge = _quantityNotice(quantity, feed.config);
      if (tooLarge != null) return tooLarge;
      try {
        final cart = await guardMapping(feed.config, () => _readCart(mapping));
        feed.cartLines.sync(cart.lines);
        if (!cart.lines.any((item) => item.lineId == line.lineId)) {
          return const ToolNotice(status: 'line_not_found');
        }
        return await guardMapping(
          feed.config,
          () => updateCartLine(line.lineId, quantity),
        );
      } on CommerceException catch (error) {
        return _fromCommerce(error);
      }
    },
  );
}

AgentTool _removeCartLine(
  StoreMapping mapping,
  Future<Cart> Function(String lineId) removeCartLine,
  _ResultFeed feed,
) {
  return AgentTool(
    name: 'remove_cart_line',
    description: 'Remove a line from the cart.',
    risk: Risk.write,
    params: [ParamSpec.string('line_id', 'Opaque ref from the cart')],
    resultMapper: feed.map,
    handler: (args, ctx) async {
      final rawRef = args['line_id']! as String;
      final line = feed.cartLines.resolve(rawRef);
      if (line == null) return const ToolNotice(status: 'line_not_found');
      try {
        final cart = await guardMapping(feed.config, () => _readCart(mapping));
        feed.cartLines.sync(cart.lines);
        if (!cart.lines.any((item) => item.lineId == line.lineId)) {
          return const ToolNotice(status: 'line_not_found');
        }
        return await guardMapping(
          feed.config,
          () => removeCartLine(line.lineId),
        );
      } on CommerceException catch (error) {
        return _fromCommerce(error);
      }
    },
  );
}

AgentTool _prepareOrder(CheckoutService checkout, _ResultFeed feed) {
  return AgentTool(
    name: 'prepare_order',
    description:
        'Prepare an order from the current cart. '
        'Payment is chosen from saved methods only.',
    risk: Risk.read,
    params: [
      ParamSpec.string('address_id', 'Id of a saved address', required: false),
      ParamSpec.string(
        'payment_method_id',
        'Id of a saved payment method. '
            'Payment is chosen from saved methods only.',
        required: false,
      ),
      if (feed.config.allowInlineAddress) ..._inlineAddressParams(),
    ],
    resultMapper: feed.map,
    handler: (args, ctx) async {
      try {
        return await guardMapping(feed.config, () => checkout.prepare(args));
      } on CommerceException catch (error) {
        return _fromCommerce(error);
      }
    },
  );
}

AgentTool _submitOrder(CheckoutService checkout, _ResultFeed feed) {
  return AgentTool(
    name: 'submit_order',
    description:
        'Place the prepared order. The shopper must confirm. '
        'Payment is chosen from saved methods only.',
    risk: Risk.critical,
    requiresConfirmation: true,
    confirmationText:
        'Place your order using your saved delivery and payment details.',
    params: [ParamSpec.string('draft_id', 'Draft returned by prepare_order')],
    resultMapper: feed.map,
    outcomeOf: _outcomeOfSubmission,
    handler: (args, ctx) async {
      try {
        final draftId = args['draft_id']! as String;
        return await guardMapping(feed.config, () => checkout.submit(draftId));
      } on CommerceException catch (error) {
        return _fromCommerce(error);
      }
    },
  );
}

/// What order submission reports about the value it returned.
///
/// A placed order succeeded: an [Order], or a notice that it was placed
/// before. A notice of an unknown outcome is unknown, because the order may
/// or may not exist. Every other notice means the call placed no order, so
/// it failed. Anything else is unknown. Without this the assistant would be
/// told a rejected order succeeded.
ReturnedOutcome _outcomeOfSubmission(Object? result) => switch (result) {
  Order() => ReturnedOutcome.succeeded,
  ToolNotice(status: 'placed') => ReturnedOutcome.succeeded,
  ToolNotice(status: 'unknown_outcome') => ReturnedOutcome.unknown,
  ToolNotice() => ReturnedOutcome.failed,
  _ => ReturnedOutcome.unknown,
};

List<ParamSpec> _inlineAddressParams() {
  return [
    ParamSpec.string(
      'recipient',
      'Person who receives the delivery',
      required: false,
    ),
    ParamSpec.string('line1', 'First street line', required: false),
    ParamSpec.string('line2', 'Second street line', required: false),
    ParamSpec.string('city', 'City', required: false),
    ParamSpec.string(
      'region',
      'Region, state, or governorate',
      required: false,
    ),
    ParamSpec.string('postal_code', 'Postal code', required: false),
    ParamSpec.string('country', 'Country', required: false),
    ParamSpec.string('phone', 'Phone number', required: false),
  ];
}

Future<Cart> _readCart(StoreMapping mapping) {
  final getCart = mapping.getCart;
  if (getCart == null) {
    throw StateError(genericStoreFailure);
  }
  return getCart();
}

Product? _resolveProduct(
  OpaqueRefRegistry<Product> products,
  String raw,
  CommerceConfig config,
) {
  final byRef = products.resolve(raw);
  if (byRef != null) return byRef;
  if (config.requireSeenProducts) return null;
  final handle = products.refFor(raw);
  if (handle == null) return null;
  return products.resolve(handle);
}

ToolNotice? _variantNotice(Product snap, String? variantId) {
  if (snap.variants.length > 1 && variantId == null) {
    return ToolNotice(
      status: 'variant_required',
      data: {'options': optionChoices(snap.options)},
    );
  }

  ProductVariant? variant;
  if (variantId != null) {
    for (final candidate in snap.variants) {
      if (candidate.id == variantId) {
        variant = candidate;
        break;
      }
    }
    if (variant == null) {
      return const ToolNotice(status: 'invalid_variant');
    }
  } else if (snap.variants.length == 1) {
    variant = snap.variants.single;
  }

  final inStock = variant?.inStock ?? snap.inStock;
  if (!inStock) {
    return ToolNotice(
      status: 'out_of_stock',
      data: {
        'alternatives': stockAlternatives(
          snap.variants,
          excludeId: variant?.id,
        ),
      },
    );
  }
  return null;
}

ToolNotice? _quantityNotice(int quantity, CommerceConfig config) {
  if (quantity >= 1 && quantity <= config.maxQuantityPerAdd) return null;
  return ToolNotice(
    status: 'quantity_too_large',
    data: {'max': config.maxQuantityPerAdd},
  );
}

int _quantity(Object? raw) {
  if (raw == null) return 1;
  if (raw is int) return raw;
  return 0;
}

String? _variantId(Object? raw) {
  if (raw is! String || raw.isEmpty) return null;
  return raw;
}

int _searchLimit(CommerceConfig config) => _bound(config.maxSearchResults, 10);

int _bound(int value, int max) {
  if (value < 1) return 1;
  if (value > max) return max;
  return value;
}

/// What every tool needs to map a result, and who hears about carts.
class _ResultFeed {
  const _ResultFeed({
    required this.config,
    required this.products,
    required this.cartLines,
    required this.onCart,
    required this.onOrderPlaced,
  });

  final CommerceConfig config;
  final OpaqueRefRegistry<Product> products;
  final OpaqueRefRegistry<CartLine> cartLines;
  final void Function(Cart cart)? onCart;
  final void Function()? onOrderPlaced;

  /// The model view of [result], after the cart and order listeners ran.
  Object? map(Object? result) {
    if (result is Cart) onCart?.call(result);
    if (result is Order) onOrderPlaced?.call();
    return _mapResult(result, config, products, cartLines);
  }
}

Object? _mapResult(
  Object? result,
  CommerceConfig config,
  OpaqueRefRegistry<Product> products,
  OpaqueRefRegistry<CartLine> cartLines,
) {
  if (result is ProductSearchResult) {
    return searchView(result, config, products);
  }
  if (result is Cart) return cartView(result, config, cartLines);
  if (result is OrderDraft) return readyView(result);
  if (result is Order) return placedView(result);
  if (result is ToolNotice) return result.toModelView();
  return result;
}

ToolNotice _fromCommerce(CommerceException error) {
  return ToolNotice(status: _status(error.kind), message: error.userMessage);
}

String _status(CommerceFailure kind) {
  return switch (kind) {
    CommerceFailure.outOfStock => 'out_of_stock',
    CommerceFailure.invalid => 'invalid',
    CommerceFailure.declined => 'declined',
    CommerceFailure.unavailable => 'unavailable',
    CommerceFailure.rejected => 'rejected',
    CommerceFailure.unknownOutcome => 'unknown_outcome',
  };
}
