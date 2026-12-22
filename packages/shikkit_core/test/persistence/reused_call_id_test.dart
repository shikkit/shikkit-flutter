import 'dart:io';

import 'package:shikkit_core/file_conversation_store.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

/// CR-0025: some providers number tool calls from the start in every reply,
/// and the file store must remove everything it wrote for a key.
void main() {
  Message call(String id) => Message(
    role: MessageRole.assistant,
    toolCalls: [ToolCall(id: id, name: 'lookup', argumentsJson: '{}')],
  );
  Message result(String id) =>
      Message(role: MessageRole.tool, toolCallId: id, content: 'r');

  StoredConversation record(List<Message> history) => StoredConversation(
    savedAt: DateTime.utc(2026, 12, 20),
    lastActivityAt: DateTime.utc(2026, 12, 20),
    history: history,
  );

  Directory folder() {
    final created = Directory.systemTemp.createTempSync('store');
    addTearDown(() => created.deleteSync(recursive: true));
    return created;
  }

  test('a call id reused by a later reply is valid', () {
    final history = [
      call('call_0'),
      result('call_0'),
      call('call_0'),
      result('call_0'),
    ];
    final decoded = StoredConversation.fromJson(record(history).toJson());
    expect(decoded.history, hasLength(4));
  });

  test('clear removes a half-written file left by a closed app', () async {
    final directory = folder();
    final store = FileConversationStore(directory.path);
    await store.save('u1', record(const []));
    final path = directory.listSync().single.path;
    File('$path.tmp-1').writeAsStringSync('chat text');

    await store.clear('u1');

    expect(directory.listSync(), isEmpty);
  });

  test('a clear that cannot delete is surfaced', () async {
    final directory = folder();
    final store = FileConversationStore(directory.path);
    await store.save('u1', record(const []));
    final path = directory.listSync().single.path;
    File(path).deleteSync();
    Directory(path).createSync();
    File('$path/inside').writeAsStringSync('x');

    await expectLater(store.clear('u1'), throwsA(isA<FileSystemException>()));
  });
}
