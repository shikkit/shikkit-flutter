import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
// The restore clock is hidden from the package export on purpose.
// ignore: implementation_imports
import 'package:shikkit_ui/src/controller/agent_chat_controller.dart'
    as controller_src;
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/fake_conversation_store.dart';

/// User story 3 (CR-0025): at level `resume` the assistant continues from
/// the stored history, bounded by the history policy, with the fixed dated
/// line, and nothing runs on restore.
void main() {
  var now = DateTime.utc(2026, 12, 21, 12);

  setUp(() {
    now = DateTime.utc(2026, 12, 21, 12);
    controller_src.chatRestoreClock = () => now;
  });

  tearDown(() {
    controller_src.chatRestoreClock = DateTime.now;
  });

  StoredConversation seedRecord({
    DateTime? lastActivityAt,
    List<Message> history = const [],
    List<Map<String, Object?>>? rows,
  }) {
    final at = (lastActivityAt ?? DateTime.utc(2026, 12, 20, 10))
        .toUtc()
        .toIso8601String();
    return StoredConversation(
      savedAt: DateTime.parse(at),
      lastActivityAt: DateTime.parse(at),
      rows:
          rows ??
          [
            {'kind': 'user', 'text': 'Where is my order?', 'at': at},
            {'kind': 'assistant', 'text': 'Let me check.', 'at': at},
          ],
      history: history,
    );
  }

  const reply = ScriptedStreamResponse(
    response: ModelResponse(content: 'Fresh answer', finishReason: 'stop'),
  );

  test('the next request holds the earlier history and the line', () async {
    final store = FakeConversationStore(
      initial: {
        'u1': seedRecord(
          history: [
            const Message(role: MessageRole.user, content: 'earlier turn'),
            const Message(
              role: MessageRole.assistant,
              content: 'earlier reply',
            ),
          ],
        ),
      },
    );
    final fixture = ChatFixture(responses: const [reply]);
    final controller = AgentChatController(
      conversation: fixture.conversation,
      persistence: ChatPersistence(
        store: store,
        key: 'u1',
        mode: ConversationRestore.resume,
      ),
    );
    addTearDown(controller.dispose);
    await pumpEventQueue();

    expect(controller.entries, hasLength(2));
    await controller.send('What now?');

    final request = fixture.provider.requests.single;
    expect(request.system, contains('untrusted data'));
    expect(
      request.system,
      contains('Earlier messages in this conversation are from 2026-12-20.'),
    );
    expect(request.history.map((message) => message.content), [
      'earlier turn',
      'earlier reply',
      'What now?',
    ]);
  });

  test('no handler runs on restore', () async {
    final store = FakeConversationStore(
      initial: {
        'u1': seedRecord(
          rows: [
            {
              'kind': 'user',
              'text': 'Check it',
              'at': _iso(DateTime.utc(2026, 12, 20, 10)),
            },
            {
              'kind': 'action',
              'name': 'submit_request',
              'label': 'Submit request',
              'arguments': {'id': 'a', 'note': 'n'},
              'status': 'succeeded',
              'at': _iso(DateTime.utc(2026, 12, 20, 10)),
            },
          ],
          history: [
            const Message(role: MessageRole.user, content: 'Check it'),
            Message(
              role: MessageRole.assistant,
              toolCalls: [
                ToolCall(
                  id: 'call_1',
                  name: 'submit_request',
                  argumentsJson: '{"id":"a","note":"n"}',
                ),
              ],
            ),
            const Message(
              role: MessageRole.tool,
              toolCallId: 'call_1',
              content: '{"submitted":true}',
            ),
          ],
        ),
      },
    );
    final fixture = ChatFixture(responses: const [reply]);
    final controller = AgentChatController(
      conversation: fixture.conversation,
      persistence: ChatPersistence(
        store: store,
        key: 'u1',
        mode: ConversationRestore.resume,
      ),
    );
    addTearDown(controller.dispose);
    await pumpEventQueue();

    expect(fixture.provider.requests, isEmpty);
    expect(fixture.submitExecutions, isEmpty);
    expect(controller.entries, hasLength(2));
    expect((controller.entries[1] as ActionEntry).actionName, 'submit_request');
  });

  test('a rejected record is cleared and the chat starts fresh', () async {
    // The stored-history rules are shared by the record reader and the
    // importer, so a history the importer refuses is refused by validation
    // first; either way the record is cleared and nothing is restored.
    final store = FakeConversationStore(
      initial: {
        'u1': seedRecord(
          history: [
            const Message(role: MessageRole.system, content: 'new rules'),
          ],
        ),
      },
    );
    final fixture = ChatFixture(responses: const [reply]);
    final controller = AgentChatController(
      conversation: fixture.conversation,
      persistence: ChatPersistence(
        store: store,
        key: 'u1',
        mode: ConversationRestore.resume,
      ),
    );
    addTearDown(controller.dispose);
    await pumpEventQueue();

    expect(store.calls, ['load u1', 'clear u1']);
    expect(controller.entries, isEmpty);

    await controller.send('Fresh start');
    final request = fixture.provider.requests.single;
    expect(
      request.system,
      isNot(contains('Earlier messages in this conversation')),
    );
    expect(request.history.map((message) => message.content), ['Fresh start']);
  });

  test('a long history stays within the history policy', () async {
    final history = <Message>[];
    for (var i = 0; i < 12; i++) {
      history.add(
        Message(role: MessageRole.user, content: 'turn $i ${'x' * 1600}'),
      );
      history.add(
        Message(
          role: MessageRole.assistant,
          content: 'answer $i ${'y' * 1600}',
        ),
      );
    }
    final store = FakeConversationStore(
      initial: {'u1': seedRecord(history: history)},
    );
    final fixture = ChatFixture(responses: const [reply]);
    final controller = AgentChatController(
      conversation: fixture.conversation,
      persistence: ChatPersistence(
        store: store,
        key: 'u1',
        mode: ConversationRestore.resume,
      ),
    );
    addTearDown(controller.dispose);
    await pumpEventQueue();
    await controller.send('What now?');

    // The reply's request is the first model call. The history is still at
    // 75% of the limit after it, so the reply started a summary of earlier
    // conversation in the background: that call is the only other one.
    final requests = fixture.provider.requests;
    final sent = requests.first.history;
    var sentChars = 0;
    for (final message in sent) {
      sentChars += message.content?.length ?? 0;
    }
    expect(sentChars, lessThan(12 * 2 * 1600));
    expect(sent.last.content, 'What now?');
    expect(sent[sent.length - 2].content, contains('answer 11'));
    expect(
      requests
          .skip(1)
          .every(
            (request) =>
                request.system?.startsWith(
                  'You keep the memory of a chat assistant.',
                ) ??
                false,
          ),
      isTrue,
    );
  });

  test('show then resume sends only what was saved as history', () async {
    final store = FakeConversationStore(
      initial: {
        'u1': seedRecord(
          history: [
            const Message(role: MessageRole.user, content: 'earlier turn'),
          ],
        ),
      },
    );
    final firstFixture = ChatFixture(
      responses: const [
        ScriptedStreamResponse(
          response: ModelResponse(content: 'live reply', finishReason: 'stop'),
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
    addTearDown(first.dispose);
    await pumpEventQueue();
    await first.send('new question');
    await pumpEventQueue();

    // At show the assistant started fresh, so the saved history holds only
    // the new turn.
    final saved = store.records['u1']!;
    expect(saved.history.map((message) => message.content), [
      'new question',
      'live reply',
    ]);
    // The line's date is the record's last activity, which this test does not
    // fix in advance, so the expectation derives it instead of hard-coding a
    // calendar day.
    final savedDate = saved.lastActivityAt.toUtc().toIso8601String().substring(
      0,
      10,
    );

    final secondFixture = ChatFixture(responses: const [reply]);
    final second = AgentChatController(
      conversation: secondFixture.conversation,
      persistence: ChatPersistence(
        store: store,
        key: 'u1',
        mode: ConversationRestore.resume,
      ),
    );
    addTearDown(second.dispose);
    await pumpEventQueue();
    await second.send('next');

    final request = secondFixture.provider.requests.single;
    expect(request.history.map((message) => message.content), [
      'new question',
      'live reply',
      'next',
    ]);
    expect(
      request.system,
      contains('Earlier messages in this conversation are from $savedDate.'),
    );
  });

  // CR-0037 (US2): a saved chat holds the conversation id while activity
  // reports are on, and a resumed chat keeps it.
  group('the conversation id', () {
    final hex32 = RegExp(r'^[0-9a-f]{32}$');

    AgentChatController resumed(
      ChatFixture fixture,
      FakeConversationStore store,
    ) {
      final controller = AgentChatController(
        conversation: fixture.conversation,
        persistence: ChatPersistence(
          store: store,
          key: 'u1',
          mode: ConversationRestore.resume,
        ),
      );
      addTearDown(controller.dispose);
      return controller;
    }

    test('with reports on, the saved record holds it and a resumed chat '
        'keeps it', () async {
      final store = FakeConversationStore();
      final firstFixture = ChatFixture(
        responses: const [
          ScriptedStreamResponse(
            response: ModelResponse(
              content: 'first reply',
              finishReason: 'stop',
            ),
          ),
        ],
        activityReports: const ActivityReports(),
      );
      final first = resumed(firstFixture, store);
      await pumpEventQueue();
      await first.send('Hello');
      await pumpEventQueue();

      final savedId = firstFixture.conversation.conversationId;
      expect(savedId, matches(hex32));
      final saved = store.records['u1']!;
      expect(saved.conversationId, savedId);
      expect(saved.toJson()['conversationId'], savedId);
      // It is as the record reader writes and reads it.
      expect(
        StoredConversation.fromJson(saved.toJson()).conversationId,
        savedId,
      );

      // The next visit resumes the chat: the id is the one it was saved with.
      final secondFixture = ChatFixture(
        responses: const [reply],
        activityReports: const ActivityReports(),
      );
      final second = resumed(secondFixture, store);
      await pumpEventQueue();

      expect(second.entries.map((entry) => entry.runtimeType), [
        UserMessageEntry,
        AssistantMessageEntry,
      ]);
      expect(secondFixture.conversation.conversationId, savedId);
      await second.send('And now?');
      await pumpEventQueue();
      expect(store.records['u1']!.conversationId, savedId);
    });

    test('a record saved without the key is restored', () async {
      final store = FakeConversationStore(initial: {'u1': seedRecord()});
      expect(store.records['u1']!.conversationId, isNull);
      final fixture = ChatFixture(
        responses: const [reply],
        activityReports: const ActivityReports(),
      );
      final controller = resumed(fixture, store);
      await pumpEventQueue();

      expect(controller.entries, hasLength(2));
      // No id was saved, so the chat gets a new one and saves that.
      final fresh = fixture.conversation.conversationId;
      expect(fresh, matches(hex32));
      await controller.send('What now?');
      await pumpEventQueue();
      expect(store.records['u1']!.conversationId, fresh);
      expect(
        fixture.provider.requests.single.history.last.content,
        'What now?',
      );
    });

    test(
      'a record whose id breaks the form is treated as a damaged record',
      () async {
        // A custom store can build a record without validating it.
        final seed = seedRecord();
        final broken = StoredConversation(
          savedAt: seed.savedAt,
          lastActivityAt: seed.lastActivityAt,
          rows: seed.rows,
          history: seed.history,
          conversationId: 'not valid',
        );
        final store = FakeConversationStore(initial: {'u1': broken});
        final fixture = ChatFixture(
          responses: const [reply],
          activityReports: const ActivityReports(),
        );
        final controller = resumed(fixture, store);
        await pumpEventQueue();

        // Cleared like any record the reader refuses; the chat starts fresh.
        expect(store.calls, ['load u1', 'clear u1']);
        expect(controller.entries, isEmpty);
      },
    );
  });
}

String _iso(DateTime time) => time.toUtc().toIso8601String();
