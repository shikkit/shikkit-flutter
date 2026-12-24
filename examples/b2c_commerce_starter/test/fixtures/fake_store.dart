import 'dart:async';

import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';

/// One host call recorded by [FakeStore], in the order it was received.
class StoreCall {
  /// Records [name] with the [arguments] the store method received.
  const StoreCall({required this.name, required this.arguments});

  /// Mapping method that ran: `searchProducts`, `getCart`, `addToCart`,
  /// `updateCartLine`, `removeCartLine`, `loadCheckoutOptions`, `submitOrder`,
  /// or `lookupOrder`.
  final String name;

  /// Arguments for this call. Values are the request objects or scalars the
  /// method received.
  final Map<String, Object?> arguments;

  @override
  String toString() => '$name $arguments';
}

/// In-memory commerce backend for tests.
///
/// Model and mapping types are imported from the package barrel. They are not
/// defined yet; this file is expected to fail analysis until they exist.
class FakeStore {
  /// Creates a store. Omitted collections start empty, and the cart is an
  /// empty USD cart.
  FakeStore({
    List<Product>? products,
    Cart? cart,
    List<Address>? addresses,
    List<PaymentMethod>? paymentMethods,
    List<Order>? orders,
    this.honorsIdempotencyKey = true,
    this.dropResponseAfterAccept = false,
    this.supportsLookupOrder = true,
    this.mutateCartBetweenCalls,
    this.submitDelay,
    this.updateDelay,
  }) : products = products ?? <Product>[],
       addresses = addresses ?? <Address>[],
       paymentMethods = paymentMethods ?? <PaymentMethod>[],
       orders = orders ?? <Order>[],
       cart =
           cart ??
           Cart(
             lines: const <CartLine>[],
             subtotal: Money(amountMinor: 0, currencyCode: 'USD'),
             total: Money(amountMinor: 0, currencyCode: 'USD'),
             currencyCode: 'USD',
           );

  /// Catalog. Tests append [Product]s with options and variants.
  final List<Product> products;

  /// The one cart. Replace it from [mutateCartBetweenCalls] to simulate a
  /// change between two host calls.
  Cart cart;

  /// Saved addresses returned by [loadCheckoutOptions].
  final List<Address> addresses;

  /// Saved payment methods returned by [loadCheckoutOptions].
  final List<PaymentMethod> paymentMethods;

  /// Orders created by [submitOrder], in creation order.
  final List<Order> orders;

  /// Host calls in arrival order, including calls that then throw.
  final List<StoreCall> calls = [];

  /// When true, a repeated [submitOrder] with the same `checkoutKey` returns
  /// the order already stored for that key. When false, every submit creates
  /// a new order.
  bool honorsIdempotencyKey;

  /// When true, the next newly accepted order is stored and that submit then
  /// throws a plain [Exception] whose message is `timeout`. The flag clears
  /// after that one drop, so a later submit can return its order. Returning
  /// an order that already exists for the key does not drop the response.
  bool dropResponseAfterAccept;

  /// When false, [mapping] leaves `lookupOrder` null. The method itself
  /// remains callable.
  bool supportsLookupOrder;

  /// Invoked after each host call finishes (including a throw) and before
  /// the next one starts. Assign [cart] here for stale-draft tests.
  void Function(FakeStore store)? mutateCartBetweenCalls;

  /// When set, [submitOrder] awaits this completer after recording the call
  /// and before creating or returning an order.
  ///
  /// The completer is read synchronously, before the first await, so a test
  /// can overlap two submits and release them in order: start the first call,
  /// assign a new completer, start the second, then complete those completers
  /// in the order the calls should finish. Calls that captured the same
  /// completer resume together.
  Completer<void>? submitDelay;

  /// When set, [updateCartLine] awaits this completer after recording the
  /// call and before it changes the cart. Read synchronously, like
  /// [submitDelay]. Use it to hold a plus or minus tap.
  Completer<void>? updateDelay;

  final Map<String, Order> _ordersByCheckoutKey = {};
  CommerceException? _nextSubmitFailure;
  Object? _nextFailure;
  int _nextLine = 1;
  int _nextOrder = 1;

  /// Mapping wired to this store. All eight closures are set, except
  /// `lookupOrder`, which is null while [supportsLookupOrder] is false.
  ///
  /// Read this again after changing [supportsLookupOrder]. Build a new
  /// [StoreMapping] from these closures to omit capabilities in a test.
  StoreMapping get mapping => StoreMapping(
    searchProducts: searchProducts,
    getCart: getCart,
    addToCart: addToCart,
    updateCartLine: updateCartLine,
    removeCartLine: removeCartLine,
    loadCheckoutOptions: loadCheckoutOptions,
    submitOrder: submitOrder,
    lookupOrder: supportsLookupOrder ? lookupOrder : null,
  );

  /// Arms [failure] for the next [submitOrder] only. The order is not created.
  void failNextSubmitWith(CommerceException failure) {
    _nextSubmitFailure = failure;
  }

  /// Arms [error] for the next call to any store function. One shot.
  void failNextWith(Object error) {
    _nextFailure = error;
  }

  /// Searches [products] by [query]. `limit` null returns every match.
  Future<ProductSearchResult> searchProducts(ProductQuery query) {
    return _invoke('searchProducts', {'query': query}, () async {
      final matches = [
        for (final product in products)
          if (_matches(product, query.text) &&
              _priceOk(product, query.maxPrice))
            product,
      ];
      final limit = query.limit;
      final shown = limit == null ? matches : matches.take(limit).toList();
      return ProductSearchResult(
        products: shown,
        totalCount: matches.length,
        query: query.text,
      );
    });
  }

  /// Returns the current [cart].
  Future<Cart> getCart() {
    return _invoke('getCart', const {}, () async => cart);
  }

  /// Adds [request] to [cart], or increases the quantity of the matching line.
  Future<Cart> addToCart(AddToCartRequest request) {
    return _invoke('addToCart', {'request': request}, () async {
      if (request.quantity < 1) {
        throw CommerceException(
          CommerceFailure.invalid,
          'Quantity must be at least 1.',
        );
      }
      final product = _product(request.productId);
      final variant = _selectVariant(product, request.variantId);
      final existing = _findLine(product.id, variant?.id);
      final nextQuantity = (existing?.quantity ?? 0) + request.quantity;
      _ensureStock(product, variant, nextQuantity);
      final unitPrice = variant?.price ?? product.price;
      final line = CartLine(
        lineId: existing?.lineId ?? 'line-${_nextLine++}',
        productId: product.id,
        variantId: variant?.id,
        name: product.name,
        variantLabel: _variantLabel(variant),
        quantity: nextQuantity,
        unitPrice: unitPrice,
        lineTotal: Money(
          amountMinor: unitPrice.amountMinor * nextQuantity,
          currencyCode: unitPrice.currencyCode,
        ),
        imageUrl: product.imageUrl,
      );
      final lines = [
        for (final current in cart.lines)
          if (current.lineId != line.lineId) current,
        line,
      ];
      cart = _cartWith(lines);
      return cart;
    });
  }

  /// Sets the quantity of [lineId].
  Future<Cart> updateCartLine(String lineId, int quantity) {
    return _invoke(
      'updateCartLine',
      {'lineId': lineId, 'quantity': quantity},
      () async {
        final gate = updateDelay;
        if (gate != null) {
          await gate.future;
        }
        if (quantity < 1) {
          throw CommerceException(
            CommerceFailure.invalid,
            'Quantity must be at least 1.',
          );
        }
        final current = _line(lineId);
        final product = _product(current.productId);
        final variant = _selectVariant(product, current.variantId);
        _ensureStock(product, variant, quantity);
        final updated = CartLine(
          lineId: current.lineId,
          productId: current.productId,
          variantId: current.variantId,
          name: current.name,
          variantLabel: current.variantLabel,
          quantity: quantity,
          unitPrice: current.unitPrice,
          lineTotal: Money(
            amountMinor: current.unitPrice.amountMinor * quantity,
            currencyCode: current.unitPrice.currencyCode,
          ),
          imageUrl: current.imageUrl,
        );
        cart = _cartWith([
          for (final line in cart.lines)
            if (line.lineId == lineId) updated else line,
        ]);
        return cart;
      },
    );
  }

  /// Removes [lineId] from [cart].
  Future<Cart> removeCartLine(String lineId) {
    return _invoke('removeCartLine', {'lineId': lineId}, () async {
      _line(lineId);
      cart = _cartWith([
        for (final line in cart.lines)
          if (line.lineId != lineId) line,
      ]);
      return cart;
    });
  }

  /// Saved addresses and payment methods. The first of each is the default
  /// when the list is non-empty.
  Future<CheckoutOptions> loadCheckoutOptions() {
    return _invoke('loadCheckoutOptions', const {}, () async {
      return CheckoutOptions(
        addresses: List<Address>.of(addresses),
        paymentMethods: List<PaymentMethod>.of(paymentMethods),
        defaultAddressId: addresses.isEmpty ? null : addresses.first.id,
        defaultPaymentMethodId: paymentMethods.isEmpty
            ? null
            : paymentMethods.first.id,
      );
    });
  }

  /// Places [request]. See [honorsIdempotencyKey], [dropResponseAfterAccept],
  /// [submitDelay], [failNextSubmitWith], and [failNextWith].
  Future<Order> submitOrder(OrderRequest request) {
    return _invoke('submitOrder', {'request': request}, () async {
      final submitFailure = _nextSubmitFailure;
      if (submitFailure != null) {
        _nextSubmitFailure = null;
        throw submitFailure;
      }
      final gate = submitDelay;
      if (gate != null) {
        await gate.future;
      }
      if (honorsIdempotencyKey) {
        final existing = _ordersByCheckoutKey[request.checkoutKey];
        if (existing != null) return existing;
      }
      final order = Order(
        reference: 'ord-${_nextOrder++}',
        lines: List<CartLine>.of(request.cart.lines),
        total: request.cart.total,
        address: request.address,
        paymentMethod: request.paymentMethod,
        placedAt: DateTime.now(),
      );
      orders.add(order);
      _ordersByCheckoutKey.putIfAbsent(request.checkoutKey, () => order);
      if (dropResponseAfterAccept) {
        dropResponseAfterAccept = false;
        throw Exception('timeout');
      }
      return order;
    });
  }

  /// Order created under [checkoutKey], or null when this store has none.
  Future<Order?> lookupOrder(String checkoutKey) {
    return _invoke('lookupOrder', {'checkoutKey': checkoutKey}, () async {
      return _ordersByCheckoutKey[checkoutKey];
    });
  }

  Future<T> _invoke<T>(
    String name,
    Map<String, Object?> arguments,
    Future<T> Function() body,
  ) async {
    calls.add(StoreCall(name: name, arguments: arguments));
    try {
      final error = _nextFailure;
      if (error != null) {
        _nextFailure = null;
        throw error;
      }
      return await body();
    } finally {
      mutateCartBetweenCalls?.call(this);
    }
  }

  Product _product(String productId) {
    for (final product in products) {
      if (product.id == productId) return product;
    }
    throw CommerceException(CommerceFailure.invalid, 'Unknown product.');
  }

  ProductVariant? _selectVariant(Product product, String? variantId) {
    final variants = product.variants;
    if (variants.isEmpty) {
      if (variantId != null && variantId.isNotEmpty) {
        throw CommerceException(CommerceFailure.invalid, 'Unknown variant.');
      }
      return null;
    }
    if (variants.length == 1 && (variantId == null || variantId.isEmpty)) {
      return variants.single;
    }
    if (variantId == null || variantId.isEmpty) {
      throw CommerceException(CommerceFailure.invalid, 'Choose a variant.');
    }
    for (final variant in variants) {
      if (variant.id == variantId) return variant;
    }
    throw CommerceException(CommerceFailure.invalid, 'Unknown variant.');
  }

  void _ensureStock(Product product, ProductVariant? variant, int quantity) {
    final inStock = variant?.inStock ?? product.inStock;
    if (!inStock) {
      throw CommerceException(CommerceFailure.outOfStock, 'Out of stock.');
    }
    final left = variant?.stockLeft;
    if (left != null && quantity > left) {
      throw CommerceException(CommerceFailure.outOfStock, 'Out of stock.');
    }
  }

  CartLine? _findLine(String productId, String? variantId) {
    for (final line in cart.lines) {
      if (line.productId == productId && line.variantId == variantId) {
        return line;
      }
    }
    return null;
  }

  CartLine _line(String lineId) {
    for (final line in cart.lines) {
      if (line.lineId == lineId) return line;
    }
    throw CommerceException(CommerceFailure.invalid, 'Unknown cart line.');
  }

  Cart _cartWith(List<CartLine> lines) {
    if (lines.isEmpty) {
      final currency = cart.currencyCode;
      final zero = Money(amountMinor: 0, currencyCode: currency);
      return Cart(
        lines: const <CartLine>[],
        subtotal: zero,
        total: zero,
        currencyCode: currency,
      );
    }
    final currency = lines.first.unitPrice.currencyCode;
    num minor = 0;
    for (final line in lines) {
      minor += line.lineTotal.amountMinor;
    }
    final total = Money(amountMinor: minor.round(), currencyCode: currency);
    return Cart(
      lines: lines,
      subtotal: total,
      total: total,
      currencyCode: currency,
    );
  }

  bool _matches(Product product, String text) {
    if (text.isEmpty) return true;
    final needle = text.toLowerCase();
    final description = product.description ?? '';
    return product.name.toLowerCase().contains(needle) ||
        description.toLowerCase().contains(needle);
  }

  bool _priceOk(Product product, double? maxPrice) {
    if (maxPrice == null) return true;
    final price = product.price;
    return price.amountMinor <= _majorToMinor(maxPrice, price.currencyCode);
  }

  String _variantLabel(ProductVariant? variant) {
    if (variant == null) return '';
    return variant.optionValues.values.join(' / ');
  }
}

const _exponent0 = {'JPY', 'KRW', 'VND', 'CLP'};
const _exponent3 = {'KWD', 'BHD', 'OMR', 'JOD', 'TND'};

int _majorToMinor(double major, String currencyCode) {
  final exponent = _exponent0.contains(currencyCode)
      ? 0
      : _exponent3.contains(currencyCode)
      ? 3
      : 2;
  var factor = 1;
  for (var i = 0; i < exponent; i++) {
    factor *= 10;
  }
  return (major * factor).round();
}
