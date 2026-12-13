import 'money.dart';

/// One selectable dimension of a product, such as size.
class ProductOption {
  /// Creates an option. [values] is stored as an unmodifiable copy.
  ProductOption({required this.name, required List<String> values})
    : values = List<String>.unmodifiable(values);

  /// Option name, for example `Size`.
  final String name;

  /// Choices for [name], for example `40`, `41`, `42`.
  final List<String> values;
}

/// One purchasable combination of option values.
class ProductVariant {
  /// Creates a variant. [optionValues] is stored as an unmodifiable copy.
  ProductVariant({
    required this.id,
    required Map<String, String> optionValues,
    required this.inStock,
    this.price,
    this.stockLeft,
  }) : optionValues = Map<String, String>.unmodifiable(optionValues);

  /// Host variant id.
  final String id;

  /// Option name to chosen value.
  final Map<String, String> optionValues;

  /// Whether this combination can be added.
  final bool inStock;

  /// Variant price when it differs from the product price.
  final Money? price;

  /// Units left, when the host reports a count.
  final int? stockLeft;
}

/// A catalog item mapped from the host store.
class Product {
  /// Creates a product.
  ///
  /// [id] must be non-empty. [options], [variants], and [extra] are stored as
  /// unmodifiable copies. [imageUrl] is kept as given; accepting it for display
  /// is a separate check.
  Product({
    required String id,
    required this.name,
    this.description,
    required this.price,
    this.imageUrl,
    required this.inStock,
    List<ProductOption> options = const [],
    List<ProductVariant> variants = const [],
    Map<String, String>? extra,
  }) : id = _nonEmpty(id, 'id'),
       options = List<ProductOption>.unmodifiable(options),
       variants = List<ProductVariant>.unmodifiable(variants),
       extra = Map<String, String>.unmodifiable(extra ?? const {});

  /// Host product id.
  final String id;

  /// Untrusted product name from the store.
  final String name;

  /// Untrusted product description from the store.
  final String? description;

  /// Price, or the lowest variant price when variants differ.
  final Money price;

  /// Image URL as supplied by the host. Safety is a display concern.
  final String? imageUrl;

  /// Availability for the product as a whole.
  final bool inStock;

  /// Dimensions such as size or color.
  final List<ProductOption> options;

  /// Purchasable combinations. Empty or a single entry needs no variant id.
  final List<ProductVariant> variants;

  /// Untrusted host attributes. Shared with the model only when configured.
  final Map<String, String> extra;

  /// True when adding this product requires a variant id.
  bool get needsVariantChoice => variants.length > 1;
}

/// One search response from the host.
class ProductSearchResult {
  /// Creates a search result. [products] is stored as an unmodifiable copy.
  ProductSearchResult({
    required List<Product> products,
    this.totalCount,
    required this.query,
  }) : products = List<Product>.unmodifiable(products);

  /// Matches returned for this page.
  final List<Product> products;

  /// Full match count when the host knows it.
  final int? totalCount;

  /// Text that was searched, echoed for the card header.
  final String query;
}

String _nonEmpty(String value, String name) {
  if (value.isEmpty) {
    throw ArgumentError.value(value, name, 'must be non-empty');
  }
  return value;
}
