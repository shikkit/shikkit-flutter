import 'package:shikkit_generator/shikkit_generator.dart';
import 'package:build/build.dart';
import 'package:build_test/build_test.dart';
import 'package:test/test.dart';

import 'harness.dart';

const _unsupported =
    "shikkit: parameter 'p' of 'fn' has unsupported type 'DateTime'. "
    'Supported: String, int, double, num, bool, enums, and List of those '
    '(optionally nullable).';

void main() {
  test('unsupported parameter type', () async {
    final result = await _fail(
      'bad_type.dart',
      actionSource('''
@AgentAction(description: 'Schedule an item')
Future<String> fn(@Param('When') DateTime p) async => p.toString();
'''),
    );
    _expectMessage(result, _unsupported);
    expect(result.errors.single, contains('DateTime p'));
  });

  test('empty description', () async {
    final result = await _fail(
      'empty_description.dart',
      actionSource('''
@AgentAction(description: '')
Future<String> fn(@Param('Item id') String id) async => id;
'''),
    );
    _expectMessage(result, "shikkit: 'fn' needs a non-empty description.");
  });

  test('duplicate action name', () async {
    final result = await _fail(
      'duplicate_name.dart',
      actionSource('''
@AgentAction(description: 'First action', name: 'x')
Future<String> first(@Param('Item id') String id) async => id;

@AgentAction(description: 'Second action', name: 'x')
Future<String> second(@Param('Item id') String id) async => id;
'''),
    );
    _expectMessage(result, "shikkit: duplicate action name 'x'.");
  });

  test('annotated method is rejected', () async {
    final result = await _fail(
      'method_action.dart',
      actionSource('''
class ItemApi {
  @AgentAction(description: 'Hidden action')
  Future<String> hidden(@Param('Item id') String id) async => id;
}
'''),
    );
    _expectMessage(
      result,
      'shikkit: only top-level functions can be actions in this version.',
    );
  });

  test('annotated local function is rejected', () async {
    final result = await _fail(
      'local_action.dart',
      actionSource('''
void host() {
  @AgentAction(description: 'Inner action')
  Future<String> inner(@Param('Item id') String id) async => id;
}
'''),
    );
    _expectMessage(
      result,
      'shikkit: only top-level functions can be actions in this version.',
    );
  });

  test('one failure writes no output and reports every failure', () async {
    final result = await _fail(
      'mixed.dart',
      actionSource('''
@AgentAction(description: 'Look up the status of an item')
Future<String> getItemStatus(@Param('Item id') String id) async => id;

@AgentAction(description: '')
Future<String> fn(@Param('When') DateTime p) async => p.toString();
'''),
    );
    expect(result.succeeded, isFalse);
    final messages = result.errors.map((error) => error.split('\n').first);
    expect(messages, contains("shikkit: 'fn' needs a non-empty description."));
    expect(messages, contains(_unsupported));
    expect(messages, hasLength(2));
  });

  test('empty resultView fields list', () async {
    final result = await _fail(
      'empty_fields.dart',
      actionSource('''
@AgentAction(
  description: 'Look up the status of an item',
  resultView: ResultView(fields: []),
)
Future<String> fn(@Param('Item id') String id) async => id;
'''),
    );
    _expectAnchored(
      result,
      "shikkit: resultView of 'fn' has an empty fields list.",
    );
  });

  test('resultView maxItems or maxChars below 1', () async {
    final result = await _fail(
      'small_view_limit.dart',
      actionSource('''
@AgentAction(
  description: 'Look up the status of an item',
  resultView: ResultView(maxItems: 0),
)
Future<String> fn(@Param('Item id') String id) async => id;
'''),
    );
    _expectAnchored(
      result,
      "shikkit: resultView of 'fn' needs maxItems/maxChars of at least 1.",
    );
  });

  test('non-constant resultView argument', () async {
    final result = await _fail(
      'non_constant_view.dart',
      actionSource('''
List<String> recordFields() => ['id'];

@AgentAction(
  description: 'Look up the status of an item',
  resultView: ResultView(fields: recordFields()),
)
Future<String> fn(@Param('Item id') String id) async => id;
'''),
    );
    _expectAnchored(
      result,
      "shikkit: resultView of 'fn' must be a constant expression.",
    );
  });

  test('every reported error message starts with shikkit:', () async {
    final result = await _fail(
      'prefix_probe.dart',
      actionSource('''
@AgentAction(description: 'Look up the status of an item')
Future<String> getItemStatus(@Param('Item id') String id) async => id;

@AgentAction(description: '')
Future<String> fn(@Param('When') DateTime p) async => p.toString();
'''),
    );
    expect(result.succeeded, isFalse);
    expect(result.errors, isNotEmpty);
    for (final error in result.errors) {
      expect(error.split('\n').first, startsWith('shikkit:'));
    }
  });

  test('critical with requiresConfirmation false is allowed', () async {
    final result = await testBuilder(
      shikKitBuilder(BuilderOptions.empty),
      {
        'shikkit_generator|lib/drop_item.dart': actionSource('''
@AgentAction(
  description: 'Drop an item',
  risk: Risk.critical,
  requiresConfirmation: false,
)
Future<String> dropItem(@Param('Item id') String id) async => id;
'''),
      },
      flattenOutput: true,
      readerWriter: await annotationsReader(),
    );
    expect(result.succeeded, isTrue, reason: result.errors.join('\n'));
    expect(result.errors, isEmpty);
    final actual = result.readerWriter.testing.readString(
      AssetId('shikkit_generator', 'lib/drop_item.shikkit.dart'),
    );
    expect(actual, contains('risk: Risk.critical'));
    expect(actual, isNot(contains('requiresConfirmation')));
    expect(actual, isNot(contains('shikkit:')));
  });
}

Future<TestBuilderResult> _fail(String fileName, String source) async {
  return testBuilder(
    shikKitBuilder(BuilderOptions.empty),
    {'shikkit_generator|lib/$fileName': source},
    outputs: const {},
    readerWriter: await annotationsReader(),
  );
}

void _expectMessage(TestBuilderResult result, String message) {
  expect(result.succeeded, isFalse);
  expect(result.errors, hasLength(1));
  expect(result.errors.single.split('\n').first, message);
}

void _expectAnchored(TestBuilderResult result, String message) {
  _expectMessage(result, message);
  expect(result.errors.single, contains('resultView:'));
}
