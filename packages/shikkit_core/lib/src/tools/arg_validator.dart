import 'param_schema.dart';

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
  }
  return const [];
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
  );
}
