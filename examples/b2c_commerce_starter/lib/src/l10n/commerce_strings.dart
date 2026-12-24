/// Shopper-facing copy for commerce cards.
///
/// Parameterized members are methods. Their constructor values are patterns
/// with `{name}` placeholders, filled in by the method so a translation is
/// never built by concatenating fragments. No string contains product or
/// store text.
library;

part 'strings_en.dart';
part 'strings_ar.dart';

/// Every string the commerce cards display.
abstract class CommerceStrings {
  /// Creates a complete set of strings.
  const CommerceStrings({
    required String productsHeading,
    required String showingOfTotal,
    required this.inStock,
    required this.outOfStock,
    required String optionsSummary,
    required this.noImage,
    required this.cartHeading,
    required this.cartEmpty,
    required String quantityShort,
    required String moreLines,
    required this.cartTotal,
    required this.orderItems,
    required this.orderTotal,
    required this.deliveryTo,
    required this.paymentWith,
    required this.orderPlacedTitle,
    required this.orderReference,
    required this.orderDetailsUnavailable,
    required this.orderConfirmation,
    required this.noticeOutOfStock,
    required this.noticeChooseOption,
    required this.noticeNeedsDetails,
    required this.noticeStale,
    required this.noticeUnknownOutcome,
    required this.noticeGeneric,
    required String increaseQuantity,
    required String decreaseQuantity,
    required this.updatingQuantity,
    required String semanticsProduct,
    required String semanticsCartLine,
    required String semanticsOrderPlaced,
  }) : _productsHeading = productsHeading,
       _showingOfTotal = showingOfTotal,
       _optionsSummary = optionsSummary,
       _quantityShort = quantityShort,
       _moreLines = moreLines,
       _semanticsProduct = semanticsProduct,
       _semanticsCartLine = semanticsCartLine,
       _increaseQuantity = increaseQuantity,
       _decreaseQuantity = decreaseQuantity,
       _semanticsOrderPlaced = semanticsOrderPlaced;

  /// English copy.
  static const CommerceStrings en = _commerceStringsEn;

  /// Arabic copy.
  static const CommerceStrings ar = _commerceStringsAr;

  final String _productsHeading;

  /// Heading above a search result. [query] is the searched text.
  String productsHeading(String query) =>
      _fill(_productsHeading, {'query': query});

  final String _showingOfTotal;

  /// How many products are on screen out of [total].
  String showingOfTotal(int shown, int total) =>
      _fill(_showingOfTotal, {'shown': '$shown', 'total': '$total'});

  /// Availability when a product can be bought.
  final String inStock;

  /// Availability when a product cannot be bought.
  final String outOfStock;

  final String _optionsSummary;

  /// One option line. [values] is already joined, for example `40, 41, 42`.
  String optionsSummary(String name, String values) =>
      _fill(_optionsSummary, {'name': name, 'values': values});

  /// Placeholder shown when a product or line has no safe image.
  final String noImage;

  /// Heading above a cart.
  final String cartHeading;

  /// Message shown when a cart has no lines.
  final String cartEmpty;

  final String _quantityShort;

  /// Short quantity label for [n].
  String quantityShort(int n) => _fill(_quantityShort, {'n': '$n'});

  final String _moreLines;

  /// Row shown when [n] cart lines are hidden.
  String moreLines(int n) => _fill(_moreLines, {'n': '$n'});

  /// Label beside the cart total.
  final String cartTotal;

  /// Heading above the items being confirmed.
  final String orderItems;

  /// Label beside the order total.
  final String orderTotal;

  /// Label above the delivery address.
  final String deliveryTo;

  /// Label beside the payment method.
  final String paymentWith;

  /// Success title after an order is placed.
  final String orderPlacedTitle;

  /// Label beside the order reference.
  final String orderReference;

  /// Shown when the draft for a confirmation cannot be read.
  final String orderDetailsUnavailable;

  /// Buyer-facing sentence on the order confirmation card. No placeholders.
  /// Never shown to the model.
  final String orderConfirmation;

  /// Notice when an item is out of stock.
  final String noticeOutOfStock;

  /// Notice when the shopper must pick an option.
  final String noticeChooseOption;

  /// Notice when checkout is missing details.
  final String noticeNeedsDetails;

  /// Notice when the cart changed after the confirmation was shown.
  final String noticeStale;

  /// Notice when the store may have placed the order.
  final String noticeUnknownOutcome;

  /// Notice for any other shopper-visible failure.
  final String noticeGeneric;

  final String _increaseQuantity;

  /// Spoken label for the plus button on a cart line. [name] is the product.
  String increaseQuantity(String name) =>
      _fill(_increaseQuantity, {'name': name});

  final String _decreaseQuantity;

  /// Spoken label for the minus button on a cart line. [name] is the product.
  String decreaseQuantity(String name) =>
      _fill(_decreaseQuantity, {'name': name});

  /// Shown under a cart line while a plus or minus change is running.
  final String updatingQuantity;

  final String _semanticsProduct;

  /// Spoken label for one product row.
  String semanticsProduct(String name, String price) =>
      _fill(_semanticsProduct, {'name': name, 'price': price});

  final String _semanticsCartLine;

  /// Spoken label for one cart or order line.
  String semanticsCartLine(
    String name,
    String variant,
    String quantity,
    String lineTotal,
  ) => _fill(_semanticsCartLine, {
    'name': name,
    'variant': variant,
    'quantity': quantity,
    'lineTotal': lineTotal,
  });

  final String _semanticsOrderPlaced;

  /// Spoken announcement for a placed order.
  String semanticsOrderPlaced(String reference) =>
      _fill(_semanticsOrderPlaced, {'reference': reference});

  /// Returns a copy with the given values replaced.
  ///
  /// [productsHeading], [showingOfTotal], [optionsSummary], [quantityShort],
  /// [moreLines], [increaseQuantity], [decreaseQuantity], [semanticsProduct],
  /// [semanticsCartLine], and [semanticsOrderPlaced] replace the pattern, not
  /// one filled-in sentence.
  CommerceStrings copyWith({
    String? productsHeading,
    String? showingOfTotal,
    String? inStock,
    String? outOfStock,
    String? optionsSummary,
    String? noImage,
    String? cartHeading,
    String? cartEmpty,
    String? quantityShort,
    String? moreLines,
    String? cartTotal,
    String? orderItems,
    String? orderTotal,
    String? deliveryTo,
    String? paymentWith,
    String? orderPlacedTitle,
    String? orderReference,
    String? orderDetailsUnavailable,
    String? orderConfirmation,
    String? noticeOutOfStock,
    String? noticeChooseOption,
    String? noticeNeedsDetails,
    String? noticeStale,
    String? noticeUnknownOutcome,
    String? noticeGeneric,
    String? increaseQuantity,
    String? decreaseQuantity,
    String? updatingQuantity,
    String? semanticsProduct,
    String? semanticsCartLine,
    String? semanticsOrderPlaced,
  }) {
    return _ResolvedCommerceStrings(
      productsHeading: productsHeading ?? _productsHeading,
      showingOfTotal: showingOfTotal ?? _showingOfTotal,
      inStock: inStock ?? this.inStock,
      outOfStock: outOfStock ?? this.outOfStock,
      optionsSummary: optionsSummary ?? _optionsSummary,
      noImage: noImage ?? this.noImage,
      cartHeading: cartHeading ?? this.cartHeading,
      cartEmpty: cartEmpty ?? this.cartEmpty,
      quantityShort: quantityShort ?? _quantityShort,
      moreLines: moreLines ?? _moreLines,
      cartTotal: cartTotal ?? this.cartTotal,
      orderItems: orderItems ?? this.orderItems,
      orderTotal: orderTotal ?? this.orderTotal,
      deliveryTo: deliveryTo ?? this.deliveryTo,
      paymentWith: paymentWith ?? this.paymentWith,
      orderPlacedTitle: orderPlacedTitle ?? this.orderPlacedTitle,
      orderReference: orderReference ?? this.orderReference,
      orderDetailsUnavailable:
          orderDetailsUnavailable ?? this.orderDetailsUnavailable,
      orderConfirmation: orderConfirmation ?? this.orderConfirmation,
      noticeOutOfStock: noticeOutOfStock ?? this.noticeOutOfStock,
      noticeChooseOption: noticeChooseOption ?? this.noticeChooseOption,
      noticeNeedsDetails: noticeNeedsDetails ?? this.noticeNeedsDetails,
      noticeStale: noticeStale ?? this.noticeStale,
      noticeUnknownOutcome: noticeUnknownOutcome ?? this.noticeUnknownOutcome,
      noticeGeneric: noticeGeneric ?? this.noticeGeneric,
      increaseQuantity: increaseQuantity ?? _increaseQuantity,
      decreaseQuantity: decreaseQuantity ?? _decreaseQuantity,
      updatingQuantity: updatingQuantity ?? this.updatingQuantity,
      semanticsProduct: semanticsProduct ?? _semanticsProduct,
      semanticsCartLine: semanticsCartLine ?? _semanticsCartLine,
      semanticsOrderPlaced: semanticsOrderPlaced ?? _semanticsOrderPlaced,
    );
  }
}

/// Concrete table so [CommerceStrings.en] and [copyWith] can be constructed.
class _ResolvedCommerceStrings extends CommerceStrings {
  const _ResolvedCommerceStrings({
    required super.productsHeading,
    required super.showingOfTotal,
    required super.inStock,
    required super.outOfStock,
    required super.optionsSummary,
    required super.noImage,
    required super.cartHeading,
    required super.cartEmpty,
    required super.quantityShort,
    required super.moreLines,
    required super.cartTotal,
    required super.orderItems,
    required super.orderTotal,
    required super.deliveryTo,
    required super.paymentWith,
    required super.orderPlacedTitle,
    required super.orderReference,
    required super.orderDetailsUnavailable,
    required super.orderConfirmation,
    required super.noticeOutOfStock,
    required super.noticeChooseOption,
    required super.noticeNeedsDetails,
    required super.noticeStale,
    required super.noticeUnknownOutcome,
    required super.noticeGeneric,
    required super.increaseQuantity,
    required super.decreaseQuantity,
    required super.updatingQuantity,
    required super.semanticsProduct,
    required super.semanticsCartLine,
    required super.semanticsOrderPlaced,
  });
}

String _fill(String pattern, Map<String, String> values) {
  var result = pattern;
  for (final entry in values.entries) {
    result = result.replaceAll('{${entry.key}}', entry.value);
  }
  return result;
}
