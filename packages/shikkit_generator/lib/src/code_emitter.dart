import 'action_reader.dart';
import 'type_mapper.dart';

/// One parameter ready to emit.
class EmittedParam {
  /// Creates an emitted parameter.
  EmittedParam({
    required this.name,
    required this.description,
    required this.named,
    required this.required,
    required this.defaultValueCode,
    required this.type,
  });

  /// Parameter name.
  final String name;

  /// Description shown to the model.
  final String description;

  /// True when the argument is named.
  final bool named;

  /// True when the argument is required.
  final bool required;

  /// Source text of the default value, when there is one.
  final String? defaultValueCode;

  /// Mapped type.
  final TypeMapping type;
}

/// One action ready to emit.
class EmittedAction {
  /// Creates an emitted action.
  EmittedAction({
    required this.functionName,
    required this.toolName,
    required this.description,
    required this.risk,
    required this.requiresConfirmation,
    required this.confirmationText,
    required this.resultMapper,
    required this.resultView,
    required this.params,
  });

  /// Dart function the handler calls.
  final String functionName;

  /// Tool name.
  final String toolName;

  /// Description shown to the model.
  final String description;

  /// `read`, `write`, or `critical`.
  final String risk;

  /// Annotation flag.
  final bool requiresConfirmation;

  /// User-facing sentence, when the annotation sets one.
  final String? confirmationText;

  /// Tear-off passed to `resultMapper`, when set.
  final String? resultMapper;

  /// View passed to `resultView`, when set.
  final ParsedResultView? resultView;

  /// Parameters in source order, including [ActionContext] parameters.
  final List<EmittedParam> params;
}

/// Emits the body of a `<file>.shikkit.dart` library.
///
/// The builder adds the generated-code header and formats the result.
String emitLibrary({
  required String sourceImport,
  required String toolsName,
  required List<EmittedAction> actions,
}) {
  final buffer = StringBuffer()
    ..writeln("import 'package:shikkit_annotations/shikkit_annotations.dart';")
    ..writeln("import 'package:shikkit_core/shikkit_core.dart';")
    ..writeln()
    ..writeln("import '$sourceImport';")
    ..writeln()
    ..writeln('final List<AgentTool> $toolsName = [');
  for (final action in actions) {
    _writeAction(buffer, action);
  }
  buffer.writeln('];');
  return buffer.toString();
}

/// `actions.dart` → `actions`, `read_only.dart` → `readOnly`.
String camelCaseFileStem(String fileName) {
  final stem = fileName.endsWith('.dart')
      ? fileName.substring(0, fileName.length - '.dart'.length)
      : fileName;
  final parts = stem
      .split(RegExp(r'[^A-Za-z0-9]+'))
      .where((part) => part.isNotEmpty);
  final buffer = StringBuffer();
  var first = true;
  for (final part in parts) {
    if (first) {
      buffer
        ..write(part[0].toLowerCase())
        ..write(part.substring(1));
      first = false;
    } else {
      buffer
        ..write(part[0].toUpperCase())
        ..write(part.substring(1));
    }
  }
  final name = buffer.toString();
  return name.isEmpty ? 'library' : name;
}

void _writeAction(StringBuffer buffer, EmittedAction action) {
  buffer
    ..writeln('  AgentTool(')
    ..writeln('    name: ${_quote(action.toolName)},')
    ..writeln('    description: ${_quote(action.description)},')
    ..writeln('    params: [');
  for (final param in action.params) {
    if (param.type.isContext) continue;
    buffer.writeln('      ${_paramSpec(param)},');
  }
  buffer
    ..writeln('    ],')
    ..writeln('    risk: Risk.${action.risk},');
  if (action.requiresConfirmation) {
    buffer.writeln('    requiresConfirmation: true,');
  }
  final confirmationText = action.confirmationText;
  if (confirmationText != null) {
    buffer.writeln('    confirmationText: ${_quote(confirmationText)},');
  }
  final mapper = action.resultMapper;
  if (mapper != null) {
    buffer.writeln('    resultMapper: $mapper,');
  }
  final view = action.resultView;
  if (view != null) {
    buffer.writeln('    resultView: ${_resultView(view)},');
  }
  final arguments = action.params.map(_argument).join(', ');
  buffer
    ..writeln('    handler: (args, ctx) => ${action.functionName}($arguments),')
    ..writeln('  ),');
}

String _resultView(ParsedResultView view) {
  final arguments = <String>[
    if (view.fields != null) 'fields: ${_stringList(view.fields!)}',
    if (view.maxItems != null) 'maxItems: ${view.maxItems}',
    if (view.itemsKey != null) 'itemsKey: ${_quote(view.itemsKey!)}',
    if (view.maxChars != null) 'maxChars: ${view.maxChars}',
  ];
  return 'ResultView(${arguments.join(', ')})';
}

String _paramSpec(EmittedParam param) {
  final type = param.type;
  final name = _quote(param.name);
  final description = _quote(param.description);
  final tail = <String>[
    'required: ${param.required}',
    if (type.nullable) 'nullable: true',
  ];
  if (type.schemaType == 'list') {
    if (type.itemType == 'enum') {
      tail.add('enumValues: ${_stringList(type.enumValues ?? const [])}');
    }
    return 'ParamSpec.list($name, $description, '
        "'${type.itemType}', ${tail.join(', ')})";
  }
  if (type.schemaType == 'enum') {
    return 'ParamSpec.enumeration($name, $description, '
        '${_stringList(type.enumValues ?? const [])}, ${tail.join(', ')})';
  }
  final ctor = switch (type.schemaType) {
    'integer' => 'integer',
    'number' => 'number',
    'boolean' => 'boolean',
    _ => 'string',
  };
  return 'ParamSpec.$ctor($name, $description, ${tail.join(', ')})';
}

String _argument(EmittedParam param) {
  final expression = param.type.isContext ? 'ctx' : _value(param);
  if (param.named) return '${param.name}: $expression';
  return expression;
}

String _value(EmittedParam param) {
  final type = param.type;
  final access = "args['${param.name}']";
  final String raw;
  if (type.schemaType == 'list') {
    final list = type.itemType == 'enum'
        ? '($access as List<Object?>).map((item) => ${_enumItem(type)}).toList()'
        : '($access as List<Object?>).cast<${_castType(type.dartType, type.itemNullable)}>()';
    raw = type.nullable ? '$access == null ? null : $list' : list;
  } else if (type.schemaType == 'enum') {
    final byName = '${type.dartType}.values.byName($access as String)';
    raw = type.nullable ? '$access == null ? null : $byName' : byName;
  } else {
    raw = '$access as ${_castType(type.dartType, type.nullable)}';
  }
  final defaultValue = param.defaultValueCode;
  if (!param.required && defaultValue != null) {
    return "args.containsKey('${param.name}') ? ($raw) : ($defaultValue)";
  }
  return raw;
}

String _enumItem(TypeMapping type) {
  final byName = '${type.dartType}.values.byName(item as String)';
  if (!type.itemNullable) return byName;
  return 'item == null ? null : $byName';
}

String _castType(String dartType, bool nullable) =>
    nullable ? '$dartType?' : dartType;

String _stringList(List<String> values) => '[${values.map(_quote).join(', ')}]';

String _quote(String value) {
  final buffer = StringBuffer("'");
  for (final code in value.runes) {
    switch (code) {
      case 0x27:
        buffer.write(r"\'");
      case 0x24:
        buffer.write(r'\$');
      case 0x5C:
        buffer.write(r'\\');
      case 0x0A:
        buffer.write(r'\n');
      case 0x0D:
        buffer.write(r'\r');
      default:
        buffer.writeCharCode(code);
    }
  }
  buffer.write("'");
  return buffer.toString();
}
