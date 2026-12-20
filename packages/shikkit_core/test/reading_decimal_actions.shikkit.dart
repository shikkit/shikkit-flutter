// GENERATED CODE - DO NOT MODIFY BY HAND
// Checked-in generator output for equivalence tests.
import 'package:shikkit_annotations/shikkit_annotations.dart' as _annotations;
import 'package:shikkit_core/shikkit_core.dart' as _core;

import 'reading_decimal_actions.dart';

final List<_core.AgentTool> readingDecimalActionsAgentTools = [
  _core.AgentTool(
    name: 'readRequiredDecimals',
    description: 'Read required decimal values',
    params: [
      _core.ParamSpec.number('price', 'Price', required: true),
      _core.ParamSpec.list('prices', 'Prices', 'number', required: true),
      _core.ParamSpec.number('amount', 'Amount', required: true),
    ],
    risk: _annotations.Risk.read,
    handler: (args, ctx) => readRequiredDecimals(
      price: (args['price'] as num).toDouble(),
      prices: (args['prices'] as List<Object?>)
          .map((item) => (item as num).toDouble())
          .toList(),
      amount: args['amount'] as num,
    ),
  ),
  _core.AgentTool(
    name: 'readOptionalDecimals',
    description: 'Read optional decimal values',
    params: [
      _core.ParamSpec.number('rate', 'Rate', required: false),
      _core.ParamSpec.number('whole', 'Whole', required: false),
      _core.ParamSpec.number(
        'discount',
        'Discount',
        required: false,
        nullable: true,
      ),
      _core.ParamSpec.list(
        'extras',
        'Extras',
        'number',
        required: false,
        nullable: true,
      ),
    ],
    risk: _annotations.Risk.read,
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
  _core.AgentTool(
    name: 'readDecimalGaps',
    description: 'Read decimal gaps',
    params: [_core.ParamSpec.list('gaps', 'Gaps', 'number', required: true)],
    risk: _annotations.Risk.read,
    handler: (args, ctx) => readDecimalGaps(
      gaps: (args['gaps'] as List<Object?>)
          .map((item) => item == null ? null : (item as num).toDouble())
          .toList(),
    ),
  ),
  _core.AgentTool(
    name: 'readDecimalRecord',
    description: 'Read a decimal record',
    params: [
      _core.ParamSpec.object('reading', 'Reading', [
        _core.ParamSpec.list('marks', 'Marks', 'number', required: true),
        _core.ParamSpec.list('sizes', 'Sizes', 'number', required: true),
        _core.ParamSpec.number('weight', 'Weight', required: true),
      ], required: true),
    ],
    risk: _annotations.Risk.read,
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
