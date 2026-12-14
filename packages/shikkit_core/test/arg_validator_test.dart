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

  group('record arguments', () {
    List<ParamSpec> lineFields() => [
      ParamSpec.string('productId', 'Product id'),
      ParamSpec.integer('quantity', 'Quantity'),
      ParamSpec.string('note', 'Note', required: false),
    ];

    ParamSpec lineSpec() =>
        ParamSpec.object('line', 'One order line', lineFields());

    ParamSpec linesSpec() => ParamSpec.list(
      'lines',
      'Order lines',
      'object',
      properties: lineFields(),
    );

    test('a value that is not an object is refused', () {
      expect(validateArguments([lineSpec()], {'line': 'nope'}), [
        "Parameter 'line' must be an object.",
      ]);
    });

    test('a missing required field names the list item', () {
      expect(
        validateArguments(
          [linesSpec()],
          {
            'lines': [
              {'productId': 'P1'},
            ],
          },
        ),
        [
          "Parameter 'lines' item at index 0 is missing required property "
              "'quantity'.",
        ],
      );
    });

    test('a wrongly typed field names the list item and the field', () {
      expect(
        validateArguments(
          [linesSpec()],
          {
            'lines': [
              {'productId': 'P1', 'quantity': 1},
              {'productId': 'P2', 'quantity': '3'},
            ],
          },
        ),
        [
          "Parameter 'lines' item at index 1 property 'quantity' must be an "
              "integer.",
        ],
      );
    });

    test('an unknown field names the list item', () {
      expect(
        validateArguments(
          [linesSpec()],
          {
            'lines': [
              {'productId': 'P1', 'quantity': 2, 'price': 5},
            ],
          },
        ),
        ["Parameter 'lines' item at index 0 has unknown property 'price'."],
      );
    });

    test('a null field is refused unless the field is nullable', () {
      expect(
        validateArguments(
          [linesSpec()],
          {
            'lines': [
              {'productId': 'P1', 'quantity': null},
            ],
          },
        ),
        [
          "Parameter 'lines' item at index 0 property 'quantity' must not be "
              "null.",
        ],
      );

      final withNullableNote = ParamSpec.object('line', 'One order line', [
        ParamSpec.string('productId', 'Product id'),
        ParamSpec.integer('quantity', 'Quantity'),
        ParamSpec.string('note', 'Note', required: false, nullable: true),
      ]);
      expect(
        validateArguments(
          [withNullableNote],
          {
            'line': {'productId': 'P1', 'quantity': 2, 'note': null},
          },
        ),
        isEmpty,
      );
    });

    test('an item that is not an object is refused', () {
      expect(
        validateArguments(
          [linesSpec()],
          {
            'lines': ['P1'],
          },
        ),
        ["Parameter 'lines' item at index 0 must be an object."],
      );
    });

    test('a null list item is refused', () {
      expect(
        validateArguments(
          [linesSpec()],
          {
            'lines': [null],
          },
        ),
        ["Parameter 'lines' item at index 0 must not be null."],
      );
    });

    test('a three-level composed label names every step', () {
      final order = ParamSpec.object('order', 'One order', [
        ParamSpec.list(
          'lines',
          'Order lines',
          'object',
          properties: lineFields(),
        ),
      ]);
      expect(
        validateArguments(
          [order],
          {
            'order': {
              'lines': [
                {'productId': 'P1', 'quantity': 'x'},
              ],
            },
          },
        ),
        [
          "Parameter 'order' property 'lines' item at index 0 property "
              "'quantity' must be an integer.",
        ],
      );
    });

    test('a record reports fields in declared order, then unknown keys', () {
      expect(
        validateArguments(
          [lineSpec()],
          {
            'line': {
              'note': null,
              'productId': 'P1',
              'quantity': 'x',
              'price': 5,
              'discount': 1,
            },
          },
        ),
        [
          "Parameter 'line' property 'quantity' must be an integer.",
          "Parameter 'line' property 'note' must not be null.",
          "Parameter 'line' has unknown property 'price'.",
          "Parameter 'line' has unknown property 'discount'.",
        ],
      );
    });

    test('absent optional fields and an empty record list are accepted', () {
      expect(
        validateArguments(
          [lineSpec(), linesSpec()],
          {
            'line': {'productId': 'P1', 'quantity': 2},
            'lines': [],
          },
        ),
        isEmpty,
      );
    });

    test('every problem in one call is collected', () {
      expect(
        validateArguments(
          [lineSpec(), linesSpec()],
          {
            'line': 'nope',
            'lines': [
              null,
              {'productId': 'P2', 'quantity': '3', 'price': 5},
            ],
          },
        ),
        [
          "Parameter 'line' must be an object.",
          "Parameter 'lines' item at index 0 must not be null.",
          "Parameter 'lines' item at index 1 property 'quantity' must be an "
              "integer.",
          "Parameter 'lines' item at index 1 has unknown property 'price'.",
        ],
      );
    });

    test(
      'a Map<dynamic, dynamic> record is accepted, keys render as strings',
      () {
        final dynamic line = <dynamic, dynamic>{
          'productId': 'P1',
          'quantity': 2,
        };
        expect(validateArguments([lineSpec()], {'line': line}), isEmpty);

        final dynamic withOddKey = <dynamic, dynamic>{
          'productId': 'P1',
          'quantity': 2,
          7: 'x',
        };
        expect(validateArguments([lineSpec()], {'line': withOddKey}), [
          "Parameter 'line' has unknown property '7'.",
        ]);
      },
    );
  });

  group('date arguments', () {
    test('a date must be a real calendar date in YYYY-MM-DD form', () {
      final spec = ParamSpec.string('expiry', 'Expiry date', format: 'date');
      for (final bad in [
        '2026-02-30',
        '14/12/2026',
        '2026-13-01',
        '2025-02-29',
        '2026-12-14T00:00:00Z',
      ]) {
        expect(validateArguments([spec], {'expiry': bad}), [
          "Parameter 'expiry' must be a date in the form YYYY-MM-DD.",
        ], reason: bad);
      }
      for (final good in ['2026-12-14', '2024-02-29']) {
        expect(
          validateArguments([spec], {'expiry': good}),
          isEmpty,
          reason: good,
        );
      }
    });

    test('a date-time must be an RFC 3339 value with an offset', () {
      final spec = ParamSpec.string('pickupAt', 'Pickup', format: 'date-time');
      for (final bad in [
        '2026-12-14T09:30:00',
        '2026-12-14 09:30:00Z',
        '2026-12-14T24:00:00Z',
        '2026-12-14T09:60:00Z',
        '2026-12-14T09:30:00+24:00',
        '2026-02-30T10:00:00Z',
      ]) {
        expect(validateArguments([spec], {'pickupAt': bad}), [
          'Parameter \'pickupAt\' must be a date-time in RFC 3339 form, for '
              'example 2026-12-14T09:30:00Z.',
        ], reason: bad);
      }
      for (final good in [
        '2026-12-14T09:30:00Z',
        '2026-12-14T09:30:00z',
        '2026-12-14t09:30:00Z',
        '2026-12-14T09:30:00+02:00',
        '2026-12-14T09:30:00-05:30',
        '2026-12-14T09:30:00.123Z',
        '2026-12-14T23:59:60Z',
      ]) {
        expect(
          validateArguments([spec], {'pickupAt': good}),
          isEmpty,
          reason: good,
        );
      }
    });

    test('list items and record fields carry the same date checks', () {
      final listSpec = ParamSpec(
        name: 'checkpoints',
        description: 'Checkpoints',
        type: 'list',
        itemType: 'string',
        format: 'date',
      );
      expect(
        validateArguments(
          [listSpec],
          {
            'checkpoints': ['2026-02-30'],
          },
        ),
        [
          'Parameter \'checkpoints\' item at index 0 must be a date in the form '
              'YYYY-MM-DD.',
        ],
      );

      final recordSpec = ParamSpec.object('return', 'A return request', [
        ParamSpec.string('pickupAt', 'Pickup', format: 'date-time'),
      ]);
      expect(
        validateArguments(
          [recordSpec],
          {
            'return': {'pickupAt': '2026-12-14 09:30:00Z'},
          },
        ),
        [
          'Parameter \'return\' property \'pickupAt\' must be a date-time in '
              'RFC 3339 form, for example 2026-12-14T09:30:00Z.',
        ],
      );
    });

    test('a non-string value still reports the string type first', () {
      expect(
        validateArguments(
          [ParamSpec.string('expiry', 'Expiry date', format: 'date')],
          {'expiry': 14},
        ),
        ["Parameter 'expiry' must be a string."],
      );
    });
  });
}
