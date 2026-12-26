import 'dart:async';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
// Restore seams are hidden from the package export on purpose.
// ignore: implementation_imports
import 'package:shikkit_ui/src/controller/agent_chat_controller.dart'
    as controller_src;
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/fake_conversation_store.dart';

/// CR-0041 (US4): stopped and broken-off replies are saved with how they
/// ended and restored with their mark; a restored question with no reply or
/// action says "No reply arrived" (an earlier visit or an old record); the
/// model history is untouched.
void main() {
  var now = DateTime.utc(2026, 12, 26, 12);

  setUp(() {
    now = DateTime.utc(2026, 12, 26, 12);
    controller_src.chatRestoreClock = () => now;
  });

  tearDown(() {
    controller_src.chatRestoreClock = DateTime.now;
  });

  String iso(DateTime time) => time.toUtc().toIso8601String();

  Map<String, Object?> userRow(String text) {
    return {'kind': 'user', 'text': text, 'at': iso(now)};
  }

  Map<String, Object?> assistantRow(
    String text, {
    String? ended,
    bool truncated = false,
  }) {
    return {
      'kind': 'assistant',
      'text': text,
      'at': iso(now),
      if (truncated) 'truncated': true,
      'ended': ?ended,
    };
  }

  Map<String, Object?> actionRow() {
    return {
      'kind': 'action',
      'name': 'lookup_status',
      'label': 'Look up',
      'arguments': {'id': 'a'},
      'status': 'succeeded',
      'at': iso(now),
    };
  }

  StoredConversation recordWith(
    List<Map<String, Object?>> rows, {
    List<Message> history = const [],
  }) {
    return StoredConversation(
      savedAt: now,
      lastActivityAt: now,
      rows: rows,
      history: history,
    );
  }

  Future<AgentChatController> openAt(
    ChatFixture fixture,
    FakeConversationStore store, {
    ConversationRestore mode = ConversationRestore.show,
  }) async {
    final controller = AgentChatController(
      conversation: fixture.conversation,
      persistence: ChatPersistence(store: store, key: 'u1', mode: mode),
    );
    addTearDown(controller.dispose);
    await pumpEventQueue();
    return controller;
  }

  Future<void> untilPhase(
    AgentChatController controller,
    ChatPhase phase,
  ) async {
    for (var i = 0; i < 60 && controller.phase != phase; i++) {
      await pumpEventQueue();
    }
    expect(controller.phase, phase);
  }

  group('saved rows', () {
    test(
      'stopped and incomplete replies with text are saved with ended',
      () async {
        final hold = Completer<void>();
        final fixture = ChatFixture(
          responses: [
            ScriptedStreamResponse(
              chunks: const ['Stopped text', ' more'],
              gates: [null, hold],
              response: const ModelResponse(
                content: 'Stopped text more',
                finishReason: 'stop',
              ),
            ),
            const ScriptedStreamResponse(
              chunks: ['Broken text'],
              response: ModelResponse(
                content: 'Broken text',
                finishReason: 'stop',
              ),
              failure: ProviderFailure(ProviderFailureKind.unavailable),
            ),
          ],
        );
        final store = FakeConversationStore();
        final controller = AgentChatController(
          conversation: fixture.conversation,
          persistence: ChatPersistence(
            store: store,
            key: 'u1',
            mode: ConversationRestore.show,
          ),
        );
        await pumpEventQueue();

        final stopping = controller.send('first');
        await untilPhase(controller, ChatPhase.responding);
        controller.stop();
        await stopping.timeout(const Duration(seconds: 2));
        await pumpEventQueue();

        final afterStop = store.records['u1']!;
        final stoppedRow = afterStop.rows.singleWhere(
          (row) => row['kind'] == 'assistant',
        );
        expect(stoppedRow['text'], 'Stopped text');
        expect(stoppedRow['ended'], 'stopped');
        expect(stoppedRow.containsKey('truncated'), isFalse);

        await controller.send('second');
        await pumpEventQueue();

        final afterFailure = store.records['u1']!;
        final brokenRow = afterFailure.rows.last;
        expect(brokenRow['kind'], 'assistant');
        expect(brokenRow['text'], 'Broken text');
        expect(brokenRow['ended'], 'incomplete');
        controller.dispose();
        hold.complete();
      },
    );

    test('streaming and empty replies are not saved', () async {
      final hold = Completer<void>();
      final fixture = ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: const ['Complete answer'],
            response: const ModelResponse(
              content: 'Complete answer',
              finishReason: 'stop',
            ),
          ),
          ScriptedStreamResponse(
            chunks: const ['Still arriving', ' more'],
            gates: [null, hold],
            response: const ModelResponse(
              content: 'Still arriving more',
              finishReason: 'stop',
            ),
          ),
          const ScriptedStreamResponse(
            chunks: [],
            response: ModelResponse(content: '', finishReason: 'stop'),
          ),
        ],
      );
      final store = FakeConversationStore();
      final controller = AgentChatController(
        conversation: fixture.conversation,
        persistence: ChatPersistence(
          store: store,
          key: 'u1',
          mode: ConversationRestore.show,
        ),
      );
      await pumpEventQueue();

      await controller.send('one');
      await pumpEventQueue();
      expect(
        store.records['u1']!.rows.where((row) => row['kind'] == 'assistant'),
        hasLength(1),
      );

      final streaming = controller.send('two');
      await untilPhase(controller, ChatPhase.responding);
      await pumpEventQueue();
      // The streaming reply is on screen but never in a saved record.
      expect(
        controller.entries.whereType<AssistantMessageEntry>().last.text,
        'Still arriving',
      );
      final whileStreaming = store.records['u1']!;
      expect(
        whileStreaming.rows.any((row) => row['text'] == 'Still arriving'),
        isFalse,
      );
      controller.stop();
      await streaming.timeout(const Duration(seconds: 2));
      await pumpEventQueue();
      final afterStop = store.records['u1']!;
      // Leaving mid-reply with text does save it as stopped.
      final stoppedRow = afterStop.rows.last;
      expect(stoppedRow['text'], 'Still arriving');
      expect(stoppedRow['ended'], 'stopped');

      // An empty reply saves no assistant row at all.
      final emptyStore = FakeConversationStore();
      final emptyFixture = ChatFixture(
        responses: const [
          ScriptedStreamResponse(
            chunks: [],
            response: ModelResponse(content: '', finishReason: 'stop'),
          ),
        ],
      );
      final emptyController = AgentChatController(
        conversation: emptyFixture.conversation,
        persistence: ChatPersistence(
          store: emptyStore,
          key: 'u1',
          mode: ConversationRestore.show,
        ),
      );
      await pumpEventQueue();
      await emptyController.send('nothing');
      await pumpEventQueue();
      expect(
        emptyStore.records['u1']!.rows.where(
          (row) => row['kind'] == 'assistant',
        ),
        isEmpty,
      );
      emptyController.dispose();
      controller.dispose();
      hold.complete();
    });

    test('leaving mid-reply saves what was seen as stopped', () async {
      final hold = Completer<void>();
      final fixture = ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: const ['Seen text', ' never seen'],
            gates: [null, hold],
            response: const ModelResponse(
              content: 'Seen text never seen',
              finishReason: 'stop',
            ),
          ),
        ],
      );
      final store = FakeConversationStore();
      final controller = AgentChatController(
        conversation: fixture.conversation,
        persistence: ChatPersistence(
          store: store,
          key: 'u1',
          mode: ConversationRestore.show,
        ),
      );
      await pumpEventQueue();

      final pending = controller.send('question');
      await untilPhase(controller, ChatPhase.responding);
      final reply = controller.entries
          .whereType<AssistantMessageEntry>()
          .single;
      expect(reply.text, 'Seen text');

      controller.dispose();
      hold.complete();
      await pending.timeout(const Duration(seconds: 2));
      for (var i = 0; i < 40 && !store.records.containsKey('u1'); i++) {
        await pumpEventQueue();
      }
      await pumpEventQueue();

      final record = store.records['u1']!;
      final row = record.rows.singleWhere((row) => row['kind'] == 'assistant');
      expect(row['text'], 'Seen text');
      expect(row['ended'], 'stopped');
    });
  });

  group('restore', () {
    test('restores stopped and incomplete statuses with no Retry', () async {
      final store = FakeConversationStore(
        initial: {
          'u1': recordWith([
            userRow('first'),
            assistantRow('Stopped answer', ended: 'stopped'),
            userRow('second'),
            assistantRow('Broken answer', ended: 'incomplete'),
          ]),
        },
      );
      final fixture = ChatFixture(responses: const []);
      final controller = await openAt(fixture, store);

      final replies = controller.entries
          .whereType<AssistantMessageEntry>()
          .toList();
      expect(replies.map((entry) => entry.status), [
        AssistantMessageStatus.stopped,
        AssistantMessageStatus.incomplete,
      ]);
      expect(replies.map((entry) => entry.text), [
        'Stopped answer',
        'Broken answer',
      ]);
      expect(controller.phase, ChatPhase.idle);
      expect(controller.canRetry, isFalse);
      expect(controller.lastStop, isNull);
      expect(controller.entries.whereType<NoticeEntry>(), isEmpty);

      final before = controller.entries.map((entry) => entry.id).toList();
      await controller.retry();
      expect(controller.entries.map((entry) => entry.id), before);
      expect(fixture.provider.requests, isEmpty);
    });

    test('a later retry keeps restored marks', () async {
      final store = FakeConversationStore(
        initial: {
          'u1': recordWith([
            userRow('old question'),
            assistantRow('Old stopped', ended: 'stopped'),
            assistantRow('Old broken', ended: 'incomplete'),
          ]),
        },
      );
      final fixture = ChatFixture(
        responses: const [
          ScriptedStreamResponse(
            chunks: ['New partial'],
            response: ModelResponse(
              content: 'New partial',
              finishReason: 'stop',
            ),
            failure: ProviderFailure(ProviderFailureKind.unavailable),
          ),
          ScriptedStreamResponse(
            chunks: ['Recovered'],
            response: ModelResponse(content: 'Recovered', finishReason: 'stop'),
          ),
        ],
      );
      final controller = await openAt(fixture, store);

      await controller.send('new question');
      expect(controller.phase, ChatPhase.error);
      expect(controller.canRetry, isTrue);

      await controller.retry();
      expect(controller.phase, ChatPhase.idle);

      final replies = controller.entries
          .whereType<AssistantMessageEntry>()
          .toList();
      expect(replies.map((entry) => entry.text), [
        'Old stopped',
        'Old broken',
        'Recovered',
      ]);
      expect(replies.map((entry) => entry.status), [
        AssistantMessageStatus.stopped,
        AssistantMessageStatus.incomplete,
        AssistantMessageStatus.complete,
      ]);
    });

    test(
      'restored user rows with no reply or action are marked, old records too',
      () async {
        final store = FakeConversationStore(
          initial: {
            'u1': recordWith([
              userRow('answered'),
              assistantRow('yes'),
              userRow('had action'),
              actionRow(),
              userRow('followed by question'),
              userRow('at end'),
              userRow('stopped reply'),
              assistantRow('cut off', ended: 'stopped'),
            ]),
          },
        );
        final fixture = ChatFixture(responses: const []);
        final controller = await openAt(fixture, store);

        final userByText = {
          for (final entry in controller.entries.whereType<UserMessageEntry>())
            entry.text: entry.id,
        };
        final noReply = controller_src.chatRestoredNoReplyIds(controller);
        expect(noReply, {
          userByText['followed by question'],
          userByText['at end'],
        });
      },
    );

    test('live messages never get the no-reply mark', () async {
      final hold = Completer<void>();
      final fixture = ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: const ['Answer'],
            gates: [hold],
            response: const ModelResponse(
              content: 'Answer',
              finishReason: 'stop',
            ),
          ),
        ],
      );
      final store = FakeConversationStore(initial: {'u1': recordWith([])});
      final controller = await openAt(fixture, store);

      final pending = controller.send('live question');
      await untilPhase(controller, ChatPhase.thinking);
      final user = controller.entries.whereType<UserMessageEntry>().single;
      expect(controller_src.chatRestoredNoReplyIds(controller), isEmpty);
      expect(
        controller_src.chatRestoredNoReplyIds(controller),
        isNot(contains(user.id)),
      );
      hold.complete();
      await pending.timeout(const Duration(seconds: 2));
      await pumpEventQueue();
      expect(controller_src.chatRestoredNoReplyIds(controller), isEmpty);
    });

    test('a new chat clears the no-reply marks', () async {
      final store = FakeConversationStore(
        initial: {
          'u1': recordWith([userRow('never answered')]),
        },
      );
      final fixture = ChatFixture();
      final controller = await openAt(fixture, store);
      expect(controller_src.chatRestoredNoReplyIds(controller), hasLength(1));

      await controller.startNewChat();
      await pumpEventQueue();
      expect(controller.entries, isEmpty);
      expect(controller_src.chatRestoredNoReplyIds(controller), isEmpty);
    });

    test('exported history on resume is identical to before', () async {
      final history = const [
        Message(role: MessageRole.user, content: 'earlier question'),
        Message(role: MessageRole.assistant, content: 'earlier answer'),
      ];
      final store = FakeConversationStore(
        initial: {
          'u1': recordWith([
            userRow('earlier question'),
            assistantRow('partial answer', ended: 'stopped'),
          ], history: history),
        },
      );
      final fixture = ChatFixture(responses: const []);
      final controller = await openAt(
        fixture,
        store,
        mode: ConversationRestore.resume,
      );

      final exported = fixture.conversation.exportHistory();
      expect(exported, hasLength(2));
      expect(exported.map((message) => message.role), [
        MessageRole.user,
        MessageRole.assistant,
      ]);
      expect(exported.map((message) => message.content), [
        'earlier question',
        'earlier answer',
      ]);
      expect(
        controller.entries.whereType<AssistantMessageEntry>().single.status,
        AssistantMessageStatus.stopped,
      );
    });
  });
}
