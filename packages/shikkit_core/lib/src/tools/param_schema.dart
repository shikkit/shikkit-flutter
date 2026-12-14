/// Declared type of one action parameter.
///
/// The same object builds the JSON Schema property and drives argument checks.
class ParamSpec {
  /// Creates a parameter spec.
  ///
  /// [type] is one of `string`, `integer`, `number`, `boolean`, `enum`,
  /// `list`, or `object`. Enum params set [enumValues]. List params set
  /// [itemType] to one of those same names except `list`. Object params, and
  /// lists whose items are objects, set [properties] to a non-empty list of
  /// unique field specs. String params, and lists of string items, may set
  /// [format] to `date` or `date-time`. Records nest at most three levels
  /// deep; a list of records counts as one level.
  ParamSpec({
    required this.name,
    required this.description,
    required this.type,
    this.required = true,
    List<String>? enumValues,
    this.itemType,
    this.nullable = false,
    List<ParamSpec>? properties,
    this.format,
  }) : enumValues = enumValues == null
           ? null
           : List<String>.unmodifiable(enumValues),
       properties = properties == null
           ? null
           : List<ParamSpec>.unmodifiable(properties) {
    if (name.isEmpty) {
      throw ArgumentError.value(name, 'name', 'must not be empty');
    }
    const allowed = {
      'string',
      'integer',
      'number',
      'boolean',
      'enum',
      'list',
      'object',
    };
    if (!allowed.contains(type)) {
      throw ArgumentError.value(
        type,
        'type',
        'must be string, integer, number, boolean, enum, list, or object',
      );
    }
    if (type == 'enum') {
      if (this.enumValues == null || this.enumValues!.isEmpty) {
        throw ArgumentError('enum param requires enumValues');
      }
      if (itemType != null) {
        throw ArgumentError('enum param does not take itemType');
      }
      if (this.properties != null) {
        throw ArgumentError(
          'properties is only valid for object params and object list items',
        );
      }
    } else if (type == 'list') {
      const itemAllowed = {
        'string',
        'integer',
        'number',
        'boolean',
        'enum',
        'object',
      };
      if (itemType == null || !itemAllowed.contains(itemType)) {
        throw ArgumentError.value(
          itemType,
          'itemType',
          'must be string, integer, number, boolean, enum, or object',
        );
      }
      if (itemType == 'enum' &&
          (this.enumValues == null || this.enumValues!.isEmpty)) {
        throw ArgumentError('list of enum requires enumValues');
      }
      if (itemType != 'enum' && enumValues != null) {
        throw ArgumentError('enumValues is only valid for enum items');
      }
      if (itemType == 'object') {
        _checkProperties(name, this.properties);
      } else if (this.properties != null) {
        throw ArgumentError(
          'properties is only valid for object params and object list items',
        );
      }
    } else if (type == 'object') {
      if (enumValues != null || itemType != null) {
        throw ArgumentError(
          'enumValues and itemType are only valid for enum and list params',
        );
      }
      _checkProperties(name, this.properties);
    } else if (enumValues != null || itemType != null) {
      throw ArgumentError(
        'enumValues and itemType are only valid for enum and list params',
      );
    } else if (this.properties != null) {
      throw ArgumentError(
        'properties is only valid for object params and object list items',
      );
    }
    if (_objectLevels() > 3) {
      throw ArgumentError(
        "Parameter '$name' nests records more than 3 levels deep.",
      );
    }
    if (format != null) {
      const allowedFormats = {'date', 'date-time'};
      if (!allowedFormats.contains(format)) {
        throw ArgumentError.value(
          format,
          'format',
          'must be date or date-time',
        );
      }
      final isString = type == 'string';
      final isStringList = type == 'list' && itemType == 'string';
      if (!isString && !isStringList) {
        throw ArgumentError(
          'format is only valid for string params and lists of string items',
        );
      }
    }
  }

  /// Text parameter. [format] marks the text as a `date` or a `date-time`.
  ParamSpec.string(
    String name,
    String description, {
    bool required = true,
    bool nullable = false,
    String? format,
  }) : this(
         name: name,
         description: description,
         type: 'string',
         required: required,
         nullable: nullable,
         format: format,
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

  /// Record parameter whose fields are [properties].
  ///
  /// Every field is a full [ParamSpec] with its own name, description, type,
  /// and required and nullable flags. Field names must be unique and records
  /// nest at most three levels deep.
  ParamSpec.object(
    String name,
    String description,
    List<ParamSpec> properties, {
    bool required = true,
    bool nullable = false,
  }) : this(
         name: name,
         description: description,
         type: 'object',
         required: required,
         nullable: nullable,
         properties: properties,
       );

  /// List parameter. [itemType] is `string`, `integer`, `number`, `boolean`,
  /// `enum`, or `object`. A list of records sets [properties], which applies
  /// to every item.
  ParamSpec.list(
    String name,
    String description,
    String itemType, {
    bool required = true,
    bool nullable = false,
    List<String>? enumValues,
    List<ParamSpec>? properties,
  }) : this(
         name: name,
         description: description,
         type: 'list',
         required: required,
         nullable: nullable,
         itemType: itemType,
         enumValues: enumValues,
         properties: properties,
       );

  /// Parameter name sent to the model.
  final String name;

  /// Plain-language description sent to the model.
  final String description;

  /// `string`, `integer`, `number`, `boolean`, `enum`, `list`, or `object`.
  final String type;

  /// When true, a call must include this parameter.
  final bool required;

  /// Allowed values when [type] is `enum`, or when a list's items are enums.
  final List<String>? enumValues;

  /// Item type when [type] is `list`.
  final String? itemType;

  /// When true, the value may be null.
  final bool nullable;

  /// Field specs when [type] is `object`, or when a list's items are objects.
  ///
  /// The list is copied and unmodifiable. Field names are unique and at least
  /// one field is required.
  final List<ParamSpec>? properties;

  /// `date` or `date-time` when a string, or a list's string items, carry a
  /// date format. Refused for every other type.
  final String? format;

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
        if (type == 'string' && format != null) {
          property['format'] = format;
        }
      case 'enum':
        _assignType(property, 'string');
        property['enum'] = <Object?>[...enumValues!, if (nullable) null];
      case 'list':
        _assignType(property, 'array');
        property['items'] = _itemsSchema();
      case 'object':
        _assignType(property, 'object');
        property.addAll(_objectShape());
      default:
        throw StateError('Unsupported param type $type');
    }
    return property;
  }

  /// How many levels of records this spec contains.
  ///
  /// An object, or a list of objects, counts as one level; the total adds the
  /// deepest child. Registration refuses more than three levels.
  int _objectLevels() {
    final self = (type == 'object' || (type == 'list' && itemType == 'object'))
        ? 1
        : 0;
    var deepest = 0;
    for (final field in properties ?? const <ParamSpec>[]) {
      final levels = field._objectLevels();
      if (levels > deepest) deepest = levels;
    }
    return self + deepest;
  }

  static void _checkProperties(String paramName, List<ParamSpec>? fields) {
    if (fields == null || fields.isEmpty) {
      throw ArgumentError.value(
        fields,
        'properties',
        "Parameter '$paramName' requires a non-empty properties list",
      );
    }
    final seen = <String>{};
    for (final field in fields) {
      if (!seen.add(field.name)) {
        throw ArgumentError(
          "Duplicate property name '${field.name}' in parameter '$paramName'.",
        );
      }
    }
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
    if (item == 'object') {
      return {'type': 'object', ..._objectShape()};
    }
    if (item == 'string' && format != null) {
      return {'type': 'string', 'format': format};
    }
    return {'type': item};
  }

  Map<String, Object?> _objectShape() {
    final fields = <String, Object?>{};
    final requiredFields = <String>[];
    for (final field in properties!) {
      fields[field.name] = field.toSchemaProperty();
      if (field.required) requiredFields.add(field.name);
    }
    return {
      'properties': fields,
      'required': requiredFields,
      'additionalProperties': false,
    };
  }
}
