import 'package:flutter/widgets.dart';

import '../l10n/commerce_localizations.dart';
import '../models/order_draft.dart';
import 'money_text.dart';
import 'order_detail_layout.dart';

/// Confirmation body: items, total, address, and payment from a draft.
///
/// The draft id, checkout key, and fingerprint are not shown.
class OrderConfirmationDetail extends StatelessWidget {
  /// Creates a detail for [draft].
  const OrderConfirmationDetail({super.key, required this.draft});

  /// Prepared checkout. Display text comes from this object only.
  final OrderDraft draft;

  @override
  Widget build(BuildContext context) {
    final strings = CommerceLocalizations.of(context);
    return OrderDetailLayout(
      strings: strings,
      lines: draft.cart.lines,
      total: draft.cart.total,
      address: draft.address,
      paymentLabel: _payment(draft),
    );
  }
}

String? _payment(OrderDraft draft) {
  final method = draft.paymentMethod;
  if (method == null) return null;
  return sanitizedOrNull(method.label, maxChars: 120);
}
