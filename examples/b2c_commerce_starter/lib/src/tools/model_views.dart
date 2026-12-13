import 'package:shikkit_core/shikkit_core.dart';

import '../models/address.dart';
import '../models/cart.dart';
import '../models/order.dart';
import '../models/order_draft.dart';
import '../models/payment_method.dart';
import '../models/product.dart';
import '../preset/commerce_config.dart';
import 'commerce_tools.dart' show commerceActionNames;

/// Model-view replacement for a field that looks like an instruction.
const withheldText = '[text withheld]';

/// Sanitizes [input], then withholds it when it looks like an instruction.
///
/// Screening uses the sanitized text before the field cap, so an instruction
/// after long padding is still caught. A flagged value is [withheldText] and
/// is not truncated again. Unflagged text is sanitized and capped at
/// [maxChars]. The commerce tools' registered action names are passed so
/// text naming this app's own actions is flagged too.
String safeField(String? input, {required int maxChars}) {
  if (input == null || input.isEmpty) return '';
  final opened = UntrustedText.sanitize(input, maxChars: input.runes.length);
  if (opened.isEmpty) return '';
  if (InjectionScreen.looksLikeInstruction(
    opened,
    actionNames: commerceActionNames,
  )) {
    return withheldText;
  }
  return UntrustedText.sanitize(input, maxChars: maxChars);
}

/// Compact search result for the model. No image URLs.
///
/// At most [CommerceConfig.maxSearchResults] products, and never more than 10.
/// Names are at most 80 characters, descriptions at most 160, option values at
/// most 40, and each product includes at most 8 variants.
Map<String, Object?> searchView(
  ProductSearchResult result,
  CommerceConfig config,
  OpaqueRefRegistry<Product> products,
) {
  final cap = _bound(config.maxSearchResults, 10);
  final shown = result.products.take(cap).toList();
  return {
    'status': 'ok',
    'shown': shown.length,
    if (shown.isNotEmpty && result.totalCount != null)
      'total': result.totalCount,
    'products': [
      for (final product in shown) _productView(product, config, products),
    ],
  };
}

/// Compact cart for the model. Totals are the store's display text.
///
/// Lines are capped at [CommerceConfig.maxCartLinesInModelView]. `more` is the
/// count of lines left out. An empty cart omits `more`.
Map<String, Object?> cartView(
  Cart cart,
  CommerceConfig config,
  OpaqueRefRegistry<CartLine> lines,
) {
  lines.sync(cart.lines);
  final shown = cart.lines.take(config.maxCartLinesInModelView).toList();
  final more = cart.lines.length - shown.length;
  return {
    'status': 'ok',
    'lines': [for (final line in shown) _lineView(line, lines)],
    if (cart.lines.isNotEmpty) 'more': more,
    'total': cart.total.displayText,
  };
}

/// Ready checkout for the model. Address is a saved label, or the city only.
///
/// The map never includes a street line, phone, or image URL.
Map<String, Object?> readyView(OrderDraft draft) {
  final payment = draft.paymentMethod;
  return {
    'status': 'ready',
    'draft_id': draft.draftId,
    'items': _itemCount(draft.cart),
    'total': draft.cart.total.displayText,
    'address': _readyAddress(draft.address),
    if (payment != null)
      'payment': UntrustedText.sanitize(payment.label, maxChars: _nameChars),
    'next': 'Call submit_order with this draft_id; the shopper must confirm.',
  };
}

/// Missing checkout details, with saved labels only.
Map<String, Object?> needsDetailsView({
  required List<String> missing,
  required List<Address> addresses,
  required List<PaymentMethod> paymentMethods,
}) {
  return {
    'status': 'needs_details',
    'missing': missing,
    'saved_addresses': [
      for (final address in addresses)
        {'id': address.id, 'label': _savedLabel(address)},
    ],
    'saved_payment_methods': [
      for (final method in paymentMethods)
        {
          'id': method.id,
          'label': UntrustedText.sanitize(method.label, maxChars: _nameChars),
        },
    ],
  };
}

/// Placed order for the model: reference and total only.
Map<String, Object?> placedView(Order order) {
  return {
    'status': 'placed',
    'order_reference': order.reference,
    'total': order.total.displayText,
  };
}

/// Stale checkout notice. [changed] names `items`, `total`, `address`, `payment`.
Map<String, Object?> staleView(List<String> changed) {
  return {'status': 'stale', 'changed': changed};
}

/// Sanitized option name to sanitized values, for variant checks and search.
Map<String, List<String>> optionChoices(List<ProductOption> options) {
  return {
    for (final option in options)
      safeField(option.name, maxChars: _optionChars): [
        for (final value in option.values)
          safeField(value, maxChars: _optionChars),
      ],
  };
}

/// Sanitized option values joined for one variant.
String variantOpts(ProductVariant variant) {
  return [
    for (final value in variant.optionValues.values)
      safeField(value, maxChars: _optionChars),
  ].join(' / ');
}

/// In-stock variants other than [excludeId], as `{id, opts}` maps.
List<Map<String, Object?>> stockAlternatives(
  List<ProductVariant> variants, {
  String? excludeId,
}) {
  return [
    for (final variant in variants)
      if (variant.inStock && variant.id != excludeId)
        {'id': variant.id, 'opts': variantOpts(variant)},
  ];
}

const _nameChars = 80;
const _descChars = 160;
const _optionChars = 40;
const _variantChars = 80;

Map<String, Object?> _productView(
  Product product,
  CommerceConfig config,
  OpaqueRefRegistry<Product> products,
) {
  final variants = product.variants;
  final shown = variants.take(8).toList();
  final extraVariants = variants.length - shown.length;
  final desc = safeField(product.description, maxChars: _descChars);
  final extra = _sharedExtra(product, config);
  return {
    'id': products.refFor(product.id),
    'name': safeField(product.name, maxChars: _nameChars),
    'price': product.price.displayText,
    'in_stock': product.inStock,
    'options': optionChoices(product.options),
    'variants': [for (final variant in shown) _variantView(variant)],
    if (extraVariants > 0) 'variants_more': extraVariants,
    if (desc.isNotEmpty) 'desc': desc,
    if (extra.isNotEmpty) 'extra': extra,
  };
}

Map<String, String> _sharedExtra(Product product, CommerceConfig config) {
  final shared = <String, String>{};
  for (final entry in product.extra.entries) {
    if (!config.shareExtraAttributes.contains(entry.key)) continue;
    shared[entry.key] = safeField(entry.value, maxChars: _descChars);
  }
  return shared;
}

Map<String, Object?> _variantView(ProductVariant variant) {
  return {
    'id': variant.id,
    'opts': variantOpts(variant),
    'in_stock': variant.inStock,
  };
}

Map<String, Object?> _lineView(
  CartLine line,
  OpaqueRefRegistry<CartLine> lines,
) {
  return {
    'line_id': lines.refFor(line.lineId),
    'name': safeField(line.name, maxChars: _nameChars),
    'variant': safeField(line.variantLabel, maxChars: _variantChars),
    'qty': line.quantity,
    'line_total': line.lineTotal.displayText,
  };
}

int _itemCount(Cart cart) {
  var count = 0;
  for (final line in cart.lines) {
    count += line.quantity;
  }
  return count;
}

String _readyAddress(Address address) {
  if (address.id == null) {
    return UntrustedText.sanitize(address.city ?? '', maxChars: _nameChars);
  }
  return _savedLabel(address);
}

String _savedLabel(Address address) {
  final label = address.label;
  if (label != null && label.trim().isNotEmpty) {
    return UntrustedText.sanitize(label, maxChars: _nameChars);
  }
  return UntrustedText.sanitize(address.city ?? '', maxChars: _nameChars);
}

int _bound(int value, int max) {
  if (value < 1) return 1;
  if (value > max) return max;
  return value;
}
