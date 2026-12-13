import 'package:shikkit_core/shikkit_core.dart';
import 'package:flutter/widgets.dart';

import '../l10n/commerce_localizations.dart';
import '../l10n/commerce_strings.dart';
import '../models/cart.dart';
import '../models/money.dart';
import 'money_text.dart';

/// How many cart lines are built before the rest collapse into one row.
const int _visibleLines = 8;

/// Cart lines, a hidden-line count, and a total taken from [Cart.total].
class CartSummaryCard extends StatelessWidget {
  /// Creates a card for [cart].
  const CartSummaryCard({super.key, required this.cart});

  /// Cart snapshot. Totals are shown as stored.
  final Cart cart;

  @override
  Widget build(BuildContext context) {
    final strings = CommerceLocalizations.of(context);
    final lines = cart.lines;
    final shown = lines.length > _visibleLines
        ? lines.take(_visibleLines)
        : lines;
    final hidden = lines.length - shown.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(strings.cartHeading),
        if (lines.isEmpty) Text(strings.cartEmpty),
        for (final line in shown) _CartLineRow(line: line, strings: strings),
        if (hidden > 0) Text(strings.moreLines(hidden)),
        _TotalRow(label: strings.cartTotal, total: cart.total),
      ],
    );
  }
}

class _CartLineRow extends StatelessWidget {
  const _CartLineRow({required this.line, required this.strings});

  final CartLine line;
  final CommerceStrings strings;

  @override
  Widget build(BuildContext context) {
    final name = UntrustedText.sanitize(line.name, maxChars: 500);
    final variant = sanitizedOrNull(line.variantLabel, maxChars: 120);
    final label = strings.semanticsCartLine(
      name,
      variant ?? '',
      '${line.quantity}',
      line.lineTotal.displayText,
    );
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: label,
      child: Padding(
        padding: const EdgeInsetsDirectional.only(top: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _LineThumbnail(url: line.imageUrl, strings: strings),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SafeText(name),
                  if (variant != null) SafeText(variant),
                  Text(strings.quantityShort(line.quantity)),
                  MoneyText(line.lineTotal, isolate: true),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LineThumbnail extends StatelessWidget {
  const _LineThumbnail({required this.url, required this.strings});

  final String? url;
  final CommerceStrings strings;

  @override
  Widget build(BuildContext context) {
    if (!UntrustedText.isSafeImageUrl(url)) {
      return SizedBox(width: 72, child: Text(strings.noImage));
    }
    return Image.network(
      url!,
      width: 72,
      height: 72,
      fit: BoxFit.cover,
      excludeFromSemantics: true,
      errorBuilder: (context, error, stackTrace) {
        return SizedBox(
          width: 72,
          height: 72,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(strings.noImage),
          ),
        );
      },
    );
  }
}

class _TotalRow extends StatelessWidget {
  const _TotalRow({required this.label, required this.total});

  final String label;
  final Money total;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: '$label ${total.displayText}',
      child: Padding(
        padding: const EdgeInsetsDirectional.only(top: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: Text(label)),
            Flexible(child: MoneyText(total, isolate: true)),
          ],
        ),
      ),
    );
  }
}
