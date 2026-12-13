import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/nullability_suffix.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:source_gen/source_gen.dart';

import 'errors.dart';

const _actionContext = TypeChecker.typeNamed(
  ActionContext,
  inPackage: 'shikkit_annotations',
);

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
      itemNullable = false;

  /// A schema parameter.
  const TypeMapping({
    required this.schemaType,
    required this.dartType,
    required this.nullable,
    this.itemType,
    this.enumValues,
    this.itemNullable = false,
  }) : isContext = false;

  /// True when the handler receives `ctx` and the parameter is not a schema field.
  final bool isContext;

  /// `string`, `integer`, `number`, `boolean`, `enum`, or `list`.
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

  /// True when this parameter is an enum or a list of enums.
  bool get isEnum => schemaType == 'enum' || itemType == 'enum';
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

/// Maps [parameter] to a [ParamSpec] type, or an unsupported-type error.
ParameterMapping mapParameter({
  required FormalParameterElement parameter,
  required String functionName,
}) {
  final type = parameter.type;
  if (_actionContext.isExactlyType(type)) {
    return ParameterMapping.ok(const TypeMapping.context());
  }
  final mapping = _mapType(type);
  if (mapping == null) {
    return ParameterMapping.fail(
      unsupportedParameterType(
        element: parameter,
        parameterName: parameter.name ?? '_',
        functionName: functionName,
        typeName: type.getDisplayString(),
      ),
    );
  }
  return ParameterMapping.ok(mapping);
}

TypeMapping? _mapType(DartType type) {
  if (type is InterfaceType && type.isDartCoreList) {
    if (type.typeArguments.length != 1) return null;
    final item = type.typeArguments.single;
    if (item is InterfaceType && item.isDartCoreList) return null;
    if (_actionContext.isExactlyType(item)) return null;
    final scalar = _scalar(item);
    if (scalar == null) return null;
    return TypeMapping(
      schemaType: 'list',
      dartType: scalar.dartType,
      nullable: _nullable(type),
      itemType: scalar.schemaType,
      enumValues: scalar.enumValues,
      itemNullable: _nullable(item),
    );
  }
  final scalar = _scalar(type);
  if (scalar == null) return null;
  return TypeMapping(
    schemaType: scalar.schemaType,
    dartType: scalar.dartType,
    nullable: _nullable(type),
    enumValues: scalar.enumValues,
  );
}

class _Scalar {
  const _Scalar(this.schemaType, this.dartType, {this.enumValues});

  final String schemaType;
  final String dartType;
  final List<String>? enumValues;
}

_Scalar? _scalar(DartType type) {
  if (type.isDartCoreString) return const _Scalar('string', 'String');
  if (type.isDartCoreInt) return const _Scalar('integer', 'int');
  if (type.isDartCoreDouble) return const _Scalar('number', 'double');
  if (type.isDartCoreNum) return const _Scalar('number', 'num');
  if (type.isDartCoreBool) return const _Scalar('boolean', 'bool');
  final element = type is InterfaceType ? type.element : null;
  if (element is EnumElement) {
    final name = element.name;
    if (name == null) return null;
    final values = <String>[
      for (final constant in element.constants)
        if (constant.name != null) constant.name!,
    ];
    if (values.isEmpty) return null;
    return _Scalar('enum', name, enumValues: values);
  }
  return null;
}

bool _nullable(DartType type) =>
    type.nullabilitySuffix == NullabilitySuffix.question;
