import 'dart:io';

import 'package:shikkit_generator/shikkit_generator.dart';
import 'package:build/build.dart';
import 'package:build_test/build_test.dart';
import 'package:test/test.dart';

import 'harness.dart';

void main() {
  test('read-only function', () async {
    await _expect(
      'read_only.dart',
      actionSource('''
@AgentAction(description: 'Look up the status of an item')
Future<String> getItemStatus(@Param('Item id') String id) async => id;
'''),
    );
  });

  test('critical action with confirmation', () async {
    await _expect(
      'critical_confirm.dart',
      actionSource('''
@AgentAction(
  description: 'Submit a request',
  risk: Risk.critical,
  requiresConfirmation: true,
)
Future<String> submitRequest(@Param('Request id') String id) async => id;
'''),
    );
  });

  test('confirmationText is emitted after requiresConfirmation', () async {
    await _expect(
      'confirmation_text.dart',
      actionSource('''
@AgentAction(
  description: 'Submit a request',
  risk: Risk.critical,
  requiresConfirmation: true,
  confirmationText: 'Place your order.',
)
Future<String> submitRequest(@Param('Request id') String id) async => id;
'''),
    );
  });

  test(
    'confirmationText on a read action emits after risk with no error',
    () async {
      final result = await _build(
        'confirmation_text_read.dart',
        actionSource('''
@AgentAction(
  description: 'Look up the status of an item',
  confirmationText: 'Send it now.',
)
Future<String> getItemStatus(@Param('Item id') String id) async => id;
'''),
        flattenOutput: true,
      );
      expect(result.succeeded, isTrue, reason: result.errors.join('\n'));
      expect(result.errors, isEmpty);
      final actual = result.readerWriter.testing.readString(
        AssetId('shikkit_generator', 'lib/confirmation_text_read.shikkit.dart'),
      );
      _capture('confirmation_text_read.txt', actual);
      expect(
        actual,
        contains(
          "    risk: Risk.read,\n    confirmationText: 'Send it now.',\n",
        ),
      );
      expect(actual, isNot(contains('requiresConfirmation')));
    },
  );

  test('confirmationText escapes like description', () async {
    await _expect(
      'confirmation_text_escaped.dart',
      actionSource(r'''
@AgentAction(
  description: 'Submit a request',
  risk: Risk.critical,
  requiresConfirmation: true,
  confirmationText: 'Don\'t pay \$5 \\ ادفع',
)
Future<String> submitRequest(@Param('Request id') String id) async => id;
'''),
    );
  });

  test('critical action implies confirmation when the flag is false', () async {
    await _expect(
      'critical_implied.dart',
      actionSource('''
@AgentAction(
  description: 'Drop an item',
  risk: Risk.critical,
  requiresConfirmation: false,
)
Future<String> dropItem(@Param('Item id') String id) async => id;
'''),
    );
  });

  test('optional and nullable parameters', () async {
    await _expect(
      'optional_params.dart',
      actionSource(r'''
@AgentAction(description: 'Update an item note', risk: Risk.write)
Future<String> updateItemNote(
  @Param('Item id') String id, {
  @Param('Optional note') String? note,
  @Param('Priority') int priority = 1,
}) async => id;

@AgentAction(description: 'Record a measurement')
Future<String> recordMeasurement({
  @Param('Ratio') required double ratio,
  @Param('Amount') required num amount,
  @Param('Flag') required bool flag,
}) async => '$ratio';
'''),
    );
  });

  test('enum parameter and list of enums', () async {
    await _expect(
      'enum_param.dart',
      actionSource('''
enum ItemState { open, closed }

@AgentAction(description: 'Filter items by state')
Future<String> filterItems(@Param('Item state') ItemState state) async =>
    state.name;

@AgentAction(description: 'Filter items by states')
Future<int> filterByStates(
  @Param('Item states') List<ItemState> states,
) async => states.length;
'''),
    );
  });

  test('list of strings', () async {
    await _expect(
      'list_param.dart',
      actionSource('''
@AgentAction(description: 'Tag an item')
Future<String> tagItem(@Param('Labels') List<String> labels) async =>
    labels.join(',');
'''),
    );
  });

  test('ActionContext is omitted from params', () async {
    await _expect(
      'action_context.dart',
      actionSource('''
@AgentAction(description: 'Submit a request', risk: Risk.write)
Future<String> submitRequest(
  @Param('Request id') String id,
  ActionContext ctx,
) async => ctx.idempotencyKey;
'''),
    );
  });

  test('resultMapper tear-off', () async {
    await _expect(
      'result_mapper.dart',
      actionSource('''
Object? shrinkItem(Object? result) => result;

@AgentAction(
  description: 'Look up the status of an item',
  resultMapper: shrinkItem,
)
Future<String> getItemStatus(@Param('Item id') String id) async => id;
'''),
    );
  });

  test('resultView with every argument', () async {
    await _expect(
      'result_view.dart',
      actionSource('''
@AgentAction(
  description: 'Look up matching records',
  resultView: ResultView(
    fields: ['id', 'name', 'label'],
    maxItems: 5,
    itemsKey: 'items',
    maxChars: 400,
  ),
)
Future<Map<String, Object?>> lookupRecords(
  @Param('Query') String query,
) async => {'query': query};
'''),
    );
  });

  test('resultView with only maxItems', () async {
    await _expect(
      'result_view_partial.dart',
      actionSource('''
@AgentAction(
  description: 'Look up matching records',
  resultView: ResultView(maxItems: 5),
)
Future<String> lookupRecords(@Param('Query') String query) async => query;
'''),
    );
  });

  test(
    'resultView is emitted after resultMapper and before the handler',
    () async {
      await _expect(
        'result_view_with_mapper.dart',
        actionSource('''
Object? shrinkRecord(Object? result) => result;

@AgentAction(
  description: 'Submit a request',
  risk: Risk.critical,
  requiresConfirmation: true,
  resultMapper: shrinkRecord,
  resultView: ResultView(
    maxChars: 80,
    itemsKey: 'items',
    maxItems: 2,
    fields: ['id'],
  ),
)
Future<String> submitRequest(@Param('Request id') String id) async => id;
'''),
      );
    },
  );

  test('custom name override', () async {
    await _expect(
      'custom_name.dart',
      actionSource('''
@AgentAction(
  description: 'Look up the status of an item',
  name: 'get_item_status',
)
Future<String> getItemStatus(@Param('Item id') String id) async => id;
'''),
    );
  });

  test('checked-in equivalence fixture matches generator output', () async {
    final source = _readRepoFile(
      'packages/shikkit_core/test/equivalence_actions.dart',
    );
    final checkedIn = _readRepoFile(
      'packages/shikkit_core/test/equivalence_actions.shikkit.dart',
    );
    final result = await _build(
      'equivalence_actions.dart',
      source,
      flattenOutput: true,
    );
    expect(result.succeeded, isTrue, reason: result.errors.join('\n'));
    final actual = result.readerWriter.testing.readString(
      AssetId('shikkit_generator', 'lib/equivalence_actions.shikkit.dart'),
    );
    final withoutNote = checkedIn.replaceFirst(
      '// Checked-in generator output for equivalence tests.\n',
      '',
    );
    _capture('equivalence_actions.txt', actual);
    expect(withoutNote, actual);
  });

  test('a library with no actions writes nothing', () async {
    final result = await _build('plain.dart', 'int value = 1;\n', outputs: {});
    expect(result.succeeded, isTrue);
    expect(result.errors, isEmpty);
  });
}

Future<void> _expect(String fileName, String source) async {
  final result = await _build(fileName, source, flattenOutput: true);
  expect(result.succeeded, isTrue, reason: result.errors.join('\n'));
  final output = fileName.replaceFirst(RegExp(r'\.dart$'), '.shikkit.dart');
  final actual = result.readerWriter.testing.readString(
    AssetId('shikkit_generator', 'lib/$output'),
  );
  final goldenName = output.replaceFirst('.shikkit.dart', '.txt');
  _capture(goldenName, actual);
  expect(actual, _golden(goldenName));
}

/// Writes generated output when [GOLDEN_CAPTURE_DIR] is set (parity runner).
void _capture(String name, String actual) {
  final dir = Platform.environment['GOLDEN_CAPTURE_DIR'];
  if (dir == null || dir.isEmpty) return;
  Directory(dir).createSync(recursive: true);
  File('$dir/$name').writeAsStringSync(actual);
}

String _golden(String name) => _readRepoFile('test/golden/$name');

String _readRepoFile(String relative) {
  final root = _repoRoot();
  for (final path in [
    '$root/$relative',
    '$root/packages/shikkit_generator/$relative',
    relative,
  ]) {
    final file = File(path);
    if (file.existsSync()) return file.readAsStringSync();
  }
  fail('Missing $relative');
}

/// Walks up from the current directory to the monorepo root.
///
/// `SHIKKIT_REPO_ROOT`, when set, is that root. The parity runner uses it
/// so a scratch copy outside the repo can still read committed goldens.
String _repoRoot() {
  final override = Platform.environment['SHIKKIT_REPO_ROOT'];
  if (override != null && override.isNotEmpty) return override;
  var dir = Directory.current;
  while (true) {
    if (File('${dir.path}/packages/shikkit_core/pubspec.yaml').existsSync()) {
      return dir.path;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) fail('repo root not found from ${dir.path}');
    dir = parent;
  }
}

Future<TestBuilderResult> _build(
  String fileName,
  String source, {
  Map<String, Object>? outputs,
  bool flattenOutput = false,
}) async {
  return testBuilder(
    shikKitBuilder(BuilderOptions.empty),
    {'shikkit_generator|lib/$fileName': source},
    outputs: outputs,
    flattenOutput: flattenOutput,
    readerWriter: await annotationsReader(),
  );
}
