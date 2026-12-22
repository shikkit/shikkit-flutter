import 'dart:convert';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
// The restore clock is hidden from the package export on purpose.
// ignore: implementation_imports
import 'package:shikkit_ui/src/controller/agent_chat_controller.dart'
    as controller_src;
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';

/// User story 5 (CR-0025): a developer's own store, written only against
/// the two public package surfaces, saves and restores chats with the same
/// rules as the ready-made one.
void main() {
  var now = DateTime.utc(2026, 12, 21, 12);

  setUp(() {
    now = DateTime.utc(2026, 12, 21, 12);
    controller_src.chatRestoreClock = () => now;
  });

  tearDown(() {
    controller_src.chatRestoreClock = DateTime.now;
  });

  test('save and restore at show, then forget and new chat', () async {
    final store = JsonStringStore();
    final firstFixture = ChatFixture(
      responses: const [
        ScriptedStreamResponse(
          response: ModelResponse(content: 'On it.', finishReason: 'stop'),
        ),
      ],
    );
    final first = AgentChatController(
      conversation: firstFixture.conversation,
      persistence: ChatPersistence(
        store: store,
        key: 'u1',
        mode: ConversationRestore.show,
      ),
    );
    await first.send('Hello');
    await pumpEventQueue();

    // The store holds one JSON blob per key, built with toJson.
    final blob = store.blobs['u1'];
    expect(blob, isNotNull);
    expect(jsonDecode(blob!), isA<Map<String, Object?>>());
    final saved = StoredConversation.fromJson(jsonDecode(blob));
    expect(
      saved.rows.map((row) => row['kind']),
      containsAllInOrder(['user', 'assistant']),
    );

    // A returning visit restores the rows and starts fresh.
    final secondFixture = ChatFixture(
      responses: const [
        ScriptedStreamResponse(
          response: ModelResponse(content: 'Again.', finishReason: 'stop'),
        ),
      ],
    );
    final second = AgentChatController(
      conversation: secondFixture.conversation,
      persistence: ChatPersistence(
        store: store,
        key: 'u1',
        mode: ConversationRestore.show,
      ),
    );
    await pumpEventQueue();
    expect(second.entries.whereType<UserMessageEntry>().first.text, 'Hello');
    await second.send('Again?');
    expect(
      secondFixture.provider.requests.single.history.map(
        (message) => message.content,
      ),
      ['Again?'],
    );

    // Forget removes the blob and stops this controller saving.
    await second.forgetConversation();
    expect(store.blobs.containsKey('u1'), isFalse);
    final blobCountAfterForget = store.blobs.length;
    await second.send('one more');
    await pumpEventQueue();
    expect(store.blobs.length, blobCountAfterForget);

    // New chat clears the store and saves an empty record over it.
    await second.startNewChat();
    await pumpEventQueue();
    final cleared = StoredConversation.fromJson(jsonDecode(store.blobs['u1']!));
    expect(cleared.rows, isEmpty);
    second.dispose();
    first.dispose();
  });

  test('save and restore at resume carries the earlier history', () async {
    final store = JsonStringStore();
    final firstFixture = ChatFixture(
      responses: const [
        ScriptedStreamResponse(
          response: ModelResponse(
            content: 'First answer',
            finishReason: 'stop',
          ),
        ),
      ],
    );
    final first = AgentChatController(
      conversation: firstFixture.conversation,
      persistence: ChatPersistence(
        store: store,
        key: 'u1',
        mode: ConversationRestore.resume,
      ),
    );
    await first.send('First question');
    await pumpEventQueue();
    first.dispose();

    final secondFixture = ChatFixture(
      responses: const [
        ScriptedStreamResponse(
          response: ModelResponse(
            content: 'Second answer',
            finishReason: 'stop',
          ),
        ),
      ],
    );
    final second = AgentChatController(
      conversation: secondFixture.conversation,
      persistence: ChatPersistence(
        store: store,
        key: 'u1',
        mode: ConversationRestore.resume,
      ),
    );
    await pumpEventQueue();
    await second.send('Second question');

    final request = secondFixture.provider.requests.single;
    expect(request.history.map((message) => message.content), [
      'First question',
      'First answer',
      'Second question',
    ]);
    expect(
      request.system,
      contains('Earlier messages in this conversation are from'),
    );
    second.dispose();
  });

  test('an expired record is discarded', () async {
    final store = JsonStringStore();
    final fixture = ChatFixture(
      responses: const [
        ScriptedStreamResponse(
          response: ModelResponse(content: 'Hi', finishReason: 'stop'),
        ),
      ],
    );
    final first = AgentChatController(
      conversation: fixture.conversation,
      persistence: ChatPersistence(
        store: store,
        key: 'u1',
        mode: ConversationRestore.show,
        retention: const Duration(days: 7),
      ),
    );
    await first.send('Hello');
    await pumpEventQueue();
    first.dispose();
    expect(store.blobs['u1'], isNotNull);

    // Entry times come from the wall clock, so the later visit counts from
    // it too: a fixed date would stop being past the retention.
    now = DateTime.now().toUtc().add(const Duration(days: 8));
    final returningFixture = ChatFixture(
      responses: const [
        ScriptedStreamResponse(
          response: ModelResponse(content: 'Fresh', finishReason: 'stop'),
        ),
      ],
    );
    final returning = AgentChatController(
      conversation: returningFixture.conversation,
      persistence: ChatPersistence(
        store: store,
        key: 'u1',
        mode: ConversationRestore.show,
      ),
    );
    await pumpEventQueue();

    expect(returning.entries, isEmpty);
    expect(store.blobs.containsKey('u1'), isFalse);
    expect(store.calls, contains('clear u1'));
    await returning.send('Start over');
    expect(
      returningFixture.provider.requests.single.history.map(
        (message) => message.content,
      ),
      ['Start over'],
    );
    returning.dispose();
  });
}

/// A store written only against the public API (user story 5).
///
/// Keeps one JSON string per key, encoded with `record.toJson()` and read
/// back with `StoredConversation.fromJson`.
class JsonStringStore implements ConversationStore {
  final Map<String, String> blobs = {};
  final List<String> calls = [];

  @override
  Future<StoredConversation?> load(String key) async {
    calls.add('load $key');
    final blob = blobs[key];
    if (blob == null) return null;
    return StoredConversation.fromJson(jsonDecode(blob));
  }

  @override
  Future<void> save(String key, StoredConversation record) async {
    calls.add('save $key');
    blobs[key] = jsonEncode(record.toJson());
  }

  @override
  Future<void> clear(String key) async {
    calls.add('clear $key');
    blobs.remove(key);
  }
}
