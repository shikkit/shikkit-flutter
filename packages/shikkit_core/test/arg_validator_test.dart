import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

void main() {
  final params = [
    ParamSpec.string('id', 'Identifier'),
    ParamSpec.integer('count', 'How many'),
    ParamSpec.number('ratio', 'A ratio', required: false),
    ParamSpec.boolean('active', 'Whether it is active', required: false),
    ParamSpec.enumeration('status', 'Status', ['open', 'closed']),
    ParamSpec.list('tags', 'Tags', 'string'),
    ParamSpec.list(
      'states',
      'States',
      'enum',
      enumValues: ['open', 'closed'],
      required: false,
    ),
    ParamSpec.string('note', 'Note', required: false),
  ];

  test('accepts a complete valid argument map', () {
    expect(
      validateArguments(params, {
        'id': 'abc',
        'count': 2,
        'ratio': 1.5,
        'active': true,
        'status': 'open',
        'tags': ['a', 'b'],
        'states': ['closed'],
      }),
      isEmpty,
    );
  });

  test('lists every problem in one result', () {
    expect(
      validateArguments(params, {
        'count': 'nope',
        'ratio': true,
        'active': 'yes',
        'status': 'archived',
        'tags': ['ok', 1],
        'states': ['nope'],
        'note': null,
        'extra': true,
      }),
      [
        "Missing required parameter 'id'.",
        "Parameter 'count' must be an integer.",
        "Parameter 'ratio' must be a number.",
        "Parameter 'active' must be a boolean.",
        "Parameter 'status' must be one of: open, closed.",
        "Parameter 'tags' item at index 1 must be a string.",
        "Parameter 'states' item at index 0 must be one of: open, closed.",
        "Parameter 'note' must not be null.",
        "Unknown parameter 'extra'.",
      ],
    );
  });

  test('rejects a non-list value and a null list item', () {
    expect(
      validateArguments(
        [ParamSpec.list('tags', 'Tags', 'string')],
        {'tags': 'nope'},
      ),
      ["Parameter 'tags' must be a list."],
    );
    expect(
      validateArguments(
        [ParamSpec.list('tags', 'Tags', 'integer')],
        {
          'tags': [1, null],
        },
      ),
      ["Parameter 'tags' item at index 1 must not be null."],
    );
  });

  test('treats a non-string enum value as the wrong type', () {
    expect(
      validateArguments(
        [
          ParamSpec.enumeration('status', 'Status', ['open', 'closed']),
        ],
        {'status': 1},
      ),
      ["Parameter 'status' must be a string."],
    );
  });

  test('allows null and absent values only when the spec says so', () {
    final specs = [
      ParamSpec.string('id', 'Identifier', nullable: true),
      ParamSpec.string('note', 'Note', required: false),
    ];
    expect(validateArguments(specs, {'id': null}), isEmpty);
    expect(validateArguments(specs, {'id': 'abc'}), isEmpty);
    expect(validateArguments(specs, {'note': null, 'id': 'abc'}), [
      "Parameter 'note' must not be null.",
    ]);
    expect(validateArguments(specs, {'note': 'later'}), [
      "Missing required parameter 'id'.",
    ]);
  });

  test(
    'accepts whole numbers for number params and rejects them as integers when fractional',
    () {
      expect(
        validateArguments([ParamSpec.number('ratio', 'A ratio')], {'ratio': 2}),
        isEmpty,
      );
      expect(
        validateArguments(
          [ParamSpec.integer('count', 'How many')],
          {'count': 1.5},
        ),
        ["Parameter 'count' must be an integer."],
      );
    },
  );
}
