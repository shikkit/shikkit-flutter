import 'dart:convert';

import 'content_record.dart';

/// Largest activity report the relay takes, in bytes.
///
/// A report is small on purpose: it holds how actions ended, and the content
/// of an action only when the relay keeps it.
const int maxActivityReportBytes = 65536;

/// Most events one report holds. Fewer makes it another request.
const int maxActivityEvents = 50;

/// Most values one event's `details` holds.
const int _maxDetails = 20;

/// Most characters of the text of one value of `details`.
const int _maxDetailChars = 200;

/// An id of a report: 1 to 200 printable ASCII characters.
const int _minIdLength = 1;
const int _maxIdLength = 200;

/// A field of the `client` block: 1 to 64 printable ASCII characters.
const int _maxClientFieldLength = 64;

/// The id of a conversation, as `wire.relay` §2 allows it in the header.
final RegExp _conversationId = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

/// An action name, an outcome name and the key of a value of `details`.
final RegExp _actionName = RegExp(r'^[a-zA-Z0-9_]{1,64}$');

/// The stop reason of a run, in snake case.
final RegExp _stopReason = RegExp(r'^[a-z_]{1,64}$');

const _origins = {'assistant', 'quick_reply'};

const _statuses = {'succeeded', 'failed', 'declined', 'invalid_arguments'};

const _returned = {'succeeded', 'failed', 'unknown'};

const _reasons = {'unknown_action', 'unavailable', 'bad_arguments'};

const _failures = {'limit_reached', 'unauthenticated', 'unavailable'};

const _platforms = {'android', 'ios', 'web', 'macos', 'windows', 'linux'};

/// A parsed activity report: only the fields that passed their check.
///
/// Nothing else of the body is kept, so a caller cannot log or store a field
/// the contract does not list. The content of an action (`arguments`,
/// `result`, `content_cut`) reaches this object only when [parseActivityReport]
/// is called with `keepContent: true`; otherwise it is dropped here, before
/// anything is written.
final class ActivityReport {
  const ActivityReport({required this.client, required this.events});

  /// The valid fields of the report's `client` block. Empty when the block
  /// is missing, is not an object, or has no valid field.
  final Map<String, Object?> client;

  /// One map per event that was taken, in the order sent. Each holds its
  /// common fields and the valid fields its type may have.
  final List<Map<String, Object?>> events;
}

/// Parses the body of a report.
///
/// Returns null when the body is not a JSON object whose `events` is a list
/// of [maxActivityEvents] events at most and of one at least: such a body is
/// a client error (`400`). A report of the right shape is returned even when
/// every one of its events is ignored. An event is ignored when it is not an
/// object, has a type the relay does not know, or lacks a valid `id`, `type`,
/// `conversation_id` or `age_ms`. A field of a taken event that is unknown or
/// breaks its rule is left out and the rest of the event is kept. A field is
/// never cut to make it valid.
///
/// With [keepContent] the content of an `action` event is kept too:
/// `arguments` and `result` when a string of at most [maxContentUnits] units,
/// and `content_cut` when `true`. Other events never carry them. Without
/// [keepContent] the content is dropped here.
///
/// This function never throws on the body's content.
ActivityReport? parseActivityReport(String raw, {bool keepContent = false}) {
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException {
    return null;
  }
  if (decoded is! Map) return null;
  final events = decoded['events'];
  if (events is! List || events.isEmpty || events.length > maxActivityEvents) {
    return null;
  }
  final taken = <Map<String, Object?>>[];
  for (final event in events) {
    final checked = _checkEvent(event, keepContent: keepContent);
    if (checked != null) taken.add(checked);
  }
  return ActivityReport(client: _checkClient(decoded['client']), events: taken);
}

/// The conversation id of [headerValue] when it is well formed, else null.
///
/// The form is that of `wire.relay` §2: 1 to 64 letters, digits, `-` or `_`.
/// Any other value is ignored, so nothing a caller writes beside that form
/// reaches the log.
String? checkedConversationId(String? headerValue) {
  if (headerValue == null || !_conversationId.hasMatch(headerValue)) {
    return null;
  }
  return headerValue;
}

Map<String, Object?>? _checkEvent(Object? event, {required bool keepContent}) {
  if (event is! Map) return null;
  final id = _id(event['id']);
  final conversationId = _conversationIdOf(event['conversation_id']);
  final ageMs = _count(event['age_ms']);
  if (id == null || conversationId == null || ageMs == null) return null;
  final type = event['type'];
  final fields = switch (type) {
    'action' => _actionFields(event, keepContent: keepContent),
    'turn' => _turnFields(event),
    'outcome' => _outcomeFields(event),
    _ => null,
  };
  if (fields == null) return null;
  return {
    'id': id,
    'type': type,
    'conversation_id': conversationId,
    'age_ms': ageMs,
    ...fields,
  };
}

Map<String, Object?> _actionFields(
  Map<dynamic, dynamic> event, {
  required bool keepContent,
}) => {
  'turn_id': ?_id(event['turn_id']),
  'tool_call_id': ?_id(event['tool_call_id']),
  'action': ?_matches(_actionName, event['action']),
  'origin': ?_fromList(_origins, event['origin']),
  'status': ?_fromList(_statuses, event['status']),
  'returned': ?_fromList(_returned, event['returned']),
  'stopped': ?_true(event['stopped']),
  'run_ms': ?_count(event['run_ms']),
  'confirm_ms': ?_count(event['confirm_ms']),
  'reason': ?_fromList(_reasons, event['reason']),
  'details': ?_details(event['details']),
  if (keepContent) 'arguments': ?_content(event['arguments']),
  if (keepContent) 'result': ?_content(event['result']),
  if (keepContent) 'content_cut': ?_true(event['content_cut']),
};

/// [value] as logged content: a string of at most [maxContentUnits] units, or
/// null. A longer value is left out, never cut.
String? _content(Object? value) {
  if (value is! String || value.length > maxContentUnits) return null;
  return value;
}

Map<String, Object?> _turnFields(Map<dynamic, dynamic> event) => {
  'turn_id': ?_id(event['turn_id']),
  'stop_reason': ?_matches(_stopReason, event['stop_reason']),
  'failure': ?_fromList(_failures, event['failure']),
  'request_ids': ?_ids(event['request_ids']),
};

Map<String, Object?> _outcomeFields(Map<dynamic, dynamic> event) => {
  'name': ?_matches(_actionName, event['name']),
  'tool_call_id': ?_id(event['tool_call_id']),
  'turn_id': ?_id(event['turn_id']),
  'details': ?_details(event['details']),
};

Map<String, Object?> _checkClient(Object? client) {
  if (client is! Map) return const {};
  final platform = _fromList(_platforms, client['platform']);
  return {
    'kit': ?_ascii(client['kit']),
    'app_version': ?_ascii(client['app_version']),
    'platform': ?platform,
    'language': ?_ascii(client['language']),
  };
}

/// [value] as an id of a report, or null.
String? _id(Object? value) => _ascii(value, max: _maxIdLength);

/// [value] as a field of the `client` block, or null.
String? _ascii(Object? value, {int max = _maxClientFieldLength}) {
  if (value is! String ||
      value.length < _minIdLength ||
      value.length > max ||
      !value.codeUnits.every(_printable)) {
    return null;
  }
  return value;
}

bool _printable(int code) => code >= 0x20 && code <= 0x7E;

String? _conversationIdOf(Object? value) {
  return value is String && _conversationId.hasMatch(value) ? value : null;
}

/// [value] when it is in [allowed], else null.
String? _fromList(Set<String> allowed, Object? value) {
  return value is String && allowed.contains(value) ? value : null;
}

/// [value] when it matches [pattern] whole, else null.
String? _matches(Pattern pattern, Object? value) {
  if (value is! String) return null;
  final match = pattern.matchAsPrefix(value);
  return match != null && match.end == value.length ? value : null;
}

/// [value] as a count of milliseconds: a whole number from 0 up.
int? _count(Object? value) => value is int && value >= 0 ? value : null;

/// [value] only when it is `true`. Any other value is left out.
bool? _true(Object? value) => value == true ? true : null;

List<String>? _ids(Object? value) {
  if (value is! List) return null;
  final ids = [for (final entry in value) ?_id(entry)];
  return ids.isEmpty ? null : ids;
}

Map<String, Object?>? _details(Object? value) {
  if (value is! Map) return null;
  final kept = <String, Object?>{};
  for (final entry in value.entries) {
    if (kept.length == _maxDetails) break;
    final key = entry.key;
    final detail = _detail(entry.value);
    if (key is String && _actionName.hasMatch(key) && detail != null) {
      kept[key] = detail;
    }
  }
  return kept;
}

/// [value] as one value of `details`: a boolean, a finite number, or a string
/// of at most [_maxDetailChars] characters.
Object? _detail(Object? value) {
  if (value is bool) return value;
  if (value is num) return value.isFinite ? value : null;
  if (value is String && value.length <= _maxDetailChars) return value;
  return null;
}
