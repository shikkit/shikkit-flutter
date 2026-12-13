import 'address.dart';
import 'cart.dart';
import 'money.dart';
import 'payment_method.dart';

/// An order the store accepted.
class Order {
  /// Creates an order.
  ///
  /// [reference] is the store-assigned order reference and must be non-empty.
  /// [lines] is stored as an unmodifiable copy. [total] is the store's figure.
  Order({
    required String reference,
    required List<CartLine> lines,
    required this.total,
    required this.address,
    this.paymentMethod,
    this.placedAt,
  }) : reference = _reference(reference),
       lines = List<CartLine>.unmodifiable(lines);

  /// Store-assigned order reference (non-empty).
  final String reference;

  /// Items as submitted.
  final List<CartLine> lines;

  /// Total as submitted.
  final Money total;

  /// Address as submitted.
  final Address address;

  /// Payment method as submitted, when the checkout had one.
  final PaymentMethod? paymentMethod;

  /// Timestamp from the host, when it supplied one.
  final DateTime? placedAt;
}

String _reference(String reference) {
  if (reference.isEmpty) {
    throw ArgumentError.value(reference, 'reference', 'must be non-empty');
  }
  return reference;
}
