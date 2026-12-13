import '../models/cart.dart';
import '../models/checkout_options.dart';
import '../models/order.dart';
import '../models/product.dart';
import '../preset/commerce_config.dart';
import 'commerce_exception.dart';

/// Shopper-facing text for an unexpected host failure.
const genericStoreFailure = 'The store could not complete that request.';

/// True when [error] is the generic failure this boundary already reported.
bool isGenericStoreFailure(Object error) {
  return error is StateError && error.message == genericStoreFailure;
}

/// Runs a host mapping function.
///
/// A returned shape with an empty product id, a cart-line quantity below 1,
/// or an empty order reference is an unexpected failure. [CommerceException]
/// is rethrown. Any other throw, including that invalid shape, is reported to
/// [CommerceConfig.onDiagnostic] and becomes [genericStoreFailure]. A failure
/// that is already that generic [StateError] is rethrown without a second
/// report.
Future<T> guardMapping<T>(
  CommerceConfig config,
  Future<T> Function() body,
) async {
  try {
    final value = await body();
    _validateShape(value);
    return value;
  } on CommerceException {
    rethrow;
  } catch (error, stack) {
    if (isGenericStoreFailure(error)) rethrow;
    config.onDiagnostic?.call(error, stack);
    throw StateError(genericStoreFailure);
  }
}

void _validateShape(Object? value) {
  switch (value) {
    case ProductSearchResult result:
      for (final product in result.products) {
        _nonEmpty(product.id, 'id');
      }
    case Cart cart:
      _cart(cart);
    case Order order:
      _nonEmpty(order.reference, 'reference');
      for (final line in order.lines) {
        _quantity(line.quantity);
      }
    case CheckoutOptions _:
      return;
    default:
      return;
  }
}

void _cart(Cart cart) {
  for (final line in cart.lines) {
    _nonEmpty(line.productId, 'productId');
    _quantity(line.quantity);
  }
}

void _nonEmpty(String value, String name) {
  if (value.isEmpty) {
    throw ArgumentError.value(value, name, 'must be non-empty');
  }
}

void _quantity(int quantity) {
  if (quantity < 1) {
    throw ArgumentError.value(quantity, 'quantity', 'must be an integer >= 1');
  }
}
