import 'param_schema.dart';

final RegExp _datePattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

// RFC 3339 date-time: a calendar date, `T` or `t`, HH 00-23, :MM 00-59,
// :SS 00-60 (a leap second), optional fractions, then `Z`, `z`, or ±HH:MM.
final RegExp _dateTimePattern = RegExp(
  r'^(\d{4})-(\d{2})-(\d{2})[Tt]'
  r'([01]\d|2[0-3]):([0-5]\d):([0-5]\d|60)'
  r'(\.\d+)?'
  r'([Zz]|[+-]([01]\d|2[0-3]):[0-5]\d)$',
);

/// Checks [arguments] against [params].
///
/// Returns every problem. An empty list means the arguments are valid and a
/// handler may run.
List<String> validateArguments(
  List<ParamSpec> params,
  Map<String, Object?> arguments,
) {
  final problems = <String>[];
  final known = <String>{};

  for (final param in params) {
    known.add(param.name);
    if (!arguments.containsKey(param.name)) {
      if (param.required) {
        problems.add("Missing required parameter '${param.name}'.");
      }
      continue;
    }
    final value = arguments[param.name];
    if (value == null) {
      if (!param.nullable) {
        problems.add("Parameter '${param.name}' must not be null.");
      }
      continue;
    }
    problems.addAll(_checkTyped(param, value, "Parameter '${param.name}'"));
  }

  for (final key in arguments.keys) {
    if (!known.contains(key)) {
      problems.add("Unknown parameter '$key'.");
    }
  }
  return problems;
}

List<String> _checkTyped(ParamSpec spec, Object value, String label) {
  switch (spec.type) {
    case 'string':
      if (value is! String) return ['$label must be a string.'];
      if (spec.format == 'date' && !_isIsoDate(value)) {
        return ['$label must be a date in the form YYYY-MM-DD.'];
      }
      if (spec.format == 'date-time' && !_isRfc3339DateTime(value)) {
        return [
          '$label must be a date-time in RFC 3339 form, for example '
              '2026-12-14T09:30:00Z.',
        ];
      }
    case 'integer':
      if (value is! int) return ['$label must be an integer.'];
    case 'number':
      if (value is! num) return ['$label must be a number.'];
    case 'boolean':
      if (value is! bool) return ['$label must be a boolean.'];
    case 'enum':
      if (value is! String) return ['$label must be a string.'];
      final allowed = spec.enumValues ?? const <String>[];
      if (!allowed.contains(value)) {
        return ['$label must be one of: ${allowed.join(', ')}.'];
      }
    case 'list':
      if (value is! List) return ['$label must be a list.'];
      final problems = <String>[];
      final itemSpec = _itemSpec(spec);
      for (var i = 0; i < value.length; i++) {
        final item = value[i];
        final itemLabel = '$label item at index $i';
        if (item == null) {
          problems.add('$itemLabel must not be null.');
          continue;
        }
        problems.addAll(_checkTyped(itemSpec, item, itemLabel));
      }
      return problems;
    case 'object':
      if (value is! Map) return ['$label must be an object.'];
      return _checkObject(spec, value, label);
  }
  return const [];
}

/// Checks a record value against its field specs.
///
/// Declared fields are checked in order (missing, null, typed checks), then
/// unknown keys are reported in the value's own order.
List<String> _checkObject(ParamSpec spec, Map value, String label) {
  final problems = <String>[];
  for (final field in spec.properties!) {
    if (!value.containsKey(field.name)) {
      if (field.required) {
        problems.add("$label is missing required property '${field.name}'.");
      }
      continue;
    }
    final fieldValue = value[field.name];
    if (fieldValue == null) {
      if (!field.nullable) {
        problems.add("$label property '${field.name}' must not be null.");
      }
      continue;
    }
    problems.addAll(
      _checkTyped(field, fieldValue, "$label property '${field.name}'"),
    );
  }
  final known = spec.properties!.map((field) => field.name).toSet();
  for (final key in value.keys) {
    if (!known.contains(key)) {
      problems.add("$label has unknown property '$key'.");
    }
  }
  return problems;
}

ParamSpec _itemSpec(ParamSpec listSpec) {
  final itemType = listSpec.itemType!;
  if (itemType == 'enum') {
    return ParamSpec.enumeration(
      listSpec.name,
      listSpec.description,
      listSpec.enumValues!,
    );
  }
  return ParamSpec(
    name: listSpec.name,
    description: listSpec.description,
    type: itemType,
    properties: listSpec.properties,
    format: listSpec.format,
  );
}

/// A real calendar date written as `YYYY-MM-DD`.
bool _isIsoDate(String value) =>
    _isCalendarDate(_datePattern.firstMatch(value));

/// An RFC 3339 date-time with a `Z`, `z`, or numeric time offset.
bool _isRfc3339DateTime(String value) =>
    _isCalendarDate(_dateTimePattern.firstMatch(value));

/// Whether [match] carries a year, month, and day that form a real date.
bool _isCalendarDate(RegExpMatch? match) {
  if (match == null) return false;
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  final built = DateTime.utc(year, month, day);
  return built.year == year && built.month == month && built.day == day;
}
