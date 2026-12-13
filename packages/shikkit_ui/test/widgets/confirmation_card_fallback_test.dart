import 'dart:convert';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';

final strings = ShikKitStrings.en;
const description = 'Submit a request for one item.';

void main() {
  testWidgets('a registered presentation without text shows the description', (
    tester,
  ) async {
    await _pumpPending(
      tester,
      actions: {'submit_request': const ActionPresentation(label: null)},
    );

    expect(find.text(description), findsOneWidget);
  });

  testWidgets('blank presentation text falls through to the description', (
    tester,
  ) async {
    for (final blank in ['', '   ', '\n\t']) {
      await _pumpPending(
        tester,
        actions: {
          'submit_request': ActionPresentation(
            confirmationText: (context) => blank,
          ),
        },
      );

      expect(find.text(description), findsOneWidget, reason: "'$blank'");
    }
  });

  testWidgets('a blank tool default falls through to the description', (
    tester,
  ) async {
    await _pumpPending(
      tester,
      submitConfirmationText: '   ',
      actions: {'submit_request': const ActionPresentation()},
    );

    expect(find.text(description), findsOneWidget);
  });

  testWidgets('blank presentation text with a tool default shows the default', (
    tester,
  ) async {
    await _pumpPending(
      tester,
      submitConfirmationText: 'Send it now.',
      actions: {
        'submit_request': ActionPresentation(
          confirmationText: (context) => '   ',
        ),
      },
    );

    expect(find.text('Send it now.'), findsOneWidget);
    expect(find.text(description), findsNothing);
  });

  testWidgets('a throwing presentation falls through and controls still work', (
    tester,
  ) async {
    for (final withDefault in [false, true]) {
      final chat = await _pumpPending(
        tester,
        responses: [_submit(), _reply('Done')],
        submitConfirmationText: withDefault ? 'Send it now.' : null,
        actions: {
          'submit_request': ActionPresentation(
            confirmationText: (context) => throw StateError('no text'),
          ),
        },
      );

      expect(tester.takeException(), isNull);
      expect(
        find.text(withDefault ? 'Send it now.' : description),
        findsOneWidget,
      );

      await tester.tap(button(strings.acceptLabel));
      await untilPhase(chat.controller!, ChatPhase.idle);
      await tester.pump();
      expect(chat.submitExecutions, hasLength(1));
    }
  });

  testWidgets('text with surrounding spaces is displayed unmodified', (
    tester,
  ) async {
    await _pumpPending(
      tester,
      actions: {
        'submit_request': ActionPresentation(
          confirmationText: (context) => '  Place your order.  ',
        ),
      },
    );

    expect(find.text('  Place your order.  '), findsOneWidget);
    expect(find.text('Place your order.'), findsNothing);
  });
}

Future<ChatFixture> _pumpPending(
  WidgetTester tester, {
  required Map<String, ActionPresentation> actions,
  String? submitConfirmationText,
  List<ScriptedStreamResponse>? responses,
}) async {
  final chat = await pumpChat(
    tester,
    fixture: ChatFixture(
      responses: responses ?? [_submit()],
      submitConfirmationText: submitConfirmationText,
    ),
    actions: actions,
  );
  addTearDown(chat.controller!.dispose);
  await typeAndSend(tester, 'Submit');
  await untilPhase(chat.controller!, ChatPhase.awaitingConfirmation);
  await tester.pump();
  return chat;
}

ScriptedStreamResponse _reply(String text) {
  return ScriptedStreamResponse(
    chunks: [text],
    response: ModelResponse(content: text, finishReason: 'stop'),
  );
}

ScriptedStreamResponse _submit({
  String itemId = 'abc123',
  String note = 'hello',
}) {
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

Finder button(String label) => find.widgetWithText(TextButton, label);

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
