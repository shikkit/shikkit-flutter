import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';

import 'fake_store.dart';

/// A shoe with sizes 40–42. Size 42 is out of stock.
///
/// Pass [variants] to replace that default set.
Product sampleProduct({List<ProductVariant>? variants}) {
  return Product(
    id: 'shoe-1',
    name: 'Running Shoe',
    description: 'Lightweight trainer',
    price: Money(amountMinor: 79900, currencyCode: 'EGP'),
    imageUrl: 'https://example.com/shoe.png',
    inStock: true,
    options: [
      ProductOption(name: 'Size', values: ['40', '41', '42']),
    ],
    variants:
        variants ??
        [
          ProductVariant(
            id: 'v40',
            optionValues: {'Size': '40'},
            inStock: true,
          ),
          ProductVariant(
            id: 'v41',
            optionValues: {'Size': '41'},
            inStock: true,
          ),
          ProductVariant(
            id: 'v42',
            optionValues: {'Size': '42'},
            inStock: false,
            stockLeft: 0,
          ),
        ],
  );
}

/// One in-stock shoe line, size 40.
Cart sampleCart() {
  final price = Money(amountMinor: 79900, currencyCode: 'EGP');
  return Cart(
    lines: [
      CartLine(
        lineId: 'line-1',
        productId: 'shoe-1',
        variantId: 'v40',
        name: 'Running Shoe',
        variantLabel: '40',
        quantity: 1,
        unitPrice: price,
        lineTotal: price,
        imageUrl: 'https://example.com/shoe.png',
      ),
    ],
    subtotal: price,
    total: price,
    currencyCode: 'EGP',
  );
}

/// A saved Cairo address.
Address sampleAddress() {
  return const Address(
    id: 'addr-home',
    label: 'Home, Cairo',
    recipient: 'Ada Lovelace',
    line1: '1 Harbor Road',
    city: 'Cairo',
    country: 'EG',
    phone: '+201000000000',
  );
}

/// A saved card label. No number or token.
PaymentMethod samplePayment() {
  return const PaymentMethod(
    id: 'pm-visa',
    label: 'Visa ending 4242',
    kind: PaymentKind.card,
  );
}

/// An order for [sampleCart] shipped to [sampleAddress].
Order sampleOrder() {
  final cart = sampleCart();
  return Order(
    reference: 'ord-1001',
    lines: cart.lines,
    total: cart.total,
    address: sampleAddress(),
    paymentMethod: samplePayment(),
    placedAt: DateTime.utc(2026, 10, 17),
  );
}

/// A [FakeStore] stocked with the sample shoe, cart, address, payment, and order.
FakeStore sampleStore() {
  return FakeStore(
    products: [sampleProduct()],
    cart: sampleCart(),
    addresses: [sampleAddress()],
    paymentMethods: [samplePayment()],
    orders: [sampleOrder()],
  );
}
