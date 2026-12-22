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

/// CR-0025: a slow load, a reused conversation or a New chat during a run
/// never moves a chat to where it does not belong.
void main() {
  setUp(() {
    controller_src.chatRestoreClock = () => DateTime.utc(2026, 12, 21, 12);
  });

  tearDown(() {
    controller_src.chatRestoreClock = DateTime.now;
  });

  StoredConversation record(String text, {DateTime? at}) {
    final when = at ?? DateTime.utc(2026, 12, 20, 10);
    return StoredConversation(
      savedAt: when,
      lastActivityAt: when,
      rows: [
        {'kind': 'user', 'text': text, 'at': when.toIso8601String()},
      ],
      history: [Message(role: MessageRole.user, content: text)],
    );
  }

  AgentChatController controllerFor(
    ChatFixture fixture,
    FakeConversationStore store,
    String key,
  ) {
    return AgentChatController(
      conversation: fixture.conversation,
      persistence: ChatPersistence(
        store: store,
        key: key,
        mode: ConversationRestore.resume,
      ),
    );
  }

  const reply = ScriptedStreamResponse(
    response: ModelResponse(content: 'ok', finishReason: 'stop'),
  );

  for (final disposeFirst in [true, false]) {
    test('a slow load of an older controller never reaches the next user '
        '(disposed: $disposeFirst)', () async {
      final gate = Completer<void>();
      final slow = FakeConversationStore(initial: {'a': record('secret of a')})
        ..loadGate = gate;
      final fixture = ChatFixture(responses: const [reply]);
      final first = controllerFor(fixture, slow, 'a');
      if (disposeFirst) {
        first.dispose();
      } else {
        addTearDown(first.dispose);
      }
      final second = controllerFor(fixture, FakeConversationStore(), 'b');
      addTearDown(second.dispose);
      await pumpEventQueue();

      gate.complete();
      await pumpEventQueue();
      await second.send('hello');

      expect(fixture.provider.requests.last.history.map((m) => m.content), [
        'hello',
      ]);
    });
  }

  test('forget during a load of an expired record stays forgotten', () async {
    final gate = Completer<void>();
    final store = FakeConversationStore(
      initial: {'u1': record('old', at: DateTime.utc(2026, 1, 1))},
    )..loadGate = gate;
    final controller = controllerFor(
      ChatFixture(responses: const [reply]),
      store,
      'u1',
    );
    addTearDown(controller.dispose);
    await pumpEventQueue();

    // Queued behind the gated load, so not awaited before the gate opens.
    final forgotten = controller.forgetConversation();
    gate.complete();
    await forgotten;
    await pumpEventQueue();
    await controller.send('after forget');
    await pumpEventQueue();

    expect(store.records.containsKey('u1'), isFalse);
  });

  test('New chat then leaving mid-run saves none of the old chat', () async {
    final hold = Completer<void>();
    final store = FakeConversationStore(initial: {'u1': record('old chat')});
    final fixture = ChatFixture(
      responses: [
        ScriptedStreamResponse(
          chunks: const ['Half'],
          gates: [null, hold],
          response: const ModelResponse(content: 'Half', finishReason: 'stop'),
        ),
      ],
    );
    final controller = controllerFor(fixture, store, 'u1');
    await pumpEventQueue();
    final pending = controller.send('running');
    for (var i = 0; i < 100 && controller.entries.length < 3; i++) {
      await Future<void>.delayed(Duration.zero);
    }

    final newChat = controller.startNewChat();
    controller.dispose();
    hold.complete();
    await pending;
    await newChat;
    await pumpEventQueue();

    expect(store.records['u1']!.rows, isEmpty);
    expect(store.records['u1']!.history, isEmpty);
  });
}
