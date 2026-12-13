import 'package:shikkit_core/shikkit_core.dart';
import 'package:flutter/material.dart';

import '../l10n/commerce_localizations.dart';
import '../models/order.dart';
import 'money_text.dart';
import 'order_detail_layout.dart';

/// Success card for an order the store accepted.
class OrderPlacedCard extends StatelessWidget {
  /// Creates a card for [order].
  const OrderPlacedCard({super.key, required this.order});

  /// Placed order. The reference is selectable.
  final Order order;

  @override
  Widget build(BuildContext context) {
    final strings = CommerceLocalizations.of(context);
    final reference = UntrustedText.sanitize(order.reference, maxChars: 80);
    final payment = order.paymentMethod == null
        ? null
        : sanitizedOrNull(order.paymentMethod!.label, maxChars: 120);
    return OrderDetailLayout(
      strings: strings,
      lines: order.lines,
      total: order.total,
      address: order.address,
      paymentLabel: payment,
      lineMoneyRich: true,
      header: [
        Text(strings.orderPlacedTitle),
        Padding(
          padding: const EdgeInsetsDirectional.only(top: 8),
          child: Text(strings.orderReference),
        ),
        Semantics(
          liveRegion: true,
          container: true,
          excludeSemantics: true,
          label: strings.semanticsOrderPlaced(reference),
          child: SelectableText(
            isolateLtr(reference),
            textDirection: textDirectionFor(
              reference,
              Directionality.of(context),
            ),
          ),
        ),
      ],
    );
  }
}
