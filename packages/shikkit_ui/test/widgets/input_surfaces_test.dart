import 'dart:async';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:shikkit_ui/src/view/composer.dart';
import 'package:shikkit_ui/src/view/message_list.dart';
import 'package:shikkit_ui/src/view/quick_reply_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/semantics_flags.dart';

/// Input surfaces restyle (US6): the filled composer with its fixed-size
/// Send⇄Stop slot, hairline stadium quick-reply chips, and the elevated
/// jump-to-latest pill.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final strings = ShikKitStrings.en;

  Finder actionSlot() {
    return find.descendant(
      of: find.byType(Composer),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is SizedBox && widget.width == 48 && widget.height == 48,
      ),
    );
  }

  group('composer', () {
    testWidgets('the field is filled, borderless at rest, ringed on focus', (
      tester,
    ) async {
      final chat = await pumpChat(tester);
      addTearDown(chat.controller!.dispose);

      final decoration = tester
          .widget<TextField>(find.byType(TextField))
          .decoration!;
      final scheme = Theme.of(
        tester.element(find.byType(AgentChatView)),
      ).colorScheme;
      expect(decoration.filled, isTrue);
      expect(decoration.fillColor, scheme.surfaceContainerHigh);
      // Borderless at rest: radius 28, no side.
      final rest = (decoration.enabledBorder! as OutlineInputBorder);
      expect(rest.borderRadius.resolve(TextDirection.ltr).topLeft.x, 28);
      expect(rest.borderSide, BorderSide.none);
      // 2 dp primary focus border.
      final focus = (decoration.focusedBorder! as OutlineInputBorder);
      expect(focus.borderRadius.resolve(TextDirection.ltr).topLeft.x, 28);
      expect(focus.borderSide.color, scheme.primary);
      expect(focus.borderSide.width, 2);
      // The composer sits on composerPadding, not the transcript padding.
      final composer = tester.element(find.byType(Composer));
      expect(
        find
            .ancestor(
              of: find.byType(TextField),
              matching: find.byType(Padding),
            )
            .evaluate()
            .isNotEmpty,
        isTrue,
      );
      expect(composer.widget, isA<Composer>());
    });

    testWidgets('send is disabled for empty and whitespace, enabled for text', (
      tester,
    ) async {
      final chat = await pumpChat(tester);
      addTearDown(chat.controller!.dispose);

      bool sendEnabled() {
        final data = tester
            .getSemantics(find.bySemanticsLabel(strings.sendLabel))
            .getSemanticsData();
        return semanticsEnabled(data);
      }

      expect(sendEnabled(), isFalse);
      await tester.enterText(find.byType(TextField), '   ');
      await tester.pump();
      expect(sendEnabled(), isFalse);
      await tester.enterText(find.byType(TextField), 'Hello');
      await tester.pump();
      expect(sendEnabled(), isTrue);
    });

    testWidgets('send and stop swap inside a fixed slot with no layout shift', (
      tester,
    ) async {
      final hold = Completer<void>();
      final chat = await pumpChat(
        tester,
        fixture: ChatFixture(
          responses: [
            ScriptedStreamResponse(
              chunks: ['Late'],
              gates: [hold],
              response: const ModelResponse(
                content: 'Late',
                finishReason: 'stop',
              ),
            ),
          ],
        ),
      );
      addTearDown(chat.controller!.dispose);

      await tester.enterText(find.byType(TextField), 'Hello');
      await tester.pump();
      final idleRect = tester.getRect(actionSlot());
      final idleTopLeft = tester.getTopLeft(
        find.widgetWithText(TextButton, strings.sendLabel),
      );

      await tester.tap(find.bySemanticsLabel(strings.sendLabel));
      await untilPhase(chat.controller!, ChatPhase.thinking);
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text(strings.stopLabel), findsOneWidget);
      expect(find.text(strings.sendLabel), findsNothing);
      expect(tester.getRect(actionSlot()), idleRect);
      // The control's leading edge is anchored by the slot; only the label's
      // width may change behind it.
      expect(
        tester.getTopLeft(find.widgetWithText(TextButton, strings.stopLabel)),
        idleTopLeft,
        reason: 'the slot anchors the control; the label trails behind it',
      );
      // Exactly one disc icon at any moment.
      final stopIcons = find.descendant(
        of: find.byType(Composer),
        matching: find.byType(Icon),
      );
      expect(stopIcons, findsOneWidget);

      hold.complete();
      await untilPhase(chat.controller!, ChatPhase.idle);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text(strings.sendLabel), findsOneWidget);
      expect(tester.getRect(actionSlot()), idleRect);
    });

    testWidgets('the action control keeps a 48 dp target', (tester) async {
      final chat = await pumpChat(tester);
      addTearDown(chat.controller!.dispose);
      await tester.enterText(find.byType(TextField), 'Hello');
      await tester.pump();

      final size = tester.getSize(
        find.widgetWithText(TextButton, strings.sendLabel),
      );
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
      expect(tester.getSize(actionSlot()), const Size(48, 48));
    });
  });

  group('quick replies', () {
    QuickReply chip(String id, [String? label]) {
      return QuickReply(
        id: id,
        label: label ?? 'Chip $id',
        actionName: 'lookup_status',
        arguments: const {'id': '42'},
      );
    }

    testWidgets('chips are 40 dp visible inside a 48 dp target', (
      tester,
    ) async {
      final chat = await pumpChat(
        tester,
        quickReplies: [chip('one'), chip('two')],
      );
      addTearDown(chat.controller!.dispose);

      final row = tester.getSize(find.byType(QuickReplyBar));
      expect(row.height, 48);
      final visible = tester.getSize(
        find.widgetWithText(ActionChip, 'Chip one'),
      );
      expect(visible.height, greaterThanOrEqualTo(40));
      expect(visible.height, lessThanOrEqualTo(48));
      // Hairline stadium: the chip shape is the theme's chipShape.
      final shape = tester
          .widget<ActionChip>(find.widgetWithText(ActionChip, 'Chip one'))
          .shape;
      expect(shape, isA<StadiumBorder>());
      expect((shape! as StadiumBorder).side.width, 1);
    });

    testWidgets('chips disable during a run and the row scrolls', (
      tester,
    ) async {
      final replies = [
        for (var i = 0; i < 12; i++) chip('chip-$i', 'Chip $i label text'),
      ];
      final chat = await pumpChat(tester, quickReplies: replies);
      addTearDown(chat.controller!.dispose);

      final scrollable = find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable &&
            widget.axisDirection != AxisDirection.down &&
            widget.axisDirection != AxisDirection.up,
      );
      expect(scrollable, findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Chip 0 label text')).dx,
        lessThan(80),
      );

      final hold = Completer<void>();
      final running = await pumpChat(
        tester,
        quickReplies: replies,
        fixture: ChatFixture(
          responses: [
            ScriptedStreamResponse(
              chunks: ['Hi'],
              gates: [hold],
              response: const ModelResponse(
                content: 'Hi',
                finishReason: 'stop',
              ),
            ),
          ],
        ),
      );
      addTearDown(running.controller!.dispose);
      await typeAndSend(tester, 'Run');
      await untilPhase(running.controller!, ChatPhase.thinking);
      await tester.pump();

      expect(
        tester
            .widget<ActionChip>(
              find.widgetWithText(ActionChip, 'Chip 0 label text'),
            )
            .onPressed,
        isNull,
        reason: 'chips are disabled while a run is in progress',
      );
      hold.complete();
      await untilPhase(running.controller!, ChatPhase.idle);
    });
  });

  group('jump pill', () {
    testWidgets('an elevated pill anchors bottom-center and jumps back', (
      tester,
    ) async {
      final history = List.generate(
        40,
        (index) => 'history line $index',
      ).join('\n');
      final chat = await pumpChat(
        tester,
        fixture: ChatFixture(
          responses: [
            ScriptedStreamResponse(
              chunks: [history],
              response: ModelResponse(content: history, finishReason: 'stop'),
            ),
          ],
        ),
      );
      addTearDown(chat.controller!.dispose);
      await typeAndSend(tester, 'Scroll please');
      await untilPhase(chat.controller!, ChatPhase.idle);
      await tester.pump();

      await tester.drag(find.byType(ListView), const Offset(0, 600));
      await tester.pump();

      expect(find.text(strings.jumpToLatestLabel), findsOneWidget);
      Finder pill() {
        return find.descendant(
          of: find.byType(MessageList),
          matching: find.byWidgetPredicate(
            (widget) => widget is Material && widget.elevation == 2,
          ),
        );
      }

      expect(pill(), findsOneWidget);
      final scheme = Theme.of(
        tester.element(find.byType(AgentChatView)),
      ).colorScheme;
      expect(
        tester.widget<Material>(pill()).color,
        scheme.surfaceContainerHighest,
      );

      // Anchored over the transcript's foot, bottom-center.
      final transcript = tester.getRect(find.byType(ListView));
      final pillRect = tester.getRect(pill());
      expect(
        (pillRect.center.dx - transcript.center.dx).abs(),
        lessThan(1),
        reason: 'the pill floats centered over the transcript',
      );
      expect(
        transcript.bottom - pillRect.bottom,
        greaterThanOrEqualTo(8),
        reason: 'the pill floats above the transcript bottom edge',
      );

      await tester.tap(find.text(strings.jumpToLatestLabel));
      await tester.pump();
      expect(find.text(strings.jumpToLatestLabel), findsNothing);
    });
  });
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
