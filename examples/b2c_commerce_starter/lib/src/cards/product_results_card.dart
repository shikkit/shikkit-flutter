import 'package:shikkit_core/shikkit_core.dart';
import 'package:flutter/widgets.dart';

import '../l10n/commerce_localizations.dart';
import '../l10n/commerce_strings.dart';
import '../models/product.dart';
import 'money_text.dart';

/// Search results: heading, optional count, and one row per product.
class ProductResultsCard extends StatelessWidget {
  /// Creates a card for [result].
  ///
  /// [onProductTap] is the only tap target. It is omitted when the host does
  /// not handle product opens.
  const ProductResultsCard({
    super.key,
    required this.result,
    this.onProductTap,
  });

  /// Search payload. The card reads [ProductSearchResult.products] as given.
  final ProductSearchResult result;

  /// Called with the tapped product. Null leaves the row inert.
  final ValueChanged<Product>? onProductTap;

  @override
  Widget build(BuildContext context) {
    final strings = CommerceLocalizations.of(context);
    final query = UntrustedText.sanitize(result.query, maxChars: 200);
    final total = result.totalCount;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SafeText(strings.productsHeading(query)),
        if (total != null)
          SafeText(strings.showingOfTotal(result.products.length, total)),
        for (final product in result.products)
          _ProductRow(
            product: product,
            strings: strings,
            onTap: onProductTap == null ? null : () => onProductTap!(product),
          ),
      ],
    );
  }
}

class _ProductRow extends StatelessWidget {
  const _ProductRow({
    required this.product,
    required this.strings,
    required this.onTap,
  });

  final Product product;
  final CommerceStrings strings;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final name = UntrustedText.sanitize(product.name, maxChars: 500);
    final description = sanitizedOrNull(product.description, maxChars: 800);
    final price = product.price.displayText;
    final availability = product.inStock ? strings.inStock : strings.outOfStock;
    final label = '${strings.semanticsProduct(name, price)}, $availability';
    final row = Padding(
      padding: const EdgeInsetsDirectional.only(top: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Thumbnail(url: product.imageUrl, strings: strings),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SafeText(name, maxLines: 2),
                if (description != null) SafeText(description),
                MoneyText(product.price),
                Text(availability),
                for (final option in product.options)
                  if (option.values.isNotEmpty)
                    SafeText(
                      strings.optionsSummary(
                        UntrustedText.sanitize(option.name, maxChars: 80),
                        [
                          for (final value in option.values)
                            UntrustedText.sanitize(value, maxChars: 40),
                        ].join(', '),
                      ),
                      maxLines: 1,
                    ),
              ],
            ),
          ),
        ],
      ),
    );

    return Semantics(
      container: true,
      excludeSemantics: true,
      button: onTap != null,
      onTap: onTap,
      hint: onTap == null ? null : strings.semanticsProduct(name, price),
      label: label,
      child: onTap == null
          ? row
          : GestureDetector(
              onTap: onTap,
              behavior: HitTestBehavior.opaque,
              child: row,
            ),
    );
  }
}

class _Thumbnail extends StatelessWidget {
  const _Thumbnail({required this.url, required this.strings});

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
