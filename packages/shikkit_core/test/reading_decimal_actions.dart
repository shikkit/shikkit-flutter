import 'package:shikkit_annotations/shikkit_annotations.dart';

/// Record with decimal lists and a decimal weight.
@ActionObject()
class DecimalReading {
  const DecimalReading({
    @Param('Marks') required this.marks,
    @Param('Sizes') required this.sizes,
    @Param('Weight') required this.weight,
  });

  final List<double?> marks;
  final List<double> sizes;
  final double weight;
}

/// Reads required decimals the model may send as whole numbers.
@AgentAction(description: 'Read required decimal values')
Future<Map<String, Object?>> readRequiredDecimals({
  @Param('Price') required double price,
  @Param('Prices') required List<double> prices,
  @Param('Amount') required num amount,
}) async => <String, Object?>{
  'price': price,
  'prices': prices,
  'amount': amount,
};

/// Reads optional decimals, so omitted values give the defaults.
@AgentAction(description: 'Read optional decimal values')
Future<Map<String, Object?>> readOptionalDecimals({
  @Param('Rate') double rate = 1.5,
  @Param('Whole') double whole = 3,
  @Param('Discount') double? discount,
  @Param('Extras') List<double>? extras,
}) async => <String, Object?>{
  'rate': rate,
  'whole': whole,
  'discount': discount,
  'extras': extras,
};

/// Reads a list that may contain null gaps between decimals.
@AgentAction(description: 'Read decimal gaps')
Future<Map<String, Object?>> readDecimalGaps({
  @Param('Gaps') required List<double?> gaps,
}) async => <String, Object?>{'gaps': gaps};

/// Reads a record whose decimal fields accept whole numbers.
@AgentAction(description: 'Read a decimal record')
Future<Map<String, Object?>> readDecimalRecord({
  @Param('Reading') required DecimalReading reading,
}) async => <String, Object?>{
  'marks': reading.marks,
  'sizes': reading.sizes,
  'weight': reading.weight,
};
