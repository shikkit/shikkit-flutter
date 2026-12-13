/// Expected failure from a host mapping function.
enum CommerceFailure {
  /// The item or quantity is not available.
  outOfStock,

  /// The request was rejected as invalid.
  invalid,

  /// A payment or similar check declined the request.
  declined,

  /// The store is temporarily unreachable.
  unavailable,

  /// The shopper or store rejected the checkout.
  rejected,

  /// The host cannot say whether the order was created.
  unknownOutcome,
}

/// A failure the shopper and the model may see.
///
/// [toString] returns only [userMessage], so a tool error cannot leak host
/// internals.
class CommerceException implements Exception {
  /// Creates an exception with a safe [userMessage].
  const CommerceException(this.kind, this.userMessage);

  /// Why the host refused or could not complete the call.
  final CommerceFailure kind;

  /// Safe for the shopper and the model. Keep it short.
  final String userMessage;

  /// True when the order was not created.
  ///
  /// [CommerceFailure.unavailable] and [CommerceFailure.unknownOutcome] leave
  /// the outcome unknown.
  bool get isDefinitive {
    return switch (kind) {
      CommerceFailure.outOfStock ||
      CommerceFailure.invalid ||
      CommerceFailure.declined ||
      CommerceFailure.rejected => true,
      CommerceFailure.unavailable || CommerceFailure.unknownOutcome => false,
    };
  }

  @override
  String toString() => userMessage;
}
