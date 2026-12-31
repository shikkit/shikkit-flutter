import 'dart:async';
import 'dart:convert';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
// The restore clock is hidden from the package export on purpose.
// ignore: implementation_imports
import 'package:shikkit_ui/src/controller/agent_chat_controller.dart'
    as controller_src;
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/fake_conversation_store.dart';

/// User story 1 (CR-0025): at level `show` a returning user sees the earlier
/// rows and past actions under "Earlier conversation"; the assistant starts
/// fresh; without persistence, or at `off`, the store sees zero calls.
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
            {
              'kind': 'assistant',
              'text': 'Let me check.',
              'at': at,
              'truncated': true,
            },
            {
              'kind': 'action',
              'name': 'lookup_status',
              'label': 'Stored label',
              'arguments': {'id': 'a'},
              'status': 'succeeded',
              'at': at,
            },
            {
              'kind': 'action',
              'name': 'submit_request',
              'label': 'Submit request',
              'arguments': {'id': 'a', 'note': 'n'},
              'status': 'declined',
              'at': at,
            },
            {'kind': 'user', 'text': 'Thanks', 'at': at},
          ],
      history: [const Message(role: MessageRole.user, content: 'earlier turn')],
    );
  }

  ToolCall call(String id, String name, Map<String, Object?> arguments) {
    return ToolCall(id: id, name: name, argumentsJson: jsonEncode(arguments));
  }

  test('no persistence and off make zero store calls', () async {
    final store = FakeConversationStore();
    final plain = ChatFixture(
      responses: const [
        ScriptedStreamResponse(
          response: ModelResponse(content: 'Hi', finishReason: 'stop'),
        ),
      ],
    );
    final plainController = AgentChatController(
      conversation: plain.conversation,
    );
    addTearDown(plainController.dispose);
    await plainController.send('Hi');
    expect(plainController.entries, hasLength(2));

    final fixture = ChatFixture(
      responses: const [
        ScriptedStreamResponse(
          response: ModelResponse(content: 'Hi', finishReason: 'stop'),
        ),
      ],
    );
    final controller = AgentChatController(
      conversation: fixture.conversation,
      persistence: ChatPersistence(store: store, key: 'u1'),
    );
    addTearDown(controller.dispose);
    await controller.send('Hi');
    await pumpEventQueue();
    expect(store.calls, isEmpty);
  });

  test('show restores the saved rows as entries', () async {
    final store = FakeConversationStore(initial: {'u1': seedRecord()});
    final fixture = ChatFixture();
    final controller = AgentChatController(
      conversation: fixture.conversation,
      persistence: ChatPersistence(
        store: store,
        key: 'u1',
        mode: ConversationRestore.show,
      ),
    );
    addTearDown(controller.dispose);
    await pumpEventQueue();

    expect(store.calls, ['load u1']);
    final entries = controller.entries;
    expect(entries, hasLength(5));
    final user = entries[0] as UserMessageEntry;
    expect(user.text, 'Where is my order?');
    expect(user.createdAt, DateTime.utc(2026, 12, 20, 10));
    final reply = entries[1] as AssistantMessageEntry;
    expect(reply.text, 'Let me check.');
    expect(reply.truncated, isTrue);
    expect(reply.status, AssistantMessageStatus.complete);
    final lookup = entries[2] as ActionEntry;
    expect(lookup.actionName, 'lookup_status');
    expect(lookup.arguments, {'id': 'a'});
    expect(lookup.status, ActionEntryStatus.succeeded);
    expect(lookup.toolCallId, startsWith('restored-'));
    final submit = entries[3] as ActionEntry;
    expect(submit.actionName, 'submit_request');
    expect(submit.status, ActionEntryStatus.declined);
    expect(submit.toolCallId, startsWith('restored-'));
    expect(lookup.toolCallId, isNot(submit.toolCallId));
    expect((entries[4] as UserMessageEntry).text, 'Thanks');
    expect(controller.phase, ChatPhase.idle);
    expect(controller.canSend, isTrue);
  });

  test('no handler runs on restore and no confirmation is shown', () async {
    final store = FakeConversationStore(initial: {'u1': seedRecord()});
    final fixture = ChatFixture();
    final controller = AgentChatController(
      conversation: fixture.conversation,
      persistence: ChatPersistence(
        store: store,
        key: 'u1',
        mode: ConversationRestore.show,
      ),
    );
    addTearDown(controller.dispose);
    await pumpEventQueue();

    expect(fixture.submitExecutions, isEmpty);
    expect(controller.entries.whereType<ConfirmationEntry>(), isEmpty);
    // The stored label never reaches the transcript data; display reads the
    // presentation layer only.
    expect((controller.entries[2] as ActionEntry).actionName, 'lookup_status');
  });

  test(
    'the next request at show has no earlier message and no resume line',
    () async {
      final store = FakeConversationStore(initial: {'u1': seedRecord()});
      final fixture = ChatFixture(
        responses: const [
          ScriptedStreamResponse(
            response: ModelResponse(
              content: 'Hello again',
              finishReason: 'stop',
            ),
          ),
        ],
      );
      final controller = AgentChatController(
        conversation: fixture.conversation,
        persistence: ChatPersistence(
          store: store,
          key: 'u1',
          mode: ConversationRestore.show,
        ),
      );
      addTearDown(controller.dispose);
      await pumpEventQueue();
      await controller.send('Hello?');
      await pumpEventQueue();

      expect(fixture.provider.requests, hasLength(1));
      final history = fixture.provider.requests.single.history;
      expect(history.map((message) => message.role), [MessageRole.user]);
      expect(history.single.content, 'Hello?');
      for (final message in history) {
        expect(
          message.content,
          isNot(contains('Earlier messages in this conversation')),
        );
      }
    },
  );

  test(
    'a reused conversation sends nothing of its earlier history at show',
    () async {
      // First visit builds history on a conversation the host reuses.
      final fixture = ChatFixture(
        responses: List.generate(
          6,
          (index) => const ScriptedStreamResponse(
            response: ModelResponse(content: 'reply', finishReason: 'stop'),
          ),
        ),
      );
      final first = AgentChatController(conversation: fixture.conversation);
      await first.send('one');
      await first.send('two');
      first.dispose();
      expect(fixture.conversation.exportHistory(), isNotEmpty);

      // Whatever the load answers — a record, null, or a failure — the next
      // request of the new controller carries no earlier message.
      for (final store in <FakeConversationStore>[
        FakeConversationStore(initial: {'u2': seedRecord()}),
        FakeConversationStore(),
        FakeConversationStore()..loadError = 'unreachable',
      ]) {
        final controller = AgentChatController(
          conversation: fixture.conversation,
          persistence: ChatPersistence(
            store: store,
            key: 'u2',
            mode: ConversationRestore.show,
          ),
        );
        await pumpEventQueue();
        await controller.send('next');
        await pumpEventQueue();

        final history = fixture.provider.requests.last.history;
        expect(history.map((message) => message.role), [MessageRole.user]);
        expect(history.single.content, 'next');
        controller.dispose();
      }
    },
  );

  test(
    'a message sent while loading shows at once and runs after the restore',
    () async {
      final store = FakeConversationStore(initial: {'u1': seedRecord()});
      final gate = Completer<void>();
      store.loadGate = gate;
      final fixture = ChatFixture(
        responses: const [
          ScriptedStreamResponse(
            response: ModelResponse(content: 'Answer', finishReason: 'stop'),
          ),
        ],
      );
      final controller = AgentChatController(
        conversation: fixture.conversation,
        persistence: ChatPersistence(
          store: store,
          key: 'u1',
          mode: ConversationRestore.show,
        ),
      );
      addTearDown(controller.dispose);
      await pumpEventQueue();

      final pending = controller.send('While loading');
      await pumpEventQueue();
      // The message is on screen before the store answers.
      expect(
        controller.entries.whereType<UserMessageEntry>().single.text,
        'While loading',
      );
      expect(controller.phase, ChatPhase.thinking);
      expect(controller.canSend, isFalse);

      gate.complete();
      await pending;
      await pumpEventQueue();

      // Restored rows sit before the message sent during loading.
      expect(controller.entries.first, isA<UserMessageEntry>());
      expect(
        (controller.entries.first as UserMessageEntry).text,
        'Where is my order?',
      );
      final sentIndex = controller.entries.indexWhere(
        (entry) => entry is UserMessageEntry && entry.text == 'While loading',
      );
      expect(sentIndex, 5);
      // The run started only after loading settled, against a fresh history.
      expect(fixture.provider.requests, hasLength(1));
      expect(
        fixture.provider.requests.single.history.single.content,
        'While loading',
      );
    },
  );

  test(
    'a second send or tap while the first run waits starts no second run',
    () async {
      final store = FakeConversationStore(initial: {'u1': seedRecord()});
      final gate = Completer<void>();
      store.loadGate = gate;
      final fixture = ChatFixture(
        responses: const [
          ScriptedStreamResponse(
            response: ModelResponse(content: 'Answer', finishReason: 'stop'),
          ),
        ],
      );
      final controller = AgentChatController(
        conversation: fixture.conversation,
        persistence: ChatPersistence(
          store: store,
          key: 'u1',
          mode: ConversationRestore.show,
        ),
      );
      addTearDown(controller.dispose);
      await pumpEventQueue();

      final pending = controller.send('first');
      await pumpEventQueue();
      // While the run waits for loading, sends and taps are ignored.
      await controller.send('second');
      await controller.runQuickReply(
        QuickReply(
          id: 'qr1',
          label: 'Check',
          actionName: 'lookup_status',
          arguments: {'id': 'a'},
        ),
      );
      expect(
        controller.entries.whereType<UserMessageEntry>().map(
          (entry) => entry.text,
        ),
        ['first'],
      );
      expect(controller.canSend, isFalse);

      gate.complete();
      await pending;
      await pumpEventQueue();
      expect(fixture.provider.requests, hasLength(1));
      expect(fixture.provider.requests.single.history.single.content, 'first');
      expect(controller.phase, ChatPhase.idle);
      expect(controller.canSend, isTrue);
    },
  );

  test('a stopped waiting run starts with its cancelled token', () async {
    final store = FakeConversationStore(initial: {'u1': seedRecord()});
    final gate = Completer<void>();
    store.loadGate = gate;
    final fixture = ChatFixture(
      responses: const [
        ScriptedStreamResponse(
          response: ModelResponse(content: 'Answer', finishReason: 'stop'),
        ),
      ],
    );
    final controller = AgentChatController(
      conversation: fixture.conversation,
      persistence: ChatPersistence(
        store: store,
        key: 'u1',
        mode: ConversationRestore.show,
      ),
    );
    addTearDown(controller.dispose);
    await pumpEventQueue();

    final pending = controller.send('first');
    await pumpEventQueue();
    controller.stop();
    expect(controller.lastStop?.reason, TurnStopReason.cancelled);
    // Taps and sends stay ignored while the stopped run still waits.
    await controller.send('after stop');
    expect(controller.canSend, isFalse);

    gate.complete();
    await pending;
    await pumpEventQueue();
    // The run started and ended cancelled: no provider call, and the entry
    // list still ends with the sent message, with no reply after it.
    expect(fixture.provider.requests, isEmpty);
    expect(controller.entries.last, isA<UserMessageEntry>());
    expect((controller.entries.last as UserMessageEntry).text, 'first');
    expect(controller.lastStop?.reason, TurnStopReason.cancelled);
    expect(controller.phase, ChatPhase.idle);
    expect(controller.canSend, isTrue);
  });

  test(
    'saved records hold only finished transcript rows and shaped history',
    () async {
      final store = FakeConversationStore();
      final hold = Completer<void>();
      final fixture = ChatFixture(
        responses: [
          // Turn 1: an action runs, then a complete reply.
          ScriptedStreamResponse(
            response: ModelResponse(
              toolCalls: [
                call('call_1', 'lookup_status', {'id': 'a'}),
              ],
              finishReason: 'tool_calls',
            ),
          ),
          const ScriptedStreamResponse(
            response: ModelResponse(content: 'Done.', finishReason: 'stop'),
          ),
          // Turn 2: stopped mid-stream.
          ScriptedStreamResponse(
            chunks: const ['Partial', 'more'],
            gates: [null, hold],
            response: const ModelResponse(
              content: 'Partial more',
              finishReason: 'stop',
            ),
          ),
          // Turn 3: a confirmation the user rejects, then a reply.
          ScriptedStreamResponse(
            response: ModelResponse(
              toolCalls: [
                call('call_2', 'submit_request', {'id': 'b', 'note': 'n'}),
              ],
              finishReason: 'tool_calls',
            ),
          ),
          const ScriptedStreamResponse(
            response: ModelResponse(content: 'Okay.', finishReason: 'stop'),
          ),
        ],
      );
      final controller = AgentChatController(
        conversation: fixture.conversation,
        persistence: ChatPersistence(
          store: store,
          key: 'u1',
          mode: ConversationRestore.show,
        ),
      );
      addTearDown(controller.dispose);
      await pumpEventQueue();

      await controller.send('check');
      expect(
        (controller.entries.whereType<ActionEntry>().single).status,
        ActionEntryStatus.succeeded,
      );

      final stopping = controller.send('stop me');
      var partialSeen = false;
      for (var i = 0; i < 100 && !partialSeen; i++) {
        await Future<void>.delayed(Duration.zero);
        partialSeen = controller.entries.whereType<AssistantMessageEntry>().any(
          (entry) => entry.text.contains('Partial'),
        );
      }
      expect(partialSeen, isTrue);
      controller.stop();
      await stopping;
      await pumpEventQueue();

      final confirming = controller.send('confirm');
      for (
        var i = 0;
        controller.entries.whereType<ConfirmationEntry>().isEmpty && i < 30;
        i++
      ) {
        await Future<void>.delayed(Duration.zero);
      }
      final confirmation = controller.entries
          .whereType<ConfirmationEntry>()
          .single;
      controller.resolveConfirmation(confirmation.id, approve: false);
      await confirming;
      await pumpEventQueue();

      final saves = store.calls.where((call) => call.startsWith('save')).length;
      expect(saves, greaterThanOrEqualTo(3));

      final record = store.records['u1']!;
      final kinds = record.rows.map((row) => row['kind']);
      expect(kinds.toSet(), {'user', 'assistant', 'action'});
      // The rejected confirmation left no action row at all; the stopped
      // turn keeps its partial reply with how it ended.
      expect(kinds, [
        'user',
        'action',
        'assistant',
        'user',
        'assistant',
        'user',
        'assistant',
      ]);
      final lookupRow = record.rows[1];
      expect(lookupRow['name'], 'lookup_status');
      expect(lookupRow['status'], 'succeeded');
      // The raw handler result is never stored without a codec.
      expect(lookupRow.containsKey('result'), isFalse);
      final assistantRows = record.rows
          .where((row) => row['kind'] == 'assistant')
          .toList();
      expect(assistantRows.map((row) => row['text']), [
        'Done.',
        'Partial',
        'Okay.',
      ]);
      expect(assistantRows[1]['ended'], 'stopped');
      expect(assistantRows[0].containsKey('ended'), isFalse);
      expect(assistantRows[2].containsKey('ended'), isFalse);

      // History carries the shaped tool results, not the raw ones: one for
      // the executed lookup, one for the declined submit call.
      final toolMessages = record.history
          .where((message) => message.role == MessageRole.tool)
          .toList();
      expect(toolMessages, hasLength(2));
      expect(toolMessages.first.toolCallId, 'call_1');
      expect(toolMessages.first.content, isNotNull);
      expect(toolMessages.last.toolCallId, 'call_2');
      // Under the default policy results stay while the history is under the
      // limit, so the history holds the lookup result the model was given.
      expect(toolMessages.first.content, contains('"status":"ready"'));
      expect(toolMessages.last.content, isNot(contains('ready')));
    },
  );

  test('a save follows each turn and does not delay the chat', () async {
    final store = FakeConversationStore();
    final saveGate = Completer<void>();
    store.saveGate = saveGate;
    final fixture = ChatFixture(
      responses: const [
        ScriptedStreamResponse(
          response: ModelResponse(content: 'one', finishReason: 'stop'),
        ),
        ScriptedStreamResponse(
          response: ModelResponse(content: 'two', finishReason: 'stop'),
        ),
      ],
    );
    final controller = AgentChatController(
      conversation: fixture.conversation,
      persistence: ChatPersistence(
        store: store,
        key: 'u1',
        mode: ConversationRestore.show,
      ),
    );
    addTearDown(controller.dispose);

    await controller.send('one');
    await pumpEventQueue();
    // The first save was queued and is hanging; the chat moves on.
    expect(store.calls.where((c) => c.startsWith('save')), hasLength(1));

    // The second turn runs to completion while the first save still hangs:
    // saving never delays the chat.
    await controller.send('two');
    expect(controller.entries.whereType<UserMessageEntry>(), hasLength(2));
    expect(
      controller.entries.whereType<AssistantMessageEntry>().map(
        (entry) => entry.status,
      ),
      everyElement(AssistantMessageStatus.complete),
    );
    // The second save is queued behind the hung first one in the pair's
    // queue; it lands once the store answers.
    await pumpEventQueue();
    expect(store.calls.where((c) => c.startsWith('save')), hasLength(1));

    saveGate.complete();
    await pumpEventQueue();
    expect(store.calls.where((c) => c.startsWith('save')), hasLength(2));
    expect(store.records['u1'], isNotNull);
  });

  test(
    'a controller disposed during a run still saves the finished actions',
    () async {
      final store = FakeConversationStore();
      final hold = Completer<void>();
      final fixture = ChatFixture(
        responses: [
          ScriptedStreamResponse(
            response: ModelResponse(
              toolCalls: [
                call('call_1', 'lookup_status', {'id': 'a'}),
              ],
              finishReason: 'tool_calls',
            ),
          ),
          ScriptedStreamResponse(
            chunks: const ['Done'],
            gates: [hold],
            response: const ModelResponse(
              content: 'Done',
              finishReason: 'stop',
            ),
          ),
        ],
      );
      final controller = AgentChatController(
        conversation: fixture.conversation,
        persistence: ChatPersistence(
          store: store,
          key: 'u1',
          mode: ConversationRestore.show,
        ),
      );

      final pending = controller.send('check');
      for (
        var i = 0;
        controller.entries.whereType<ActionEntry>().isEmpty && i < 30;
        i++
      ) {
        await Future<void>.delayed(Duration.zero);
      }
      final action = controller.entries.whereType<ActionEntry>().single;
      expect(action.status, ActionEntryStatus.succeeded);

      controller.dispose();
      hold.complete();
      await pending;
      await pumpEventQueue();

      final record = store.records['u1'];
      expect(record, isNotNull);
      final actionRow = record!.rows.singleWhere(
        (row) => row['kind'] == 'action',
      );
      expect(actionRow['name'], 'lookup_status');
      expect(actionRow['status'], 'succeeded');
      // No assistant row: the reply never arrived before the leave.
      expect(record.rows.where((row) => row['kind'] == 'assistant'), isEmpty);
    },
  );

  // CR-0037 (US2): the saved record holds the conversation id only while
  // activity reports are on; a chat only shown again is a new conversation.
  group('the conversation id in a saved record', () {
    final hex32 = RegExp(r'^[0-9a-f]{32}$');

    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    AgentChatController controllerOn(
      ChatFixture fixture,
      FakeConversationStore store, {
      ConversationRestore mode = ConversationRestore.show,
    }) {
      final controller = AgentChatController(
        conversation: fixture.conversation,
        persistence: ChatPersistence(store: store, key: 'u1', mode: mode),
      );
      addTearDown(controller.dispose);
      return controller;
    }

    test(
      'with reports off, a record saved from the chat holds no id',
      () async {
        final store = FakeConversationStore();
        final fixture = ChatFixture(
          responses: const [
            ScriptedStreamResponse(
              response: ModelResponse(content: 'Hi', finishReason: 'stop'),
            ),
          ],
        );
        final controller = controllerOn(fixture, store);
        await pumpEventQueue();
        await controller.send('Hi');
        await settle();

        final saved = store.records['u1']!;
        expect(saved.conversationId, isNull);
        expect(saved.toJson().containsKey('conversationId'), isFalse);
        expect(saved.toJson().keys.toList(), [
          'schemaVersion',
          'savedAt',
          'lastActivityAt',
          'rows',
          'history',
        ]);
      },
    );

    test(
      'with reports on, the record saved after a turn holds the id',
      () async {
        final store = FakeConversationStore();
        final fixture = ChatFixture(
          responses: const [
            ScriptedStreamResponse(
              response: ModelResponse(content: 'Hi', finishReason: 'stop'),
            ),
          ],
          activityReports: const ActivityReports(),
        );
        final controller = controllerOn(fixture, store);
        await pumpEventQueue();
        await controller.send('Hi');
        await settle();

        expect(fixture.conversation.conversationId, matches(hex32));
        expect(
          store.records['u1']!.conversationId,
          fixture.conversation.conversationId,
        );
      },
    );

    test('a chat only shown again, with a new assistant conversation behind '
        'it, gets a new id', () async {
      final seed = seedRecord();
      final store = FakeConversationStore(initial: {'u1': seed});
      final fixture = ChatFixture(
        responses: const [
          ScriptedStreamResponse(
            response: ModelResponse(content: 'new reply', finishReason: 'stop'),
          ),
        ],
        activityReports: const ActivityReports(),
      );
      final controller = controllerOn(fixture, store);
      await pumpEventQueue();

      // The earlier rows are shown, and the assistant started fresh.
      expect(controller.entries, hasLength(5));
      expect(fixture.conversation.conversationId, matches(hex32));
      final fresh = fixture.conversation.conversationId;
      expect(fresh, isNot(seed.conversationId));

      await controller.send('new question');
      await settle();

      final saved = store.records['u1']!;
      expect(saved.conversationId, fresh);
      // What was saved is the new conversation only.
      expect(saved.history.map((message) => message.content), [
        'new question',
        'new reply',
      ]);
    });

    test('a record that holds an id is shown as any other', () async {
      final store = FakeConversationStore(
        initial: {
          'u1': StoredConversation(
            savedAt: DateTime.utc(2026, 12, 20, 10),
            lastActivityAt: DateTime.utc(2026, 12, 20, 10),
            conversationId: 'Chat_saved-1',
            rows: [
              {
                'kind': 'user',
                'text': 'Where is my order?',
                'at': DateTime.utc(2026, 12, 20, 10).toIso8601String(),
              },
            ],
          ),
        },
      );
      final fixture = ChatFixture();
      final controller = controllerOn(fixture, store);
      await pumpEventQueue();

      expect(store.calls, ['load u1']);
      expect(controller.entries, hasLength(1));
      expect(controller.phase, ChatPhase.idle);
    });

    test('the empty record a new chat saves holds no id', () async {
      final store = FakeConversationStore();
      final fixture = ChatFixture(
        responses: const [
          ScriptedStreamResponse(
            response: ModelResponse(content: 'Hi', finishReason: 'stop'),
          ),
        ],
        activityReports: const ActivityReports(),
      );
      final controller = controllerOn(
        fixture,
        store,
        mode: ConversationRestore.resume,
      );
      await pumpEventQueue();
      await controller.send('Hi');
      await settle();
      expect(store.records['u1']!.conversationId, isNotNull);

      await controller.startNewChat();
      await settle();

      final emptied = store.records['u1']!;
      expect(emptied.conversationId, isNull);
      expect(emptied.rows, isEmpty);
      expect(emptied.history, isEmpty);
    });

    test('a new chat with reports on gets a new id and saves that', () async {
      final store = FakeConversationStore();
      final fixture = ChatFixture(
        responses: const [
          ScriptedStreamResponse(
            response: ModelResponse(content: 'one', finishReason: 'stop'),
          ),
          ScriptedStreamResponse(
            response: ModelResponse(content: 'two', finishReason: 'stop'),
          ),
        ],
        activityReports: const ActivityReports(),
      );
      final controller = controllerOn(
        fixture,
        store,
        mode: ConversationRestore.resume,
      );
      await pumpEventQueue();
      await controller.send('one');
      await settle();
      final before = fixture.conversation.conversationId;
      expect(store.records['u1']!.conversationId, before);

      await controller.startNewChat();

      final after = fixture.conversation.conversationId;
      expect(after, matches(hex32));
      expect(after, isNot(before));

      // The turn of the new chat is saved under the new id.
      await controller.send('two');
      await settle();
      expect(store.records['u1']!.conversationId, after);
      expect(fixture.provider.requests.last.history.map((m) => m.content), [
        'two',
      ]);
    });
  });
}
