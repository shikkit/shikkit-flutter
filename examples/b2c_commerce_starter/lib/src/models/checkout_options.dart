import 'address.dart';
import 'payment_method.dart';

/// Saved addresses and payment methods the shopper can choose.
class CheckoutOptions {
  /// Creates checkout options.
  ///
  /// Lists are stored as unmodifiable copies. A default id that does not refer
  /// to an entry is ignored.
  CheckoutOptions({
    List<Address> addresses = const [],
    List<PaymentMethod> paymentMethods = const [],
    String? defaultAddressId,
    String? defaultPaymentMethodId,
  }) : addresses = List<Address>.unmodifiable(addresses),
       paymentMethods = List<PaymentMethod>.unmodifiable(paymentMethods),
       defaultAddressId = _knownId(defaultAddressId, [
         for (final address in addresses) address.id,
       ]),
       defaultPaymentMethodId = _knownId(defaultPaymentMethodId, [
         for (final method in paymentMethods) method.id,
       ]);

  /// Saved addresses.
  final List<Address> addresses;

  /// Saved payment methods.
  final List<PaymentMethod> paymentMethods;

  /// Id of [addresses] to preselect, or null when there is no such entry.
  final String? defaultAddressId;

  /// Id of [paymentMethods] to preselect, or null when there is no such entry.
  final String? defaultPaymentMethodId;
}

String? _knownId(String? id, List<String?> ids) {
  if (id == null) return null;
  for (final candidate in ids) {
    if (candidate == id) return id;
  }
  return null;
}
