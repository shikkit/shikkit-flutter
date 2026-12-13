import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Product', () {
    test('id must be non-empty', () {
      expect(() => _product(id: ''), throwsArgumentError);
    });

    test('imageUrl is kept as given', () {
      final product = _product(imageUrl: 'javascript:alert(1)');
      expect(product.imageUrl, 'javascript:alert(1)');
    });

    test('option and variant lists are unmodifiable copies', () {
      final values = ['40'];
      final options = [ProductOption(name: 'Size', values: values)];
      final optionValues = {'Size': '40'};
      final variants = [
        ProductVariant(id: 'v40', optionValues: optionValues, inStock: true),
      ];
      final product = _product(options: options, variants: variants);

      values.add('41');
      options.add(ProductOption(name: 'Color', values: ['Red']));
      optionValues['Color'] = 'Red';
      variants.clear();

      expect(product.options, hasLength(1));
      expect(product.options.single.values, ['40']);
      expect(product.variants, hasLength(1));
      expect(product.variants.single.optionValues, {'Size': '40'});
      expect(
        () =>
            product.options.add(ProductOption(name: 'Color', values: ['Red'])),
        throwsUnsupportedError,
      );
      expect(
        () => product.options.single.values.add('41'),
        throwsUnsupportedError,
      );
      expect(
        () => product.variants.add(
          ProductVariant(id: 'x', optionValues: const {}, inStock: true),
        ),
        throwsUnsupportedError,
      );
      expect(
        () => product.variants.single.optionValues['Color'] = 'Red',
        throwsUnsupportedError,
      );
    });

    test('needsVariantChoice is true only for more than one variant', () {
      expect(_product(variants: const []).needsVariantChoice, isFalse);
      expect(
        _product(
          variants: [
            ProductVariant(id: 'only', optionValues: const {}, inStock: true),
          ],
        ).needsVariantChoice,
        isFalse,
      );
      expect(
        _product(
          variants: [
            ProductVariant(id: 'a', optionValues: const {}, inStock: true),
            ProductVariant(id: 'b', optionValues: const {}, inStock: false),
          ],
        ).needsVariantChoice,
        isTrue,
      );
    });

    test('extra is an unmodifiable copy', () {
      final extra = {'color': 'red'};
      final product = _product(extra: extra);
      extra['size'] = '40';
      expect(product.extra, {'color': 'red'});
      expect(() => product.extra['x'] = 'y', throwsUnsupportedError);
    });

    test('search result products are an unmodifiable copy', () {
      final products = [_product()];
      final result = ProductSearchResult(products: products, query: 'shoe');
      products.clear();
      expect(result.products, hasLength(1));
      expect(result.totalCount, isNull);
      expect(result.query, 'shoe');
      expect(
        () => result.products.add(_product(id: 'other')),
        throwsUnsupportedError,
      );
    });
  });

  group('Cart', () {
    test('quantity must be an integer >= 1', () {
      expect(() => _line(quantity: 0), throwsArgumentError);
      expect(() => _line(quantity: -3), throwsArgumentError);
      expect(_line(quantity: 1).quantity, 1);
    });

    test('empty lines list is a valid cart', () {
      final cart = Cart(
        lines: const [],
        subtotal: Money(amountMinor: 0, currencyCode: 'USD'),
        total: Money(amountMinor: 0, currencyCode: 'USD'),
        currencyCode: 'USD',
      );
      expect(cart.lines, isEmpty);
    });

    test('lines are an unmodifiable copy and totals are stored as given', () {
      final lines = [_line()];
      final subtotal = Money(amountMinor: 100, currencyCode: 'EGP');
      final total = Money(amountMinor: 50, currencyCode: 'EGP');
      final cart = Cart(
        lines: lines,
        subtotal: subtotal,
        total: total,
        currencyCode: 'EGP',
      );
      lines.clear();
      expect(cart.lines, hasLength(1));
      expect(cart.subtotal, subtotal);
      expect(cart.total, total);
      expect(
        () => cart.lines.add(_line(lineId: 'other')),
        throwsUnsupportedError,
      );
    });
  });

  group('Order', () {
    test('reference must be non-empty', () {
      expect(
        () => Order(
          reference: '',
          lines: const [],
          total: Money(amountMinor: 0, currencyCode: 'EGP'),
          address: Address(),
        ),
        throwsArgumentError,
      );
    });

    test('lines are an unmodifiable copy', () {
      final lines = [_line()];
      final order = Order(
        reference: 'ord-1',
        lines: lines,
        total: Money(amountMinor: 100, currencyCode: 'EGP'),
        address: Address(),
      );
      lines.clear();
      expect(order.lines, hasLength(1));
      expect(order.paymentMethod, isNull);
      expect(
        () => order.lines.add(_line(lineId: 'other')),
        throwsUnsupportedError,
      );
    });
  });

  group('Address', () {
    test('constructs with nothing and reports missing required fields', () {
      final address = Address();
      expect(
        address.missingFields({
          AddressField.recipient,
          AddressField.line1,
          AddressField.city,
          AddressField.country,
        }),
        {
          AddressField.recipient,
          AddressField.line1,
          AddressField.city,
          AddressField.country,
        },
      );

      final partial = Address(
        recipient: 'Ada',
        line1: '   ',
        city: 'Cairo',
        country: 'EG',
      );
      expect(
        partial.missingFields({
          AddressField.recipient,
          AddressField.line1,
          AddressField.city,
          AddressField.country,
          AddressField.phone,
        }),
        {AddressField.line1, AddressField.phone},
      );
      expect(partial.missingFields({AddressField.city}), isEmpty);
    });
  });

  group('PaymentMethod', () {
    test('constructor takes only id, label, and kind', () {
      final method = PaymentMethod(
        id: 'pm-1',
        label: 'Visa ending 4242',
        kind: PaymentKind.card,
      );
      expect(method.id, 'pm-1');
      expect(method.label, 'Visa ending 4242');
      expect(method.kind, PaymentKind.card);
      expect(PaymentKind.values, [
        PaymentKind.card,
        PaymentKind.wallet,
        PaymentKind.cashOnDelivery,
        PaymentKind.other,
      ]);
    });
  });

  group('CheckoutOptions', () {
    test('default ids refer to entries or are ignored', () {
      final addresses = [Address(id: 'home')];
      final methods = [
        PaymentMethod(
          id: 'pm-1',
          label: 'Cash',
          kind: PaymentKind.cashOnDelivery,
        ),
      ];
      final ignored = CheckoutOptions(
        addresses: addresses,
        paymentMethods: methods,
        defaultAddressId: 'missing',
        defaultPaymentMethodId: 'pm-1',
      );
      addresses.clear();
      methods.clear();
      expect(ignored.addresses, hasLength(1));
      expect(ignored.paymentMethods, hasLength(1));
      expect(ignored.defaultAddressId, isNull);
      expect(ignored.defaultPaymentMethodId, 'pm-1');
      expect(
        () => ignored.addresses.add(Address(id: 'other')),
        throwsUnsupportedError,
      );
      expect(
        () => ignored.paymentMethods.add(
          PaymentMethod(id: 'x', label: 'X', kind: PaymentKind.other),
        ),
        throwsUnsupportedError,
      );

      final matched = CheckoutOptions(
        addresses: [Address(id: 'home')],
        paymentMethods: const [],
        defaultAddressId: 'home',
      );
      expect(matched.defaultAddressId, 'home');
      expect(matched.defaultPaymentMethodId, isNull);
    });
  });
}

Product _product({
  String id = 'shoe-1',
  String? imageUrl,
  List<ProductOption> options = const [],
  List<ProductVariant> variants = const [],
  Map<String, String>? extra,
}) {
  return Product(
    id: id,
    name: 'Running Shoe',
    description: 'Lightweight trainer',
    price: Money(amountMinor: 79900, currencyCode: 'EGP'),
    imageUrl: imageUrl,
    inStock: true,
    options: options,
    variants: variants,
    extra: extra,
  );
}

CartLine _line({String lineId = 'line-1', int quantity = 1}) {
  final price = Money(amountMinor: 79900, currencyCode: 'EGP');
  return CartLine(
    lineId: lineId,
    productId: 'shoe-1',
    variantId: 'v40',
    name: 'Running Shoe',
    variantLabel: '40',
    quantity: quantity,
    unitPrice: price,
    lineTotal: price,
  );
}
