import 'dart:convert';

import 'package:shikkit_annotations/shikkit_annotations.dart';

import 'cost_controls.dart';

/// JSON sent for one action result, plus the character accounting around it.
class ShapedResult {
  /// Creates a shaped result.
  const ShapedResult({
    required this.json,
    required this.fullChars,
    required this.shapedChars,
    this.diagnostics = const [],
  });

  /// JSON text that would be placed in the tool message.
  final String json;

  /// Characters Baseline would have sent for this result.
  final int fullChars;

  /// Characters of [json].
  final int shapedChars;

  /// View or mapper problems. Empty when shaping succeeded.
  final List<CostDiagnostic> diagnostics;
}

/// Applied to the model when shaping itself fails. Carries no raw result
/// data, so a throwing mapper or mismatched view cannot leak host state.
const String _shapingFailedJson =
    '{"status":"error","code":"result_shaping_failed"}';

ShapedResult _shapingFailure({
  required String toolName,
  required Object? result,
  required CostDiagnostic diagnostic,
}) {
  var fullChars = 0;
  try {
    fullChars = jsonEncode(result).length;
  } catch (_) {
    // The raw result is not encodable; account only the safe payload.
    fullChars = _shapingFailedJson.length;
  }
  return ShapedResult(
    json: _shapingFailedJson,
    fullChars: fullChars,
    shapedChars: _shapingFailedJson.length,
    diagnostics: [diagnostic],
  );
}

/// Applies [resultMapper], then [resultView], then the character ceiling.
///
/// [defaultMaxChars] is the conversation ceiling. Null means no default.
/// [resultView.maxChars] overrides [defaultMaxChars] when it is set.
///
/// The input [result] is never mutated. On [ViewMismatch] or [ShapingFailed]
/// the model receives the constant fail-closed payload — never the raw
/// result. The ceiling applies to successful payloads only; the failure
/// payload is a short constant.
ShapedResult shapeResult({
  required Object? result,
  required String toolName,
  ResultView? resultView,
  Object? Function(Object? result)? resultMapper,
  int? defaultMaxChars,
}) {
  final maxChars = resultView?.maxChars ?? defaultMaxChars;

  var value = result;
  if (resultMapper != null) {
    try {
      value = resultMapper(result);
    } catch (error) {
      return _shapingFailure(
        toolName: toolName,
        result: result,
        diagnostic: ShapingFailed(toolName, error),
      );
    }
  }

  String full;
  String? mismatch;
  try {
    full = jsonEncode(value);
    mismatch = _mismatchDetail(value, resultView);
  } catch (error) {
    return _shapingFailure(
      toolName: toolName,
      result: result,
      diagnostic: ShapingFailed(toolName, error),
    );
  }
  if (mismatch != null) {
    return _shapingFailure(
      toolName: toolName,
      result: result,
      diagnostic: ViewMismatch(toolName, mismatch),
    );
  }

  final projected = _applyView(value, resultView);
  return _finish(
    full: full,
    projected: identical(projected, value) ? full : jsonEncode(projected),
    maxChars: maxChars,
  );
}

ShapedResult _finish({
  required String full,
  required String projected,
  required int? maxChars,
  List<CostDiagnostic> diagnostics = const [],
}) {
  final json = boundResultJson(projected, maxChars);
  return ShapedResult(
    json: json,
    fullChars: full.length,
    shapedChars: json.length,
    diagnostics: diagnostics,
  );
}

/// Cuts [json] at [maxChars] and appends the omission notice.
///
/// Shared by successful results and error payloads. The notice is appended
/// after the cut, so the result can be longer than [maxChars]. A null
/// ceiling, or a string that already fits, is unchanged.
String boundResultJson(String json, int? maxChars) {
  if (maxChars == null || json.length <= maxChars) return json;
  final omitted = json.length - maxChars;
  return '${json.substring(0, maxChars)}…[truncated $omitted characters]';
}

/// Why [view] does not match [value], or null when the view may be applied.
///
/// A scalar is never a mismatch. A field missing from a later item is not a
/// mismatch; only the first map item is checked.
String? _mismatchDetail(Object? value, ResultView? view) {
  if (view == null) return null;
  final fields = view.fields;
  final itemsKey = view.itemsKey;
  if (fields == null && itemsKey == null) return null;
  if (value is! Map && value is! List) return null;

  if (itemsKey != null) {
    if (value is! Map || !value.containsKey(itemsKey)) {
      return "itemsKey '$itemsKey' is absent";
    }
    final items = value[itemsKey];
    if (items is! List) return "itemsKey '$itemsKey' is not a list";
    return _fieldsMismatch(items, fields);
  }
  if (value is List) return _fieldsMismatch(value, fields);
  if (value is Map) return _fieldsMismatchOnMap(value, fields);
  return null;
}

String? _fieldsMismatch(List<dynamic> items, List<String>? fields) {
  if (fields == null) return null;
  for (final item in items) {
    if (item is Map) return _fieldsMismatchOnMap(item, fields);
  }
  return null;
}

String? _fieldsMismatchOnMap(Map<dynamic, dynamic> map, List<String>? fields) {
  if (fields == null) return null;
  for (final field in fields) {
    if (map.containsKey(field)) return null;
  }
  return 'none of the fields $fields exist on the first map item';
}

Object? _applyView(Object? value, ResultView? view) {
  if (view == null) return value;
  final fields = view.fields;
  final maxItems = view.maxItems;
  final itemsKey = view.itemsKey;
  if (fields == null && maxItems == null && itemsKey == null) return value;

  if (value is List && itemsKey == null) {
    return _shapeList(value, fields, maxItems);
  }
  if (value is Map && itemsKey != null) {
    final items = value[itemsKey];
    if (items is! List) return value;
    return _shapeMapItems(value, itemsKey, items, fields, maxItems);
  }
  if (value is Map && fields != null) return _projectMap(value, fields);
  return value;
}

Object? _shapeList(List<dynamic> value, List<String>? fields, int? maxItems) {
  final truncated = maxItems != null && maxItems < value.length;
  if (!truncated && fields == null) return value;
  final keep = truncated ? maxItems : value.length;
  final items = <Object?>[
    for (var i = 0; i < keep; i++) _projectItem(value[i], fields),
  ];
  if (!truncated) return items;
  return {'items': items, 'omittedItems': value.length - keep};
}

Object? _shapeMapItems(
  Map<dynamic, dynamic> map,
  String itemsKey,
  List<dynamic> items,
  List<String>? fields,
  int? maxItems,
) {
  final shaped = _shapeList(items, fields, maxItems);
  if (identical(shaped, items)) return map;
  final out = <String, Object?>{};
  for (final entry in map.entries) {
    final key = entry.key as String;
    out[key] = key == itemsKey
        ? (shaped is Map ? shaped['items'] : shaped)
        : entry.value;
  }
  if (shaped is Map) out['omittedItems'] = shaped['omittedItems'];
  return out;
}

Object? _projectItem(Object? item, List<String>? fields) {
  if (fields == null || item is! Map) return item;
  return _projectMap(item, fields);
}

Map<String, Object?> _projectMap(
  Map<dynamic, dynamic> map,
  List<String> fields,
) {
  final projected = <String, Object?>{};
  for (final field in fields) {
    if (map.containsKey(field)) projected[field] = map[field];
  }
  return projected;
}
