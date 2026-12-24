import 'dart:async';
import 'dart:convert';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
// The input field is internal to the view layer.
// ignore: implementation_imports
import 'package:shikkit_ui/src/view/composer.dart' show Composer;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/fake_conversation_store.dart';

/// Enough later turns to push a card far off screen, past the area the list
/// keeps built.
const _laterTurns = 10;

/// The app's result card for `lookup_status`: a field of its own, with no
/// controller from outside. What the user types lives in the card's state.
class _NoteCard extends StatefulWidget {
  const _NoteCard(this.tag);

  /// Item id the action was run for, which names the field.
  final String tag;

  @override
  State<_NoteCard> createState() => _NoteCardState();
}

class _NoteCardState extends State<_NoteCard> {
  final _field = TextEditingController();

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      key: Key('card-note-${widget.tag}'),
      controller: _field,
      decoration: InputDecoration(labelText: 'Note on item ${widget.tag}'),
    );
  }
}

void main() {
  /// The field of the card run for item [tag].
  Finder noteField(String tag, {bool skipOffstage = true}) {
    return find.byKey(Key('card-note-$tag'), skipOffstage: skipOffstage);
  }

  /// The chat's own input field.
  Finder composerField() {
    return find.descendant(
      of: find.byType(Composer),
      matching: find.byType(TextField),
    );
  }

  /// Pumps a chat whose `lookup_status` result is drawn by a card with a
  /// field, served [responses] in order.
  Future<ChatFixture> pumpNoteChat(
    WidgetTester tester,
    List<ScriptedStreamResponse> responses,
  ) {
    return pumpChat(
      tester,
      fixture: ChatFixture(responses: responses),
      actions: {
        'lookup_status': ActionPresentation(
          resultCodec: ResultCodec(
            toJson: (result) => result,
            fromJson: (json) => json,
          ),
          resultCard: (context, view) =>
              _NoteCard(view.arguments['id']! as String),
        ),
      },
    );
  }

  /// Waits until the chat reaches [phase], then draws one more frame.
  Future<void> settle(
    WidgetTester tester,
    AgentChatController controller, {
    ChatPhase phase = ChatPhase.idle,
  }) async {
    for (var i = 0; i < 60 && controller.phase != phase; i++) {
      await tester.pump();
    }
    expect(controller.phase, phase);
    await tester.pump();
  }

  /// Waits until the actions that started have finished, even while the run
  /// goes on asking for more, then draws a frame.
  Future<void> settleActions(
    WidgetTester tester,
    AgentChatController controller,
  ) async {
    bool running() => controller.entries.whereType<ActionEntry>().any(
      (entry) => entry.status == ActionEntryStatus.running,
    );
    for (var i = 0; i < 60 && running(); i++) {
      await tester.pump();
    }
    expect(running(), isFalse);
    await tester.pump();
  }

  /// Types [text] in the composer and presses Send.
  Future<void> send(WidgetTester tester, String text) async {
    await tester.enterText(composerField(), text);
    await tester.pump();
    await tester.tap(find.bySemanticsLabel(ShikKitStrings.en.sendLabel));
    await tester.pump();
  }

  /// Types [text] into the field of the card run for item [tag].
  Future<void> typeNote(WidgetTester tester, String tag, String text) async {
    await tester.enterText(noteField(tag), text);
    await tester.pump();
    expect(tester.widget<TextField>(noteField(tag)).controller!.text, text);
  }

  /// Scrolls the transcript to its oldest row, then draws a frame.
  Future<void> showOldest(WidgetTester tester) async {
    final scroll = tester.widget<ListView>(find.byType(ListView)).controller!;
    // The end of a lazily built list is an estimate until it has been seen.
    for (var i = 0; i < 5; i++) {
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pump();
      if (scroll.offset >= scroll.position.maxScrollExtent - 0.5) return;
    }
  }

  /// Scrolls the transcript back to the newest row.
  Future<void> showNewest(WidgetTester tester) async {
    final scroll = tester.widget<ListView>(find.byType(ListView)).controller!;
    scroll.jumpTo(scroll.position.minScrollExtent);
    await tester.pump();
  }

  /// The card run for item [tag] is on screen and still holds [text].
  ///
  /// Brings it back first when later rows have pushed it off screen.
  Future<void> expectNoteKept(
    WidgetTester tester,
    String tag,
    String text,
  ) async {
    if (noteField(tag).evaluate().isEmpty) await showOldest(tester);
    expect(noteField(tag), findsOneWidget);
    expect(
      tester.widget<TextField>(noteField(tag)).controller!.text,
      text,
      reason: 'the card of item $tag lost what the user typed',
    );
  }

  List<String> replyTexts(AgentChatController controller) {
    return [
      for (final entry in controller.entries)
        if (entry is AssistantMessageEntry) entry.text,
    ];
  }

  group('a card of this visit keeps what the user typed', () {
    testWidgets('after a new message', (tester) async {
      final chat = await pumpNoteChat(tester, [
        _call('call-1', '1'),
        _reply('Checked.'),
        _reply('Anything else?'),
      ]);
      final controller = chat.controller!;
      addTearDown(controller.dispose);

      await send(tester, 'Check one');
      await settle(tester, controller);
      await typeNote(tester, '1', 'typed note');

      await send(tester, 'And now?');
      await settle(tester, controller);
      expect(replyTexts(controller), ['Checked.', 'Anything else?']);

      await expectNoteKept(tester, '1', 'typed note');
    });

    testWidgets('after a confirmation card', (tester) async {
      final chat = await pumpNoteChat(tester, [
        _call('call-1', '1'),
        _reply('Checked.'),
        _call(
          'call-2',
          '9',
          name: 'submit_request',
          arguments: const {'id': '9', 'note': 'please'},
        ),
        _reply('Submitted.'),
      ]);
      final controller = chat.controller!;
      addTearDown(controller.dispose);

      await send(tester, 'Check one');
      await settle(tester, controller);
      await typeNote(tester, '1', 'typed note');

      // The next message ends in a request the user must confirm.
      await send(tester, 'Submit it');
      await settle(tester, controller, phase: ChatPhase.awaitingConfirmation);
      expect(controller.entries.whereType<ConfirmationEntry>(), hasLength(1));
      await expectNoteKept(tester, '1', 'typed note');

      // Confirming adds the action and its reply below the card.
      await tester.tap(
        find.widgetWithText(TextButton, ShikKitStrings.en.acceptLabel),
      );
      await settle(tester, controller);
      expect(controller.entries.whereType<ActionEntry>(), hasLength(2));
      await expectNoteKept(tester, '1', 'typed note');
    });

    testWidgets('after another action joins the same chain', (tester) async {
      final askedAgain = Completer<void>();
      addTearDown(() {
        if (!askedAgain.isCompleted) askedAgain.complete();
      });
      final chat = await pumpNoteChat(tester, [
        _call('call-1', '1'),
        // The second call is held, so the first card is on screen alone.
        ScriptedStreamResponse(
          gates: [askedAgain],
          response: _toolCalls('call-2', '2'),
        ),
        _reply('Both checked.'),
      ]);
      final controller = chat.controller!;
      addTearDown(controller.dispose);

      await send(tester, 'Check both');
      // The first action is done; the model is still asked for the next step.
      await settleActions(tester, controller);
      expect(controller.entries.whereType<ActionEntry>(), hasLength(1));
      expect(noteField('2'), findsNothing);
      await typeNote(tester, '1', 'typed note');

      askedAgain.complete();
      await settle(tester, controller);
      final actions = controller.entries.whereType<ActionEntry>().toList();
      expect(actions, hasLength(2));
      // Consecutive actions render as one chain, the second below the first.
      expect(
        controller.entries.indexOf(actions[1]) -
            controller.entries.indexOf(actions[0]),
        1,
      );
      expect(noteField('2'), findsOneWidget);
      expect(
        tester.widget<TextField>(noteField('2')).controller!.text,
        isEmpty,
      );
      await expectNoteKept(tester, '1', 'typed note');
    });

    testWidgets('after an action of a later message', (tester) async {
      final chat = await pumpNoteChat(tester, [
        _call('call-1', '1'),
        _reply('Checked.'),
        _call('call-2', '2'),
        _reply('Checked again.'),
      ]);
      final controller = chat.controller!;
      addTearDown(controller.dispose);

      await send(tester, 'Check one');
      await settle(tester, controller);
      await typeNote(tester, '1', 'typed note');

      await send(tester, 'Check two');
      await settle(tester, controller);
      expect(controller.entries.whereType<ActionEntry>(), hasLength(2));
      expect(replyTexts(controller), ['Checked.', 'Checked again.']);

      await expectNoteKept(tester, '1', 'typed note');
      expect(
        tester.widget<TextField>(noteField('2')).controller!.text,
        isEmpty,
      );
    });

    testWidgets('after scrolling far off screen and back', (tester) async {
      final chat = await pumpNoteChat(tester, [
        _call('call-1', '1'),
        _reply('Checked.'),
        for (var i = 0; i < _laterTurns; i++) _reply('filler $i $_longText'),
      ]);
      final controller = chat.controller!;
      addTearDown(controller.dispose);

      await send(tester, 'Check one');
      await settle(tester, controller);
      await typeNote(tester, '1', 'typed note');

      // A long conversation follows. The user turns to the composer for it,
      // so the card's field is no longer in use when it ends far off screen.
      await send(tester, 'filler 0');
      await settle(tester, controller);
      for (var i = 1; i < _laterTurns; i++) {
        await controller.send('filler $i');
      }
      await tester.pump();
      expect(noteField('1'), findsNothing);

      await showOldest(tester);
      await expectNoteKept(tester, '1', 'typed note');

      // Leaving it behind once more changes nothing.
      await showNewest(tester);
      expect(noteField('1'), findsNothing);
      await showOldest(tester);
      await expectNoteKept(tester, '1', 'typed note');
    });

    testWidgets('until a new chat clears it with the transcript', (
      tester,
    ) async {
      final chat = await pumpNoteChat(tester, [
        _call('call-1', '1'),
        _reply('Checked.'),
        for (var i = 0; i < _laterTurns; i++) _reply('filler $i $_longText'),
      ]);
      final controller = chat.controller!;
      addTearDown(controller.dispose);

      await send(tester, 'Check one');
      await settle(tester, controller);
      await typeNote(tester, '1', 'typed note');
      // A long conversation follows, so the card sits off screen still
      // holding the text when the new chat starts.
      await send(tester, 'filler 0');
      await settle(tester, controller);
      for (var i = 1; i < _laterTurns; i++) {
        await controller.send('filler $i');
      }
      await tester.pump();
      expect(noteField('1', skipOffstage: false), findsOneWidget);

      await controller.startNewChat();
      await tester.pump();

      expect(controller.entries, isEmpty);
      expect(noteField('1', skipOffstage: false), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('a card restored from the saved chat keeps what the user typed', () {
    /// Pumps a chat that restores one earlier lookup with a stored result,
    /// which the codec turns back into the card with its field.
    Future<AgentChatController> pumpRestored(
      WidgetTester tester,
      List<ScriptedStreamResponse> responses,
    ) async {
      final now = DateTime.now();
      final at = now.toUtc().toIso8601String();
      final stored = StoredConversation(
        savedAt: now,
        lastActivityAt: now,
        rows: [
          {'kind': 'user', 'text': 'Where is my order?', 'at': at},
          {
            'kind': 'action',
            'name': 'lookup_status',
            'label': 'Lookup status',
            'arguments': {'id': 'a'},
            'status': 'succeeded',
            'at': at,
            'result': {'id': 'a', 'status': 'ready'},
          },
        ],
      );
      final store = FakeConversationStore(initial: {'u1': stored});
      final chat = ChatFixture(responses: responses);
      final controller = AgentChatController(
        conversation: chat.conversation,
        persistence: ChatPersistence(
          store: store,
          key: 'u1',
          mode: ConversationRestore.show,
        ),
      );
      addTearDown(controller.dispose);
      await pumpChat(
        tester,
        fixture: chat,
        controller: controller,
        actions: {
          'lookup_status': ActionPresentation(
            resultCodec: ResultCodec(
              toJson: (result) => result,
              fromJson: (json) => json,
            ),
            resultCard: (context, view) =>
                _NoteCard(view.arguments['id']! as String),
          ),
        },
      );
      for (var i = 0; i < 20 && controller.entries.length < 2; i++) {
        await tester.pump();
      }
      expect(controller.entries, hasLength(2));
      await tester.pump();
      // Decoded through the codec: the card is drawn, with its field.
      expect(noteField('a'), findsOneWidget);
      return controller;
    }

    testWidgets('after a new message', (tester) async {
      final controller = await pumpRestored(tester, [
        _reply('It is on its way.'),
      ]);

      await typeNote(tester, 'a', 'typed note');
      await send(tester, 'Where is my order?');
      await settle(tester, controller);
      expect(replyTexts(controller), ['It is on its way.']);

      await expectNoteKept(tester, 'a', 'typed note');
    });

    testWidgets('after scrolling far off screen and back', (tester) async {
      final controller = await pumpRestored(tester, [
        for (var i = 0; i < _laterTurns; i++) _reply('filler $i $_longText'),
      ]);

      await typeNote(tester, 'a', 'typed note');
      // The user turns to the composer, so the card's field is no longer in
      // use when a long conversation pushes it far off screen.
      await send(tester, 'filler 0');
      await settle(tester, controller);
      for (var i = 1; i < _laterTurns; i++) {
        await controller.send('filler $i');
      }
      await tester.pump();
      expect(noteField('a'), findsNothing);

      await showOldest(tester);
      await expectNoteKept(tester, 'a', 'typed note');

      await showNewest(tester);
      expect(noteField('a'), findsNothing);
      await showOldest(tester);
      await expectNoteKept(tester, 'a', 'typed note');
    });
  });
}

/// A reply of several lines, so a few turns fill more than a screen.
const _longText =
    'one two three four five six seven eight nine ten eleven twelve thirteen '
    'fourteen fifteen sixteen seventeen eighteen nineteen twenty twenty-one '
    'twenty-two twenty-three twenty-four twenty-five twenty-six twenty-seven '
    'twenty-eight twenty-nine thirty thirty-one thirty-two thirty-three';

/// One model call asking for [name] to run on item [itemId].
ScriptedStreamResponse _call(
  String callId,
  String itemId, {
  String name = 'lookup_status',
  Map<String, Object?> arguments = const {},
}) {
  return ScriptedStreamResponse(
    response: _toolCalls(callId, itemId, name: name, arguments: arguments),
  );
}

ModelResponse _toolCalls(
  String callId,
  String itemId, {
  String name = 'lookup_status',
  Map<String, Object?> arguments = const {},
}) {
  return ModelResponse(
    toolCalls: [
      ToolCall(
        id: callId,
        name: name,
        argumentsJson: jsonEncode({'id': itemId, ...arguments}),
      ),
    ],
    finishReason: 'tool_calls',
  );
}

/// One complete reply, [text].
ScriptedStreamResponse _reply(String text) {
  return ScriptedStreamResponse(
    chunks: [text],
    response: ModelResponse(content: text, finishReason: 'stop'),
  );
}
