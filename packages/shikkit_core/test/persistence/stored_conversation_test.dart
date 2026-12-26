import 'dart:convert';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

void main() {
  final savedAt = DateTime.utc(2026, 12, 20, 10);
  final lastActivityAt = DateTime.utc(2026, 12, 21, 9, 30);

  Map<String, Object?> validJson() {
    return <String, Object?>{
      'schemaVersion': 1,
      'savedAt': '2026-12-20T10:00:00.000Z',
      'lastActivityAt': '2026-12-21T09:30:00.000Z',
      'rows': <Map<String, Object?>>[
        {'kind': 'user', 'text': 'Hi', 'at': '2026-12-21T09:00:00Z'},
        {'kind': 'assistant', 'text': 'Hello', 'at': '2026-12-21T09:00:05Z'},
        {
          'kind': 'assistant',
          'text': 'Long reply',
          'at': '2026-12-21T09:00:06Z',
          'truncated': true,
        },
        {
          'kind': 'action',
          'name': 'get_status',
          'label': 'Get status',
          'arguments': <String, Object?>{'id': 'a-1', 'count': 2, 'note': null},
          'status': 'succeeded',
          'at': '2026-12-21T09:00:10Z',
          'result': <String, Object?>{'ok': true},
        },
      ],
      'history': <Map<String, Object?>>[
        {'role': 'user', 'content': 'Hi'},
        {
          'role': 'assistant',
          'toolCalls': [
            {
              'id': 'call_1',
              'name': 'get_status',
              'argumentsJson': '{"id":"a-1"}',
            },
          ],
        },
        {'role': 'tool', 'toolCallId': 'call_1', 'content': '{"ok":true}'},
        {'role': 'assistant', 'content': 'Done'},
      ],
    };
  }

  /// Decodes through real JSON text, the path a store reads from disk.
  StoredConversation decode(Map<String, Object?> json) {
    return StoredConversation.fromJson(jsonDecode(jsonEncode(json)) as Object?);
  }

  void expectRejected(Object? json) {
    expect(() => StoredConversation.fromJson(json), throwsFormatException);
  }

  test('round trips rows and history through JSON', () {
    final record = decode(validJson());
    expect(record.schemaVersion, 1);
    expect(record.savedAt, savedAt);
    expect(record.lastActivityAt, lastActivityAt);
    expect(record.rows, hasLength(4));
    expect(record.history, hasLength(4));
    expect(record.history.map((message) => message.role), [
      MessageRole.user,
      MessageRole.assistant,
      MessageRole.tool,
      MessageRole.assistant,
    ]);
    final call = record.history[1].toolCalls!.single;
    expect(call.id, 'call_1');
    expect(call.name, 'get_status');
    expect(call.argumentsJson, '{"id":"a-1"}');
    expect(record.history[2].toolCallId, 'call_1');
    // And back out unchanged.
    expect(record.toJson(), validJson());
  });

  test('round trips a record built with the constructor', () {
    final record = StoredConversation(
      savedAt: savedAt,
      lastActivityAt: lastActivityAt,
      rows: [
        {'kind': 'user', 'text': 'Hi', 'at': '2026-12-21T09:00:00Z'},
        {
          'kind': 'action',
          'name': 'get_status',
          'label': 'Get status',
          'arguments': const {'id': 'a-1'},
          'status': 'failed',
          'at': '2026-12-21T09:00:10Z',
        },
      ],
      history: const [
        Message(role: MessageRole.user, content: 'Hi'),
        Message(role: MessageRole.assistant, content: 'Hello'),
      ],
    );
    final restored = StoredConversation.fromJson(
      jsonDecode(jsonEncode(record.toJson())) as Object?,
    );
    expect(restored.toJson(), record.toJson());
  });

  test('accepts a call with no result', () {
    final json = validJson();
    (json['history'] as List).removeAt(2); // the tool result; the call stays
    final record = decode(json);
    expect(record.history.map((message) => message.role), [
      MessageRole.user,
      MessageRole.assistant,
      MessageRole.assistant,
    ]);
  });

  test('rejects json that is not an object', () {
    expectRejected('[1,2]');
    expectRejected('"nope"');
    expectRejected(null);
  });

  test('rejects a missing key', () {
    for (final key in [
      'schemaVersion',
      'savedAt',
      'lastActivityAt',
      'rows',
      'history',
    ]) {
      final json = validJson()..remove(key);
      expectRejected(json);
    }
  });

  test('rejects an unknown key', () {
    expectRejected(validJson()..['note'] = 'extra');
    final rowJson = validJson();
    (rowJson['rows'] as List).first['extra'] = 1;
    expectRejected(rowJson);
    final historyJson = validJson();
    (historyJson['history'] as List).first['extra'] = 1;
    expectRejected(historyJson);
  });

  test('rejects a wrong type', () {
    expectRejected(validJson()..['schemaVersion'] = '1');
    expectRejected(validJson()..['savedAt'] = 12);
    expectRejected(validJson()..['rows'] = 'none');
    expectRejected(validJson()..['history'] = {'role': 'user'});
    final rowText = validJson();
    (rowText['rows'] as List).first['text'] = 7;
    expectRejected(rowText);
    final truncated = validJson();
    (truncated['rows'] as List)[1]['truncated'] = 'yes';
    expectRejected(truncated);
    final label = validJson();
    (label['rows'] as List)[3]['label'] = true;
    expectRejected(label);
    final role = validJson();
    (role['history'] as List).first['role'] = 3;
    expectRejected(role);
    final content = validJson();
    (content['history'] as List).first['content'] = 9;
    expectRejected(content);
  });

  test('rejects a schema version other than 1', () {
    expectRejected(validJson()..['schemaVersion'] = 2);
    expectRejected(validJson()..['schemaVersion'] = 0);
  });

  test('rejects a date that is not ISO 8601 UTC', () {
    expectRejected(validJson()..['savedAt'] = 'yesterday');
    expectRejected(validJson()..['savedAt'] = '2026-12-21T09:00:00');
    expectRejected(validJson()..['lastActivityAt'] = '2026-12-21');
    final rowAt = validJson();
    (rowAt['rows'] as List).first['at'] = 'not a date';
    expectRejected(rowAt);
  });

  test('rejects an unknown row kind', () {
    final json = validJson();
    (json['rows'] as List).first['kind'] = 'notice';
    expectRejected(json);
  });

  test('rejects an empty action name', () {
    final json = validJson();
    (json['rows'] as List)[3]['name'] = '';
    expectRejected(json);
  });

  test('rejects arguments that are not a string-keyed map of JSON values', () {
    final notAMap = validJson();
    (notAMap['rows'] as List)[3]['arguments'] = 'id=a-1';
    expectRejected(notAMap);

    final nonStringKey = validJson();
    (nonStringKey['rows'] as List)[3]['arguments'] = {1: 'a'};
    expectRejected(nonStringKey);

    final nonJsonValue = validJson();
    (nonJsonValue['rows'] as List)[3]['arguments'] = {
      'when': DateTime.utc(2026, 12, 21),
    };
    expectRejected(nonJsonValue);

    final nestedNonJsonValue = validJson();
    (nestedNonJsonValue['rows'] as List)[3]['arguments'] = {
      'items': [DateTime.utc(2026, 12, 21)],
    };
    expectRejected(nestedNonJsonValue);

    final badResult = validJson();
    (badResult['rows'] as List)[3]['result'] = DateTime.utc(2026, 12, 21);
    expectRejected(badResult);
  });

  test('rejects an unknown action status', () {
    final json = validJson();
    (json['rows'] as List)[3]['status'] = 'running';
    expectRejected(json);
  });

  test('rejects a history role other than user, assistant or tool', () {
    final json = validJson();
    (json['history'] as List).first['role'] = 'system';
    expectRejected(json);
  });

  test('rejects tool calls on a non-assistant message', () {
    final json = validJson();
    (json['history'] as List).first['toolCalls'] = [
      {'id': 'call_1', 'name': 'get_status', 'argumentsJson': '{}'},
    ];
    expectRejected(json);
  });

  test('rejects duplicate call ids in one message', () {
    final json = validJson();
    (json['history'] as List)[1]['toolCalls'] = [
      {'id': 'call_1', 'name': 'get_status', 'argumentsJson': '{}'},
      {'id': 'call_1', 'name': 'get_status', 'argumentsJson': '{}'},
    ];
    expectRejected(json);
  });

  test('rejects a tool message without a call id', () {
    final json = validJson();
    (json['history'] as List)[2].remove('toolCallId');
    expectRejected(json);
  });

  test('rejects a result with no matching earlier call', () {
    final json = validJson();
    (json['history'] as List)[2]['toolCallId'] = 'ghost';
    expectRejected(json);

    final noAssistant = validJson()
      ..['history'] = [
        {'role': 'tool', 'toolCallId': 'call_1', 'content': '{}'},
      ];
    expectRejected(noAssistant);
  });

  test('rejects a second result for one call', () {
    final json = validJson();
    (json['history'] as List).insert(3, {
      'role': 'tool',
      'toolCallId': 'call_1',
      'content': '{}',
    });
    expectRejected(json);
  });

  test('rejects a non-tool message between a call and its result', () {
    final json = validJson();
    (json['history'] as List).insert(2, {
      'role': 'user',
      'content': 'interrupting',
    });
    expectRejected(json);
  });

  // CR-0037 (US2): the conversation id of the chat, saved while reports are
  // on. Absent is valid: a chat saved with reports off holds none.
  group('the conversation id', () {
    test('round trips through JSON', () {
      final json = validJson()..['conversationId'] = 'Chat-1_abcdef';
      final record = decode(json);
      expect(record.conversationId, 'Chat-1_abcdef');
      expect(record.toJson(), json);
    });

    test('is absent in a record that holds none', () {
      final record = decode(validJson());
      expect(record.conversationId, isNull);
      // Byte-for-byte as before the key existed.
      expect(record.toJson(), validJson());
      expect(jsonEncode(record.toJson()), isNot(contains('conversationId')));
    });

    test('accepts the shortest and the longest well-formed value', () {
      for (final id in ['a', 'A', '0', '-', '_', 'x' * 64, 'z' * 64]) {
        expect(decode(validJson()..['conversationId'] = id).conversationId, id);
      }
    });

    test('rejects a value that breaks the form', () {
      for (final id in [
        '',
        'x' * 65,
        'two words',
        'line\nbreak',
        'ends with a newline\n',
        'tab\t',
        'é',
        'a.b',
        'a/b',
        'a+b',
        'a=b',
        'a:b',
        7,
        true,
        <Object?>[],
      ]) {
        expectRejected(validJson()..['conversationId'] = id);
      }
    });

    test('reads an explicit null as no id, like the other optional keys', () {
      final record = decode(validJson()..['conversationId'] = null);
      expect(record.conversationId, isNull);
      expect(record.toJson(), validJson());
    });

    test('keeps the schema version at 1', () {
      final json = validJson()..['conversationId'] = 'Chat-1';
      expect(decode(json).schemaVersion, 1);
      expect(json['schemaVersion'], 1);
    });

    test('is kept by a record built with the constructor', () {
      final record = StoredConversation(
        savedAt: savedAt,
        lastActivityAt: lastActivityAt,
        conversationId: 'Chat-2',
      );
      expect(record.conversationId, 'Chat-2');
      expect(
        StoredConversation.fromJson(
          jsonDecode(jsonEncode(record.toJson())) as Object?,
        ).conversationId,
        'Chat-2',
      );
    });
  });
  group('the ended key of an assistant row', () {
    for (final ended in const ['stopped', 'incomplete']) {
      test('accepts $ended and round-trips', () {
        final json = validJson();
        (json['rows'] as List)[1]['ended'] = ended;
        final record = decode(json);
        expect(record.rows[1]['ended'], ended);
        expect(record.toJson(), json);
      });
    }

    test('absent means complete', () {
      final record = decode(validJson());
      expect(record.rows[1].containsKey('ended'), isFalse);
      expect(record.rows[2].containsKey('ended'), isFalse);
    });

    test('rejects any other value', () {
      for (final value in const [
        'complete',
        'cancelled',
        'STOPPED',
        '',
        'stopped ',
      ]) {
        final json = validJson();
        (json['rows'] as List)[1]['ended'] = value;
        expectRejected(json);
      }
    });

    test('rejects a non-string', () {
      for (final value in const [true, 1, null, <Object?>[]]) {
        final json = validJson();
        (json['rows'] as List)[1]['ended'] = value;
        expectRejected(json);
      }
    });

    test('is rejected on a user or action row', () {
      final userJson = validJson();
      (userJson['rows'] as List)[0]['ended'] = 'stopped';
      expectRejected(userJson);

      final actionJson = validJson();
      (actionJson['rows'] as List)[3]['ended'] = 'incomplete';
      expectRejected(actionJson);
    });

    test('a record without it encodes as before', () {
      final record = decode(validJson());
      expect(record.toJson(), validJson());
      expect(jsonEncode(record.toJson()), isNot(contains('ended')));
    });
  });
}
