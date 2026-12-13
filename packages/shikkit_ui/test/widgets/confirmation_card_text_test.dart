import 'dart:convert';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';

final strings = ShikKitStrings.en;
const description = 'Submit a request for one item.';

void main() {
  testWidgets('presentation text replaces the description on the card', (
    tester,
  ) async {
    await _pumpPending(
      tester,
      actions: {
        'submit_request': ActionPresentation(
          confirmationText: (context) => buyerText,
        ),
      },
    );

    expect(find.text(buyerText), findsOneWidget);
    expect(find.text(description), findsNothing);
  });

  testWidgets('a tool default is shown when no presentation text is set', (
    tester,
  ) async {
    await _pumpPending(
      tester,
      submitConfirmationText: 'Send it now.',
      actions: {'submit_request': const ActionPresentation()},
    );

    expect(find.text('Send it now.'), findsOneWidget);
    expect(find.text(description), findsNothing);
  });

  testWidgets('presentation text wins over the tool default', (tester) async {
    await _pumpPending(
      tester,
      submitConfirmationText: 'Send it now.',
      actions: {
        'submit_request': ActionPresentation(
          confirmationText: (context) => buyerText,
        ),
      },
    );

    expect(find.text(buyerText), findsOneWidget);
    expect(find.text('Send it now.'), findsNothing);
  });

  testWidgets(
    'the line is stable through every status, and the card is intact',
    (tester) async {
      for (final (decide, status, executions) in [
        (Decision.accept, strings.statusApproved, 1),
        (Decision.reject, strings.statusRejected, 0),
        (Decision.notApproved, strings.statusNotApproved, 0),
      ]) {
        await _expectLineAfterDecision(
          tester,
          decide: decide,
          status: status,
          executions: executions,
        );
      }
    },
  );

  testWidgets('a model-style description never leaks onto the card', (
    tester,
  ) async {
    const modelStyle =
        'Unless acknowledge_changes=true, a fresh check runs first. '
        'Never claim the order was submitted unless status=submitted.';
    await _pumpPending(
      tester,
      submitDescription: modelStyle,
      actions: {
        'submit_request': ActionPresentation(
          confirmationText: (context) => buyerText,
        ),
      },
    );

    expect(find.text(buyerText), findsOneWidget);
    expect(find.text(modelStyle), findsNothing);
    expect(find.textContaining('acknowledge_changes'), findsNothing);
    expect(find.textContaining('status=submitted'), findsNothing);
  });
}

const buyerText = 'Place your order.';

enum Decision { accept, reject, notApproved }

Future<void> _expectLineAfterDecision(
  WidgetTester tester, {
  required Decision decide,
  required String status,
  required int executions,
}) async {
  final chat = await _pumpPending(
    tester,
    responses: [_submit(), _reply('Done')],
    actions: {
      'submit_request': ActionPresentation(
        confirmationText: (context) => buyerText,
      ),
    },
  );
  expect(find.text(buyerText), findsOneWidget);

  switch (decide) {
    case Decision.accept:
      await tester.tap(button(strings.acceptLabel));
    case Decision.reject:
      await tester.tap(button(strings.rejectLabel));
    case Decision.notApproved:
      await tester.tap(find.bySemanticsLabel(strings.stopLabel));
  }
  await untilPhase(chat.controller!, ChatPhase.idle);
  await tester.pump();

  expect(find.text(buyerText), findsOneWidget);
  expect(find.text(description), findsNothing);
  expect(find.text(status), findsOneWidget);
  expect(
    find.text(strings.confirmationTitle('Submit request')),
    findsOneWidget,
  );
  expect(find.text(strings.confirmationBody), findsOneWidget);
  expect(find.text(strings.argumentsHeading), findsOneWidget);
  _expectControls(tester, strings);
  expect(chat.submitExecutions, hasLength(executions));
}

void _expectControls(WidgetTester tester, ShikKitStrings strings) {
  expect(button(strings.acceptLabel), findsOneWidget);
  expect(button(strings.rejectLabel), findsOneWidget);
}

Future<ChatFixture> _pumpPending(
  WidgetTester tester, {
  required Map<String, ActionPresentation> actions,
  List<ScriptedStreamResponse>? responses,
  String? submitConfirmationText,
  String? submitDescription,
}) async {
  final chat = await pumpChat(
    tester,
    fixture: ChatFixture(
      responses: responses ?? [_submit()],
      submitConfirmationText: submitConfirmationText,
      submitDescription: submitDescription,
    ),
    actions: actions,
  );
  addTearDown(chat.controller!.dispose);
  await typeAndSend(tester, 'Submit');
  await untilPhase(chat.controller!, ChatPhase.awaitingConfirmation);
  await tester.pump();
  return chat;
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

ScriptedStreamResponse _reply(String text) {
  return ScriptedStreamResponse(
    chunks: [text],
    response: ModelResponse(content: text, finishReason: 'stop'),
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
