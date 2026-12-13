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
}
