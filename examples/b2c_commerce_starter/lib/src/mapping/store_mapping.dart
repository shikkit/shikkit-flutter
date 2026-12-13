import '../models/address.dart';
import '../models/cart.dart';
import '../models/checkout_options.dart';
import '../models/order.dart';
import '../models/payment_method.dart';
import '../models/product.dart';

/// Host functions the preset calls. Each null closure turns its tool off.
class StoreMapping {
  /// Creates a mapping. Every closure is optional.
  const StoreMapping({
    this.searchProducts,
    this.getCart,
    this.addToCart,
    this.updateCartLine,
    this.removeCartLine,
    this.loadCheckoutOptions,
    this.submitOrder,
    this.lookupOrder,
  });

  /// Searches the catalog.
  final Future<ProductSearchResult> Function(ProductQuery query)?
  searchProducts;

  /// Reads the current cart.
  final Future<Cart> Function()? getCart;

  /// Adds a line and returns the updated cart.
  final Future<Cart> Function(AddToCartRequest request)? addToCart;

  /// Sets a line quantity and returns the updated cart.
  final Future<Cart> Function(String lineId, int quantity)? updateCartLine;

  /// Removes a line and returns the updated cart.
  final Future<Cart> Function(String lineId)? removeCartLine;

  /// Loads saved addresses and payment methods.
  final Future<CheckoutOptions> Function()? loadCheckoutOptions;

  /// Places an order. [OrderRequest.checkoutKey] is the idempotency key.
  final Future<Order> Function(OrderRequest request)? submitOrder;

  /// Order created under a checkout key, or null when none exists.
  ///
  /// Throwing means the host cannot tell.
  final Future<Order?> Function(String checkoutKey)? lookupOrder;
}

/// Search input passed to [StoreMapping.searchProducts].
class ProductQuery {
  /// Creates a query. [limit] null means the host applies no cap.
  const ProductQuery({required this.text, this.maxPrice, this.limit});

  /// Free-text query.
  final String text;

  /// Upper price in major units, passed through to the host.
  final double? maxPrice;

  /// Maximum matches to return, or null for every match.
  final int? limit;
}

/// Input for [StoreMapping.addToCart].
class AddToCartRequest {
  /// Creates an add request.
  const AddToCartRequest({
    required this.productId,
    this.variantId,
    required this.quantity,
  });

  /// Product to add.
  final String productId;

  /// Variant to add when the product needs one.
  final String? variantId;

  /// Quantity to add.
  final int quantity;
}

/// Input for [StoreMapping.submitOrder].
class OrderRequest {
  /// Creates an order request.
  const OrderRequest({
    required this.cart,
    required this.address,
    this.paymentMethod,
    required this.checkoutKey,
  });

  /// Fresh cart read taken just before submit.
  final Cart cart;

  /// Address to deliver to.
  final Address address;

  /// Saved payment method, or null when the host applies its own payment.
  final PaymentMethod? paymentMethod;

  /// Idempotency key. The same key means the same order.
  final String checkoutKey;
}
