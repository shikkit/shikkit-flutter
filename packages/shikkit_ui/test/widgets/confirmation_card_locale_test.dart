import 'dart:convert';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';

const _description = 'Submit a request for one item.';
const _enText = 'Place your order.';
const _arText = 'أرسل طلبك الآن.';
const _toolDefault = 'Send it now.';

void main() {
  testWidgets('the card line follows the ambient language', (tester) async {
    await _pumpPending(tester, locale: const Locale('en'));
    expect(find.text(_enText), findsOneWidget);
    expect(find.text(_arText), findsNothing);

    await _pumpPending(
      tester,
      locale: const Locale('ar'),
      strings: ShikKitStrings.ar,
    );
    expect(find.text(_arText), findsOneWidget);
    expect(find.text(_enText), findsNothing);
  });

  testWidgets('under Arabic the line starts at the right edge', (tester) async {
    // The app direction stays left-to-right, so only per-text direction
    // detection can align the Arabic sentence to the right edge.
    await _pumpPending(
      tester,
      locale: const Locale('ar'),
      textDirection: TextDirection.ltr,
      strings: ShikKitStrings.ar,
    );

    final paragraph = tester.renderObject<RenderParagraph>(find.text(_arText));
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: _arText.length),
    );
    expect(boxes, isNotEmpty);
    final right = boxes
        .map((box) => box.toRect().right)
        .reduce((a, b) => a > b ? a : b);
    final left = boxes
        .map((box) => box.toRect().left)
        .reduce((a, b) => a < b ? a : b);
    expect(paragraph.size.width - right, lessThan(2));
    expect(left, greaterThan(20));
  });

  testWidgets('a locale with no text falls back to the tool default', (
    tester,
  ) async {
    await _pumpPending(
      tester,
      locale: const Locale('fr'),
      submitConfirmationText: _toolDefault,
    );
    expect(find.text(_toolDefault), findsOneWidget);
    expect(find.text(_description), findsNothing);
  });

  testWidgets('a locale with no text and no default shows the description', (
    tester,
  ) async {
    await _pumpPending(tester, locale: const Locale('fr'));
    expect(find.text(_description), findsOneWidget);
  });

  testWidgets('the line direction follows its content, not the app', (
    tester,
  ) async {
    await _pumpPending(
      tester,
      locale: const Locale('en'),
      text: (context) => _arText,
    );
    expect(_lineDirection(tester, _arText), TextDirection.rtl);

    await _pumpPending(
      tester,
      locale: const Locale('ar'),
      textDirection: TextDirection.rtl,
      strings: ShikKitStrings.ar,
      text: (context) => _enText,
    );
    expect(_lineDirection(tester, _enText), TextDirection.ltr);
  });

  testWidgets(
    'changing the locale while pending re-resolves the line and the controls keep working',
    (tester) async {
      final fixture = ChatFixture(responses: [_submit(), _reply('Done')]);
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      addTearDown(controller.dispose);

      await _pumpCard(
        tester,
        controller,
        const Locale('en'),
        actions: _actions,
      );
      await _submitPending(tester, controller);
      expect(find.text(_enText), findsOneWidget);
      expect(find.text(_arText), findsNothing);

      await _pumpCard(
        tester,
        controller,
        const Locale('ar'),
        actions: _actions,
      );
      await tester.pump();
      expect(find.text(_arText), findsOneWidget);
      expect(find.text(_enText), findsNothing);

      await tester.tap(
        find.widgetWithText(TextButton, ShikKitStrings.ar.acceptLabel),
      );
      await untilPhase(controller, ChatPhase.idle);
      await tester.pump();

      expect(fixture.submitExecutions, hasLength(1));
      expect(find.text(ShikKitStrings.ar.statusApproved), findsOneWidget);
    },
  );
}

/// The presentation used by every test in this file.
const _actions = {
  'submit_request': ActionPresentation(confirmationText: _switch),
};

/// Presentation text that switches on the ambient language, or returns
/// [fixed] when the test does not care about the language.
ActionPresentation _presentation({String? Function(BuildContext)? fixed}) {
  if (fixed != null) {
    return ActionPresentation(confirmationText: fixed);
  }
  return const ActionPresentation(confirmationText: _switch);
}

String? _switch(BuildContext context) {
  return switch (Localizations.localeOf(context).languageCode) {
    'en' => _enText,
    'ar' => _arText,
    _ => null,
  };
}

TextDirection? _lineDirection(WidgetTester tester, String line) {
  return tester.widget<Text>(find.text(line)).textDirection;
}

Future<void> _pumpPending(
  WidgetTester tester, {
  required Locale locale,
  TextDirection textDirection = TextDirection.ltr,
  String? Function(BuildContext context)? text,
  String? submitConfirmationText,
  ShikKitStrings? strings,
}) async {
  final fixture = ChatFixture(
    responses: [_submit()],
    submitConfirmationText: submitConfirmationText,
  );
  final controller = AgentChatController(conversation: fixture.conversation);
  addTearDown(controller.dispose);
  await _pumpCard(
    tester,
    controller,
    locale,
    textDirection: textDirection,
    actions: {'submit_request': _presentation(fixed: text)},
  );
  await _submitPending(tester, controller, strings: strings);
}

Future<void> _pumpCard(
  WidgetTester tester,
  AgentChatController controller,
  Locale locale, {
  TextDirection textDirection = TextDirection.ltr,
  Map<String, ActionPresentation> actions = const {},
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('en'), Locale('ar'), Locale('fr')],
      localizationsDelegates: const [
        ShikKitLocalizations.delegate,
        _PermissiveWidgetsDelegate(),
        _PermissiveMaterialDelegate(),
        _PermissiveCupertinoDelegate(),
      ],
      debugShowCheckedModeBanner: false,
      home: Directionality(
        textDirection: textDirection,
        child: AgentChatView(controller: controller, actions: actions),
      ),
    ),
  );
}

Future<void> _submitPending(
  WidgetTester tester,
  AgentChatController controller, {
  ShikKitStrings? strings,
}) async {
  await typeAndSend(tester, 'Submit', strings: strings);
  await untilPhase(controller, ChatPhase.awaitingConfirmation);
  await tester.pump();
}

ScriptedStreamResponse _submit() {
  return ScriptedStreamResponse(
    response: ModelResponse(
      toolCalls: [
        ToolCall(
          id: 'call-1',
          name: 'submit_request',
          argumentsJson: jsonEncode({'id': 'abc123', 'note': 'hello'}),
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

class _PermissiveCupertinoDelegate
    extends LocalizationsDelegate<CupertinoLocalizations> {
  const _PermissiveCupertinoDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<CupertinoLocalizations> load(Locale locale) {
    return DefaultCupertinoLocalizations.load(locale);
  }

  @override
  bool shouldReload(_PermissiveCupertinoDelegate old) => false;
}

Future<void> typeAndSend(
  WidgetTester tester,
  String text, {
  ShikKitStrings? strings,
}) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
  await tester.tap(
    find.widgetWithText(TextButton, (strings ?? ShikKitStrings.en).sendLabel),
  );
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

class _PermissiveWidgetsDelegate
    extends LocalizationsDelegate<WidgetsLocalizations> {
  const _PermissiveWidgetsDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<WidgetsLocalizations> load(Locale locale) {
    return DefaultWidgetsLocalizations.load(locale);
  }

  @override
  bool shouldReload(_PermissiveWidgetsDelegate old) => false;
}

class _PermissiveMaterialDelegate
    extends LocalizationsDelegate<MaterialLocalizations> {
  const _PermissiveMaterialDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<MaterialLocalizations> load(Locale locale) {
    return DefaultMaterialLocalizations.load(locale);
  }

  @override
  bool shouldReload(_PermissiveMaterialDelegate old) => false;
}
