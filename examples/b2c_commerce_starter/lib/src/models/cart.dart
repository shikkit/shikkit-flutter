import 'money.dart';

/// One line in a cart, as the store reported it.
class CartLine {
  /// Creates a line.
  ///
  /// [quantity] must be an integer >= 1. Prices are stored as given and are
  /// never recomputed here.
  CartLine({
    required this.lineId,
    required this.productId,
    this.variantId,
    required this.name,
    required this.variantLabel,
    required int quantity,
    required this.unitPrice,
    required this.lineTotal,
    this.imageUrl,
  }) : quantity = _quantity(quantity);

  /// Host id used by update and remove.
  final String lineId;

  /// Product this line refers to.
  final String productId;

  /// Variant id when the product has one.
  final String? variantId;

  /// Untrusted product name from the store.
  final String name;

  /// Untrusted variant label from the store, for example `M / Black`.
  final String variantLabel;

  /// Integer quantity, at least 1.
  final int quantity;

  /// Unit price from the store.
  final Money unitPrice;

  /// Line total from the store.
  final Money lineTotal;

  /// Image URL as supplied by the host.
  final String? imageUrl;
}

/// A cart snapshot. Totals are the store's figures and are never recomputed.
class Cart {
  /// Creates a cart. An empty [lines] list is a valid empty cart.
  ///
  /// [lines] is stored as an unmodifiable copy.
  Cart({
    required List<CartLine> lines,
    required this.subtotal,
    required this.total,
    required this.currencyCode,
  }) : lines = List<CartLine>.unmodifiable(lines);

  /// Lines in display order.
  final List<CartLine> lines;

  /// Subtotal from the store.
  final Money subtotal;

  /// Total from the store. This is the figure shown and approved.
  final Money total;

  /// One currency per cart.
  final String currencyCode;
}

int _quantity(int quantity) {
  if (quantity < 1) {
    throw ArgumentError.value(quantity, 'quantity', 'must be an integer >= 1');
  }
  return quantity;
}
