import 'dart:async';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:shikkit_ui/src/view/action_card.dart';
import 'package:shikkit_ui/src/view/message_bubble.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';

/// Legible agent activity states (US3): typing dots, the streaming caret and
/// token-chunk fade, terminal markers as meta rows, quiet inline notices,
/// tone-rotated action tiles, and chain grouping of consecutive actions.
///
/// The typing-dots and caret affordances live in the bubble and render by
/// entry state; the transcript-level presence for the thinking phase lands
/// with US5 (status strip).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final strings = ShikKitStrings.en;

  group('streaming affordances', () {
    testWidgets('an empty streaming bubble shows typing dots', (tester) async {
      await pumpBubble(tester, AssistantMessageEntry(id: 'a', text: ''));

      final dots = find.byWidgetPredicate(
        (widget) => widget.runtimeType.toString() == '_TypingDots',
      );
      expect(dots, findsOneWidget);
      // Dots replace the text: nothing to read yet, and nothing announced.
      expect(find.byType(SelectableText), findsNothing);
      expect(
        find.ancestor(of: dots, matching: find.byType(ExcludeSemantics)),
        findsOneWidget,
        reason: 'Typing dots must stay out of the semantics tree.',
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(dots, findsOneWidget);
    });

    testWidgets('a streaming bubble with text shows the caret, not dots', (
      tester,
    ) async {
      await pumpBubble(tester, AssistantMessageEntry(id: 'a', text: 'Partial'));

      expect(
        find.byWidgetPredicate(
          (widget) => widget.runtimeType.toString() == '_TypingDots',
        ),
        findsNothing,
      );
      final caret = find.byWidgetPredicate(
        (widget) => widget.runtimeType.toString() == '_StreamingCaret',
      );
      expect(caret, findsOneWidget);
      expect(
        find.ancestor(of: caret, matching: find.byType(ExcludeSemantics)),
        findsOneWidget,
        reason: 'The caret must stay out of the semantics tree.',
      );
      expect(find.text('Partial'), findsOneWidget);
    });

    testWidgets('a settled bubble shows neither dots nor caret', (
      tester,
    ) async {
      await pumpBubble(
        tester,
        AssistantMessageEntry(
          id: 'a',
          text: 'Partial',
          status: AssistantMessageStatus.complete,
        ),
      );

      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget.runtimeType.toString() == '_TypingDots' ||
              widget.runtimeType.toString() == '_StreamingCaret',
        ),
        findsNothing,
      );
    });

    testWidgets('a user bubble never shows streaming affordances', (
      tester,
    ) async {
      await pumpBubble(tester, UserMessageEntry(id: 'u', text: 'Hi'));

      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget.runtimeType.toString() == '_TypingDots' ||
              widget.runtimeType.toString() == '_StreamingCaret',
        ),
        findsNothing,
      );
    });

    testWidgets('each token chunk fades in while streaming', (tester) async {
      final afterFirst = Completer<void>();
      final beforeDone = Completer<void>();
      final chat = await pumpChat(
        tester,
        fixture: ChatFixture(
          responses: [
            ScriptedStreamResponse(
              chunks: ['Alpha ', 'Beta'],
              gates: [null, afterFirst, beforeDone],
              response: const ModelResponse(
                content: 'Alpha Beta',
                finishReason: 'stop',
              ),
            ),
          ],
        ),
      );
      addTearDown(chat.controller!.dispose);

      await typeAndSend(tester, 'Speak');
      await untilPhase(chat.controller!, ChatPhase.responding);
      await tester.pump();
      expect(find.text('Alpha '), findsOneWidget);

      afterFirst.complete();
      await tester.pump();
      expect(find.text('Alpha Beta'), findsOneWidget);
      // Mid-fade: only the newest chunk animates; the rest stays settled.
      await tester.pump(const Duration(milliseconds: 50));
      final streaming = find.byWidgetPredicate(
        (widget) => widget is SelectableText && widget.data != 'Speak',
      );
      final fading = tester.widget<SelectableText>(streaming);
      final span = fading.textSpan as TextSpan;
      expect(span.toPlainText(), 'Alpha Beta');
      expect(span.children, hasLength(2));
      expect((span.children![0] as TextSpan).text, 'Alpha ');
      expect((span.children![1] as TextSpan).text, 'Beta');

      // Once the fade settles, the bubble is plain text again.
      await tester.pump(const Duration(milliseconds: 200));
      final settled = tester.widget<SelectableText>(streaming);
      expect(settled.data, 'Alpha Beta');
      expect(settled.textSpan, isNull);

      beforeDone.complete();
    });
  });

  group('terminal markers', () {
    testWidgets('a stopped reply ends in a marker meta row, not body text', (
      tester,
    ) async {
      await pumpBubble(
        tester,
        AssistantMessageEntry(
          id: 'a',
          text: 'Partial',
          status: AssistantMessageStatus.stopped,
        ),
      );

      final marker = find.text(strings.stopped);
      expect(marker, findsOneWidget);
      // The body keeps only the reply text — the marker is its own row.
      expect(find.widgetWithText(SelectableText, 'Partial'), findsOneWidget);
      final capsule = find.ancestor(
        of: marker,
        matching: find.byType(Container),
      );
      expect(capsule, findsOneWidget);
      // Glyph + label, never label alone.
      expect(
        find.descendant(of: capsule, matching: find.byType(Icon)),
        findsOneWidget,
      );
    });

    testWidgets('an incomplete reply carries the budget-toned marker', (
      tester,
    ) async {
      await pumpBubble(
        tester,
        AssistantMessageEntry(
          id: 'a',
          text: 'Partial',
          status: AssistantMessageStatus.incomplete,
        ),
      );
      expect(find.text(strings.incomplete), findsOneWidget);
      final scheme = _schemeOfBubble(tester);
      final capsule = tester.widget<Container>(
        find.ancestor(
          of: find.text(strings.incomplete),
          matching: find.byType(Container),
        ),
      );
      expect(
        (capsule.decoration as ShapeDecoration).color,
        scheme.tertiaryContainer,
      );
    });

    testWidgets('a truncated reply carries the truncated marker', (
      tester,
    ) async {
      await pumpBubble(
        tester,
        AssistantMessageEntry(
          id: 'a',
          text: 'A long reply cut short',
          status: AssistantMessageStatus.complete,
          truncated: true,
        ),
      );
      expect(find.text(strings.truncatedNote), findsOneWidget);
    });

    testWidgets('a complete untruncated reply shows no marker', (tester) async {
      await pumpBubble(
        tester,
        AssistantMessageEntry(
          id: 'a',
          text: 'All good',
          status: AssistantMessageStatus.complete,
        ),
      );
      expect(find.text(strings.stopped), findsNothing);
      expect(find.text(strings.incomplete), findsNothing);
      expect(find.text(strings.truncatedNote), findsNothing);
    });
  });

  group('inline notices', () {
    testWidgets('a step-limit notice is a quiet non-interactive meta row', (
      tester,
    ) async {
      final chat = await pumpChat(
        tester,
        fixture: ChatFixture(
          limits: const AgentLimits(maxSteps: 1),
          responses: const [
            ScriptedStreamResponse(
              response: ModelResponse(
                toolCalls: [
                  ToolCall(
                    id: 'call-1',
                    name: 'lookup_status',
                    argumentsJson: '{"id":"1"}',
                  ),
                ],
                finishReason: 'tool_calls',
              ),
            ),
          ],
        ),
      );
      addTearDown(chat.controller!.dispose);

      await typeAndSend(tester, 'Loop');
      await untilPhase(chat.controller!, ChatPhase.error);
      await tester.pump();

      final notice = find.text(strings.stepLimitReached);
      expect(notice, findsOneWidget);
      // Quiet: caption-sized, not body text.
      expect(tester.widget<Text>(notice).style!.fontSize, lessThan(16));
      // 28 dp minimum row, and nothing tappable in it.
      final row = find.ancestor(of: notice, matching: find.byType(Row));
      expect(tester.getSize(row).height, greaterThanOrEqualTo(28));
      expect(
        find.descendant(of: row, matching: find.byType(Icon)),
        findsOneWidget,
        reason: 'The notice pairs a glyph with its label.',
      );
      for (final interactive in [
        find.byType(InkWell),
        find.byType(GestureDetector),
        find.byType(TextButton),
      ]) {
        expect(
          find.descendant(of: row, matching: interactive),
          findsNothing,
          reason: 'A notice must carry no gesture.',
        );
      }
    });

    testWidgets('a stopped run shows the stopped notice beside the marker', (
      tester,
    ) async {
      final hold = Completer<void>();
      final chat = await pumpChat(
        tester,
        fixture: ChatFixture(
          responses: [
            ScriptedStreamResponse(
              chunks: ['Partial'],
              gates: [null, hold],
              response: const ModelResponse(
                content: 'Partial',
                finishReason: 'stop',
              ),
            ),
          ],
        ),
      );
      addTearDown(chat.controller!.dispose);

      await typeAndSend(tester, 'Hello');
      await untilPhase(chat.controller!, ChatPhase.responding);
      await tester.pump();
      await tester.tap(find.bySemanticsLabel(strings.stopLabel));
      await untilPhase(chat.controller!, ChatPhase.idle);
      await tester.pump();

      // The bubble marker and the transcript notice both say "Stopped"; one
      // lives inside a bubble, the other is a bare transcript meta row.
      final stopped = find.text(strings.stopped);
      expect(stopped, findsNWidgets(2));
      expect(
        find.descendant(of: find.byType(MessageBubble), matching: stopped),
        findsOneWidget,
      );
      var outsideBubbles = 0;
      for (final element in stopped.evaluate()) {
        var insideBubble = false;
        element.visitAncestorElements((ancestor) {
          if (ancestor.widget is MessageBubble) {
            insideBubble = true;
            return false;
          }
          return true;
        });
        if (!insideBubble) outsideBubbles++;
      }
      expect(outsideBubbles, 1);
    });
  });

  group('action tiles', () {
    testWidgets('running shows a spinner beside the running line', (
      tester,
    ) async {
      await pumpAction(tester, _action(status: ActionEntryStatus.running));
      expect(find.text(strings.actionRunning('Lookup status')), findsOneWidget);
      final spinner = find.byType(CircularProgressIndicator);
      expect(spinner, findsOneWidget);
      expect(tester.widget<CircularProgressIndicator>(spinner).value, isNull);
    });

    testWidgets('succeeded shows a check glyph beside the done line', (
      tester,
    ) async {
      await pumpAction(tester, _action(status: ActionEntryStatus.succeeded));
      expect(find.text(strings.actionDone('Lookup status')), findsOneWidget);
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    });

    testWidgets('failed shows an error glyph in the error container pair', (
      tester,
    ) async {
      final scheme = await pumpAction(
        tester,
        _action(status: ActionEntryStatus.failed),
      );
      expect(find.text(strings.actionFailed('Lookup status')), findsOneWidget);
      expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget);
      expect(_tileColor(tester), scheme.errorContainer);
    });

    testWidgets('declined shows a block glyph on a transparent tile', (
      tester,
    ) async {
      await pumpAction(tester, _action(status: ActionEntryStatus.declined));
      expect(
        find.text(strings.actionDeclined('Lookup status')),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.block_rounded), findsOneWidget);
      expect(_tileColor(tester), Colors.transparent);
    });

    testWidgets('the tone pair rotates across consecutive actions', (
      tester,
    ) async {
      final scheme = await pumpAction(
        tester,
        _action(status: ActionEntryStatus.succeeded),
      );
      expect(_tileColor(tester), scheme.primaryContainer);

      await pumpAction(
        tester,
        _action(status: ActionEntryStatus.succeeded),
        toneIndex: 1,
      );
      expect(_tileColor(tester), scheme.secondaryContainer);

      await pumpAction(
        tester,
        _action(status: ActionEntryStatus.succeeded),
        toneIndex: 2,
      );
      expect(_tileColor(tester), scheme.tertiaryContainer);
    });
  });

  group('chain grouping', () {
    testWidgets('consecutive actions render inside one grouped container', (
      tester,
    ) async {
      final chat = await pumpChat(
        tester,
        fixture: ChatFixture(
          responses: [
            const ScriptedStreamResponse(
              response: ModelResponse(
                toolCalls: [
                  ToolCall(
                    id: 'call-1',
                    name: 'lookup_status',
                    argumentsJson: '{"id":"1"}',
                  ),
                  ToolCall(
                    id: 'call-2',
                    name: 'lookup_status',
                    argumentsJson: '{"id":"2"}',
                  ),
                ],
                finishReason: 'tool_calls',
              ),
            ),
            _reply('Both done'),
          ],
        ),
      );
      addTearDown(chat.controller!.dispose);

      await typeAndSend(tester, 'Check both');
      await untilPhase(chat.controller!, ChatPhase.idle);
      await tester.pump();

      expect(find.byType(ActionCard), findsNWidgets(2));
      final done = find.text(strings.actionDone('Lookup status'));
      expect(
        identical(
          _chainAbove(tester, done.first),
          _chainAbove(tester, done.at(1)),
        ),
        isTrue,
        reason: 'Consecutive actions form one grouped chain container.',
      );
      // Entry order and data are untouched by the grouping.
      expect(chat.controller!.entries.whereType<ActionEntry>(), hasLength(2));
    });

    testWidgets('a message between actions breaks the chain', (tester) async {
      final chat = await pumpChat(
        tester,
        fixture: ChatFixture(
          responses: [
            _toolCall('call-1'),
            _reply('In between'),
            _toolCall('call-2'),
            _reply('Done'),
          ],
        ),
      );
      addTearDown(chat.controller!.dispose);

      await typeAndSend(tester, 'Check');
      await untilPhase(chat.controller!, ChatPhase.idle);
      // Each turn ends at its reply, so the second action comes from a
      // second send — with messages between the two actions.
      await typeAndSend(tester, 'Check again');
      await untilPhase(chat.controller!, ChatPhase.idle);
      await tester.pump();

      expect(find.byType(ActionCard), findsNWidgets(2));
      expect(find.text('In between'), findsOneWidget);
      final done = find.text(strings.actionDone('Lookup status'));
      expect(
        identical(
          _chainAbove(tester, done.first),
          _chainAbove(tester, done.at(1)),
        ),
        isFalse,
        reason: 'A message between actions must break the chain.',
      );
    });
  });
}

ScriptedStreamResponse _reply(String text) {
  return ScriptedStreamResponse(
    chunks: [text],
    response: ModelResponse(content: text, finishReason: 'stop'),
  );
}

ScriptedStreamResponse _toolCall(String id) {
  return ScriptedStreamResponse(
    response: ModelResponse(
      toolCalls: [
        ToolCall(id: id, name: 'lookup_status', argumentsJson: '{"id":"1"}'),
      ],
      finishReason: 'tool_calls',
    ),
  );
}

ActionEntry _action({required ActionEntryStatus status}) {
  return ActionEntry(
    id: 'a1',
    toolCallId: 'call-1',
    actionName: 'lookup_status',
    arguments: const {'id': '1'},
    status: status,
  );
}

/// Pumps one [MessageBubble] in isolation, with the ambient theme.
Future<void> pumpBubble(WidgetTester tester, ChatEntry entry) {
  return tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: MessageBubble(entry: entry)),
    ),
  );
}

ColorScheme _schemeOfBubble(WidgetTester tester) {
  return Theme.of(tester.element(find.byType(Scaffold))).colorScheme;
}

/// Pumps one [ActionCard] in isolation and returns the ambient scheme.
Future<ColorScheme> pumpAction(
  WidgetTester tester,
  ActionEntry entry, {
  int toneIndex = 0,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ActionCard(entry: entry, toneIndex: toneIndex),
      ),
    ),
  );
  await tester.pump();
  return Theme.of(tester.element(find.byType(ActionCard))).colorScheme;
}

Color? _tileColor(WidgetTester tester) {
  final tile = tester.widget<DecoratedBox>(
    find.descendant(
      of: find.byType(ActionCard),
      matching: find.byType(DecoratedBox),
    ),
  );
  return (tile.decoration as ShapeDecoration).color;
}

/// The nearest decorated card container above [finder]'s text.
Element _chainAbove(WidgetTester tester, Finder finder) {
  Element? chain;
  tester.element(finder).visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    if (widget is DecoratedBox && widget.decoration is ShapeDecoration) {
      chain = ancestor;
      return false;
    }
    return true;
  });
  expect(chain, isNotNull, reason: 'No card container above the action row.');
  return chain!;
}

Future<void> typeAndSend(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
  await tester.tap(find.bySemanticsLabel(ShikKitStrings.en.sendLabel));
  await tester.pump();
}

Future<void> untilPhase(AgentChatController controller, ChatPhase phase) async {
  for (var i = 0; i < 40 && controller.phase != phase; i++) {
    await (WidgetsBinding.instance as TestWidgetsFlutterBinding).pump(
      Duration.zero,
    );
  }
  expect(controller.phase, phase);
}
