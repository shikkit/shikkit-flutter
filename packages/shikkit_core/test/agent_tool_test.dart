import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

void main() {
  AgentTool sample({
    String name = 'get_status',
    Risk risk = Risk.read,
    bool requiresConfirmation = false,
  }) {
    return AgentTool(
      name: name,
      description: 'Look up a status',
      params: [ParamSpec.string('id', 'Identifier')],
      handler: (args, _) async => args['id'],
      risk: risk,
      requiresConfirmation: requiresConfirmation,
    );
  }

  group('needsConfirmation', () {
    test('is false for a read action', () {
      expect(sample().needsConfirmation, isFalse);
    });

    test('is true when requiresConfirmation is set', () {
      expect(sample(requiresConfirmation: true).needsConfirmation, isTrue);
    });

    test('is true for critical even when requiresConfirmation is false', () {
      expect(
        sample(
          risk: Risk.critical,
          requiresConfirmation: false,
        ).needsConfirmation,
        isTrue,
      );
    });

    test('is false for write when confirmation is not requested', () {
      expect(sample(risk: Risk.write).needsConfirmation, isFalse);
    });
  });

  group('name', () {
    test('accepts 1 to 64 letters, digits, and underscores', () {
      expect(sample(name: 'a').name, 'a');
      expect(sample(name: 'A1_b').name, 'A1_b');
      expect(sample(name: 'n' * 64).name, 'n' * 64);
    });

    test('rejects empty, long, and punctuation names', () {
      expect(() => sample(name: ''), throwsArgumentError);
      expect(() => sample(name: 'n' * 65), throwsArgumentError);
      expect(() => sample(name: 'get-status'), throwsArgumentError);
      expect(() => sample(name: 'get status'), throwsArgumentError);
    });
  });

  test('toToolDefinition returns a function tool schema', () {
    final tool = sample();
    expect(tool.toToolDefinition(), {
      'type': 'function',
      'function': {
        'name': 'get_status',
        'description': 'Look up a status',
        'parameters': {
          'type': 'object',
          'properties': {
            'id': {'type': 'string', 'description': 'Identifier'},
          },
          'required': ['id'],
          'additionalProperties': false,
        },
      },
    });
  });

  group('AgentToolRegistry', () {
    test('rejects a duplicate name', () {
      final registry = AgentToolRegistry();
      registry.add(sample());
      expect(() => registry.add(sample()), throwsArgumentError);
    });

    test('addAll rejects a duplicate inside the batch', () {
      final registry = AgentToolRegistry();
      expect(
        () => registry.addAll([sample(name: 'alpha'), sample(name: 'alpha')]),
        throwsArgumentError,
      );
      expect(registry['alpha'], isNotNull);
      expect(registry.tools, hasLength(1));
    });
  });

  group('resultView and availableWhen', () {
    test('default to null', () {
      final tool = sample();
      expect(tool.resultView, isNull);
      expect(tool.availableWhen, isNull);
    });

    test('toToolDefinition ignores the new fields', () {
      final plain = sample();
      final decorated = AgentTool(
        name: plain.name,
        description: plain.description,
        params: plain.params,
        handler: plain.handler,
        risk: plain.risk,
        requiresConfirmation: plain.requiresConfirmation,
        resultView: const ResultView(fields: ['id'], maxItems: 2),
        availableWhen: () => false,
      );
      expect(decorated.toToolDefinition(), plain.toToolDefinition());
    });
  });

  group('copyWith', () {
    Object? mapper(Object? result) => result;

    test('keeps every other field, including derived needsConfirmation', () {
      final tool = sample(risk: Risk.critical, requiresConfirmation: false);
      final copied = tool.copyWith();
      expect(copied, isNot(same(tool)));
      expect(copied.name, tool.name);
      expect(copied.description, tool.description);
      expect(copied.params, tool.params);
      expect(copied.handler, same(tool.handler));
      expect(copied.risk, tool.risk);
      expect(copied.requiresConfirmation, tool.requiresConfirmation);
      expect(copied.needsConfirmation, isTrue);
      expect(copied.resultMapper, tool.resultMapper);
      expect(copied.resultView, tool.resultView);
      expect(copied.availableWhen, tool.availableWhen);
    });

    test('copyWith(availableWhen:) replaces only that field', () {
      bool available() => true;
      final tool = sample().copyWith(resultMapper: mapper);
      final copied = tool.copyWith(availableWhen: available);
      expect(copied.availableWhen, same(available));
      expect(copied.resultMapper, same(mapper));
      expect(copied.resultView, isNull);
      expect(copied.name, tool.name);
      expect(copied.handler, same(tool.handler));
      expect(copied.risk, tool.risk);
      expect(copied.requiresConfirmation, tool.requiresConfirmation);
      expect(copied.needsConfirmation, tool.needsConfirmation);
    });

    test('copyWith(resultView:) replaces only that field', () {
      const view = ResultView(maxChars: 40);
      final tool = sample().copyWith(resultMapper: mapper);
      final copied = tool.copyWith(resultView: view);
      expect(copied.resultView, same(view));
      expect(copied.resultMapper, same(mapper));
      expect(copied.availableWhen, isNull);
      expect(copied.name, tool.name);
      expect(copied.handler, same(tool.handler));
      expect(copied.needsConfirmation, tool.needsConfirmation);
    });

    test('copyWith(resultMapper:) replaces only that field', () {
      const view = ResultView(fields: ['id']);
      bool available() => false;
      final tool = sample(
        risk: Risk.write,
        requiresConfirmation: true,
      ).copyWith(resultView: view, availableWhen: available);
      final copied = tool.copyWith(resultMapper: mapper);
      expect(copied.resultMapper, same(mapper));
      expect(copied.resultView, same(view));
      expect(copied.availableWhen, same(available));
      expect(copied.requiresConfirmation, isTrue);
      expect(copied.risk, Risk.write);
      expect(copied.needsConfirmation, isTrue);
      expect(copied.handler, same(tool.handler));
    });
  });
}
