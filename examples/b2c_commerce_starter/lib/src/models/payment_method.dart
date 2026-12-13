/// How a saved payment method is presented. Never a card number or token.
enum PaymentKind {
  /// A saved card, shown by its label only.
  card,

  /// A wallet.
  wallet,

  /// Cash collected on delivery.
  cashOnDelivery,

  /// Any other saved method.
  other,
}

/// A saved payment method. Holds an id, a display label, and a [kind].
///
/// Never holds numbers, expiry, or tokens.
class PaymentMethod {
  /// Creates a payment method from the three fields the preset stores.
  const PaymentMethod({
    required this.id,
    required this.label,
    required this.kind,
  });

  /// Host id of the saved method.
  final String id;

  /// Safe display label, for example `Visa ending 4242`.
  final String label;

  /// Kind of saved method.
  final PaymentKind kind;
}
