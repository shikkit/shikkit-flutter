import 'dart:async';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
// The restore clock is hidden from the package export on purpose.
// ignore: implementation_imports
import 'package:shikkit_ui/src/controller/agent_chat_controller.dart'
    as controller_src;
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/fake_conversation_store.dart';

/// User story 2 (CR-0025): a stored chat is private to its user key and can
/// be removed with `forgetConversation()` or "New chat", whatever the store,
/// the load, a run or another controller is doing at the time.
void main() {
  var now = DateTime.utc(2026, 12, 21, 12);

  setUp(() {
    now = DateTime.utc(2026, 12, 21, 12);
    controller_src.chatRestoreClock = () => now;
  });

  tearDown(() {
    controller_src.chatRestoreClock = DateTime.now;
  });

  StoredConversation seedRecord() {
    final at = DateTime.utc(2026, 12, 20, 10).toIso8601String();
    return StoredConversation(
      savedAt: DateTime.parse(at),
      lastActivityAt: DateTime.parse(at),
      rows: [
        {'kind': 'user', 'text': 'Where is my order?', 'at': at},
        {'kind': 'assistant', 'text': 'Let me check.', 'at': at},
        {
          'kind': 'action',
          'name': 'lookup_status',
          'label': 'Look up status',
          'arguments': {'id': 'a'},
          'status': 'succeeded',
          'at': at,
        },
      ],
      history: [const Message(role: MessageRole.user, content: 'earlier turn')],
    );
  }

  AgentChatController controllerFor(
    ChatFixture fixture,
    FakeConversationStore store, {
    ConversationRestore mode = ConversationRestore.show,
    String key = 'u1',
    void Function(Object error, StackTrace stackTrace)? onDiagnostic,
  }) {
    return AgentChatController(
      conversation: fixture.conversation,
      onDiagnostic: onDiagnostic,
      persistence: ChatPersistence(store: store, key: key, mode: mode),
    );
  }

  /// Waits until [condition] holds, pumping the event queue on the way.
  Future<void> until(bool Function() condition) async {
    for (var i = 0; i < 100 && !condition(); i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(condition(), isTrue);
  }

  test('another key sees nothing of the first user', () async {
    final store = FakeConversationStore(initial: {'a': seedRecord()});
    final first = controllerFor(ChatFixture(), store, key: 'a');
    await pumpEventQueue();
    expect(first.entries, hasLength(3));
    first.dispose();

    final secondFixture = ChatFixture(
      responses: const [
        ScriptedStreamResponse(
          response: ModelResponse(content: 'Hi', finishReason: 'stop'),
        ),
      ],
    );
    final second = controllerFor(secondFixture, store, key: 'b');
    addTearDown(second.dispose);
    await pumpEventQueue();

    expect(second.entries, isEmpty);
    await second.send('hello');
    await pumpEventQueue();
    // The other user's record is untouched, and this visit is stored apart.
    expect(store.records['a']!.rows, hasLength(3));
    expect(store.records['b'], isNotNull);
    expect(
      store.records['b']!.rows
          .where((row) => row['kind'] == 'user')
          .map((row) => row['text']),
      ['hello'],
    );
  });

  test('forgetConversation clears the store in every mode', () async {
    for (final mode in ConversationRestore.values) {
      final store = FakeConversationStore(initial: {'u1': seedRecord()});
      final controller = controllerFor(ChatFixture(), store, mode: mode);
      addTearDown(controller.dispose);
      await pumpEventQueue();
      await controller.forgetConversation();
      await pumpEventQueue();

      // Even at `off` nothing was written, but what an earlier visit left
      // is removed on sign-out.
      expect(
        store.calls,
        mode == ConversationRestore.off
            ? ['clear u1']
            : ['load u1', 'clear u1'],
        reason: 'mode $mode',
      );
      expect(store.records.containsKey('u1'), isFalse);
    }
  });

  test(
    'startNewChat at show clears the store then saves an empty record',
    () async {
      final store = FakeConversationStore(initial: {'u1': seedRecord()});
      final controller = controllerFor(ChatFixture(), store);
      addTearDown(controller.dispose);
      await pumpEventQueue();
      expect(controller.entries, hasLength(3));

      await controller.startNewChat();
      await pumpEventQueue();

      expect(store.calls, ['load u1', 'clear u1', 'save u1']);
      final record = store.records['u1']!;
      expect(record.rows, isEmpty);
      expect(record.history, isEmpty);
      expect(controller.entries, isEmpty);
      expect(controller.phase, ChatPhase.idle);
      expect(controller.canSend, isTrue);
    },
  );

  test('startNewChat still saves an empty record when clear throws', () async {
    final store = FakeConversationStore(initial: {'u1': seedRecord()})
      ..clearError = 'read only';
    final diagnostics = <Object>[];
    final controller = controllerFor(
      ChatFixture(),
      store,
      onDiagnostic: (error, _) => diagnostics.add(error),
    );
    addTearDown(controller.dispose);
    await pumpEventQueue();

    await controller.startNewChat();
    await pumpEventQueue();

    expect(store.calls, ['load u1', 'clear u1', 'save u1']);
    expect(store.records['u1']!.rows, isEmpty);
    expect(diagnostics, ['read only']);
    expect(controller.entries, isEmpty);
  });

  test(
    'at off New chat clears the shown chat and history, not the store',
    () async {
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
      );
      final controller = controllerFor(
        fixture,
        store,
        mode: ConversationRestore.off,
      );
      addTearDown(controller.dispose);

      await controller.send('one');
      await pumpEventQueue();
      expect(store.calls, isEmpty);
      expect(controller.entries, hasLength(2));

      await controller.startNewChat();
      expect(store.calls, isEmpty);
      expect(controller.entries, isEmpty);

      await controller.send('two');
      await pumpEventQueue();
      final history = fixture.provider.requests.last.history;
      expect(history.map((message) => message.role), [MessageRole.user]);
      expect(history.single.content, 'two');
    },
  );

  test(
    'without persistence neither New chat nor forget touches a store',
    () async {
      final store = FakeConversationStore();
      final fixture = ChatFixture(
        responses: const [
          ScriptedStreamResponse(
            response: ModelResponse(content: 'one', finishReason: 'stop'),
          ),
        ],
      );
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      addTearDown(controller.dispose);

      await controller.send('one');
      await controller.startNewChat();
      await controller.forgetConversation();
      await pumpEventQueue();

      expect(store.calls, isEmpty);
      expect(controller.entries, isEmpty);
    },
  );

  test('New chat during a load never brings the chat back', () async {
    final store = FakeConversationStore(initial: {'u1': seedRecord()});
    final gate = Completer<void>();
    store.loadGate = gate;
    final controller = controllerFor(ChatFixture(), store);
    addTearDown(controller.dispose);
    await pumpEventQueue();

    await controller.startNewChat();
    expect(controller.entries, isEmpty);

    gate.complete();
    await pumpEventQueue();
    expect(controller.entries, isEmpty);
    expect(store.calls, ['load u1', 'clear u1', 'save u1']);
    expect(store.records['u1']!.rows, isEmpty);
  });

  test('forget during a load never brings the chat back', () async {
    final store = FakeConversationStore(initial: {'u1': seedRecord()});
    final gate = Completer<void>();
    store.loadGate = gate;
    final controller = controllerFor(ChatFixture(), store);
    addTearDown(controller.dispose);
    await pumpEventQueue();

    await controller.forgetConversation();

    gate.complete();
    await pumpEventQueue();
    expect(controller.entries, isEmpty);
    expect(store.calls, ['load u1', 'clear u1']);
    // No save follows: this controller stores nothing until a new chat.
    expect(store.records.containsKey('u1'), isFalse);
  });

  test('New chat during a hanging save overwrites the old record', () async {
    final store = FakeConversationStore();
    final saveGate = Completer<void>();
    store.saveGate = saveGate;
    final fixture = ChatFixture(
      responses: const [
        ScriptedStreamResponse(
          response: ModelResponse(content: 'one', finishReason: 'stop'),
        ),
      ],
    );
    final controller = controllerFor(fixture, store);
    addTearDown(controller.dispose);
    await controller.send('one');
    await pumpEventQueue();
    expect(store.calls, ['load u1', 'save u1']);

    final newChat = controller.startNewChat();
    expect(controller.entries, isEmpty);

    saveGate.complete();
    await newChat;
    await pumpEventQueue();

    expect(store.calls, ['load u1', 'save u1', 'clear u1', 'save u1']);
    expect(store.records['u1']!.rows, isEmpty);
    expect(store.records['u1']!.history, isEmpty);
  });

  test(
    'a New chat from another controller stops a disposed controller saving',
    () async {
      final store = FakeConversationStore();
      final hold = Completer<void>();
      final firstFixture = ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: const ['work'],
            // The chunk streams; the run then waits before completing.
            gates: [null, hold],
            response: const ModelResponse(
              content: 'work done',
              finishReason: 'stop',
            ),
          ),
        ],
      );
      final first = controllerFor(firstFixture, store);
      final pending = first.send('secret');
      await until(
        () => first.entries.any((entry) => entry is AssistantMessageEntry),
      );

      // The user leaves while the run is still settling; the controller
      // keeps draining it only to record finished actions.
      first.dispose();

      // Another controller of the same user starts a new chat on the pair
      // before the disposed controller's drain can save: the epoch advance
      // is immediate, so the drain-save is skipped.
      final second = controllerFor(ChatFixture(), store);
      addTearDown(second.dispose);
      await second.startNewChat();
      await pumpEventQueue();

      hold.complete();
      await pending;
      await pumpEventQueue();

      // The disposed controller's drain-save was skipped; only the new
      // chat's empty record was written.
      expect(store.calls.where((call) => call.startsWith('save')), ['save u1']);
      expect(store.records['u1']!.rows, isEmpty);
    },
  );

  test('forget leaves rows, history and a running turn as they are', () async {
    final store = FakeConversationStore(initial: {'u1': seedRecord()});
    final hold = Completer<void>();
    final fixture = ChatFixture(
      responses: [
        ScriptedStreamResponse(
          chunks: const ['Half'],
          gates: [hold],
          response: const ModelResponse(
            content: 'Half done',
            finishReason: 'stop',
          ),
        ),
        const ScriptedStreamResponse(
          response: ModelResponse(content: 'after', finishReason: 'stop'),
        ),
      ],
    );
    final controller = controllerFor(
      fixture,
      store,
      mode: ConversationRestore.resume,
    );
    addTearDown(controller.dispose);
    await pumpEventQueue();
    expect(controller.entries, hasLength(3));

    final pending = controller.send('hold');
    await until(
      () => controller.entries.any((entry) => entry is AssistantMessageEntry),
    );

    await controller.forgetConversation();
    expect(store.calls, ['load u1', 'clear u1']);
    expect(controller.entries, hasLength(4));

    hold.complete();
    await pending;
    await pumpEventQueue();
    // The run was not cancelled by the forget.
    expect(
      controller.entries.whereType<AssistantMessageEntry>().last.status,
      AssistantMessageStatus.complete,
    );

    // The history the assistant holds is unchanged too.
    await controller.send('next');
    final contents = fixture.provider.requests.last.history.map(
      (message) => message.content,
    );
    expect(contents, contains('earlier turn'));
  });

  test('forget works after dispose', () async {
    final store = FakeConversationStore(initial: {'u1': seedRecord()});
    final controller = controllerFor(ChatFixture(), store);
    await pumpEventQueue();
    controller.dispose();

    await controller.forgetConversation();
    expect(store.calls, ['load u1', 'clear u1']);
    expect(store.records.containsKey('u1'), isFalse);
  });

  test('turns after a forget save nothing until startNewChat', () async {
    final store = FakeConversationStore(initial: {'u1': seedRecord()});
    final fixture = ChatFixture(
      responses: const [
        ScriptedStreamResponse(
          response: ModelResponse(content: 'kept', finishReason: 'stop'),
        ),
        ScriptedStreamResponse(
          response: ModelResponse(content: 'fresh', finishReason: 'stop'),
        ),
      ],
    );
    final controller = controllerFor(fixture, store);
    addTearDown(controller.dispose);
    await pumpEventQueue();

    await controller.forgetConversation();
    await controller.send('kept');
    await pumpEventQueue();
    expect(store.calls, ['load u1', 'clear u1']);
    expect(store.records.containsKey('u1'), isFalse);

    await controller.startNewChat();
    await pumpEventQueue();
    expect(store.calls, ['load u1', 'clear u1', 'clear u1', 'save u1']);

    await controller.send('fresh');
    await pumpEventQueue();
    expect(
      store.records['u1']!.rows
          .where((row) => row['kind'] == 'user')
          .map((row) => row['text']),
      ['fresh'],
    );
  });

  test(
    'New chat during a run cancels it, clears rows and waits for the history',
    () async {
      final store = FakeConversationStore(initial: {'u1': seedRecord()});
      final hold = Completer<void>();
      final fixture = ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: const ['Half'],
            // The partial text streams at once; the run then waits before
            // completing, so the cancel below lands mid-run.
            gates: [null, hold],
            response: const ModelResponse(
              content: 'Half done',
              finishReason: 'stop',
            ),
          ),
          const ScriptedStreamResponse(
            response: ModelResponse(content: 'answer', finishReason: 'stop'),
          ),
        ],
      );
      final controller = controllerFor(fixture, store);
      addTearDown(controller.dispose);
      await pumpEventQueue();
      expect(controller.entries, hasLength(3));

      final pending = controller.send('hold');
      // Wait for the run to be genuinely streaming, not for a restored
      // reply row, so the cancel below lands mid-run.
      await until(
        () => controller.entries.any(
          (entry) =>
              entry is AssistantMessageEntry &&
              entry.status == AssistantMessageStatus.streaming,
        ),
      );

      final newChat = controller.startNewChat();
      // The rows are gone at once, before the run has ended.
      expect(controller.entries, isEmpty);

      // A send made while the history clear waits is queued behind it, and
      // only one run ever waits: the second send is refused outright.
      final after = controller.send('after');
      await controller.send('ignored');
      expect(
        controller.entries.whereType<UserMessageEntry>().map(
          (entry) => entry.text,
        ),
        ['after'],
      );
      await pumpEventQueue();
      expect(
        controller.entries.whereType<UserMessageEntry>().map(
          (entry) => entry.text,
        ),
        ['after'],
      );

      hold.complete();
      await pending;
      await newChat;
      await after;
      await pumpEventQueue();

      // The cancelled run's partial reply never appears; the next request
      // carries no message of the old chat.
      expect(
        controller.entries.whereType<AssistantMessageEntry>().map(
          (entry) => entry.text,
        ),
        ['answer'],
      );
      // The empty record of the new chat, then the turn-end save of the
      // chat that followed it.
      expect(store.calls, ['load u1', 'clear u1', 'save u1', 'save u1']);
      expect(
        store.records['u1']!.rows
            .where((row) => row['kind'] == 'user')
            .map((row) => row['text']),
        ['after'],
      );
      // The request of the new chat's turn carries no message of the old
      // chat — only its own user message (the reply follows the request).
      final history = fixture.provider.requests.last.history;
      expect(history.map((message) => message.content), ['after']);
    },
  );

  test('New chat in the error phase gives idle with no retry', () async {
    final fixture = ChatFixture(
      responses: const [
        ScriptedStreamResponse(
          failure: ProviderFailure(ProviderFailureKind.unavailable),
          response: ModelResponse(content: ''),
        ),
      ],
    );
    final controller = AgentChatController(conversation: fixture.conversation);
    addTearDown(controller.dispose);

    await controller.send('fail');
    await pumpEventQueue();
    expect(controller.phase, ChatPhase.error);
    expect(controller.canRetry, isTrue);

    await controller.startNewChat();
    expect(controller.phase, ChatPhase.idle);
    expect(controller.canRetry, isFalse);
    expect(controller.entries, isEmpty);
  });

  test('New chat keeps the signed-out phase', () async {
    final fixture = ChatFixture()..signedIn = false;
    final controller = AgentChatController(conversation: fixture.conversation);
    addTearDown(controller.dispose);
    await controller.refreshAuth();
    expect(controller.phase, ChatPhase.signedOut);

    await controller.startNewChat();
    expect(controller.phase, ChatPhase.signedOut);
  });

  test('New chat keeps a spent budget blocking the next send', () async {
    const pricing = Pricing(
      inputPerMillionTokens: 3,
      outputPerMillionTokens: 15,
    );
    final fixture = ChatFixture(
      budget: ConversationBudgetGuard(0, pricing),
      responses: const [
        ScriptedStreamResponse(
          response: ModelResponse(content: 'never', finishReason: 'stop'),
        ),
      ],
    );
    final controller = AgentChatController(conversation: fixture.conversation);
    addTearDown(controller.dispose);

    await controller.send('one');
    await pumpEventQueue();
    expect(controller.phase, ChatPhase.budgetExceeded);
    expect(fixture.provider.requests, isEmpty);

    await controller.startNewChat();
    expect(controller.phase, ChatPhase.budgetExceeded);

    await controller.send('two');
    await pumpEventQueue();
    // The spend limit is not reset by a new chat.
    expect(controller.phase, ChatPhase.budgetExceeded);
    expect(fixture.provider.requests, isEmpty);
  });

  test('usage totals keep growing across a new chat', () async {
    final conversationTotals = <int>[];
    final usage = ModelUsage(promptTokens: 100, completionTokens: 10);
    final provider = ScriptedStreamingProvider([
      ScriptedStreamResponse(
        response: ModelResponse(
          content: 'one',
          finishReason: 'stop',
          usage: usage,
        ),
      ),
      ScriptedStreamResponse(
        response: ModelResponse(
          content: 'two',
          finishReason: 'stop',
          usage: usage,
        ),
      ),
      ScriptedStreamResponse(
        response: ModelResponse(
          content: 'three',
          finishReason: 'stop',
          usage: usage,
        ),
      ),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry(),
      isAuthenticated: () => true,
      onUsage: (_, conversationTotal) =>
          conversationTotals.add(conversationTotal.inputTokens),
    );
    final controller = AgentChatController(conversation: conversation);
    addTearDown(controller.dispose);

    await controller.send('one');
    await controller.send('two');
    expect(conversationTotals, [100, 200]);

    await controller.startNewChat();
    await controller.send('three');
    expect(conversationTotals, [100, 200, 300]);
  });
}
