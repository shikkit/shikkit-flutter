import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

void main() {
  test('maps scalar, enum, and list params into a JSON Schema object', () {
    final schema = ParamSpec.parametersSchema([
      ParamSpec.string('label', 'A label'),
      ParamSpec.integer('count', 'How many'),
      ParamSpec.number('ratio', 'A ratio', required: false),
      ParamSpec.boolean('active', 'Whether it is active'),
      ParamSpec.enumeration('status', 'Status', ['open', 'closed']),
      ParamSpec.list('tags', 'Tags', 'string', required: false),
      ParamSpec.list(
        'states',
        'States',
        'enum',
        enumValues: ['open', 'closed'],
        required: false,
      ),
    ]);

    expect(schema['type'], 'object');
    expect(schema['additionalProperties'], isFalse);

    final properties = schema['properties'] as Map<String, Object?>;
    expect(properties['label'], {'type': 'string', 'description': 'A label'});
    expect(properties['count'], {'type': 'integer', 'description': 'How many'});
    expect(properties['ratio'], {'type': 'number', 'description': 'A ratio'});
    expect(properties['active'], {
      'type': 'boolean',
      'description': 'Whether it is active',
    });
    expect(properties['status'], {
      'type': 'string',
      'description': 'Status',
      'enum': ['open', 'closed'],
    });
    expect(properties['tags'], {
      'type': 'array',
      'description': 'Tags',
      'items': {'type': 'string'},
    });
    expect(properties['states'], {
      'type': 'array',
      'description': 'States',
      'items': {
        'type': 'string',
        'enum': ['open', 'closed'],
      },
    });
    expect(schema['required'], ['label', 'count', 'active', 'status']);
  });

  test('required flags decide which names appear in required', () {
    final schema = ParamSpec.parametersSchema([
      ParamSpec.string('id', 'Identifier', required: true),
      ParamSpec.string('note', 'Note', required: false),
    ]);

    expect(schema['required'], ['id']);
  });

  test('nullable params are expressed in the schema', () {
    final schema = ParamSpec.parametersSchema([
      ParamSpec.string('note', 'Note', required: false, nullable: true),
      ParamSpec.enumeration(
        'status',
        'Status',
        ['open', 'closed'],
        required: false,
        nullable: true,
      ),
      ParamSpec.list(
        'tags',
        'Tags',
        'integer',
        required: false,
        nullable: true,
      ),
    ]);

    final properties = schema['properties'] as Map<String, Object?>;
    expect(properties['note'], {
      'type': ['string', 'null'],
      'description': 'Note',
    });
    expect(properties['status'], {
      'type': ['string', 'null'],
      'description': 'Status',
      'enum': ['open', 'closed', null],
    });
    expect(properties['tags'], {
      'type': ['array', 'null'],
      'description': 'Tags',
      'items': {'type': 'integer'},
    });
    expect(schema['required'], isEmpty);
  });

  group('record params', () {
    List<ParamSpec> lineFields() => [
      ParamSpec.string('productId', 'Product id'),
      ParamSpec.integer('quantity', 'Quantity'),
      ParamSpec.string('note', 'Note', required: false),
    ];

    test('an object param lists every field with its description', () {
      final schema = ParamSpec.parametersSchema([
        ParamSpec.object('line', 'One order line', lineFields()),
      ]);

      final properties = schema['properties'] as Map<String, Object?>;
      expect(properties['line'], {
        'description': 'One order line',
        'type': 'object',
        'properties': {
          'productId': {'description': 'Product id', 'type': 'string'},
          'quantity': {'description': 'Quantity', 'type': 'integer'},
          'note': {'description': 'Note', 'type': 'string'},
        },
        'required': ['productId', 'quantity'],
        'additionalProperties': false,
      });
    });

    test('a nullable object param expresses null in the type', () {
      final schema = ParamSpec.parametersSchema([
        ParamSpec.object(
          'line',
          'One order line',
          lineFields(),
          required: false,
          nullable: true,
        ),
      ]);

      final properties = schema['properties'] as Map<String, Object?>;
      final line = properties['line'] as Map<String, Object?>;
      expect(line['type'], ['object', 'null']);
      expect(schema['required'], isEmpty);
    });

    test('a list of records puts the object schema under items', () {
      final schema = ParamSpec.parametersSchema([
        ParamSpec.list(
          'lines',
          'Order lines',
          'object',
          properties: lineFields(),
        ),
      ]);

      final properties = schema['properties'] as Map<String, Object?>;
      expect(properties['lines'], {
        'description': 'Order lines',
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': {
            'productId': {'description': 'Product id', 'type': 'string'},
            'quantity': {'description': 'Quantity', 'type': 'integer'},
            'note': {'description': 'Note', 'type': 'string'},
          },
          'required': ['productId', 'quantity'],
          'additionalProperties': false,
        },
      });
    });

    test('records nest inside records and inside record fields', () {
      final schema = ParamSpec.parametersSchema([
        ParamSpec.object('order', 'One order', [
          ParamSpec.string('customer', 'Customer name'),
          ParamSpec.object(
            'firstLine',
            'The first line',
            lineFields(),
            required: false,
          ),
          ParamSpec.list(
            'moreLines',
            'More lines',
            'object',
            properties: lineFields(),
            required: false,
          ),
        ]),
      ]);

      final order =
          (schema['properties'] as Map<String, Object?>)['order']
              as Map<String, Object?>;
      final fields = order['properties'] as Map<String, Object?>;
      final firstLine = fields['firstLine'] as Map<String, Object?>;
      final moreLines = fields['moreLines'] as Map<String, Object?>;
      expect(firstLine['type'], 'object');
      expect(firstLine['required'], ['productId', 'quantity']);
      expect(moreLines['type'], 'array');
      final items = moreLines['items'] as Map<String, Object?>;
      expect(items.containsKey('description'), isFalse);
      expect(items['type'], 'object');
      expect((items['properties'] as Map<String, Object?>).keys, [
        'productId',
        'quantity',
        'note',
      ]);
    });

    test('object params require a non-empty properties list', () {
      expect(
        () => ParamSpec.object('line', 'One order line', []),
        throwsArgumentError,
      );
      expect(
        () => ParamSpec(
          name: 'line',
          description: 'One order line',
          type: 'object',
        ),
        throwsArgumentError,
      );
      expect(
        () => ParamSpec.list('lines', 'Order lines', 'object'),
        throwsArgumentError,
      );
      expect(
        () => ParamSpec(
          name: 'lines',
          description: 'Order lines',
          type: 'list',
          itemType: 'object',
        ),
        throwsArgumentError,
      );
    });

    test('properties are refused on any other type or item type', () {
      expect(
        () => ParamSpec(
          name: 'id',
          description: 'Id',
          type: 'string',
          properties: lineFields(),
        ),
        throwsArgumentError,
      );
      expect(
        () => ParamSpec(
          name: 'line',
          description: 'One order line',
          type: 'enum',
          enumValues: ['a'],
          properties: lineFields(),
        ),
        throwsArgumentError,
      );
      expect(
        () =>
            ParamSpec.list('tags', 'Tags', 'string', properties: lineFields()),
        throwsArgumentError,
      );
    });

    test('duplicate property names are refused', () {
      expect(
        () => ParamSpec.object('line', 'One order line', [
          ParamSpec.string('productId', 'Product id'),
          ParamSpec.integer('productId', 'Product id again'),
        ]),
        throwsArgumentError,
      );
    });

    test('a fourth record level is refused naming the parameter', () {
      ParamSpec nested(int depth) => ParamSpec.object(
        'n$depth',
        'Level $depth',
        [ParamSpec.string('leaf', 'Leaf'), if (depth > 1) nested(depth - 1)],
      );

      expect(nested(3).toSchemaProperty()['type'], 'object');
      expect(
        () => nested(4),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message.toString(),
            'message',
            contains('n4'),
          ),
        ),
      );
    });

    test('a list of records counts as one level', () {
      // Object > list of records > object: three levels, accepted.
      expect(
        () => ParamSpec.object('outer', 'Outer record', [
          ParamSpec.list(
            'items',
            'Items',
            'object',
            properties: [
              ParamSpec.object('inner', 'Inner record', [
                ParamSpec.string('leaf', 'Leaf'),
              ]),
            ],
          ),
        ]),
        returnsNormally,
      );
      // Object > list of records > object > object: four levels, refused.
      expect(
        () => ParamSpec.object('outer', 'Outer record', [
          ParamSpec.list(
            'items',
            'Items',
            'object',
            properties: [
              ParamSpec.object('inner', 'Inner record', [
                ParamSpec.object('deep', 'Deep record', [
                  ParamSpec.string('leaf', 'Leaf'),
                ]),
              ]),
            ],
          ),
        ]),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message.toString(),
            'message',
            contains('outer'),
          ),
        ),
      );
    });

    test('the properties list is copied and unmodifiable', () {
      final mutable = <ParamSpec>[ParamSpec.string('productId', 'Product id')];
      final spec = ParamSpec.object('line', 'One order line', mutable);
      mutable.add(ParamSpec.integer('quantity', 'Quantity'));

      expect(spec.properties, hasLength(1));
      expect(
        () => spec.properties!.add(ParamSpec.integer('quantity', 'Quantity')),
        throwsUnsupportedError,
      );
    });
  });

  group('date formats', () {
    test('a date format appears on a string param', () {
      final schema = ParamSpec.parametersSchema([
        ParamSpec.string('expiry', 'Expiry date', format: 'date'),
      ]);

      final properties = schema['properties'] as Map<String, Object?>;
      expect(properties['expiry'], {
        'description': 'Expiry date',
        'type': 'string',
        'format': 'date',
      });
    });

    test('a nullable string param keeps its format', () {
      final schema = ParamSpec.parametersSchema([
        ParamSpec.string(
          'expiry',
          'Expiry date',
          required: false,
          nullable: true,
          format: 'date-time',
        ),
      ]);

      final properties = schema['properties'] as Map<String, Object?>;
      expect(properties['expiry'], {
        'description': 'Expiry date',
        'type': ['string', 'null'],
        'format': 'date-time',
      });
    });

    test('a format on a list of strings lands on the items', () {
      final schema = ParamSpec.parametersSchema([
        ParamSpec(
          name: 'checkpoints',
          description: 'Checkpoints',
          type: 'list',
          itemType: 'string',
          format: 'date-time',
        ),
      ]);

      final properties = schema['properties'] as Map<String, Object?>;
      expect(properties['checkpoints'], {
        'description': 'Checkpoints',
        'type': 'array',
        'items': {'type': 'string', 'format': 'date-time'},
      });
    });

    test('a format on a record field', () {
      final schema = ParamSpec.parametersSchema([
        ParamSpec.object('return', 'A return request', [
          ParamSpec.string('expiry', 'Expiry date', format: 'date'),
        ]),
      ]);

      final fields =
          ((schema['properties'] as Map<String, Object?>)['return']
                  as Map<String, Object?>)['properties']
              as Map<String, Object?>;
      expect(fields['expiry'], {
        'description': 'Expiry date',
        'type': 'string',
        'format': 'date',
      });
    });

    test('only date and date-time are accepted format names', () {
      for (final bad in ['datetime', 'time', '']) {
        expect(
          () => ParamSpec.string('expiry', 'Expiry date', format: bad),
          throwsArgumentError,
          reason: bad,
        );
      }
    });

    test('a format is refused on every other type and item type', () {
      final objectFields = [ParamSpec.string('leaf', 'Leaf')];
      expect(
        () => ParamSpec(
          name: 'n',
          description: 'd',
          type: 'integer',
          format: 'date',
        ),
        throwsArgumentError,
      );
      expect(
        () => ParamSpec(
          name: 'n',
          description: 'd',
          type: 'number',
          format: 'date',
        ),
        throwsArgumentError,
      );
      expect(
        () => ParamSpec(
          name: 'n',
          description: 'd',
          type: 'boolean',
          format: 'date',
        ),
        throwsArgumentError,
      );
      expect(
        () => ParamSpec(
          name: 'n',
          description: 'd',
          type: 'enum',
          enumValues: ['a'],
          format: 'date',
        ),
        throwsArgumentError,
      );
      expect(
        () => ParamSpec(
          name: 'n',
          description: 'd',
          type: 'object',
          properties: objectFields,
          format: 'date',
        ),
        throwsArgumentError,
      );
      expect(
        () => ParamSpec(
          name: 'n',
          description: 'd',
          type: 'list',
          itemType: 'integer',
          format: 'date',
        ),
        throwsArgumentError,
      );
      expect(
        () => ParamSpec(
          name: 'n',
          description: 'd',
          type: 'list',
          itemType: 'object',
          properties: objectFields,
          format: 'date',
        ),
        throwsArgumentError,
      );
    });
  });
}
