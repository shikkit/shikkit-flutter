/// A price or total in minor units.
///
/// Never computed or rounded by the preset. The store is the source of truth;
/// [displayText] only renders the stored minor units.
class Money {
  /// Creates an amount.
  ///
  /// [amountMinor] must be zero or positive. [currencyCode] must be non-empty.
  Money({
    required int amountMinor,
    required String currencyCode,
    this.formatted,
  }) : amountMinor = _amount(amountMinor),
       currencyCode = _code(currencyCode);

  /// Integer minor units (cents, piasters, fils).
  final int amountMinor;

  /// ISO 4217 code, stored as given.
  final String currencyCode;

  /// Host display string. Shown verbatim when present.
  final String? formatted;

  /// [formatted] when the host supplied it, otherwise `CODE amount`.
  ///
  /// The amount uses an exponent of 0 for JPY, KRW, VND, and CLP; 3 for KWD,
  /// BHD, OMR, JOD, and TND; and 2 otherwise. The digits come from integer
  /// division of [amountMinor], so large values stay exact.
  String get displayText {
    final hostText = formatted;
    if (hostText != null) return hostText;
    return '$currencyCode ${_amountText(amountMinor, _exponent(currencyCode))}';
  }

  @override
  bool operator ==(Object other) {
    return other is Money &&
        other.amountMinor == amountMinor &&
        other.currencyCode == currencyCode;
  }

  @override
  int get hashCode => Object.hash(amountMinor, currencyCode);

  @override
  String toString() => displayText;
}

int _amount(int amountMinor) {
  if (amountMinor < 0) {
    throw ArgumentError.value(
      amountMinor,
      'amountMinor',
      'must not be negative',
    );
  }
  return amountMinor;
}

String _code(String currencyCode) {
  if (currencyCode.isEmpty) {
    throw ArgumentError.value(
      currencyCode,
      'currencyCode',
      'must be non-empty',
    );
  }
  return currencyCode;
}

int _exponent(String currencyCode) {
  switch (currencyCode) {
    case 'JPY':
    case 'KRW':
    case 'VND':
    case 'CLP':
      return 0;
    case 'KWD':
    case 'BHD':
    case 'OMR':
    case 'JOD':
    case 'TND':
      return 3;
    default:
      return 2;
  }
}

String _amountText(int amountMinor, int exponent) {
  if (exponent == 0) return amountMinor.toString();
  final digits = amountMinor.toString();
  if (digits.length <= exponent) {
    return '0.${digits.padLeft(exponent, '0')}';
  }
  final split = digits.length - exponent;
  return '${digits.substring(0, split)}.${digits.substring(split)}';
}
