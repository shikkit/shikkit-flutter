import 'package:shikkit_generator/shikkit_generator.dart';
import 'package:build/build.dart';
import 'package:build_test/build_test.dart';
import 'package:test/test.dart';

import 'harness.dart';

const _supportedClause =
    'Supported: String, int, double, num, bool, enums, and List of those '
    '(optionally nullable).';

const _unsupported =
    "shikkit: parameter 'p' of 'fn' has unsupported type 'Duration'. "
    'Supported: String, int, double, num, bool, enums, and List of those '
    '(optionally nullable).';

void main() {
  test('unsupported parameter type', () async {
    final result = await _fail(
      'bad_type.dart',
      actionSource('''
@AgentAction(description: 'Schedule an item')
Future<String> fn(@Param('For how long') Duration p) async => p.toString();
'''),
    );
    _expectMessage(result, _unsupported);
    expect(result.errors.single, contains('Duration p'));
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
Future<String> fn(@Param('For how long') Duration p) async => p.toString();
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
Future<String> fn(@Param('For how long') Duration p) async => p.toString();
'''),
    );
    expect(result.succeeded, isFalse);
    expect(result.errors, isNotEmpty);
    for (final error in result.errors) {
      expect(error.split('\n').first, startsWith('shikkit:'));
    }
  });

  test('record class is generic', () async {
    final result = await _fail(
      'record_generic.dart',
      actionSource('''
@ActionObject()
class Box<T> {
  const Box({@Param('Value') required this.value});

  final T value;
}

@AgentAction(description: 'Hold a box')
Future<String> fn(@Param('Box') Box p) async => 'x';
'''),
    );
    _expectMessage(
      result,
      "shikkit: parameter 'p' of 'fn' uses record class 'Box', which is "
      'generic.',
    );
  });

  test('record class is abstract', () async {
    final result = await _fail(
      'record_abstract.dart',
      actionSource('''
@ActionObject()
abstract class Line {
  const Line({@Param('Label') required this.label});

  final String label;
}

@AgentAction(description: 'Hold a line')
Future<String> fn(@Param('Line') Line p) async => 'x';
'''),
    );
    _expectMessage(
      result,
      "shikkit: parameter 'p' of 'fn' uses record class 'Line', which is "
      'abstract.',
    );
  });

  test('record class is private', () async {
    final result = await _fail(
      'record_private.dart',
      actionSource('''
@ActionObject()
class _Line {
  const _Line({@Param('Label') required this.label});

  final String label;
}

@AgentAction(description: 'Hold a line')
Future<String> fn(@Param('Line') _Line p) async => p.label;
'''),
    );
    _expectMessage(
      result,
      "shikkit: parameter 'p' of 'fn' uses record class '_Line', which is "
      'private.',
    );
  });

  test('record field enum is private', () async {
    final result = await _fail(
      'record_enum_private.dart',
      actionSource('''
enum _Priority { low, high }

@ActionObject()
class Task {
  const Task({@Param('Priority') required this.priority});

  final _Priority priority;
}

@AgentAction(description: 'Hold a task')
Future<String> fn(@Param('Task') Task p) async => 'x';
'''),
    );
    _expectMessage(
      result,
      "shikkit: parameter 'p' of 'fn' at 'p.priority' uses enum '_Priority', "
      'which is private.',
    );
    expect(result.errors.single, contains('enum _Priority'));
  });

  test('record field list of a private enum', () async {
    final result = await _fail(
      'record_enum_list_private.dart',
      actionSource('''
enum _Priority { low, high }

@ActionObject()
class Task {
  const Task({@Param('Priorities') required this.priorities});

  final List<_Priority> priorities;
}

@AgentAction(description: 'Hold a task')
Future<String> fn(@Param('Task') Task p) async => 'x';
'''),
    );
    _expectMessage(
      result,
      "shikkit: parameter 'p' of 'fn' at 'p.priorities' uses enum "
      "'_Priority', which is private.",
    );
  });

  test('record field default of a private enum', () async {
    final result = await _fail(
      'record_enum_default_private.dart',
      actionSource('''
enum _Priority { low, high }

@ActionObject()
class Task {
  const Task({@Param('Priority') this.priority = _Priority.low});

  final _Priority priority;
}

@AgentAction(description: 'Hold a task')
Future<String> fn(@Param('Task') Task p) async => 'x';
'''),
    );
    _expectMessage(
      result,
      "shikkit: parameter 'p' of 'fn' at 'p.priority' uses enum '_Priority', "
      'which is private.',
    );
  });

  test('top-level private enum parameter', () async {
    final result = await _fail(
      'enum_private.dart',
      actionSource('''
enum _Priority { low, high }

@AgentAction(description: 'Pick a priority')
Future<String> fn(@Param('Priority') _Priority p) async => 'x';
'''),
    );
    _expectMessage(
      result,
      "shikkit: parameter 'p' of 'fn' uses enum '_Priority', which is "
      'private.',
    );
  });

  test('record class has no unnamed generative constructor', () async {
    final result = await _fail(
      'record_named_ctor.dart',
      actionSource('''
@ActionObject()
class Line {
  const Line.named({@Param('Label') required this.label});

  final String label;
}

@AgentAction(description: 'Hold a line')
Future<String> fn(@Param('Line') Line p) async => 'x';
'''),
    );
    _expectMessage(
      result,
      "shikkit: parameter 'p' of 'fn' uses record class 'Line', which has no "
      'unnamed generative constructor.',
    );
  });

  test('record class has no fields', () async {
    final result = await _fail(
      'record_no_fields.dart',
      actionSource('''
@ActionObject()
class Line {
  const Line();
}

@AgentAction(description: 'Hold a line')
Future<String> fn(@Param('Line') Line p) async => 'x';
'''),
    );
    _expectMessage(
      result,
      "shikkit: parameter 'p' of 'fn' uses record class 'Line', which has no "
      'fields.',
    );
  });

  test('record type directly contains itself', () async {
    final result = await _fail(
      'record_cycle_direct.dart',
      actionSource('''
@ActionObject()
class Node {
  const Node({@Param('Child') required this.child});

  final Node child;
}

@AgentAction(description: 'Hold a node')
Future<String> fn(@Param('Root') Node p) async => 'x';
'''),
    );
    _expectMessage(
      result,
      "shikkit: parameter 'p' of 'fn' at 'p.child' has a record type 'Node' "
      'that contains itself.',
    );
  });

  test('record type contains itself through a second class', () async {
    final result = await _fail(
      'record_cycle_pair.dart',
      actionSource('''
@ActionObject()
class First {
  const First({@Param('Second') required this.second});

  final Second second;
}

@ActionObject()
class Second {
  const Second({@Param('First') required this.first});

  final First first;
}

@AgentAction(description: 'Hold a pair')
Future<String> fn(@Param('Start') First p) async => 'x';
'''),
    );
    _expectMessage(
      result,
      "shikkit: parameter 'p' of 'fn' at 'p.second.first' has a record type "
      "'First' that contains itself.",
    );
  });

  test('records nest more than three levels deep', () async {
    final result = await _fail(
      'record_too_deep.dart',
      actionSource('''
@ActionObject()
class L1 {
  const L1({@Param('Level two') required this.two});

  final L2 two;
}

@ActionObject()
class L2 {
  const L2({@Param('Level three') required this.three});

  final L3 three;
}

@ActionObject()
class L3 {
  const L3({@Param('Level four') required this.four});

  final L4 four;
}

@ActionObject()
class L4 {
  const L4({@Param('Name') required this.name});

  final String name;
}

@AgentAction(description: 'Go deep')
Future<String> fn(@Param('Deep') L1 p) async => 'x';
'''),
    );
    _expectMessage(
      result,
      "shikkit: parameter 'p' of 'fn' nests records more than 3 levels deep.",
    );
  });

  test('format on an int parameter', () async {
    final result = await _fail(
      'format_int.dart',
      actionSource('''
@AgentAction(description: 'Count items')
Future<String> fn({@Param('Count', format: ParamFormat.date) int p}) async =>
    'x';
'''),
    );
    _expectMessage(
      result,
      "shikkit: parameter 'p' of 'fn' has a format on unsupported type 'int'. "
      'A format applies to String, DateTime, or a list of either.',
    );
  });

  test('format on an enum parameter', () async {
    final result = await _fail(
      'format_enum.dart',
      actionSource('''
enum Kind { a, b }

@AgentAction(description: 'Pick a kind')
Future<String> fn(@Param('Kind', format: ParamFormat.date) Kind p) async =>
    'x';
'''),
    );
    _expectMessage(
      result,
      "shikkit: parameter 'p' of 'fn' has a format on unsupported type "
      "'Kind'. A format applies to String, DateTime, or a list of either.",
    );
  });

  test('format on a record parameter', () async {
    final result = await _fail(
      'format_record.dart',
      actionSource('''
@ActionObject()
class Line {
  const Line({@Param('Label') required this.label});

  final String label;
}

@AgentAction(description: 'Hold a line')
Future<String> fn(@Param('Line', format: ParamFormat.date) Line p) async =>
    'x';
'''),
    );
    _expectMessage(
      result,
      "shikkit: parameter 'p' of 'fn' has a format on unsupported type "
      "'Line'. A format applies to String, DateTime, or a list of either.",
    );
  });

  test('format on an ActionContext parameter', () async {
    final result = await _fail(
      'format_context.dart',
      actionSource('''
@AgentAction(description: 'Hold a context')
Future<String> fn(@Param('Ctx', format: ParamFormat.date) ActionContext p) async =>
    'x';
'''),
    );
    _expectMessage(
      result,
      "shikkit: parameter 'p' of 'fn' has a format on unsupported type "
      "'ActionContext'. A format applies to String, DateTime, or a list of "
      'either.',
    );
  });

  test('record field default that is a const object', () async {
    final result = await _fail(
      'record_const_default.dart',
      actionSource('''
@ActionObject()
class Tag {
  const Tag({@Param('Label') required this.label});

  final String label;
}

@ActionObject()
class Order {
  const Order({@Param('Fallback') this.fallback = const Tag('x')});

  final Tag? fallback;
}

@AgentAction(description: 'Hold an order')
Future<String> fn(@Param('Order') Order p) async => 'x';
'''),
    );
    _expectMessage(
      result,
      "shikkit: parameter 'p' of 'fn' at 'p.fallback' has a default value "
      'that cannot be generated.',
    );
  });

  test('record default from a prefixed class that is not null', () async {
    final result = await testBuilder(
      shikKitBuilder(BuilderOptions.empty),
      {
        'shikkit_generator|lib/prefixed_models.dart': actionSource('''
@ActionObject()
class Remote {
  const Remote({@Param('Code') required this.code});

  final String code;
}
'''),
        'shikkit_generator|lib/prefixed_defaults.dart': actionSource('''
import 'prefixed_models.dart';

@AgentAction(description: 'Use a default record')
Future<String> fn({@Param('Remote') Remote? p = const Remote(code: 'x')}) async =>
    p?.code ?? 'none';
'''),
      },
      outputs: const {},
      readerWriter: await annotationsReader(),
    );
    _expectMessage(
      result,
      "shikkit: parameter 'p' of 'fn' has a default value that cannot be "
      'generated.',
    );
  });

  test('record list default from a prefixed class that is not null', () async {
    final result = await testBuilder(
      shikKitBuilder(BuilderOptions.empty),
      {
        'shikkit_generator|lib/prefixed_list_models.dart': actionSource('''
@ActionObject()
class Remote {
  const Remote({@Param('Code') required this.code});

  final String code;
}
'''),
        'shikkit_generator|lib/prefixed_list_defaults.dart': actionSource('''
import 'prefixed_list_models.dart';

@AgentAction(description: 'Use a default record list')
Future<String> fn({
  @Param('Remotes') List<Remote>? p = const [Remote(code: 'x')],
}) async => p?.first.code ?? 'none';
'''),
      },
      outputs: const {},
      readerWriter: await annotationsReader(),
    );
    _expectMessage(
      result,
      "shikkit: parameter 'p' of 'fn' has a default value that cannot be "
      'generated.',
    );
  });

  test('imported-only enum default is refused', () async {
    final result = await testBuilder(
      shikKitBuilder(BuilderOptions.empty),
      {
        'shikkit_generator|lib/enum_default_models.dart': actionSource('''
enum Mode { a, b }
'''),
        'shikkit_generator|lib/enum_default.dart': actionSource('''
import 'enum_default_models.dart';

@AgentAction(description: 'Pick a mode')
Future<String> fn({@Param('Mode') Mode p = Mode.a}) async => p.name;
'''),
      },
      outputs: const {},
      readerWriter: await annotationsReader(),
    );
    _expectMessage(
      result,
      "shikkit: parameter 'p' of 'fn' has a default value that cannot be "
      'generated.',
    );
  });

  test('imported-only enum list default is refused', () async {
    final result = await testBuilder(
      shikKitBuilder(BuilderOptions.empty),
      {
        'shikkit_generator|lib/enum_list_default_models.dart': actionSource('''
enum Mode { a, b }
'''),
        'shikkit_generator|lib/enum_list_default.dart': actionSource('''
import 'enum_list_default_models.dart';

@AgentAction(description: 'Pick modes')
Future<String> fn({
  @Param('Modes') List<Mode> p = const [Mode.a],
}) async => p.first.name;
'''),
      },
      outputs: const {},
      readerWriter: await annotationsReader(),
    );
    _expectMessage(
      result,
      "shikkit: parameter 'p' of 'fn' has a default value that cannot be "
      'generated.',
    );
  });

  test('null default on a nullable imported-only enum is allowed', () async {
    final result = await testBuilder(
      shikKitBuilder(BuilderOptions.empty),
      {
        'shikkit_generator|lib/enum_null_default_models.dart': actionSource('''
enum Mode { a, b }
'''),
        'shikkit_generator|lib/enum_null_default.dart': actionSource('''
import 'enum_null_default_models.dart';

@AgentAction(description: 'Pick a mode')
Future<String> fn({@Param('Mode') Mode? p = null}) async => p?.name ?? 'none';
'''),
      },
      flattenOutput: true,
      readerWriter: await annotationsReader(),
    );
    expect(result.succeeded, isTrue, reason: result.errors.join('\n'));
    expect(result.errors, isEmpty);
  });

  test('default on an enum declared in the action file is allowed', () async {
    final result = await testBuilder(
      shikKitBuilder(BuilderOptions.empty),
      {
        'shikkit_generator|lib/local_enum_default.dart': actionSource('''
enum Kind { a, b }

@AgentAction(description: 'Pick a kind')
Future<String> fn({@Param('Kind') Kind p = Kind.a}) async => p.name;
'''),
      },
      flattenOutput: true,
      readerWriter: await annotationsReader(),
    );
    expect(result.succeeded, isTrue, reason: result.errors.join('\n'));
    expect(result.errors, isEmpty);
    final actual = result.readerWriter.testing.readString(
      AssetId('shikkit_generator', 'lib/local_enum_default.shikkit.dart'),
    );
    expect(actual, contains('Kind.values.byName'));
    expect(actual, isNot(contains('as record')));
  });

  test('default on a re-exported enum is allowed', () async {
    final result = await testBuilder(
      shikKitBuilder(BuilderOptions.empty),
      {
        'shikkit_generator|lib/exported_enum_models.dart': actionSource('''
enum Mode { a, b }
'''),
        'shikkit_generator|lib/exported_enum_default.dart': actionSource('''
import 'exported_enum_models.dart';
export 'exported_enum_models.dart';

@AgentAction(description: 'Pick a mode')
Future<String> fn({@Param('Mode') Mode p = Mode.a}) async => p.name;
'''),
      },
      flattenOutput: true,
      readerWriter: await annotationsReader(),
    );
    expect(result.succeeded, isTrue, reason: result.errors.join('\n'));
    expect(result.errors, isEmpty);
    final actual = result.readerWriter.testing.readString(
      AssetId('shikkit_generator', 'lib/exported_enum_default.shikkit.dart'),
    );
    expect(actual, contains('Mode.values.byName'));
    expect(actual, isNot(contains('as record')));
  });

  test('enum outside the lib folder of a kit package is imported', () async {
    final result = await testBuilder(
      shikKitBuilder(BuilderOptions.empty),
      {
        'shikkit_core|test/outside_lib_models.dart': actionSource('''
enum Mode { a, b }
'''),
        'shikkit_core|test/outside_lib.dart': actionSource('''
import 'outside_lib_models.dart';

@AgentAction(description: 'Pick a mode')
Future<String> fn({@Param('Mode') required Mode p}) async => p.name;
'''),
      },
      flattenOutput: true,
      readerWriter: await annotationsReader(),
    );
    expect(result.succeeded, isTrue, reason: result.errors.join('\n'));
    final actual = result.readerWriter.testing.readString(
      AssetId('shikkit_core', 'test/outside_lib.shikkit.dart'),
    );
    expect(actual, contains('_record0.Mode.values.byName'));
  });

  test(
    'default on the kit enum Risk is written through the kit prefix',
    () async {
      final result = await testBuilder(
        shikKitBuilder(BuilderOptions.empty),
        {
          'shikkit_generator|lib/kit_enum_default.dart': actionSource('''
@AgentAction(description: 'Pick a risk')
Future<String> fn({@Param('Risk') Risk p = Risk.read}) async => p.name;
'''),
        },
        flattenOutput: true,
        readerWriter: await annotationsReader(),
      );
      expect(result.succeeded, isTrue, reason: result.errors.join('\n'));
      expect(result.errors, isEmpty);
      final actual = result.readerWriter.testing.readString(
        AssetId('shikkit_generator', 'lib/kit_enum_default.shikkit.dart'),
      );
      expect(actual, contains('_annotations.Risk.values.byName'));
      // The default renders from the constant, not the bare source text.
      expect(actual, contains(': (_annotations.Risk.read)'));
      expect(actual, isNot(contains(': (Risk.read)')));
      expect(actual, isNot(contains('as _record0')));
    },
  );

  test(
    'record-field default on an enum from another file is allowed',
    () async {
      final result = await testBuilder(
        shikKitBuilder(BuilderOptions.empty),
        {
          'shikkit_generator|lib/field_enum_models.dart': actionSource('''
enum Mode { a, b }

@ActionObject()
class Settings {
  const Settings({@Param('Mode') this.mode = Mode.a});

  final Mode mode;
}
'''),
          'shikkit_generator|lib/field_enum_default.dart': actionSource('''
import 'field_enum_models.dart';

@AgentAction(description: 'Read settings')
Future<String> fn({@Param('Settings') required Settings p}) async =>
    p.mode.name;
'''),
        },
        flattenOutput: true,
        readerWriter: await annotationsReader(),
      );
      expect(result.succeeded, isTrue, reason: result.errors.join('\n'));
      expect(result.errors, isEmpty);
    },
  );

  test('unsupported record field types', () async {
    final result = await _fail(
      'record_bad_fields.dart',
      actionSource('''
class Plain {
  const Plain();
}

@ActionObject()
class Holder {
  const Holder({@Param('Holder') required this.holder});

  final Plain holder;
}

@ActionObject()
class Grid {
  const Grid({@Param('Matrix') required this.matrix});

  final List<List<String>> matrix;
}

@ActionObject()
class CtxBox {
  const CtxBox({@Param('Context') required this.context});

  final ActionContext context;
}

@AgentAction(description: 'Hold things')
Future<String> fn({
  @Param('Holder') required Holder order,
  @Param('Grid') required Grid grid,
  @Param('Ctx box') required CtxBox ctxBox,
}) async => 'x';
'''),
    );
    expect(result.succeeded, isFalse);
    final messages = result.errors.map((error) => error.split('\n').first);
    expect(
      messages,
      contains(
        "shikkit: parameter 'order' of 'fn' at 'order.holder' has "
        "unsupported type 'Plain'. $_supportedClause",
      ),
    );
    expect(
      messages,
      contains(
        "shikkit: parameter 'grid' of 'fn' at 'grid.matrix' has unsupported "
        "type 'List<List<String>>'. $_supportedClause",
      ),
    );
    expect(
      messages,
      contains(
        "shikkit: parameter 'ctxBox' of 'fn' at 'ctxBox.context' has "
        "unsupported type 'ActionContext'. $_supportedClause",
      ),
    );
    expect(messages, hasLength(3));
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
    expect(actual, contains('risk: _annotations.Risk.critical'));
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
