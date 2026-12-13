import 'dart:convert';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:shikkit_ui/src/text/bidi.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';

void main() {
  test('detectTextDirection returns RTL for the first strong RTL letter', () {
    const ambient = TextDirection.ltr;
    expect(detectTextDirection('مرحبا', ambient), TextDirection.rtl);
    expect(detectTextDirection('שלום', ambient), TextDirection.rtl);
    expect(detectTextDirection('ܐ', ambient), TextDirection.rtl);
    expect(detectTextDirection('ހ', ambient), TextDirection.rtl);
    expect(detectTextDirection('ߒ', ambient), TextDirection.rtl);
    expect(detectTextDirection('ݐ', ambient), TextDirection.rtl);
    expect(detectTextDirection('ࢠ', ambient), TextDirection.rtl);
    expect(detectTextDirection('\uFB1D', ambient), TextDirection.rtl);
    expect(detectTextDirection('\uFB50', ambient), TextDirection.rtl);
    expect(detectTextDirection('\uFDFF', ambient), TextDirection.rtl);
    expect(detectTextDirection('\uFE70', ambient), TextDirection.rtl);
    expect(detectTextDirection('\uFEFF', ambient), TextDirection.rtl);
  });

  test(
    'detectTextDirection skips leading digits punctuation emoji and space',
    () {
      const ambient = TextDirection.ltr;
      expect(detectTextDirection('   مرحبا', ambient), TextDirection.rtl);
      expect(detectTextDirection('\t\nשלום', ambient), TextDirection.rtl);
      expect(detectTextDirection('123مرحبا', ambient), TextDirection.rtl);
      expect(detectTextDirection('...שלום', ambient), TextDirection.rtl);
      expect(detectTextDirection('(مرحبا)', ambient), TextDirection.rtl);
      expect(detectTextDirection('😀مرحبا', ambient), TextDirection.rtl);
      expect(detectTextDirection('  Hello', ambient), TextDirection.ltr);
      expect(detectTextDirection('42 Hello', ambient), TextDirection.ltr);
      expect(detectTextDirection('😀Hello', ambient), TextDirection.ltr);
    },
  );

  test(
    'detectTextDirection returns the ambient direction for neutral text',
    () {
      for (final neutral in ['', '   ', '\n\t', '123', '...!', '😀', '42!']) {
        expect(
          detectTextDirection(neutral, TextDirection.ltr),
          TextDirection.ltr,
          reason: neutral,
        );
        expect(
          detectTextDirection(neutral, TextDirection.rtl),
          TextDirection.rtl,
          reason: neutral,
        );
      }
    },
  );

  test('detectTextDirection returns LTR for Latin', () {
    expect(detectTextDirection('Hello', TextDirection.rtl), TextDirection.ltr);
    expect(detectTextDirection('A', TextDirection.rtl), TextDirection.ltr);
    expect(
      detectTextDirection('\uFEFFHello', TextDirection.ltr),
      TextDirection.rtl,
    );
  });

  testWidgets('a message mixing Arabic with a Latin name and digits is RTL', (
    tester,
  ) async {
    const mixed = 'مرحبا Sara 42';
    final chat = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: const [
          ScriptedStreamResponse(
            chunks: ['Noted'],
            response: ModelResponse(content: 'Noted', finishReason: 'stop'),
          ),
        ],
      ),
    );
    addTearDown(chat.controller!.dispose);

    await typeAndSend(tester, mixed);
    await untilPhase(chat.controller!, ChatPhase.idle);
    await tester.pump();

    final selectable = _selectable(tester, mixed);
    expect(selectable.textDirection, TextDirection.rtl);
    expect(
      selectable.textDirection,
      detectTextDirection(mixed, TextDirection.ltr),
    );
    expect(selectable.textAlign, anyOf(isNull, TextAlign.start));
  });

  testWidgets('an English message in an Arabic UI is LTR on the start side', (
    tester,
  ) async {
    const userText = 'Hello from you';
    const assistantText = 'Ready now';
    final chat = await pumpChat(
      tester,
      textDirection: TextDirection.rtl,
      fixture: ChatFixture(
        responses: const [
          ScriptedStreamResponse(
            chunks: [assistantText],
            response: ModelResponse(
              content: assistantText,
              finishReason: 'stop',
            ),
          ),
        ],
      ),
    );
    addTearDown(chat.controller!.dispose);

    await typeAndSend(tester, userText);
    await untilPhase(chat.controller!, ChatPhase.idle);
    await tester.pump();

    final assistant = _selectable(tester, assistantText);
    final user = _selectable(tester, userText);
    expect(assistant.textDirection, TextDirection.ltr);
    expect(user.textDirection, TextDirection.ltr);
    expect(
      assistant.textDirection,
      detectTextDirection(assistantText, TextDirection.rtl),
    );
    expect(assistant.textAlign, anyOf(isNull, TextAlign.start));

    final view = tester.getRect(find.byType(AgentChatView));
    final assistantBox = tester.getRect(find.text(assistantText));
    final userBox = tester.getRect(find.text(userText));
    expect(assistantBox.center.dx, greaterThan(view.center.dx));
    expect(userBox.center.dx, lessThan(assistantBox.center.dx));
  });

  testWidgets('confirmation argument values use their own direction', (
    tester,
  ) async {
    const hebrew = 'שלום';
    const presentation = '\uFB1D';
    const latin = 'Sara';

    final ltr = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: [_submit(itemId: latin, note: hebrew)],
      ),
    );
    addTearDown(ltr.controller!.dispose);
    await typeAndSend(tester, 'Submit');
    await untilPhase(ltr.controller!, ChatPhase.awaitingConfirmation);
    await tester.pump();

    final hebrewText = tester.widget<Text>(find.textContaining(hebrew));
    final latinText = tester.widget<Text>(find.textContaining(latin));
    expect(hebrewText.textDirection, TextDirection.rtl);
    expect(latinText.textDirection, TextDirection.ltr);
    expect(
      hebrewText.textDirection,
      detectTextDirection(hebrew, TextDirection.ltr),
    );
    expect(
      latinText.textDirection,
      detectTextDirection(latin, TextDirection.ltr),
    );

    final rtl = await pumpChat(
      tester,
      textDirection: TextDirection.rtl,
      fixture: ChatFixture(
        responses: [_submit(itemId: presentation, note: 'hello')],
      ),
    );
    addTearDown(rtl.controller!.dispose);
    await typeAndSend(tester, 'Submit');
    await untilPhase(rtl.controller!, ChatPhase.awaitingConfirmation);
    await tester.pump();

    final englishValue = tester.widget<Text>(find.textContaining('hello'));
    final presentationValue = tester.widget<Text>(
      find.textContaining(presentation),
    );
    expect(englishValue.textDirection, TextDirection.ltr);
    expect(presentationValue.textDirection, TextDirection.rtl);
    expect(
      englishValue.textDirection,
      detectTextDirection('hello', TextDirection.rtl),
    );
    expect(
      presentationValue.textDirection,
      detectTextDirection(presentation, TextDirection.rtl),
    );
  });
}

SelectableText _selectable(WidgetTester tester, String text) {
  return tester.widget<SelectableText>(
    find.ancestor(of: find.text(text), matching: find.byType(SelectableText)),
  );
}

ScriptedStreamResponse _submit({required String itemId, required String note}) {
  return ScriptedStreamResponse(
    response: ModelResponse(
      toolCalls: [
        ToolCall(
          id: 'call-1',
          name: 'submit_request',
          argumentsJson: jsonEncode({'id': itemId, 'note': note}),
        ),
      ],
      finishReason: 'tool_calls',
    ),
  );
}

Future<void> typeAndSend(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
  await tester.tap(find.bySemanticsLabel(ShikKitStrings.en.sendLabel));
  await tester.pump();
}

Future<void> untilPhase(AgentChatController controller, ChatPhase phase) async {
  for (var i = 0; i < 30 && controller.phase != phase; i++) {
    await (WidgetsBinding.instance as TestWidgetsFlutterBinding).pump(
      Duration.zero,
    );
  }
  expect(controller.phase, phase);
}
