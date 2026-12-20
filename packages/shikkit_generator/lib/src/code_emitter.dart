import 'package:analyzer/dart/element/element.dart';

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
    required this.kitDefault,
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

  /// Kit-enum default rendered through the kit prefix, when there is one.
  final FieldDefault? kitDefault;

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

/// Imports and prefixes for record classes and enums, at the top level and
/// inside records, that the source library does not export. Kit enums need
/// no import line; [qualify] writes them through their kit import prefix.
class RecordImports {
  const RecordImports._(this.lines, this._qualified);

  /// No record import is needed.
  const RecordImports.none() : lines = const [], _qualified = const {};

  /// Import lines written after the source import.
  final List<String> lines;

  final Map<InterfaceElement, String> _qualified;

  /// Reference text for [element] in generated code.
  String qualify(InterfaceElement element) {
    final qualified = _qualified[element];
    if (qualified != null) return qualified;
    if (isKitEnum(element)) return _kitEnumPrefix(element);
    return element.name ?? '_';
  }
}

/// Kit names as written into generated code. Every kit name goes through a
/// private import prefix, so a name the action file declares or re-exports
/// can never be ambiguous in the generated library.
const _kitAgentTool = '_core.AgentTool';
const _kitParamSpec = '_core.ParamSpec';
const _kitRisk = '_annotations.Risk';
const _kitResultView = '_annotations.ResultView';

/// `_annotations.<name>` or `_core.<name>` for a kit enum, by declaring
/// package.
String _kitEnumPrefix(InterfaceElement element) {
  final prefix = element.library.uri.pathSegments.first == 'shikkit_annotations'
      ? '_annotations'
      : '_core';
  return '$prefix.${element.name}';
}

/// Collects the record types and enums used by [actions] and builds one
/// prefixed import per type that [sourceLibrary] does not export. Kit enums
/// are skipped: no import line is written for them, and [RecordImports.qualify]
/// names them through the `_annotations.` or `_core.` import prefix of the
/// package that declares them. [inputPath] is the path of the file being
/// built, used for relative import URIs.
RecordImports resolveRecordImports({
  required List<EmittedAction> actions,
  required LibraryElement sourceLibrary,
  required String inputPath,
}) {
  final needed = <InterfaceElement>[];
  void collect(TypeMapping type, {required bool insideRecord}) {
    final isRecordClass =
        type.schemaType == 'object' ||
        (type.schemaType == 'list' && type.itemType == 'object');
    final element = type.typeElement;
    final isTopLevelEnum = !insideRecord && type.isEnum && element != null;
    if ((isRecordClass || (insideRecord && type.isEnum) || isTopLevelEnum) &&
        element != null &&
        !isKitEnum(element) &&
        !needed.contains(element)) {
      needed.add(element);
    }
    for (final field in type.fields ?? const <FieldMapping>[]) {
      collect(field.mapping, insideRecord: true);
    }
  }

  for (final action in actions) {
    for (final param in action.params) {
      if (!param.type.isContext) collect(param.type, insideRecord: false);
    }
  }

  final lines = <String>[];
  final qualified = <InterfaceElement, String>{};
  for (final element in needed) {
    if (exportedFrom(sourceLibrary, element)) continue;
    final name = element.name ?? '_';
    final prefix = '_record${qualified.length}';
    qualified[element] = '$prefix.$name';
    lines.add(
      "import '${_importUri(element, inputPath)}' as $prefix show $name;",
    );
  }
  if (lines.isEmpty) return const RecordImports.none();
  return RecordImports._(lines, qualified);
}

/// `package:` or `dart:` URI as written, otherwise a path relative to the
/// directory of the file being built.
String _importUri(InterfaceElement element, String inputPath) {
  final uri = _libraryUri(element);
  if (uri.scheme == 'package' || uri.scheme == 'dart') return uri.toString();
  var path = uri.toString();
  if (uri.scheme == 'asset') {
    // asset://<package>/<path from the package root>
    path = uri.pathSegments.skip(1).join('/');
  }
  return _relativeToInput(path, inputPath);
}

/// URI of the library declaring [element], with `asset:` URIs under `lib/`
/// normalized to `package:` URIs.
Uri _libraryUri(InterfaceElement element) {
  final uri = element.library.uri;
  if (uri.scheme == 'asset' &&
      uri.pathSegments.length > 1 &&
      uri.pathSegments[1] == 'lib') {
    return Uri(
      scheme: 'package',
      pathSegments: [uri.pathSegments.first, ...uri.pathSegments.skip(2)],
    );
  }
  return uri;
}

String _relativeToInput(String targetPath, String inputPath) {
  final from = inputPath.split('/')..removeLast();
  final to = targetPath.split('/');
  var common = 0;
  while (common < from.length &&
      common < to.length &&
      from[common] == to[common]) {
    common++;
  }
  final parts = [
    for (var i = common; i < from.length; i++) '..',
    ...to.skip(common),
  ];
  return parts.isEmpty ? '.' : parts.join('/');
}

/// Emits the body of a `<file>.shikkit.dart` library.
///
/// The builder adds the generated-code header and formats the result.
String emitLibrary({
  required String sourceImport,
  required String toolsName,
  required List<EmittedAction> actions,
  RecordImports recordImports = const RecordImports.none(),
}) {
  final helpers = _Helpers.build(actions);
  final buffer = StringBuffer()
    ..writeln(
      "import 'package:shikkit_annotations/shikkit_annotations.dart'"
      ' as _annotations;',
    )
    ..writeln("import 'package:shikkit_core/shikkit_core.dart' as _core;")
    ..writeln()
    ..writeln("import '$sourceImport';");
  for (final line in recordImports.lines) {
    buffer.writeln(line);
  }
  buffer
    ..writeln()
    ..writeln('final List<$_kitAgentTool> $toolsName = [');
  for (final action in actions) {
    _writeAction(buffer, action, helpers, recordImports);
  }
  buffer.writeln('];');
  _writeHelpers(buffer, helpers, recordImports);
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

/// Record classes used by the emitted actions, with helper names.
class _Helpers {
  _Helpers._(
    this._classes,
    this._fieldsByClass,
    this._decodeNames,
    this.usesDateTime,
  );

  final List<InterfaceElement> _classes;
  final Map<InterfaceElement, List<FieldMapping>> _fieldsByClass;
  final Map<InterfaceElement, String> _decodeNames;

  /// True when any parameter or field carries a `DateTime`.
  final bool usesDateTime;

  static _Helpers build(List<EmittedAction> actions) {
    final classes = <InterfaceElement>[];
    final fieldsByClass = <InterfaceElement, List<FieldMapping>>{};
    var usesDateTime = false;

    void walk(TypeMapping type) {
      if (type.isDateTime) usesDateTime = true;
      final isRecordClass =
          type.schemaType == 'object' ||
          (type.schemaType == 'list' && type.itemType == 'object');
      final element = type.typeElement;
      if (isRecordClass &&
          element != null &&
          !fieldsByClass.containsKey(element)) {
        classes.add(element);
        fieldsByClass[element] = type.fields ?? const [];
      }
      for (final field in type.fields ?? const <FieldMapping>[]) {
        walk(field.mapping);
      }
    }

    for (final action in actions) {
      for (final param in action.params) {
        if (!param.type.isContext) walk(param.type);
      }
    }

    final decodeNames = <InterfaceElement, String>{};
    final used = <String>{};
    for (final element in classes) {
      final base = '_decode${element.name ?? '_'}';
      var name = base;
      var suffix = 2;
      while (!used.add(name)) {
        name = '$base$suffix';
        suffix++;
      }
      decodeNames[element] = name;
    }
    return _Helpers._(classes, fieldsByClass, decodeNames, usesDateTime);
  }

  /// The decode helper for a record class used at [access].
  String decodeCall(TypeMapping type, String access) {
    final decode = _decodeNames[type.typeElement]!;
    return type.nullable
        ? '$access == null ? null : $decode($access)'
        : '$decode($access)';
  }

  /// The decode helper name for the record items of a list.
  String decodeMap(TypeMapping type, String access) {
    final decode = _decodeNames[type.typeElement]!;
    return '($access as List<Object?>).map((item) => $decode(item)).toList()';
  }
}

void _writeHelpers(
  StringBuffer buffer,
  _Helpers helpers,
  RecordImports imports,
) {
  if (helpers._classes.isEmpty && !helpers.usesDateTime) return;
  buffer.writeln();
  if (helpers.usesDateTime) {
    buffer
      ..writeln('DateTime _parseDateTime(Object? value) =>')
      ..writeln('    DateTime.parse((value as String).toUpperCase());');
  }
  for (final element in helpers._classes) {
    final className = imports.qualify(element);
    buffer
      ..writeln()
      ..writeln('$className ${helpers._decodeNames[element]}(Object? value) {')
      ..writeln("  final map = (value as Map).cast<String, Object?>();")
      ..writeln('  return $className(');
    for (final field in helpers._fieldsByClass[element] ?? const []) {
      final label = field.named ? '${field.name}: ' : '';
      buffer.writeln('    $label${_fieldValue(field, helpers, imports)},');
    }
    buffer
      ..writeln('  );')
      ..writeln('}');
  }
}

/// Value expression for one record field, read from `map`.
String _fieldValue(
  FieldMapping field,
  _Helpers helpers,
  RecordImports imports,
) {
  final key = _quote(field.name);
  final access = 'map[$key]';
  var value = _fieldExpr(access, field.mapping, helpers, imports);
  final defaultValue = field.defaultValue;
  if (defaultValue != null) {
    value =
        'map.containsKey($key) ? ($value) : '
        '(${_defaultCode(defaultValue, imports)})';
  }
  return value;
}

/// Value expression for a field of a record: casts differ from top-level
/// emission because a whole number arrives as `int`.
String _fieldExpr(
  String access,
  TypeMapping type,
  _Helpers helpers,
  RecordImports imports,
) {
  if (type.schemaType == 'list') {
    var list = '($access as List<Object?>)';
    if (type.itemType == 'object') {
      return _wrapNullable(type, access, helpers.decodeMap(type, access));
    }
    if (type.isDateTime) {
      final map = type.itemNullable
          ? '(item) => item == null ? null : _parseDateTime(item)'
          : '_parseDateTime';
      list = '$list.map($map).toList()';
    } else if (type.itemType == 'enum') {
      final byName =
          '${imports.qualify(type.typeElement!)}.values.byName(item as String)';
      final map = type.itemNullable ? 'item == null ? null : $byName' : byName;
      list = '$list.map((item) => $map).toList()';
    } else if (type.dartType == 'double') {
      list = _decimalList(access, itemNullable: type.itemNullable);
    } else {
      list = '$list.cast<${_castType(type.dartType, type.itemNullable)}>()';
    }
    return _wrapNullable(type, access, list);
  }
  if (type.schemaType == 'object') {
    return helpers.decodeCall(type, access);
  }
  if (type.isDateTime) {
    return _wrapNullable(
      type,
      access,
      '_parseDateTime($access)',
      nullableByValue: true,
    );
  }
  if (type.schemaType == 'enum') {
    final byName =
        '${imports.qualify(type.typeElement!)}.values.byName($access as String)';
    return _wrapNullable(type, access, byName, nullableByValue: true);
  }
  if (type.dartType == 'double') {
    return _wrapNullable(
      type,
      access,
      '($access as num).toDouble()',
      nullableByValue: true,
    );
  }
  return '$access as ${_castType(type.dartType, type.nullable)}';
}

/// List expression that converts each decimal item through `num`, because a
/// whole number arrives as `int` and an `as double` cast would throw. A null
/// item is kept when [itemNullable] is set.
String _decimalList(String access, {required bool itemNullable}) {
  final convert = itemNullable
      ? 'item == null ? null : (item as num).toDouble()'
      : '(item as num).toDouble()';
  return '($access as List<Object?>).map((item) => $convert).toList()';
}

/// Wraps [inner] in a null check when [type] is nullable. When
/// [nullableByValue] is set the inner expression already reads [access], so
/// the check compares the same access expression.
String _wrapNullable(
  TypeMapping type,
  String access,
  String inner, {
  bool nullableByValue = false,
}) {
  if (!type.nullable) return inner;
  if (nullableByValue) return '$access == null ? null : ($inner)';
  return '$access == null ? null : $inner';
}

String _defaultCode(FieldDefault value, RecordImports imports) {
  final code = value.code;
  if (code != null) return code;
  final items = value.items;
  if (items != null) {
    return '[${items.map((item) => _defaultCode(item, imports)).join(', ')}]';
  }
  return '${imports.qualify(value.element!)}.${value.constantName}';
}

void _writeAction(
  StringBuffer buffer,
  EmittedAction action,
  _Helpers helpers,
  RecordImports imports,
) {
  buffer
    ..writeln('  $_kitAgentTool(')
    ..writeln('    name: ${_quote(action.toolName)},')
    ..writeln('    description: ${_quote(action.description)},')
    ..writeln('    params: [');
  for (final param in action.params) {
    if (param.type.isContext) continue;
    buffer.writeln(
      '      ${_spec(_quote(param.name), _quote(param.description), param.type, param.required)},',
    );
  }
  buffer
    ..writeln('    ],')
    ..writeln('    risk: $_kitRisk.${action.risk},');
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
  final arguments = [
    for (final param in action.params) _argument(param, helpers, imports),
  ].join(', ');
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
  return '$_kitResultView(${arguments.join(', ')})';
}

/// `ParamSpec` expression for one property, action parameter or record field.
String _spec(String name, String description, TypeMapping type, bool required) {
  final tail = <String>[
    'required: $required',
    if (type.nullable) 'nullable: true',
  ];
  if (type.schemaType == 'list') {
    if (type.itemType == 'object') {
      return '$_kitParamSpec.list($name, $description, \'object\', '
          'properties: ${_properties(type.fields!)}, ${tail.join(', ')})';
    }
    if (type.format != null) {
      // A list of dates takes the named-argument form.
      return '$_kitParamSpec(name: $name, description: $description, '
          "type: 'list', itemType: 'string', format: ${_quote(type.format!)}, "
          '${tail.join(', ')})';
    }
    if (type.itemType == 'enum') {
      tail.add('enumValues: ${_stringList(type.enumValues ?? const [])}');
    }
    return '$_kitParamSpec.list($name, $description, '
        "'${type.itemType}', ${tail.join(', ')})";
  }
  if (type.schemaType == 'object') {
    return '$_kitParamSpec.object($name, $description, '
        '${_properties(type.fields!)}, ${tail.join(', ')})';
  }
  if (type.schemaType == 'enum') {
    return '$_kitParamSpec.enumeration($name, $description, '
        '${_stringList(type.enumValues ?? const [])}, ${tail.join(', ')})';
  }
  final ctor = switch (type.schemaType) {
    'integer' => 'integer',
    'number' => 'number',
    'boolean' => 'boolean',
    _ => 'string',
  };
  if (type.format != null) {
    tail.add('format: ${_quote(type.format!)}');
  }
  return '$_kitParamSpec.$ctor($name, $description, ${tail.join(', ')})';
}

String _properties(List<FieldMapping> fields) {
  return '[${fields.map((field) => _spec(_quote(field.name), _quote(field.description), field.mapping, field.required)).join(', ')}]';
}

String _argument(EmittedParam param, _Helpers helpers, RecordImports imports) {
  final expression = param.type.isContext
      ? 'ctx'
      : _value(param, helpers, imports);
  if (param.named) return '${param.name}: $expression';
  return expression;
}

String _value(EmittedParam param, _Helpers helpers, RecordImports imports) {
  final type = param.type;
  final key = _quote(param.name);
  final access = 'args[$key]';
  final String raw;
  if (type.schemaType == 'list') {
    if (type.itemType == 'object') {
      raw = _wrapNullable(type, access, helpers.decodeMap(type, access));
    } else if (type.isDateTime) {
      final list = '($access as List<Object?>).map(_parseDateTime).toList()';
      raw = type.nullable ? '$access == null ? null : $list' : list;
    } else if (type.itemType == 'enum') {
      final list =
          '($access as List<Object?>)'
          '.map((item) => ${_enumItem(type, imports)}).toList()';
      raw = type.nullable ? '$access == null ? null : $list' : list;
    } else if (type.dartType == 'double') {
      final list = _decimalList(access, itemNullable: type.itemNullable);
      raw = type.nullable ? '$access == null ? null : $list' : list;
    } else {
      final list =
          '($access as List<Object?>).cast<${_castType(type.dartType, type.itemNullable)}>()';
      raw = type.nullable ? '$access == null ? null : $list' : list;
    }
  } else if (type.schemaType == 'enum') {
    final byName =
        '${imports.qualify(type.typeElement!)}.values.byName($access as String)';
    raw = type.nullable ? '$access == null ? null : $byName' : byName;
  } else if (type.schemaType == 'object') {
    raw = helpers.decodeCall(type, access);
  } else if (type.isDateTime) {
    raw = type.nullable
        ? '$access == null ? null : _parseDateTime($access)'
        : '_parseDateTime($access)';
  } else if (type.dartType == 'double') {
    // A whole number arrives as `int`; read it through `num` and convert.
    final convert = '($access as num).toDouble()';
    raw = type.nullable ? '$access == null ? null : $convert' : convert;
  } else {
    raw = '$access as ${_castType(type.dartType, type.nullable)}';
  }
  final kitDefault = param.kitDefault;
  final defaultValue = kitDefault == null
      ? param.defaultValueCode
      : _defaultCode(kitDefault, imports);
  if (!param.required && defaultValue != null) {
    return 'args.containsKey($key) ? ($raw) : ($defaultValue)';
  }
  return raw;
}

String _enumItem(TypeMapping type, RecordImports imports) {
  final byName =
      '${imports.qualify(type.typeElement!)}.values.byName(item as String)';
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
