import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Money', () {
    test('equality compares amountMinor and currencyCode', () {
      final left = Money(
        amountMinor: 79900,
        currencyCode: 'EGP',
        formatted: 'host',
      );
      final right = Money(amountMinor: 79900, currencyCode: 'EGP');
      expect(left, right);
      expect(left.hashCode, right.hashCode);
      expect(left, isNot(Money(amountMinor: 79901, currencyCode: 'EGP')));
      expect(left, isNot(Money(amountMinor: 79900, currencyCode: 'USD')));
    });

    test('negative amountMinor throws ArgumentError', () {
      expect(
        () => Money(amountMinor: -1, currencyCode: 'EGP'),
        throwsArgumentError,
      );
    });

    test('empty currencyCode throws ArgumentError', () {
      expect(
        () => Money(amountMinor: 100, currencyCode: ''),
        throwsArgumentError,
      );
    });

    test('displayText returns formatted verbatim when present', () {
      expect(
        Money(
          amountMinor: 1,
          currencyCode: 'EGP',
          formatted: '٧٩٩٫٠٠ ج.م',
        ).displayText,
        '٧٩٩٫٠٠ ج.م',
      );
    });

    test('displayText uses the exponent table when formatted is absent', () {
      expect(
        Money(amountMinor: 79900, currencyCode: 'EGP').displayText,
        'EGP 799.00',
      );
      expect(
        Money(amountMinor: 1500, currencyCode: 'JPY').displayText,
        'JPY 1500',
      );
      expect(
        Money(amountMinor: 1234, currencyCode: 'KWD').displayText,
        'KWD 1.234',
      );
      expect(
        Money(amountMinor: 999999999999, currencyCode: 'EGP').displayText,
        'EGP 9999999999.99',
      );
      expect(
        Money(amountMinor: 999999999999, currencyCode: 'JPY').displayText,
        'JPY 999999999999',
      );
      expect(
        Money(amountMinor: 5, currencyCode: 'KWD').displayText,
        'KWD 0.005',
      );
    });
  });
}
