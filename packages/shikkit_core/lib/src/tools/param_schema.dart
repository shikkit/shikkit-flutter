/// Declared type of one action parameter.
///
/// The same object builds the JSON Schema property and drives argument checks.
class ParamSpec {
  /// Creates a parameter spec.
  ///
  /// [type] is one of `string`, `integer`, `number`, `boolean`, `enum`, or
  /// `list`. Enum params set [enumValues]. List params set [itemType] to one
  /// of those same names except `list`.
  ParamSpec({
    required this.name,
    required this.description,
    required this.type,
    this.required = true,
    List<String>? enumValues,
    this.itemType,
    this.nullable = false,
  }) : enumValues = enumValues == null
           ? null
           : List<String>.unmodifiable(enumValues) {
    if (name.isEmpty) {
      throw ArgumentError.value(name, 'name', 'must not be empty');
    }
    const allowed = {'string', 'integer', 'number', 'boolean', 'enum', 'list'};
    if (!allowed.contains(type)) {
      throw ArgumentError.value(
        type,
        'type',
        'must be string, integer, number, boolean, enum, or list',
      );
    }
    if (type == 'enum') {
      if (this.enumValues == null || this.enumValues!.isEmpty) {
        throw ArgumentError('enum param requires enumValues');
      }
      if (itemType != null) {
        throw ArgumentError('enum param does not take itemType');
      }
    } else if (type == 'list') {
      const itemAllowed = {'string', 'integer', 'number', 'boolean', 'enum'};
      if (itemType == null || !itemAllowed.contains(itemType)) {
        throw ArgumentError.value(
          itemType,
          'itemType',
          'must be string, integer, number, boolean, or enum',
        );
      }
      if (itemType == 'enum' &&
          (this.enumValues == null || this.enumValues!.isEmpty)) {
        throw ArgumentError('list of enum requires enumValues');
      }
      if (itemType != 'enum' && enumValues != null) {
        throw ArgumentError('enumValues is only valid for enum items');
      }
    } else if (enumValues != null || itemType != null) {
      throw ArgumentError(
        'enumValues and itemType are only valid for enum and list params',
      );
    }
  }

  /// Text parameter.
  ParamSpec.string(
    String name,
    String description, {
    bool required = true,
    bool nullable = false,
  }) : this(
         name: name,
         description: description,
         type: 'string',
         required: required,
         nullable: nullable,
       );

  /// Whole-number parameter.
  ParamSpec.integer(
    String name,
    String description, {
    bool required = true,
    bool nullable = false,
  }) : this(
         name: name,
         description: description,
         type: 'integer',
         required: required,
         nullable: nullable,
       );

  /// Decimal or whole-number parameter.
  ParamSpec.number(
    String name,
    String description, {
    bool required = true,
    bool nullable = false,
  }) : this(
         name: name,
         description: description,
         type: 'number',
         required: required,
         nullable: nullable,
       );

  /// True or false parameter.
  ParamSpec.boolean(
    String name,
    String description, {
    bool required = true,
    bool nullable = false,
  }) : this(
         name: name,
         description: description,
         type: 'boolean',
         required: required,
         nullable: nullable,
       );

  /// Parameter whose value is one of [values].
  ParamSpec.enumeration(
    String name,
    String description,
    List<String> values, {
    bool required = true,
    bool nullable = false,
  }) : this(
         name: name,
         description: description,
         type: 'enum',
         required: required,
         nullable: nullable,
         enumValues: values,
       );

  /// List parameter. [itemType] is `string`, `integer`, `number`, `boolean`,
  /// or `enum`.
  ParamSpec.list(
    String name,
    String description,
    String itemType, {
    bool required = true,
    bool nullable = false,
    List<String>? enumValues,
  }) : this(
         name: name,
         description: description,
         type: 'list',
         required: required,
         nullable: nullable,
         itemType: itemType,
         enumValues: enumValues,
       );

  /// Parameter name sent to the model.
  final String name;

  /// Plain-language description sent to the model.
  final String description;

  /// `string`, `integer`, `number`, `boolean`, `enum`, or `list`.
  final String type;

  /// When true, a call must include this parameter.
  final bool required;

  /// Allowed values when [type] is `enum`, or when a list's items are enums.
  final List<String>? enumValues;

  /// Item type when [type] is `list`.
  final String? itemType;

  /// When true, the value may be null.
  final bool nullable;

  /// JSON Schema for every parameter on one action.
  ///
  /// Object schemas set `additionalProperties` to false.
  static Map<String, Object?> parametersSchema(List<ParamSpec> params) {
    final properties = <String, Object?>{};
    final requiredNames = <String>[];
    final seen = <String>{};
    for (final param in params) {
      if (!seen.add(param.name)) {
        throw ArgumentError("Duplicate parameter name '${param.name}'.");
      }
      properties[param.name] = param.toSchemaProperty();
      if (param.required) requiredNames.add(param.name);
    }
    return {
      'type': 'object',
      'properties': properties,
      'required': requiredNames,
      'additionalProperties': false,
    };
  }

  /// JSON Schema property for this parameter.
  Map<String, Object?> toSchemaProperty() {
    final property = <String, Object?>{'description': description};
    switch (type) {
      case 'string':
      case 'integer':
      case 'number':
      case 'boolean':
        _assignType(property, type);
      case 'enum':
        _assignType(property, 'string');
        property['enum'] = <Object?>[...enumValues!, if (nullable) null];
      case 'list':
        _assignType(property, 'array');
        property['items'] = _itemsSchema();
      default:
        throw StateError('Unsupported param type $type');
    }
    return property;
  }

  void _assignType(Map<String, Object?> property, String jsonType) {
    if (nullable) {
      property['type'] = <String>[jsonType, 'null'];
    } else {
      property['type'] = jsonType;
    }
  }

  Map<String, Object?> _itemsSchema() {
    final item = itemType!;
    if (item == 'enum') {
      return {'type': 'string', 'enum': List<String>.of(enumValues!)};
    }
    return {'type': item};
  }
}
