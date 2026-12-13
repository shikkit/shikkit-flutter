import '../models/address.dart';
import '../models/cart.dart';
import '../models/payment_method.dart';

/// Canonical fingerprint of a cart, address, and payment.
///
/// Equal checkouts produce equal strings. Lines are ordered by id. Address
/// text is trimmed, lowercased, and collapsed. The string is for in-memory
/// comparison only and is never persisted.
String buildFingerprint({
  required Cart cart,
  required Address address,
  PaymentMethod? payment,
  String? defaultAddressId,
  String? defaultPaymentMethodId,
}) {
  return [
    'items',
    _items(cart),
    'total',
    _total(cart),
    'address',
    _addressPart(address, defaultAddressId),
    'payment',
    _paymentPart(payment, defaultPaymentMethodId),
  ].join('\n');
}

/// Names the sections of [before] that differ from [after].
///
/// The order is `items`, `total`, `address`, `payment`. An empty list means
/// the checkouts match.
List<String> fingerprintChanges(String before, String after) {
  if (before == after) return const [];
  final left = _sections(before);
  final right = _sections(after);
  final changed = <String>[];
  if (left['items'] != right['items']) changed.add('items');
  if (left['total'] != right['total']) changed.add('total');
  if (left['address'] != right['address']) changed.add('address');
  if (left['payment'] != right['payment']) changed.add('payment');
  return changed;
}

String _items(Cart cart) {
  final lines = [...cart.lines]..sort((a, b) => a.lineId.compareTo(b.lineId));
  return [
    for (final line in lines)
      [
        line.lineId,
        line.productId,
        line.variantId ?? '',
        '${line.quantity}',
        '${line.unitPrice.amountMinor}',
        line.unitPrice.currencyCode.toUpperCase(),
      ].join(','),
  ].join(';');
}

String _total(Cart cart) {
  return '${cart.total.amountMinor}:${cart.total.currencyCode.toUpperCase()}';
}

String _addressPart(Address address, String? defaultId) {
  final tracked = address.id != null && address.id == defaultId;
  final idPart = tracked
      ? '${address.id}|default=$defaultId'
      : (address.id ?? 'inline');
  return '$idPart|${_addressText(address)}';
}

String _addressText(Address address) {
  return [
    address.recipient,
    address.line1,
    address.line2,
    address.city,
    address.region,
    address.postalCode,
    address.country,
    address.phone,
  ].map(_norm).join('|');
}

String _paymentPart(PaymentMethod? payment, String? defaultId) {
  if (payment == null) return 'none';
  if (payment.id == defaultId) return '${payment.id}|default=$defaultId';
  return payment.id;
}

String _norm(String? value) {
  if (value == null) return '';
  return value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
}

Map<String, String> _sections(String fingerprint) {
  final lines = fingerprint.split('\n');
  if (lines.length != 8 ||
      lines[0] != 'items' ||
      lines[2] != 'total' ||
      lines[4] != 'address' ||
      lines[6] != 'payment') {
    return {'items': fingerprint, 'total': '', 'address': '', 'payment': ''};
  }
  return {
    'items': lines[1],
    'total': lines[3],
    'address': lines[5],
    'payment': lines[7],
  };
}
