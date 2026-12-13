import 'package:shikkit_core/shikkit_core.dart';

import 'address.dart';
import 'cart.dart';
import 'payment_method.dart';

/// One prepared checkout held in memory until it expires or the preset is disposed.
///
/// [fingerprint] is the canonical comparison string. It stays in memory and is
/// never written to a ledger. [fingerprintHash] is the SHA-256 of that string
/// and the only form a ledger stores. [state] follows [CommitPhase].
class OrderDraft {
  /// Creates a draft in [state], defaulting to [CommitPhase.ready].
  OrderDraft({
    required this.draftId,
    required this.checkoutKey,
    required this.cart,
    required this.address,
    this.paymentMethod,
    required this.fingerprint,
    this.fingerprintHash,
    required this.createdAt,
    this.state = CommitPhase.ready,
  });

  /// Short id passed to the model.
  final String draftId;

  /// 128-bit hex key sent to the host as the idempotency key.
  final String checkoutKey;

  /// Cart snapshot taken at prepare time.
  final Cart cart;

  /// Address the shopper is confirming.
  final Address address;

  /// Saved payment method, or null when the host applies its own payment.
  final PaymentMethod? paymentMethod;

  /// Canonical cart, address, and payment string. Not persisted.
  final String fingerprint;

  /// SHA-256 hex of [fingerprint]. Set when the draft is prepared.
  String? fingerprintHash;

  /// When the draft was prepared. Compared with the config draft ttl.
  final DateTime createdAt;

  /// Current lifecycle state. Mirrors the commit store's phase.
  CommitPhase state;
}
