import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/nullability_suffix.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:source_gen/source_gen.dart';

import 'errors.dart';

const _actionContext = TypeChecker.typeNamed(
  ActionContext,
  inPackage: 'shikkit_annotations',
);

const _actionObject = TypeChecker.typeNamed(
  ActionObject,
  inPackage: 'shikkit_annotations',
);

const _dateTime = TypeChecker.typeNamed(DateTime);

/// How one action parameter is emitted.
class TypeMapping {
  /// A parameter of type [ActionContext]. It is omitted from `params`.
  const TypeMapping.context()
    : isContext = true,
      schemaType = '',
      dartType = '',
      nullable = false,
      itemType = null,
      enumValues = null,
      itemNullable = false,
      format = null,
      fields = null,
      typeElement = null;

  /// A schema parameter.
  const TypeMapping({
    required this.schemaType,
    required this.dartType,
    required this.nullable,
    this.itemType,
    this.enumValues,
    this.itemNullable = false,
    this.format,
    this.fields,
    this.typeElement,
  }) : isContext = false;

  /// True when the handler receives `ctx` and the parameter is not a schema field.
  final bool isContext;

  /// `string`, `integer`, `number`, `boolean`, `enum`, `list`, or `object`.
  final String schemaType;

  /// Dart type used in the handler cast. For lists, this is the item type.
  final String dartType;

  /// True when the parameter type itself is nullable.
  final bool nullable;

  /// Item schema type when [schemaType] is `list`.
  final String? itemType;

  /// Enum value names for an enum parameter or a list of enums.
  final List<String>? enumValues;

  /// True when a list's item type is nullable.
  final bool itemNullable;

  /// `date` or `date-time` on a string parameter or list of string items.
  final String? format;

  /// Fields of the record class when [schemaType] is `object`, or when a
  /// list's items are objects.
  final List<FieldMapping>? fields;

  /// The record class behind an `object` mapping, or the enum element behind
  /// an `enum` mapping, used to reference the type in emitted code.
  final InterfaceElement? typeElement;

  /// True when this parameter is an enum or a list of enums.
  bool get isEnum => schemaType == 'enum' || itemType == 'enum';

  /// True when this mapping carries a `DateTime` value.
  bool get isDateTime => dartType == 'DateTime';

  /// How many levels of records this mapping contains.
  ///
  /// An object, or a list of objects, counts as one level; the total adds the
  /// deepest child.
  int get levels {
    final self =
        schemaType == 'object' || (schemaType == 'list' && itemType == 'object')
        ? 1
        : 0;
    var deepest = 0;
    for (final field in fields ?? const <FieldMapping>[]) {
      final fieldLevels = field.mapping.levels;
      if (fieldLevels > deepest) deepest = fieldLevels;
    }
    return self + deepest;
  }
}

/// One field of a record class.
class FieldMapping {
  /// Creates a record field.
  const FieldMapping({
    required this.name,
    required this.description,
    required this.named,
    required this.required,
    required this.mapping,
    this.defaultValue,
  });

  /// Field name sent to the model.
  final String name;

  /// Text from `@Param`, or empty when the field has no `@Param`.
  final String description;

  /// True when the constructor argument is named.
  final bool named;

  /// True when the constructor argument is required.
  final bool required;

  /// Rendered constructor default, when the field has one.
  final FieldDefault? defaultValue;

  /// Mapped field type.
  final TypeMapping mapping;
}

/// A record-field constructor default, rendered into generated code.
///
/// Enum constants keep their element because the reference may need an import
/// prefix, which is decided at emission time.
class FieldDefault {
  const FieldDefault.literal(this.code)
    : element = null,
      constantName = null,
      items = null;

  const FieldDefault.reference(this.element, this.constantName)
    : code = null,
      items = null;

  const FieldDefault.list(this.items)
    : code = null,
      element = null,
      constantName = null;

  /// Rendered literal text: `null`, `true`, `5`, `1.5`, `'x'`.
  final String? code;

  /// Enum element for a reference, with [constantName] the constant name.
  final InterfaceElement? element;

  /// Name of the enum constant for a reference.
  final String? constantName;

  /// Element defaults of a list default.
  final List<FieldDefault>? items;
}

/// Result of mapping one parameter.
class ParameterMapping {
  /// A supported parameter.
  ParameterMapping.ok(this.mapping) : error = null;

  /// An unsupported parameter.
  ParameterMapping.fail(this.error) : mapping = null;

  /// Mapping, when [error] is null.
  final TypeMapping? mapping;

  /// Build error, when [mapping] is null.
  final InvalidGenerationSourceError? error;
}

/// Maps [parameter] to a [ParamSpec] type, or a build error.
///
/// [format] is the `date` / `date-time` marker from `@Param`, when set.
/// [sourceLibrary] is the library being generated; it decides whether a
/// record class is visible in the generated file or needs an import.
ParameterMapping mapParameter({
  required FormalParameterElement parameter,
  required String functionName,
  String? format,
  LibraryElement? sourceLibrary,
}) {
  final type = parameter.type;
  final parameterName = parameter.name ?? '_';
  if (format != null && !_formattable(type)) {
    return ParameterMapping.fail(
      formatOnUnsupportedType(
        element: parameter,
        parameterName: parameterName,
        functionName: functionName,
        typeName: type.getDisplayString(),
      ),
    );
  }
  if (_actionContext.isExactlyType(type)) {
    return ParameterMapping.ok(const TypeMapping.context());
  }
  final mapper = _RecordMapper(
    parameterName: parameterName,
    functionName: functionName,
    sourceLibrary: sourceLibrary,
  );
  final mapping = mapper.map(type, format: format, stack: const [], path: null);
  if (mapper.errors.isNotEmpty) {
    return ParameterMapping.fail(mapper.errors.first);
  }
  if (mapping == null) {
    return ParameterMapping.fail(
      unsupportedParameterType(
        element: parameter,
        parameterName: parameterName,
        functionName: functionName,
        typeName: type.getDisplayString(),
      ),
    );
  }
  if (mapping.levels > 3) {
    return ParameterMapping.fail(
      recordNestingTooDeep(
        element: parameter,
        parameterName: parameterName,
        functionName: functionName,
      ),
    );
  }
  final element = mapping.typeElement;
  final isRecord =
      mapping.schemaType == 'object' ||
      (mapping.schemaType == 'list' && mapping.itemType == 'object');
  // A top-level default is copied as source text, which names an imported-only
  // record class or enum bare; the generated file cannot resolve it. Kit enums
  // are excluded: their defaults are rendered through the kit import prefix.
  final unnameable =
      isRecord || (mapping.isEnum && element != null && !isKitEnum(element));
  if (unnameable &&
      element != null &&
      sourceLibrary != null &&
      !_exportedFrom(sourceLibrary, element) &&
      parameter.hasDefaultValue &&
      (parameter.defaultValueCode ?? '').trim() != 'null') {
    return ParameterMapping.fail(
      ungeneratableDefault(
        element: parameter,
        parameterName: parameterName,
        functionName: functionName,
      ),
    );
  }
  // A kit-enum default is rendered through the kit prefix from its constant,
  // not copied as source text; when the constant cannot be read, the default
  // cannot be generated.
  if (mapping.isEnum &&
      element != null &&
      isKitEnum(element) &&
      parameter.hasDefaultValue &&
      (parameter.defaultValueCode ?? '').trim() != 'null') {
    final object = parameter.computeConstantValue();
    if (object == null || _renderDefault(object) == null) {
      return ParameterMapping.fail(
        ungeneratableDefault(
          element: parameter,
          parameterName: parameterName,
          functionName: functionName,
        ),
      );
    }
  }
  return ParameterMapping.ok(mapping);
}

/// True when a record class or enum is reachable from [sourceLibrary] without
/// an extra import in the generated file.
bool exportedFrom(LibraryElement sourceLibrary, InterfaceElement element) =>
    _exportedFrom(sourceLibrary, element);

/// True when [element] is an enum declared under `lib/` of one of the kit
/// packages.
///
/// The generated file imports `shikkit_annotations` and `shikkit_core` with
/// private prefixes, so such an enum is always written through its prefix,
/// including in a default. Libraries under `lib/` have `package:` URIs;
/// anything else, such as a test folder, is not reachable through those
/// imports.
bool isKitEnum(InterfaceElement element) {
  if (element is! EnumElement) return false;
  final uri = element.library.uri;
  if (uri.scheme != 'package') return false;
  final package = uri.pathSegments.first;
  return package == 'shikkit_annotations' || package == 'shikkit_core';
}

/// Default of [parameter] when its type is a kit enum, or a list of them,
/// rendered as a [FieldDefault] the generated file writes through the kit
/// import prefix; copied source text would not resolve there. Null when the
/// parameter is neither or has no default.
FieldDefault? kitEnumDefault(FormalParameterElement parameter) {
  if (!parameter.hasDefaultValue) return null;
  if (_kitEnumOf(parameter.type) == null) return null;
  return _renderDefault(parameter.computeConstantValue());
}

/// The kit enum behind [type], looking through a list's item type.
InterfaceElement? _kitEnumOf(DartType type) {
  if (type is InterfaceType &&
      type.isDartCoreList &&
      type.typeArguments.length == 1) {
    type = type.typeArguments.single;
  }
  final element = _typeElement(type);
  if (element != null && isKitEnum(element)) return element;
  return null;
}

bool _exportedFrom(LibraryElement sourceLibrary, InterfaceElement element) {
  final name = element.name;
  if (name == null) return false;
  return sourceLibrary.exportNamespace.get2(name) == element;
}

bool _formattable(DartType type) {
  if (type.isDartCoreString || _dateTime.isExactlyType(type)) return true;
  if (type is InterfaceType &&
      type.isDartCoreList &&
      type.typeArguments.length == 1) {
    final item = type.typeArguments.single;
    return item.isDartCoreString || _dateTime.isExactlyType(item);
  }
  return false;
}

class _RecordMapper {
  _RecordMapper({
    required this.parameterName,
    required this.functionName,
    this.sourceLibrary,
  });

  final String parameterName;
  final String functionName;
  final LibraryElement? sourceLibrary;

  final List<InvalidGenerationSourceError> errors = [];

  /// Maps [type], or returns null after recording an error. A null return
  /// with no recorded error means the type is simply unsupported.
  TypeMapping? map(
    DartType type, {
    String? format,
    required List<InterfaceElement> stack,
    required String? path,
  }) {
    if (type is InterfaceType && type.isDartCoreList) {
      return _mapList(type, format: format, stack: stack, path: path);
    }
    if (_dateTime.isExactlyType(type)) {
      return TypeMapping(
        schemaType: 'string',
        dartType: 'DateTime',
        nullable: _nullable(type),
        format: format ?? 'date-time',
      );
    }
    final recordClass = _recordClass(type);
    if (recordClass != null) {
      final fields = _mapRecord(recordClass, stack: stack, path: path);
      if (fields == null) return null;
      return TypeMapping(
        schemaType: 'object',
        dartType: recordClass.name ?? '',
        nullable: _nullable(type),
        fields: fields,
        typeElement: recordClass,
      );
    }
    final scalar = _scalarOrError(type, path: path);
    if (scalar == null) return null;
    return TypeMapping(
      schemaType: scalar.schemaType,
      dartType: scalar.dartType,
      nullable: _nullable(type),
      enumValues: scalar.enumValues,
      format: scalar.schemaType == 'string' ? format : null,
      typeElement: scalar.typeElement,
    );
  }

  TypeMapping? _mapList(
    InterfaceType type, {
    String? format,
    required List<InterfaceElement> stack,
    required String? path,
  }) {
    if (type.typeArguments.length != 1) return null;
    final item = type.typeArguments.single;
    if (item is InterfaceType && item.isDartCoreList) return null;
    if (_actionContext.isExactlyType(item)) return null;
    final recordClass = _recordClass(item);
    if (recordClass != null) {
      if (_nullable(item)) return null;
      final fields = _mapRecord(recordClass, stack: stack, path: path);
      if (fields == null) return null;
      return TypeMapping(
        schemaType: 'list',
        dartType: recordClass.name ?? '',
        nullable: _nullable(type),
        itemType: 'object',
        fields: fields,
        typeElement: recordClass,
      );
    }
    if (_dateTime.isExactlyType(item)) {
      return TypeMapping(
        schemaType: 'list',
        dartType: 'DateTime',
        nullable: _nullable(type),
        itemType: 'string',
        itemNullable: _nullable(item),
        format: format ?? 'date-time',
      );
    }
    final scalar = _scalarOrError(item, path: path);
    if (scalar == null) return null;
    return TypeMapping(
      schemaType: 'list',
      dartType: scalar.dartType,
      nullable: _nullable(type),
      itemType: scalar.schemaType,
      enumValues: scalar.enumValues,
      itemNullable: _nullable(item),
      format: scalar.schemaType == 'string' ? format : null,
      typeElement: scalar.typeElement,
    );
  }

  /// The scalar for [type], or null after recording an error. A private enum
  /// is rejected like a private record class: the generated file is a
  /// separate library and can never name it, so a decode reference or default
  /// written into it would not resolve.
  _Scalar? _scalarOrError(DartType type, {required String? path}) {
    final scalar = _scalar(type);
    if (scalar == null) return null;
    final element = scalar.typeElement;
    if (element != null && element.isPrivate) {
      errors.add(
        privateEnum(
          element: element,
          parameterName: parameterName,
          functionName: functionName,
          path: path,
          enumName: element.name ?? '_',
        ),
      );
      return null;
    }
    return scalar;
  }

  /// Reads the fields of a record class, or null after recording an error.
  List<FieldMapping>? _mapRecord(
    InterfaceElement element, {
    required List<InterfaceElement> stack,
    required String? path,
  }) {
    final className = element.name ?? '_';
    if (stack.contains(element)) {
      errors.add(
        recordCycle(
          element: element,
          parameterName: parameterName,
          functionName: functionName,
          path: path,
          className: className,
        ),
      );
      return null;
    }
    final classProblem = _classProblem(element);
    if (classProblem != null) {
      errors.add(
        recordClassProblem(
          element: element,
          parameterName: parameterName,
          functionName: functionName,
          path: path,
          className: className,
          problem: classProblem,
        ),
      );
      return null;
    }
    final constructor = element.unnamedConstructor;
    if (constructor == null || constructor.isFactory) {
      errors.add(
        recordClassProblem(
          element: element,
          parameterName: parameterName,
          functionName: functionName,
          path: path,
          className: className,
          problem: 'has no unnamed generative constructor',
        ),
      );
      return null;
    }
    final parameters = constructor.formalParameters;
    if (parameters.isEmpty) {
      errors.add(
        recordClassProblem(
          element: element,
          parameterName: parameterName,
          functionName: functionName,
          path: path,
          className: className,
          problem: 'has no fields',
        ),
      );
      return null;
    }
    final fields = <FieldMapping>[];
    final nextStack = [...stack, element];
    for (final parameter in parameters) {
      final name = parameter.name ?? '_';
      final fieldPath = '${path ?? parameterName}.$name';
      final format = _paramFormat(parameter);
      if (format != null && !_formattable(parameter.type)) {
        errors.add(
          formatOnUnsupportedType(
            element: parameter,
            parameterName: parameterName,
            functionName: functionName,
            path: fieldPath,
            typeName: parameter.type.getDisplayString(),
          ),
        );
        return null;
      }
      final mapping = map(
        parameter.type,
        format: format,
        stack: nextStack,
        path: fieldPath,
      );
      if (mapping == null) {
        if (errors.isEmpty) {
          errors.add(
            unsupportedParameterType(
              element: parameter,
              parameterName: parameterName,
              functionName: functionName,
              typeName: parameter.type.getDisplayString(),
              path: fieldPath,
            ),
          );
        }
        return null;
      }
      FieldDefault? defaultValue;
      if (parameter.hasDefaultValue) {
        defaultValue = _renderDefault(parameter.computeConstantValue());
        if (defaultValue == null) {
          errors.add(
            ungeneratableDefault(
              element: parameter,
              parameterName: parameterName,
              functionName: functionName,
              path: fieldPath,
            ),
          );
          return null;
        }
      }
      fields.add(
        FieldMapping(
          name: name,
          description: _paramDescription(parameter),
          named: parameter.isNamed,
          required: parameter.isRequired,
          defaultValue: defaultValue,
          mapping: mapping,
        ),
      );
    }
    return fields;
  }
}

/// Why [element] cannot be a record class, or null when it can.
String? _classProblem(InterfaceElement element) {
  // A generic record class cannot be rebuilt from a schema value.
  if (element.typeParameters.isNotEmpty) return 'is generic';
  // `isAbstract` lives on ClassElement across the analyzer range.
  if (element is ClassElement && element.isAbstract) return 'is abstract';
  if (element.isPrivate) return 'is private';
  return null;
}

class _Scalar {
  const _Scalar(
    this.schemaType,
    this.dartType, {
    this.enumValues,
    this.typeElement,
  });

  final String schemaType;
  final String dartType;
  final List<String>? enumValues;
  final InterfaceElement? typeElement;
}

/// The class or enum declaration behind [type], or null for any other type.
///
/// `DartType.element` is the one analyzer API this package uses that is
/// still marked experimental at the bottom of the supported range (8.1.1);
/// it is stable from analyzer 9 on. Every use routes through this helper so
/// one suppression covers the whole file.
InterfaceElement? _typeElement(DartType? type) {
  if (type is! InterfaceType) return null;
  return type.element; // ignore: experimental_member_use
}

_Scalar? _scalar(DartType type) {
  if (type.isDartCoreString) return const _Scalar('string', 'String');
  if (type.isDartCoreInt) return const _Scalar('integer', 'int');
  if (type.isDartCoreDouble) return const _Scalar('number', 'double');
  if (type.isDartCoreNum) return const _Scalar('number', 'num');
  if (type.isDartCoreBool) return const _Scalar('boolean', 'bool');
  final element = _typeElement(type);
  if (element is EnumElement) {
    final name = element.name;
    if (name == null) return null;
    final values = <String>[
      for (final constant in element.constants)
        if (constant.name != null) constant.name!,
    ];
    if (values.isEmpty) return null;
    return _Scalar('enum', name, enumValues: values, typeElement: element);
  }
  return null;
}

/// The `@ActionObject` class behind [type], when there is one.
InterfaceElement? _recordClass(DartType type) {
  final element = _typeElement(type);
  if (element is! InterfaceElement) return null;
  if (_actionObject.firstAnnotationOfExact(element) == null) return null;
  return element;
}

String _paramDescription(FormalParameterElement parameter) {
  final annotation = _param.firstAnnotationOfExact(parameter);
  if (annotation == null) return '';
  return ConstantReader(annotation).read('description').stringValue;
}

String? _paramFormat(FormalParameterElement parameter) {
  final annotation = _param.firstAnnotationOfExact(parameter);
  if (annotation == null) return null;
  final format = ConstantReader(annotation).read('format');
  if (format.isNull) return null;
  return format.objectValue.variable?.name == 'dateTime' ? 'date-time' : 'date';
}

const _param = TypeChecker.typeNamed(Param, inPackage: 'shikkit_annotations');

/// Renders a constructor default that generated code can repeat, or null when
/// the constant is of a kind the generated file cannot rebuild.
FieldDefault? _renderDefault(DartObject? object) {
  if (object == null || object.isNull) {
    return const FieldDefault.literal('null');
  }
  final boolValue = object.toBoolValue();
  if (boolValue != null) return FieldDefault.literal('$boolValue');
  final intValue = object.toIntValue();
  if (intValue != null) return FieldDefault.literal('$intValue');
  final doubleValue = object.toDoubleValue();
  if (doubleValue != null) {
    if (doubleValue.isNaN || doubleValue.isInfinite) return null;
    return FieldDefault.literal(_doubleLiteral(doubleValue));
  }
  final stringValue = object.toStringValue();
  if (stringValue != null) {
    return FieldDefault.literal(_quote(stringValue));
  }
  final variable = object.variable;
  final typeElement = _typeElement(object.type);
  if (variable?.name != null && typeElement is EnumElement) {
    return FieldDefault.reference(typeElement, variable!.name!);
  }
  final listValue = object.toListValue();
  if (listValue != null) {
    final items = <FieldDefault>[];
    for (final item in listValue) {
      final rendered = _renderDefault(item);
      if (rendered == null) return null;
      items.add(rendered);
    }
    return FieldDefault.list(items);
  }
  return null;
}

String _doubleLiteral(double value) =>
    value == value.truncateToDouble() && value.abs() < 1e21
    ? '${value.toInt()}.0'
    : '$value';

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

bool _nullable(DartType type) =>
    type.nullabilitySuffix == NullabilitySuffix.question;
