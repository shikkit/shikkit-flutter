import 'package:shikkit_core/shikkit_core.dart';
import 'package:flutter/material.dart' show Icons, IconButton;
import 'package:flutter/widgets.dart';

import '../cart/live_cart.dart';
import '../l10n/commerce_localizations.dart';
import '../l10n/commerce_strings.dart';
import '../models/cart.dart';
import '../models/money.dart';
import 'money_text.dart';

/// Width of a line thumbnail and the gap after it. The quantity controls start
/// under the line's name.
const double _afterThumbnail = 72 + 12;

/// How many cart lines are built before the rest collapse into one row.
const int _visibleLines = 8;

/// Cart lines, a hidden-line count, and a total taken from [Cart.total].
///
/// Without [liveCart] the card shows the [cart] it was built with. With it,
/// the card shows the newest cart in [LiveCart] and, when plus and minus can
/// run, offers them under each line. The buttons need a [Material] ancestor.
class CartSummaryCard extends StatelessWidget {
  /// Creates a card for [cart].
  const CartSummaryCard({super.key, required this.cart, this.liveCart});

  /// Cart snapshot. Totals are shown as stored.
  ///
  /// With [liveCart], it is drawn only until a shared cart arrives.
  final Cart cart;

  /// The conversation's shared cart, listened to for changes.
  final LiveCart? liveCart;

  @override
  Widget build(BuildContext context) {
    final live = liveCart;
    if (live == null) return _body(context, cart);
    return ListenableBuilder(
      listenable: live,
      builder: (context, _) => _body(context, live.cart ?? cart),
    );
  }

  Widget _body(BuildContext context, Cart cart) {
    final live = liveCart;
    final strings = CommerceLocalizations.of(context);
    final lines = cart.lines;
    final shown = lines.length > _visibleLines
        ? lines.take(_visibleLines)
        : lines;
    final hidden = lines.length - shown.length;
    // A store may repeat a line id, and sibling keys must differ, so each key
    // also counts the earlier lines with the same id.
    final seen = <String, int>{};
    final keys = [
      for (final line in shown)
        ValueKey((
          line.lineId,
          seen.update(line.lineId, (n) => n + 1, ifAbsent: () => 0),
        )),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(strings.cartHeading),
        if (lines.isEmpty) Text(strings.cartEmpty),
        for (final (index, line) in shown.indexed)
          _CartLineRow(
            // Keyed while the card follows the shared cart, so a line keeps
            // its controls when the cart changes. Without [liveCart] the
            // card is built exactly as before.
            key: live == null ? null : keys[index],
            line: line,
            strings: strings,
            liveCart: live,
          ),
        if (hidden > 0) Text(strings.moreLines(hidden)),
        _TotalRow(label: strings.cartTotal, total: cart.total),
      ],
    );
  }
}

class _CartLineRow extends StatelessWidget {
  const _CartLineRow({
    super.key,
    required this.line,
    required this.strings,
    this.liveCart,
  });

  final CartLine line;
  final CommerceStrings strings;

  /// When set and plus and minus can run, they are shown under the line.
  final LiveCart? liveCart;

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
    final lineNode = Semantics(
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
    final live = liveCart;
    if (live == null || !live.canChange) return lineNode;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        lineNode,
        _QuantityControls(line: line, strings: strings, liveCart: live),
      ],
    );
  }
}

/// Minus and plus for one line, with the updating or failure text under it.
///
/// The buttons are outside the line's merged semantics node, so each is read
/// on its own and named after the product. The status text is a live region.
class _QuantityControls extends StatelessWidget {
  const _QuantityControls({
    required this.line,
    required this.strings,
    required this.liveCart,
  });

  final CartLine line;
  final CommerceStrings strings;
  final LiveCart liveCart;

  @override
  Widget build(BuildContext context) {
    final pending = liveCart.pendingLineId != null;
    final failure = liveCart.failure;
    final max = liveCart.maxQuantity;
    final name = UntrustedText.sanitize(line.name, maxChars: 500);
    final failedHere = failure != null && failure.lineId == line.lineId;
    final status = liveCart.pendingLineId == line.lineId
        ? strings.updatingQuantity
        : failedHere && failure.kind == CartChangeFailure.outOfStock
        ? strings.noticeOutOfStock
        : failedHere
        ? strings.noticeGeneric
        : null;
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: _afterThumbnail),
      child: Row(
        children: [
          IconButton(
            onPressed: pending || line.quantity <= 1
                ? null
                : () => liveCart.setQuantity(line.lineId, line.quantity - 1),
            icon: Icon(
              Icons.remove,
              semanticLabel: strings.decreaseQuantity(name),
            ),
          ),
          IconButton(
            onPressed: pending || line.quantity >= max
                ? null
                : () => liveCart.setQuantity(line.lineId, line.quantity + 1),
            icon: Icon(
              Icons.add,
              semanticLabel: strings.increaseQuantity(name),
            ),
          ),
          if (status != null) ...[
            const SizedBox(width: 4),
            Expanded(
              child: Semantics(
                container: true,
                liveRegion: true,
                child: Text(status),
              ),
            ),
          ],
        ],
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
