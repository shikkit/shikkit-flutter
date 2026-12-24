import 'dart:async';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
// The restore clock and the restored ids are hidden from the package export
// on purpose.
// ignore: implementation_imports
import 'package:shikkit_ui/src/controller/agent_chat_controller.dart'
    as controller_src;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/fake_conversation_store.dart';

/// The text leaves the input field only when its message appears.
///
/// A send waits for a sign-in check first. Whatever is not accepted, because
/// the check reports signed out or fails, or a quick reply came first, stays
/// in the field. So does anything typed while the check runs.
void main() {
  const answer = ScriptedStreamResponse(
    chunks: ['Answer'],
    response: ModelResponse(content: 'Answer', finishReason: 'stop'),
  );
  const lookup = QuickReply(
    id: 'lookup',
    label: 'Look up',
    actionName: 'lookup_status',
    arguments: {'id': '1'},
  );

  setUp(() {
    controller_src.chatRestoreClock = () => DateTime.utc(2026, 12, 21, 12);
  });

  tearDown(() {
    controller_src.chatRestoreClock = DateTime.now;
  });

  testWidgets('the field keeps the text until the message appears', (
    tester,
  ) async {
    final fixture = ChatFixture(responses: const [answer]);
    // The opening check and the send's check both wait here.
    final check = Completer<bool>();
    fixture.authGate = check;
    final chat = await pumpChat(tester, fixture: fixture);
    addTearDown(chat.controller!.dispose);
    final controller = chat.controller!;

    await _type(tester, 'hello');
    await _pressSend(tester);

    // The check is still running: no message is shown, and the text is
    // still in the field.
    expect(controller.entries, isEmpty);
    expect(_fieldText(tester), 'hello');
    expect(controller.canSend, isFalse);

    check.complete(true);
    await tester.pump();

    expect(_userTexts(controller), ['hello']);
    expect(_fieldText(tester), isEmpty);
    await _idle(tester, controller);
    expect(_replyTexts(controller), ['Answer']);
  });

  testWidgets(
    'text typed while the check runs is not erased when the earlier text is '
    'accepted',
    (tester) async {
      final fixture = ChatFixture(responses: const [answer]);
      final check = Completer<bool>();
      fixture.authGate = check;
      final chat = await pumpChat(tester, fixture: fixture);
      addTearDown(chat.controller!.dispose);
      final controller = chat.controller!;

      await _type(tester, 'first');
      await _pressSend(tester);
      expect(controller.canSend, isFalse);

      await _type(tester, 'first, and more');
      check.complete(true);
      await tester.pump();

      expect(_userTexts(controller), ['first']);
      expect(_fieldText(tester), 'first, and more');
      await _idle(tester, controller);
    },
  );

  testWidgets('signed out: the text stays in the field', (tester) async {
    final fixture = ChatFixture(signedIn: false, responses: const [answer]);
    final chat = await pumpChat(tester, fixture: fixture);
    addTearDown(chat.controller!.dispose);
    final controller = chat.controller!;
    await _phase(tester, controller, ChatPhase.signedOut);

    await _type(tester, 'hello');
    // Send is unavailable, so pressing it does nothing.
    await _pressSend(tester);
    expect(_fieldText(tester), 'hello');

    // A send asked for directly adds nothing and changes nothing.
    unawaited(controller.send('hello'));
    await tester.pump();
    await tester.pump();

    expect(controller.entries.whereType<UserMessageEntry>(), isEmpty);
    expect(_fieldText(tester), 'hello');
  });

  testWidgets(
    'a failed check: the text stays in the field, and the next send works',
    (tester) async {
      final fixture = ChatFixture(responses: const [answer, answer]);
      final diagnostics = <Object>[];
      final controller = AgentChatController(
        conversation: fixture.conversation,
        onDiagnostic: (error, stackTrace) => diagnostics.add(error),
      );
      await pumpChat(tester, fixture: fixture, controller: controller);
      addTearDown(controller.dispose);
      // The opening check is over.
      await tester.pump();

      final failing = Completer<bool>();
      fixture.authGate = failing;
      await _type(tester, 'hello');
      await _pressSend(tester);
      await tester.pump();
      failing.completeError(StateError('sign-in check failed'));
      await tester.pump();
      await tester.pump();

      expect(diagnostics, hasLength(1));
      expect(controller.entries.whereType<UserMessageEntry>(), isEmpty);
      expect(_fieldText(tester), 'hello');
      expect(controller.canSend, isTrue);

      fixture.authGate = null;
      await tester.pump();
      await _pressSend(tester);

      expect(_userTexts(controller), ['hello']);
      expect(_fieldText(tester), isEmpty);
      await _idle(tester, controller);
    },
  );

  testWidgets(
    'a send that was not accepted is forgotten: a later message with the '
    'same text leaves the field alone',
    (tester) async {
      final fixture = ChatFixture(responses: const [answer]);
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      await pumpChat(tester, fixture: fixture, controller: controller);
      addTearDown(controller.dispose);
      await tester.pump();

      final failing = Completer<bool>();
      fixture.authGate = failing;
      await _type(tester, 'hello');
      await _pressSend(tester);
      await tester.pump();
      failing.completeError(StateError('sign-in check failed'));
      await tester.pump();
      await tester.pump();
      expect(_fieldText(tester), 'hello');

      // The same text now reaches the chat by another route.
      fixture.authGate = null;
      unawaited(controller.send('hello'));
      await tester.pump();

      expect(_userTexts(controller), ['hello']);
      expect(_fieldText(tester), 'hello');
      await _idle(tester, controller);
    },
  );

  testWidgets('a quick reply that started first: the text stays', (
    tester,
  ) async {
    final fixture = ChatFixture(responses: const [answer]);
    final check = Completer<bool>();
    fixture.authGate = check;
    final chat = await pumpChat(
      tester,
      fixture: fixture,
      quickReplies: const [lookup],
    );
    addTearDown(chat.controller!.dispose);
    final controller = chat.controller!;
    await tester.pump();
    await tester.pump();

    // The tap's own check waits.
    await tester.tap(find.widgetWithText(ActionChip, 'Look up'));
    await tester.pump();
    expect(controller.canSend, isFalse);

    await _type(tester, 'hello');
    // Send is unavailable, so pressing it does nothing.
    await _pressSend(tester);
    expect(_fieldText(tester), 'hello');
    expect(controller.entries.whereType<UserMessageEntry>(), isEmpty);

    check.complete(true);
    await tester.pump();
    await _idle(tester, controller);

    expect(controller.entries.whereType<ActionEntry>(), hasLength(1));
    expect(controller.entries.whereType<UserMessageEntry>(), isEmpty);
    expect(_fieldText(tester), 'hello');
  });

  testWidgets(
    'earlier rows that arrive while the check runs and hold the same text '
    'do not clear the field',
    (tester) async {
      final now = DateTime.utc(2026, 12, 21, 12);
      final at = DateTime.utc(2026, 12, 20, 10);
      final store = FakeConversationStore(
        initial: {
          'u1': StoredConversation(
            savedAt: now,
            lastActivityAt: at,
            rows: [
              {'kind': 'user', 'text': 'hello', 'at': at.toIso8601String()},
              {
                'kind': 'assistant',
                'text': 'Hi there.',
                'at': at.toIso8601String(),
              },
            ],
          ),
        },
      );
      final stored = Completer<void>();
      store.loadGate = stored;
      final fixture = ChatFixture(responses: const [answer]);
      final check = Completer<bool>();
      fixture.authGate = check;
      final controller = AgentChatController(
        conversation: fixture.conversation,
        persistence: ChatPersistence(
          store: store,
          key: 'u1',
          mode: ConversationRestore.show,
        ),
      );
      await pumpChat(tester, fixture: fixture, controller: controller);
      addTearDown(controller.dispose);

      await _type(tester, 'hello');
      await _pressSend(tester);
      expect(_fieldText(tester), 'hello');
      expect(controller.canSend, isFalse);

      // The stored chat arrives while the check is still running.
      stored.complete();
      await tester.pump();
      await tester.pump();
      expect(_userTexts(controller), ['hello']);
      expect(controller_src.chatRestoredEntryIds(controller), isNotEmpty);
      expect(_fieldText(tester), 'hello');

      check.complete(true);
      await tester.pump();

      expect(_userTexts(controller), ['hello', 'hello']);
      expect(_fieldText(tester), isEmpty);
      await _idle(tester, controller);
    },
  );
}

String _fieldText(WidgetTester tester) {
  // Transcript bubbles build an EditableText of their own, so the field is
  // the one inside the TextField.
  final field = find.descendant(
    of: find.byType(TextField),
    matching: find.byType(EditableText),
  );
  return tester.widget<EditableText>(field).controller.text;
}

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
}

Future<void> _pressSend(WidgetTester tester) async {
  await tester.tap(find.text(ShikKitStrings.en.sendLabel));
  await tester.pump();
}

/// Pumps until the chat is [phase], or fails.
Future<void> _phase(
  WidgetTester tester,
  AgentChatController controller,
  ChatPhase phase,
) async {
  for (var i = 0; i < 40 && controller.phase != phase; i++) {
    await tester.pump();
  }
  expect(controller.phase, phase);
}

Future<void> _idle(WidgetTester tester, AgentChatController controller) {
  return _phase(tester, controller, ChatPhase.idle);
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
