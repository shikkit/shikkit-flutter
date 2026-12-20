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
          "    risk: _annotations.Risk.read,\n"
          "    confirmationText: 'Send it now.',\n",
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

  test(
    'an enum named like a kit type stays bare beside prefixed imports',
    () async {
      final result = await _build(
        'name_clash.dart',
        actionSource('''
enum MessageRole { buyer, seller }

@AgentAction(description: 'Send a chat message')
Future<String> sendMessage(@Param('Role') MessageRole role) async =>
    role.name;

@AgentAction(description: 'Send chat messages')
Future<int> sendMessages(@Param('Roles') List<MessageRole> roles) async =>
    roles.length;
'''),
        flattenOutput: true,
      );
      expect(result.succeeded, isTrue, reason: result.errors.join('\n'));
      final actual = result.readerWriter.testing.readString(
        AssetId('shikkit_generator', 'lib/name_clash.shikkit.dart'),
      );
      expect(
        actual,
        allOf(
          contains(
            "import 'package:shikkit_annotations/shikkit_annotations.dart'"
            ' as _annotations;',
          ),
          contains("import 'package:shikkit_core/shikkit_core.dart' as _core;"),
          contains('MessageRole.values.byName'),
          isNot(contains('_core.MessageRole')),
          isNot(contains('_annotations.MessageRole')),
        ),
      );
    },
  );

  test('a class named AgentTool does not break the tools list', () async {
    final actual = await _emit('name_clash_agent_tool.dart', '''
class AgentTool {}

@AgentAction(description: 'Ping beside a clashing tool class')
Future<String> pingAgentTool(@Param('Token') String token) async => token;
''');
    expect(actual, contains('final List<_core.AgentTool>'));
    expect(actual, contains('_core.AgentTool('));
    _expectNoBareKitName(actual);
  });

  test('a class named ParamSpec does not break the tools list', () async {
    final actual = await _emit('name_clash_param_spec.dart', '''
class ParamSpec {}

@AgentAction(description: 'Ping beside a clashing spec class')
Future<String> pingParamSpec(@Param('Token') String token) async => token;
''');
    expect(actual, contains('final List<_core.AgentTool>'));
    expect(actual, contains('_core.ParamSpec.string('));
    _expectNoBareKitName(actual);
  });

  test('a class named Risk does not break the tools list', () async {
    final actual = await _emit('name_clash_risk.dart', '''
class Risk {}

@AgentAction(description: 'Ping beside a clashing risk class')
Future<String> pingRisk(@Param('Token') String token) async => token;
''');
    expect(actual, contains('final List<_core.AgentTool>'));
    expect(actual, contains('risk: _annotations.Risk.read'));
    _expectNoBareKitName(actual);
  });

  test(
    'a re-exported class named AgentTool keeps the prefixed output',
    () async {
      final result = await testBuilder(
        shikKitBuilder(BuilderOptions.empty),
        {
          'shikkit_generator|lib/other_tool.dart': 'class AgentTool {}\n',
          'shikkit_generator|lib/name_clash_reexport.dart': actionSource('''
export 'other_tool.dart';

@AgentAction(description: 'Ping beside a re-exported tool class')
Future<String> pingReexport(@Param('Token') String token) async => token;
'''),
        },
        flattenOutput: true,
        readerWriter: await annotationsReader(),
      );
      expect(result.succeeded, isTrue, reason: result.errors.join('\n'));
      final actual = result.readerWriter.testing.readString(
        AssetId('shikkit_generator', 'lib/name_clash_reexport.shikkit.dart'),
      );
      expect(actual, contains('final List<_core.AgentTool>'));
      expect(actual, contains('_core.AgentTool('));
      _expectNoBareKitName(actual);
    },
  );

  test(
    'a kit enum re-exported by the action file is written through its prefix',
    () async {
      final actual = await _emit('name_clash_kit_risk.dart', '''
export 'package:shikkit_annotations/shikkit_annotations.dart' show Risk;

@AgentAction(description: 'Read a risk level beside a re-exported kit enum')
Future<String> readRiskLevel(@Param('Risk level') Risk risk) async =>
    risk.name;
''');
      expect(actual, contains('_annotations.Risk.values.byName'));
      expect(actual, isNot(contains('_record')));
      _expectNoBareKitName(actual);
    },
  );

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

  test('record parameter, list of records, nullable record', () async {
    await _expect(
      'record_param.dart',
      actionSource(r'''
@ActionObject()
class OrderLine {
  const OrderLine({
    @Param('Product id') required this.productId,
    @Param('Quantity') required this.quantity,
    @Param('Note') this.note,
  });

  final String productId;
  final int quantity;
  final String? note;
}

@AgentAction(description: 'Submit one order line', risk: Risk.write)
Future<String> submitLine(@Param('Order line') OrderLine line) async =>
    '${line.productId}:${line.quantity}';

@AgentAction(description: 'Create an order', risk: Risk.write)
Future<String> createOrder(@Param('Order lines') List<OrderLine> lines) async =>
    lines.length.toString();

@AgentAction(description: 'Attach an optional order line')
Future<String> attachLine({@Param('Order line') OrderLine? line}) async =>
    line?.productId ?? 'none';
'''),
    );
  });

  test(
    'a record class named like a kit type stays bare in decode helpers',
    () async {
      final actual = await _emit('name_clash_record.dart', '''
@ActionObject()
class Message {
  const Message({
    @Param('Body') required this.body,
  });

  final String body;
}

@AgentAction(description: 'Read a chat message record')
Future<String> readMessage(@Param('Message') Message message) async =>
    message.body;

@AgentAction(description: 'Read chat message records')
Future<int> readMessages(@Param('Messages') List<Message> messages) async =>
    messages.length;
''');
      expect(actual, contains('Message _decodeMessage(Object? value)'));
      expect(actual, isNot(contains('_core.Message')));
      expect(actual, isNot(contains('_annotations.Message')));
    },
  );

  test(
    'a record class named like a kit type from another file is prefixed',
    () async {
      final result = await testBuilder(
        shikKitBuilder(BuilderOptions.empty),
        {
          'shikkit_generator|lib/kit_named_models.dart': actionSource('''
@ActionObject()
class Message {
  const Message({
    @Param('Body') required this.body,
  });

  final String body;
}
'''),
          'shikkit_generator|lib/kit_named_actions.dart': actionSource('''
import 'kit_named_models.dart';

@AgentAction(description: 'Read a chat message record')
Future<String> readMessage(@Param('Message') Message message) async =>
    message.body;
'''),
        },
        flattenOutput: true,
        readerWriter: await annotationsReader(),
      );
      expect(result.succeeded, isTrue, reason: result.errors.join('\n'));
      final actual = result.readerWriter.testing.readString(
        AssetId('shikkit_generator', 'lib/kit_named_actions.shikkit.dart'),
      );
      // dart_style wraps the long import; assert the pieces it cannot reorder.
      expect(actual, contains('as _record0'));
      expect(actual, contains('show Message;'));
      expect(
        actual,
        contains('_record0.Message _decodeMessage(Object? value)'),
      );
      expect(actual, isNot(contains('_core.Message')));
      expect(actual, isNot(contains('_annotations.Message')));
    },
  );

  test('nested records, doubles, enums, defaults', () async {
    await _expect(
      'record_nested.dart',
      actionSource(r'''
enum Currency { egp, usd }

@ActionObject()
class Tag {
  const Tag({
    @Param('Tag label') required this.label,
    @Param('Tag weight') this.weight = 1.0,
  });

  final String label;
  final double weight;
}

@ActionObject()
class Shipment {
  const Shipment({
    @Param('Carrier') required this.carrier,
    @Param('Price') required this.price,
    @Param('Currency') required this.currency,
    @Param('Tracking tags') this.tags = const [],
    @Param('Extra note') this.note,
  });

  final String carrier;
  final double price;
  final Currency currency;
  final List<String> tags;
  final String? note;
}

@ActionObject()
class Delivery {
  const Delivery({
    @Param('Shipment') required this.shipment,
    @Param('Lines') required this.lines,
    @Param('Discount') this.discount = 0.5,
  });

  final Shipment shipment;
  final List<Tag> lines;
  final double discount;
}

@AgentAction(description: 'Schedule a delivery', risk: Risk.write)
Future<String> scheduleDelivery(@Param('Delivery') Delivery delivery) async =>
    delivery.shipment.carrier;

@AgentAction(description: 'Quote a shipment')
Future<String> quoteShipment({
  @Param('Prices') required List<double> prices,
  @Param('Currencies') required List<Currency> currencies,
}) async =>
    (prices.length + currencies.length).toString();
'''),
    );
  });

  test('date and date-time parameters on every shape', () async {
    await _expect(
      'date_params.dart',
      actionSource(r'''
@ActionObject()
class ScheduleSlot {
  const ScheduleSlot({
    @Param('Opens at') required this.opensAt,
    @Param('Closes at') this.closesAt,
    @Param('Plan date', format: ParamFormat.date) this.planDate,
    @Param('Reminder times') this.reminders,
  });

  final DateTime opensAt;
  final DateTime? closesAt;
  final String? planDate;
  final List<DateTime>? reminders;
}

@AgentAction(description: 'Check a coupon')
Future<String> checkCoupon({
  @Param('Valid from', format: ParamFormat.date) required String validFrom,
  @Param('Announced at', format: ParamFormat.dateTime) String? announcedAt,
}) async => validFrom;

@AgentAction(description: 'Schedule a pickup', risk: Risk.write)
Future<String> schedulePickup({
  @Param('Pickup time') required DateTime pickupAt,
  @Param('Return by', format: ParamFormat.date) required DateTime returnBy,
  @Param('Done when') DateTime? doneWhen,
  @Param('Alternate times') List<DateTime>? alternates,
}) async => pickupAt.toIso8601String();

@AgentAction(description: 'Collect blackout dates')
Future<String> collectBlackouts({
  @Param('Blackout dates', format: ParamFormat.date) required List<String> dates,
  @Param('Blackout times', format: ParamFormat.dateTime) List<String>? times,
}) async => dates.length.toString();
'''),
    );
  });

  test('a record class from another file gets a prefixed import', () async {
    final result = await testBuilder(
      shikKitBuilder(BuilderOptions.empty),
      {
        'shikkit_generator|lib/remote_models.dart': actionSource('''
enum RemoteKind { a, b }

@ActionObject()
class RemoteLine {
  const RemoteLine({
    @Param('Sku') required this.sku,
    @Param('Kind') this.kind = RemoteKind.a,
  });

  final String sku;
  final RemoteKind kind;
}
'''),
        'shikkit_generator|lib/remote_actions.dart': actionSource('''
import 'remote_models.dart';

@AgentAction(description: 'Submit a remote line', risk: Risk.write)
Future<String> submitRemoteLine(@Param('Remote line') RemoteLine line) async =>
    line.sku;
'''),
      },
      flattenOutput: true,
      readerWriter: await annotationsReader(),
    );
    expect(result.succeeded, isTrue, reason: result.errors.join('\n'));
    final actual = result.readerWriter.testing.readString(
      AssetId('shikkit_generator', 'lib/remote_actions.shikkit.dart'),
    );
    expect(
      actual,
      contains("import 'package:shikkit_generator/remote_models.dart'"),
    );
    // dart_style wraps the long import; assert the pieces it cannot reorder.
    expect(actual, contains('as _record0'));
    expect(actual, contains('show RemoteLine;'));
    expect(
      actual,
      contains('_record0.RemoteLine _decodeRemoteLine(Object? value)'),
    );
    // A record-field enum from another file is imported and prefixed too.
    expect(actual, contains('show RemoteKind;'));
    expect(
      actual,
      contains('_record1.RemoteKind.values.byName(map[\'kind\'] as String)'),
    );
    expect(actual, contains(': (_record1.RemoteKind.a)'));
  });

  test('a record class in a part file imports its library', () async {
    final readerWriter = await annotationsReader();
    readerWriter.testing.writeString(
      AssetId('shikkit_generator', 'lib/part_models.dart'),
      "import 'package:shikkit_annotations/shikkit_annotations.dart';\n"
      "part 'part_line.dart';\n",
    );
    readerWriter.testing.writeString(
      AssetId('shikkit_generator', 'lib/part_line.dart'),
      "part of 'part_models.dart';\n"
      '@ActionObject()\n'
      'class PartLine {\n'
      "  const PartLine({@Param('Id') required this.id});\n"
      '  final String id;\n'
      '}\n',
    );
    final result = await testBuilder(
      shikKitBuilder(BuilderOptions.empty),
      {
        'shikkit_generator|lib/part_actions.dart': actionSource('''
import 'part_models.dart';

@AgentAction(description: 'Submit one line')
Future<String> submitLine(@Param('Line') PartLine line) async => line.id;
'''),
      },
      generateFor: {'shikkit_generator|lib/part_actions.dart'},
      rootPackage: 'shikkit_generator',
      flattenOutput: true,
      readerWriter: readerWriter,
    );
    expect(result.succeeded, isTrue, reason: result.errors.join('\n'));
    final actual = result.readerWriter.testing.readString(
      AssetId('shikkit_generator', 'lib/part_actions.shikkit.dart'),
    );
    expect(actual, contains('package:shikkit_generator/part_models.dart'));
    expect(actual, isNot(contains('part_line.dart')));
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

  test('checked-in decimal reading fixture matches generator output', () async {
    await _expectFixture('reading_decimal_actions.dart');
  });

  test('checked-in enum reading fixture matches generator output', () async {
    await _expectFixture(
      'reading_enum_actions.dart',
      extraFiles: ['reading_enums.dart'],
    );
  });

  test('checked-in names reading fixture matches generator output', () async {
    await _expectFixture(
      'reading_names_actions.dart',
      extraFiles: ['reading_enums.dart'],
    );
  });

  test('checked-in name clash fixture matches generator output', () async {
    await _expectFixture('name_clash_actions.dart');
  });

  test(
    'checked-in agent tool clash fixture matches generator output',
    () async {
      await _expectFixture('name_clash_agent_tool_actions.dart');
    },
  );

  test(
    'checked-in param spec clash fixture matches generator output',
    () async {
      await _expectFixture('name_clash_param_spec_actions.dart');
    },
  );

  test('checked-in risk clash fixture matches generator output', () async {
    await _expectFixture('name_clash_risk_actions.dart');
  });

  test(
    'checked-in kit risk re-export fixture matches generator output',
    () async {
      await _expectFixture('name_clash_kit_risk_actions.dart');
    },
  );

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

/// Builds the checked-in fixture [actionsFile] (plus [extraFiles] it imports)
/// from `shikkit_core/test` and expects the output to equal the checked-in
/// `<stem>.shikkit.dart`. Inputs are placed under `test/`, so imports between
/// fixture files are generated as relative paths.
Future<void> _expectFixture(
  String actionsFile, {
  List<String> extraFiles = const [],
}) async {
  final inputs = <String, String>{
    for (final file in [actionsFile, ...extraFiles])
      'shikkit_generator|test/$file': _readRepoFile(
        'packages/shikkit_core/test/$file',
      ),
  };
  final result = await testBuilder(
    shikKitBuilder(BuilderOptions.empty),
    inputs,
    flattenOutput: true,
    readerWriter: await annotationsReader(),
  );
  expect(result.succeeded, isTrue, reason: result.errors.join('\n'));
  final stem = actionsFile.replaceFirst(RegExp(r'\.dart$'), '');
  final actual = result.readerWriter.testing.readString(
    AssetId('shikkit_generator', 'test/$stem.shikkit.dart'),
  );
  // Capture before reading the checked-in fixture, so a new fixture can be
  // captured while it does not exist yet.
  _capture('$stem.txt', actual);
  final checkedIn = _readRepoFile(
    'packages/shikkit_core/test/$stem.shikkit.dart',
  );
  final withoutNote = checkedIn.replaceFirst(
    '// Checked-in generator output for equivalence tests.\n',
    '',
  );
  expect(withoutNote, actual);
}

/// Writes generated output when [GOLDEN_CAPTURE_DIR] is set (parity runner).
void _capture(String name, String actual) {
  final dir = Platform.environment['GOLDEN_CAPTURE_DIR'];
  if (dir == null || dir.isEmpty) return;
  Directory(dir).createSync(recursive: true);
  File('$dir/$name').writeAsStringSync(actual);
}

/// A kit name not written through a kit import prefix. Every kit name the
/// generated library uses goes through `_core.` or `_annotations.`, so a bare
/// occurrence means a name the action file declares or re-exports leaked into
/// the output. `Risk.` and the constructors look for member and call forms,
/// not the word inside a description string.
final RegExp _bareKitName = RegExp(
  '(?<!_core\\.)(?<!_annotations\\.)'
  '\\b(AgentTool\\(|ParamSpec\\b|Risk\\.|ResultView\\()',
);

/// Fails on any line of [actual] that uses a kit name without a kit prefix.
void _expectNoBareKitName(String actual) {
  for (final line in actual.split('\n')) {
    expect(
      line,
      isNot(matches(_bareKitName)),
      reason: 'bare kit name in: $line',
    );
  }
}

/// Builds [body] as one action file and returns the generated library.
Future<String> _emit(String fileName, String body) async {
  final result = await _build(
    fileName,
    actionSource(body),
    flattenOutput: true,
  );
  expect(result.succeeded, isTrue, reason: result.errors.join('\n'));
  final output = fileName.replaceFirst(RegExp(r'\.dart$'), '.shikkit.dart');
  return result.readerWriter.testing.readString(
    AssetId('shikkit_generator', 'lib/$output'),
  );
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
