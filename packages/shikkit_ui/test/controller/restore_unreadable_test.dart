import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
// The restore clock is hidden from the package export on purpose.
// ignore: implementation_imports
import 'package:shikkit_ui/src/controller/agent_chat_controller.dart'
    as controller_src;
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/fake_conversation_store.dart';

/// The saved chat when the store cannot be read at opening.
///
/// A load the store does not answer, or that fails with another error, may
/// have left an intact record behind: it is reported, this visit saves
/// nothing over it, and a new chat turns saving on again. A damaged record
/// is cleared and replaced, as before.
void main() {
  var now = DateTime.utc(2026, 12, 21, 12);

  setUp(() {
    controller_src.chatRestoreClock = () => now;
  });

  tearDown(() {
    controller_src.chatRestoreClock = DateTime.now;
  });

  const limit = Duration(seconds: 10);

  /// The record the store holds before the visit: one earlier message.
  final seed = StoredConversation(
    savedAt: DateTime.utc(2026, 12, 21, 11),
    lastActivityAt: DateTime.utc(2026, 12, 21, 11),
    rows: [
      {
        'kind': 'user',
        'text': 'Earlier',
        'at': DateTime.utc(2026, 12, 21, 11).toIso8601String(),
      },
    ],
    history: const [Message(role: MessageRole.user, content: 'Earlier')],
  );

  /// A reply that streams half of its text, then waits for [hold].
  ScriptedStreamResponse heldReply(Completer<void> hold) {
    return ScriptedStreamResponse(
      chunks: const ['Half'],
      gates: [null, hold],
      response: const ModelResponse(content: 'Half', finishReason: 'stop'),
    );
  }

  AgentChatController open(
    FakeConversationStore store,
    ChatFixture fixture,
    List<Object> diagnostics,
  ) {
    return AgentChatController(
      conversation: fixture.conversation,
      onDiagnostic: (error, _) => diagnostics.add(error),
      persistence: ChatPersistence(
        store: store,
        key: 'u1',
        mode: ConversationRestore.show,
      ),
    );
  }

  /// Answers three messages, each with "ok".
  ChatFixture chat() {
    return ChatFixture(
      responses: List.filled(
        3,
        const ScriptedStreamResponse(
          response: ModelResponse(content: 'ok', finishReason: 'stop'),
        ),
      ),
    );
  }

  /// What the store saw: loads, saves and clears, in order.
  List<String> kinds(FakeConversationStore store) {
    return [for (final call in store.calls) call.split(' ').first];
  }

  /// Texts of the message rows, in order.
  List<String> rowTexts(StoredConversation record) {
    return [
      for (final row in record.rows)
        if (row['kind'] == 'user') row['text']! as String,
    ];
  }

  test('a load that throws is reported; the visit answers and saves nothing '
      'over the record', () async {
    final store = FakeConversationStore(initial: {'u1': seed})
      ..loadError = 'store unreachable';
    final before = store.records['u1'];
    final diagnostics = <Object>[];
    final fixture = chat();
    final controller = open(store, fixture, diagnostics);
    addTearDown(controller.dispose);

    // Sent while the failing load is still running: shown at once.
    await controller.send('one');
    await pumpEventQueue();
    expect(diagnostics, ['store unreachable']);
    expect(_userTexts(controller), ['one']);
    expect(_replyTexts(controller), ['ok']);
    expect(controller.phase, ChatPhase.idle);
    expect(controller.canSend, isTrue);

    // Several turns are answered, and none of them replaces the record.
    await controller.send('two');
    await controller.send('three');
    await pumpEventQueue();
    expect(_replyTexts(controller), ['ok', 'ok', 'ok']);
    expect(kinds(store), ['load']);
    expect(store.records['u1'], same(before));

    // Leaving during a run: what the run finishes is not saved either.
    final hold = Completer<void>();
    final leaving = open(store, ChatFixture(responses: [heldReply(hold)]), []);
    final run = leaving.send('running');
    await _until(
      () => _replyTexts(leaving).contains('Half'),
      'the reply never started',
    );
    leaving.dispose();
    hold.complete();
    await run;
    await pumpEventQueue();
    expect(kinds(store), ['load', 'load']);
    expect(store.records['u1'], same(before));

    // A new chat turns saving on again.
    await controller.startNewChat();
    await controller.send('fresh');
    await pumpEventQueue();
    expect(kinds(store), ['load', 'load', 'clear', 'save', 'save']);
    expect(rowTexts(store.records['u1']!), ['fresh']);
  });

  test('a load the store never answers is reported; the visit answers and '
      'saves nothing over the record', () {
    fakeAsync((async) {
      void pump() => async.flushMicrotasks();
      final store = FakeConversationStore(initial: {'u1': seed})
        ..loadGate = Completer<void>();
      final before = store.records['u1'];
      final diagnostics = <Object>[];
      final controller = open(store, chat(), diagnostics);

      // Sent while the load hangs: shown at once, like any send during a
      // load.
      unawaited(controller.send('one'));
      pump();
      expect(_userTexts(controller), ['one']);
      expect(controller.phase, ChatPhase.thinking);
      expect(diagnostics, isEmpty);

      // One second past the store call limit the visit moves on.
      async.elapse(limit + const Duration(seconds: 1));
      pump();
      expect(diagnostics, hasLength(1));
      expect(diagnostics.single, isA<TimeoutException>());
      expect(_replyTexts(controller), ['ok']);
      expect(controller.phase, ChatPhase.idle);
      expect(controller.canSend, isTrue);

      // Several turns are answered, and none of them replaces the record.
      unawaited(controller.send('two'));
      pump();
      unawaited(controller.send('three'));
      pump();
      expect(_replyTexts(controller), ['ok', 'ok', 'ok']);
      expect(kinds(store), ['load']);
      expect(store.records['u1'], same(before));

      // Leaving during a run: what the run finishes is not saved either.
      final hold = Completer<void>();
      final leaving = open(
        store,
        ChatFixture(responses: [heldReply(hold)]),
        [],
      );
      async.elapse(limit + const Duration(seconds: 1));
      pump();
      unawaited(leaving.send('running'));
      pump();
      expect(_replyTexts(leaving), ['Half']);
      leaving.dispose();
      hold.complete();
      pump();
      expect(kinds(store), ['load', 'load']);
      expect(store.records['u1'], same(before));

      // A new chat turns saving on again.
      unawaited(controller.startNewChat());
      pump();
      unawaited(controller.send('fresh'));
      pump();
      expect(kinds(store), ['load', 'load', 'clear', 'save', 'save']);
      expect(rowTexts(store.records['u1']!), ['fresh']);

      controller.dispose();
    });
  });

  test('a damaged record is cleared and this visit is saved', () async {
    final store = FakeConversationStore(initial: {'u1': seed})
      ..loadError = const FormatException('damaged');
    final diagnostics = <Object>[];
    final controller = open(store, chat(), diagnostics);
    addTearDown(controller.dispose);
    await pumpEventQueue();
    expect(diagnostics.single, isA<FormatException>());
    expect(kinds(store), ['load', 'clear']);

    await controller.send('one');
    await pumpEventQueue();
    expect(kinds(store), ['load', 'clear', 'save']);
    expect(rowTexts(store.records['u1']!), ['one']);
  });
}

/// Lets events run until [holds] is true, or fails with [why].
Future<void> _until(bool Function() holds, String why) async {
  for (var i = 0; i < 100 && !holds(); i++) {
    await pumpEventQueue();
  }
  expect(holds(), isTrue, reason: why);
}

List<String> _userTexts(AgentChatController controller) {
  return [
    for (final entry in controller.entries)
      if (entry is UserMessageEntry) entry.text,
  ];
}

List<String> _replyTexts(AgentChatController controller) {
  return [
    for (final entry in controller.entries)
      if (entry is AssistantMessageEntry) entry.text,
  ];
}
