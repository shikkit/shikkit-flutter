import 'package:meta/meta.dart';

import '../provider/messages.dart';

/// Record schema this version of the kit reads and writes.
const int _schemaVersion = 1;

/// Form of a saved conversation id: letters, digits, `_` and `-`, at most
/// 64 of them.
final RegExp _conversationIdForm = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

/// One user's conversation as saved between visits.
///
/// Holds the rows the chat shows and the history the assistant holds, with
/// [schemaVersion] for format evolution. The constructor does not validate:
/// a host (or a store) may build a record freely. [fromJson] treats its
/// input as untrusted data and throws [FormatException] on a missing or
/// unknown key, a wrong type, or any broken rule below, so a caller can
/// validate a record with `StoredConversation.fromJson(record.toJson())`.
///
/// Rows carry a fixed `kind`: `user` (text, at), `assistant` (text, at,
/// optional truncated, optional ended: `stopped` or `incomplete`) and `action` (non-empty name, label, arguments as a
/// string-keyed map of JSON values, status `succeeded`/`failed`/`declined`,
/// at, optional result as any JSON value). The only other key is the
/// optional [conversationId]. Nothing else is ever written.
class StoredConversation {
  /// Creates a record. The fields are stored as given; see [fromJson] for
  /// the rules a saved record must satisfy.
  ///
  /// [conversationId] is stored only for a chat whose activity reports are
  /// on; see the field.
  StoredConversation({
    this.schemaVersion = _schemaVersion,
    required this.savedAt,
    required this.lastActivityAt,
    this.conversationId,
    List<Map<String, Object?>> rows = const [],
    List<Message> history = const [],
  }) : rows = List<Map<String, Object?>>.of(rows),
       history = List<Message>.of(history);

  /// Decodes and validates a record read from a store.
  ///
  /// [json] is the value a JSON document decodes to, or any structure a
  /// host-built record's [toJson] produced. Throws [FormatException] when
  /// anything is missing, unknown, of the wrong type, or breaks a rule.
  factory StoredConversation.fromJson(Object? json) {
    if (json is! Map) _fail('The record is not an object.');
    _checkKeys(
      json,
      const {'schemaVersion', 'savedAt', 'lastActivityAt', 'rows', 'history'},
      const {'conversationId'},
      'The record',
    );
    final version = json['schemaVersion'];
    if (version is! int) _fail('schemaVersion must be an int.');
    if (version != _schemaVersion) {
      _fail('schemaVersion must be $_schemaVersion, not $version.');
    }
    final conversationId = json['conversationId'];
    if (conversationId is! String?) {
      _fail('conversationId must be a string.');
    }
    if (conversationId != null &&
        !_conversationIdForm.hasMatch(conversationId)) {
      _fail('conversationId must be 1 to 64 letters, digits, "_" or "-".');
    }
    return StoredConversation(
      schemaVersion: version,
      savedAt: _date(json['savedAt'], 'savedAt'),
      lastActivityAt: _date(json['lastActivityAt'], 'lastActivityAt'),
      conversationId: conversationId,
      rows: _rows(json['rows']),
      history: _history(json['history']),
    );
  }

  /// Format of this record. Only [_schemaVersion] is readable today.
  final int schemaVersion;

  /// When the host's store wrote this record.
  final DateTime savedAt;

  /// When the conversation was last active, which expiry reads.
  final DateTime lastActivityAt;

  /// Transcript rows in display order; see the class comment for the kinds.
  final List<Map<String, Object?>> rows;

  /// The messages the assistant held when the record was written.
  final List<Message> history;

  /// Id of the conversation this record was saved from, as
  /// [AgentConversation.conversationId] gives it.
  ///
  /// Null for a chat whose activity reports are off: then no id is sent or
  /// stored, and the key is left out of [toJson], so such a record is as it
  /// was before the key existed. A stored value is 1 to 64 characters from
  /// letters, digits, `_` and `-`; anything else fails [fromJson]. Pass it
  /// back to `AgentConversation.importHistory` so a resumed chat keeps its
  /// id.
  final String? conversationId;

  /// Encodes the record for a store, without validating it.
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'schemaVersion': schemaVersion,
      'savedAt': savedAt.toUtc().toIso8601String(),
      'lastActivityAt': lastActivityAt.toUtc().toIso8601String(),
      if (conversationId != null) 'conversationId': conversationId,
      'rows': [for (final row in rows) row],
      'history': [for (final message in history) _messageJson(message)],
    };
  }

  static Map<String, Object?> _messageJson(Message message) {
    return <String, Object?>{
      'role': message.role.name,
      if (message.content != null) 'content': message.content,
      if (message.toolCalls != null)
        'toolCalls': [
          for (final call in message.toolCalls!)
            {
              'id': call.id,
              'name': call.name,
              'argumentsJson': call.argumentsJson,
            },
        ],
      if (message.toolCallId != null) 'toolCallId': message.toolCallId,
    };
  }

  static List<Map<String, Object?>> _rows(Object? value) {
    if (value is! List) _fail('rows must be a list.');
    return [for (final entry in value) _row(entry)];
  }

  static Map<String, Object?> _row(Object? entry) {
    if (entry is! Map) _fail('A row is not an object.');
    final kind = entry['kind'];
    if (kind is! String) _fail('A row kind must be a string.');
    switch (kind) {
      case 'user':
        _checkKeys(entry, const {'kind', 'text', 'at'}, const {}, 'A user row');
        _text(entry['text'], 'A user row text');
        _date(entry['at'], 'A user row at');
      case 'assistant':
        _checkKeys(
          entry,
          const {'kind', 'text', 'at'},
          const {'truncated', 'ended'},
          'An assistant row',
        );
        _text(entry['text'], 'An assistant row text');
        _date(entry['at'], 'An assistant row at');
        final truncated = entry['truncated'];
        if (truncated is! bool?) {
          _fail('An assistant row truncated must be a bool.');
        }
        if (entry.containsKey('ended')) {
          final ended = entry['ended'];
          if (ended is! String ||
              (ended != 'stopped' && ended != 'incomplete')) {
            _fail('An assistant row ended must be "stopped" or "incomplete".');
          }
        }
      case 'action':
        _checkKeys(
          entry,
          const {'kind', 'name', 'label', 'arguments', 'status', 'at'},
          const {'result'},
          'An action row',
        );
        final name = _text(entry['name'], 'An action row name');
        if (name.isEmpty) _fail('An action row name must not be empty.');
        _text(entry['label'], 'An action row label');
        final arguments = entry['arguments'];
        if (arguments is! Map || !_isJsonValue(arguments)) {
          _fail(
            'An action row arguments must be a string-keyed map of JSON values.',
          );
        }
        final status = entry['status'];
        if (status is! String ||
            !const {'succeeded', 'failed', 'declined'}.contains(status)) {
          _fail('An action row status must be succeeded, failed or declined.');
        }
        _date(entry['at'], 'An action row at');
        final result = entry['result'];
        if (result != null && !_isJsonValue(result)) {
          _fail('An action row result must be a JSON value.');
        }
      default:
        _fail('A row kind must be user, assistant or action, not "$kind".');
    }
    return <String, Object?>{
      for (final key in entry.keys) key as String: entry[key],
    };
  }

  static List<Message> _history(Object? value) {
    if (value is! List) _fail('history must be a list.');
    final messages = <Message>[];
    for (final entry in value) {
      if (entry is! Map) _fail('A history message is not an object.');
      _checkKeys(
        entry,
        const {'role'},
        const {'content', 'toolCalls', 'toolCallId'},
        'A history message',
      );
      final roleName = entry['role'];
      if (roleName is! String) {
        _fail('A history message role must be a string.');
      }
      final MessageRole role;
      switch (roleName) {
        case 'user':
          role = MessageRole.user;
        case 'assistant':
          role = MessageRole.assistant;
        case 'tool':
          role = MessageRole.tool;
        default:
          _fail(
            'A history message role must be user, assistant or tool, '
            'not "$roleName".',
          );
      }
      final content = entry['content'];
      if (content is! String?) {
        _fail('A history message content must be a string.');
      }
      final toolCallId = entry['toolCallId'];
      if (toolCallId is! String?) {
        _fail('A history message toolCallId must be a string.');
      }
      List<ToolCall>? toolCalls;
      final rawCalls = entry['toolCalls'];
      if (rawCalls != null) {
        if (rawCalls is! List) {
          _fail('A history message toolCalls must be a list.');
        }
        toolCalls = [for (final call in rawCalls) _toolCall(call)];
      }
      messages.add(
        Message(
          role: role,
          content: content,
          toolCalls: toolCalls,
          toolCallId: toolCallId,
        ),
      );
    }
    validateStoredHistory(messages);
    return messages;
  }

  static ToolCall _toolCall(Object? value) {
    if (value is! Map) _fail('A tool call is not an object.');
    _checkKeys(
      value,
      const {'id', 'name', 'argumentsJson'},
      const {},
      'A tool call',
    );
    final id = value['id'];
    if (id is! String) _fail('A tool call id must be a string.');
    final name = value['name'];
    if (name is! String) _fail('A tool call name must be a string.');
    final argumentsJson = value['argumentsJson'];
    if (argumentsJson is! String) {
      _fail('A tool call argumentsJson must be a string.');
    }
    return ToolCall(id: id, name: name, argumentsJson: argumentsJson);
  }

  static String _text(Object? value, String what) {
    if (value is! String) _fail('$what must be a string.');
    return value;
  }

  static DateTime _date(Object? value, String what) {
    if (value is! String) _fail('$what must be an ISO 8601 UTC string.');
    final parsed = DateTime.tryParse(value);
    if (parsed == null || !parsed.isUtc) {
      _fail('$what must be an ISO 8601 UTC string, not "$value".');
    }
    return parsed;
  }

  static void _checkKeys(
    Map map,
    Set<String> required,
    Set<String> optional,
    String what,
  ) {
    for (final key in required) {
      if (!map.containsKey(key)) _fail('$what is missing the key "$key".');
    }
    final allowed = required.union(optional);
    for (final key in map.keys) {
      if (key is! String || !allowed.contains(key)) {
        _fail('$what has an unknown key "$key".');
      }
    }
  }

  static bool _isJsonValue(Object? value) {
    if (value == null || value is String) return true;
    if (value is bool) return true;
    if (value is num) return value.isFinite;
    if (value is List) return value.every(_isJsonValue);
    if (value is Map) {
      for (final key in value.keys) {
        if (key is! String) return false;
      }
      return value.values.every(_isJsonValue);
    }
    return false;
  }

  static Never _fail(String message) {
    throw FormatException('Invalid stored conversation: $message');
  }
}

/// Whether [id] has the form [StoredConversation.conversationId] accepts.
///
/// Internal: `AgentConversation.importHistory` checks a restored id with the
/// same rule, before it changes anything.
@internal
bool isStoredConversationId(String id) => _conversationIdForm.hasMatch(id);

/// Checks [messages] against the stored-history rules.
///
/// Roles are `user`, `assistant` or `tool`; tool calls sit on assistant
/// messages only, with unique ids within one message; a tool message carries
/// the id of an unanswered call of the closest earlier assistant message,
/// with only tool messages between them. A call with no result is valid.
/// Throws [FormatException] without touching anything, so both the record
/// reader and history import share it.
@internal
void validateStoredHistory(List<Message> messages) {
  // Call ids are unique within one reply only, so answers reset with each.
  final answered = <String>{};
  for (var i = 0; i < messages.length; i++) {
    final message = messages[i];
    if (message.role == MessageRole.system) {
      throw const FormatException(
        'Invalid stored history: the system role is not allowed.',
      );
    }
    final calls = message.toolCalls;
    if (calls != null) {
      if (message.role != MessageRole.assistant) {
        throw const FormatException(
          'Invalid stored history: tool calls are allowed on assistant '
          'messages only.',
        );
      }
      final ids = <String>{};
      for (final call in calls) {
        if (!ids.add(call.id)) {
          throw FormatException(
            'Invalid stored history: duplicate call id "${call.id}" in one '
            'message.',
          );
        }
      }
    }
    if (message.role != MessageRole.tool) {
      answered.clear();
      continue;
    }
    final callId = message.toolCallId;
    if (callId == null) {
      throw const FormatException(
        'Invalid stored history: a tool message has no call id.',
      );
    }
    if (answered.contains(callId)) {
      throw FormatException(
        'Invalid stored history: call "$callId" already has a result.',
      );
    }
    Message? owner;
    for (var j = i - 1; j >= 0; j--) {
      final earlier = messages[j];
      if (earlier.role == MessageRole.tool) continue;
      if (earlier.role == MessageRole.assistant) owner = earlier;
      break;
    }
    final ownerCalls = owner?.toolCalls ?? const <ToolCall>[];
    if (ownerCalls.every((call) => call.id != callId)) {
      throw FormatException(
        'Invalid stored history: a result answers no earlier call "$callId".',
      );
    }
    answered.add(callId);
  }
}
