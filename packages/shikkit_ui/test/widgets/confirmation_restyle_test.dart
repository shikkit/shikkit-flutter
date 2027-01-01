import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shikkit_ui/src/view/confirmation_card.dart';

import '../support/chat_harness.dart';
import '../support/semantics_flags.dart';

/// The confirmation card restyle (US4): radius-20 elevated geometry, filled
/// primary Approve with a tonal outlined Reject, dimmed-not-hidden controls
/// after resolution, a live-region status chip, bidi-isolated values — with
/// every copy source and gating rule frozen.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final strings = ShikKitStrings.en;

  group('geometry', () {
    testWidgets('the pending card is the one elevated, radius-20 card', (
      tester,
    ) async {
      final chat = await _pumpPending(tester);
      addTearDown(chat.controller!.dispose);

      final decoration = cardDecorationOf(tester);
      final shape = decoration.shape as RoundedRectangleBorder;
      expect(
        shape.borderRadius.resolve(TextDirection.ltr).topLeft,
        const Radius.circular(20),
        reason: 'the default confirmation radius (20) drives the card.',
      );
      expect(
        decoration.shadows,
        isNotNull,
        reason: 'The pending confirmation floats at elevation 1.',
      );
      // The card's inner rhythm is the confirmation block padding, not the
      // transcript padding.
      final title = find.text(strings.confirmationTitle('Submit request'));
      final padding = tester.widget<Padding>(
        find.ancestor(of: title, matching: find.byType(Padding)).first,
      );
      expect(
        padding.padding,
        const EdgeInsetsDirectional.symmetric(horizontal: 16, vertical: 12),
      );
    });

    testWidgets('a resolved card settles back to flat', (tester) async {
      final chat = await _pumpPending(tester, followUp: _reply('Done'));
      addTearDown(chat.controller!.dispose);
      await _approve(tester, chat);

      expect(cardDecorationOf(tester).shadows, isNull);
      // The shape itself stays put — resolution dims, it never restyles.
      final shape = cardDecorationOf(tester).shape as RoundedRectangleBorder;
      expect(
        shape.borderRadius.resolve(TextDirection.ltr).topLeft,
        const Radius.circular(20),
      );
    });

    testWidgets(
      'a host confirmationBlock borderRadius override wins over the default',
      (tester) async {
        const host = AgentChatTheme(
          confirmationBlock: ChatBlockStyle(
            borderRadius: BorderRadius.all(Radius.circular(28)),
          ),
        );
        final chat = await _pumpPending(tester, chatTheme: host);
        addTearDown(chat.controller!.dispose);

        final shape = cardDecorationOf(tester).shape as RoundedRectangleBorder;
        expect(
          shape.borderRadius.resolve(TextDirection.ltr),
          BorderRadius.circular(28),
        );
      },
    );

    testWidgets(
      'an action block radius leaves the confirmation at the default shape',
      (tester) async {
        const host = AgentChatTheme(
          actionBlock: ChatBlockStyle(
            borderRadius: BorderRadius.all(Radius.circular(4)),
          ),
        );
        final chat = await _pumpPending(tester, chatTheme: host);
        addTearDown(chat.controller!.dispose);

        final shape = cardDecorationOf(tester).shape as RoundedRectangleBorder;
        expect(
          shape.borderRadius.resolve(TextDirection.ltr),
          BorderRadius.circular(20),
        );
        expect(shape.side, BorderSide.none);
      },
    );
  });

  group('decision controls', () {
    testWidgets('Approve is filled primary with an on-color label', (
      tester,
    ) async {
      final chat = await _pumpPending(tester);
      addTearDown(chat.controller!.dispose);
      final scheme = _schemeOf(tester);

      final approve = find.widgetWithText(TextButton, strings.acceptLabel);
      final button = tester.widget<TextButton>(approve);
      expect(
        button.style?.backgroundColor?.resolve(const <WidgetState>{}),
        scheme.primary,
        reason:
            'Solid primary belongs to the person — Approve is one of its '
            'three surfaces.',
      );
      expect(
        tester.widget<Text>(find.text(strings.acceptLabel)).style?.color,
        scheme.onPrimary,
        reason: 'The filled Approve labels itself with the scheme on-color.',
      );
      expect(tester.getSize(approve).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(approve).height, greaterThanOrEqualTo(48));
    });

    testWidgets('Reject is a tonal outlined control, never alarm-red', (
      tester,
    ) async {
      final chat = await _pumpPending(tester);
      addTearDown(chat.controller!.dispose);
      final scheme = _schemeOf(tester);

      final reject = find.widgetWithText(TextButton, strings.rejectLabel);
      final button = tester.widget<TextButton>(reject);
      expect(button.style?.backgroundColor, isNull);
      expect(
        button.style?.side?.resolve(const <WidgetState>{}),
        BorderSide(color: scheme.outline),
      );
      // The reject ink is the scheme onSurface, not error.
      expect(
        DefaultTextStyle.of(
          tester.element(find.text(strings.rejectLabel)),
        ).style.color,
        scheme.onSurface,
      );
      expect(tester.getSize(reject).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(reject).height, greaterThanOrEqualTo(48));
    });

    testWidgets('resolution dims both controls in place, never hides them', (
      tester,
    ) async {
      final chat = await _pumpPending(tester, followUp: _reply('Done'));
      addTearDown(chat.controller!.dispose);
      await _approve(tester, chat);

      for (final label in [strings.acceptLabel, strings.rejectLabel]) {
        final button = find.widgetWithText(TextButton, label);
        expect(button, findsOneWidget, reason: '$label must stay on screen.');
        expect(tester.widget<TextButton>(button).onPressed, isNull);
        final opacity = tester.widget<Opacity>(
          find.ancestor(of: button, matching: find.byType(Opacity)).first,
        );
        expect(opacity.opacity, lessThan(1));
        expect(opacity.opacity, greaterThan(0));
      }
    });
  });

  group('status chip', () {
    testWidgets('a pending card shows no chip and no live region', (
      tester,
    ) async {
      final chat = await _pumpPending(tester);
      addTearDown(chat.controller!.dispose);

      for (final status in [
        strings.statusApproved,
        strings.statusRejected,
        strings.statusNotApproved,
        strings.statusFailed,
      ]) {
        expect(find.text(status), findsNothing);
      }
      expect(
        liveRegionOf(tester, find.text(strings.confirmationBody)),
        isFalse,
      );
    });

    testWidgets('the approved chip is a live region with a glyph', (
      tester,
    ) async {
      final chat = await _pumpPending(tester, followUp: _reply('Done'));
      addTearDown(chat.controller!.dispose);
      await _approve(tester, chat);

      final chip = find.text(strings.statusApproved);
      expect(chip, findsOneWidget);
      expect(liveRegionOf(tester, chip), isTrue);
      final capsule = find.ancestor(of: chip, matching: find.byType(Container));
      expect(
        find.descendant(of: capsule, matching: find.byType(Icon)),
        findsOneWidget,
        reason: 'The chip pairs a glyph with its word.',
      );
    });

    testWidgets('the rejected chip is a live region too', (tester) async {
      final chat = await _pumpPending(tester);
      addTearDown(chat.controller!.dispose);
      await untilPhase(chat.controller!, ChatPhase.awaitingConfirmation);
      await tester.tap(find.bySemanticsLabel(strings.rejectLabel));
      await tester.pump();

      expect(find.text(strings.statusRejected), findsOneWidget);
      expect(liveRegionOf(tester, find.text(strings.statusRejected)), isTrue);
    });

    testWidgets('every confirmation renders the single change treatment', (
      tester,
    ) async {
      final chat = await _pumpPending(tester);
      addTearDown(chat.controller!.dispose);

      // No severity tiers, no tier chips: the pending card is exactly one
      // title, one body, the what-line, the arguments heading, two argument
      // values, and the two control labels — nothing else.
      final card = find.byType(ConfirmationCard);
      expect(
        find.descendant(of: card, matching: find.byType(Text)),
        findsNWidgets(8),
      );
      expect(
        find.descendant(of: card, matching: find.byType(TextButton)),
        findsNWidgets(2),
      );
    });
  });

  group('argument values', () {
    testWidgets('an Arabic argument value keeps RTL direction', (tester) async {
      const arabic = 'مرحبا';
      final chat = await _pumpPending(tester, note: arabic);
      addTearDown(chat.controller!.dispose);

      final value = tester.widget<Text>(find.textContaining(arabic));
      expect(value.textDirection, TextDirection.rtl);
      // Plain bidi-isolated text: no markdown, links, or widgets.
      final rich = tester.widget<RichText>(
        find.descendant(
          of: find.textContaining(arabic),
          matching: find.byType(RichText),
        ),
      );
      expect((rich.text as TextSpan).children, anyOf(isNull, isEmpty));
    });
  });
}

Future<ChatFixture> _pumpPending(
  WidgetTester tester, {
  ScriptedStreamResponse? followUp,
  String note = 'hello',
  AgentChatTheme? chatTheme,
}) async {
  final responses = [_submit(note: note), ?followUp];
  final chat = await pumpChat(
    tester,
    chatTheme: chatTheme,
    fixture: ChatFixture(responses: responses),
  );
  await typeAndSend(tester, 'Submit it');
  await untilPhase(chat.controller!, ChatPhase.awaitingConfirmation);
  await tester.pump();
  return chat;
}

Future<void> _approve(WidgetTester tester, ChatFixture chat) async {
  await untilPhase(chat.controller!, ChatPhase.awaitingConfirmation);
  await tester.pump();
  await tester.tap(find.bySemanticsLabel(ShikKitStrings.en.acceptLabel));
  await untilPhase(chat.controller!, ChatPhase.idle);
  await tester.pump();
}

ScriptedStreamResponse _submit({String note = 'hello'}) {
  return ScriptedStreamResponse(
    response: ModelResponse(
      toolCalls: [
        ToolCall(
          id: 'call-submit',
          name: 'submit_request',
          argumentsJson: '{"id":"abc123","note":"$note"}',
        ),
      ],
      finishReason: 'tool_calls',
    ),
  );
}

ScriptedStreamResponse _reply(String text) {
  return ScriptedStreamResponse(
    chunks: [text],
    response: ModelResponse(content: text, finishReason: 'stop'),
  );
}

/// The confirmation card's decorated container.
ShapeDecoration cardDecorationOf(WidgetTester tester) {
  final title = find.text(
    ShikKitStrings.en.confirmationTitle('Submit request'),
  );
  ShapeDecoration? decoration;
  tester.element(title).visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    if (widget is DecoratedBox && widget.decoration is ShapeDecoration) {
      decoration = widget.decoration as ShapeDecoration;
      return false;
    }
    return true;
  });
  expect(decoration, isNotNull, reason: 'No decorated card container found.');
  return decoration!;
}

ColorScheme _schemeOf(WidgetTester tester) {
  return Theme.of(tester.element(find.byType(AgentChatView))).colorScheme;
}

bool liveRegionOf(WidgetTester tester, Finder finder) {
  for (
    SemanticsNode? node = tester.getSemantics(finder);
    node != null;
    node = node.parent
  ) {
    if (semanticsIsLiveRegion(node.getSemanticsData())) return true;
  }
  return false;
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
