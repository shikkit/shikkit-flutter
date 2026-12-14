// GENERATED CODE - DO NOT MODIFY BY HAND
// Checked-in generator output for equivalence tests.
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';

import 'reading_decimal_actions.dart';

final List<AgentTool> readingDecimalActionsAgentTools = [
  AgentTool(
    name: 'readRequiredDecimals',
    description: 'Read required decimal values',
    params: [
      ParamSpec.number('price', 'Price', required: true),
      ParamSpec.list('prices', 'Prices', 'number', required: true),
      ParamSpec.number('amount', 'Amount', required: true),
    ],
    risk: Risk.read,
    handler: (args, ctx) => readRequiredDecimals(
      price: (args['price'] as num).toDouble(),
      prices: (args['prices'] as List<Object?>)
          .map((item) => (item as num).toDouble())
          .toList(),
      amount: args['amount'] as num,
    ),
  ),
  AgentTool(
    name: 'readOptionalDecimals',
    description: 'Read optional decimal values',
    params: [
      ParamSpec.number('rate', 'Rate', required: false),
      ParamSpec.number('whole', 'Whole', required: false),
      ParamSpec.number('discount', 'Discount', required: false, nullable: true),
      ParamSpec.list(
        'extras',
        'Extras',
        'number',
        required: false,
        nullable: true,
      ),
    ],
    risk: Risk.read,
    handler: (args, ctx) => readOptionalDecimals(
      rate: args.containsKey('rate')
          ? ((args['rate'] as num).toDouble())
          : (1.5),
      whole: args.containsKey('whole')
          ? ((args['whole'] as num).toDouble())
          : (3),
      discount: args['discount'] == null
          ? null
          : (args['discount'] as num).toDouble(),
      extras: args['extras'] == null
          ? null
          : (args['extras'] as List<Object?>)
                .map((item) => (item as num).toDouble())
                .toList(),
    ),
  ),
  AgentTool(
    name: 'readDecimalGaps',
    description: 'Read decimal gaps',
    params: [ParamSpec.list('gaps', 'Gaps', 'number', required: true)],
    risk: Risk.read,
    handler: (args, ctx) => readDecimalGaps(
      gaps: (args['gaps'] as List<Object?>)
          .map((item) => item == null ? null : (item as num).toDouble())
          .toList(),
    ),
  ),
  AgentTool(
    name: 'readDecimalRecord',
    description: 'Read a decimal record',
    params: [
      ParamSpec.object('reading', 'Reading', [
        ParamSpec.list('marks', 'Marks', 'number', required: true),
        ParamSpec.list('sizes', 'Sizes', 'number', required: true),
        ParamSpec.number('weight', 'Weight', required: true),
      ], required: true),
    ],
    risk: Risk.read,
    handler: (args, ctx) =>
        readDecimalRecord(reading: _decodeDecimalReading(args['reading'])),
  ),
];

DecimalReading _decodeDecimalReading(Object? value) {
  final map = (value as Map).cast<String, Object?>();
  return DecimalReading(
    marks: (map['marks'] as List<Object?>)
        .map((item) => item == null ? null : (item as num).toDouble())
        .toList(),
    sizes: (map['sizes'] as List<Object?>)
        .map((item) => (item as num).toDouble())
        .toList(),
    weight: (map['weight'] as num).toDouble(),
  );
}
