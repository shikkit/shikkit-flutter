import 'dart:convert';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';

void main() {
  final strings = ShikKitStrings.en;
  const description = 'Submit a request for one item.';
  const keptDetail = 'host-detail';

  test(
    'confirmationDetail takes ConfirmationDetailContext and no decision handle',
    () {
      const detail = ConfirmationDetailContext(
        actionName: 'submit_request',
        arguments: {'id': 'abc123', 'note': 'hello'},
      );
      expect(detail.actionName, 'submit_request');
      expect(detail.arguments, {'id': 'abc123', 'note': 'hello'});

      // Compile-time shape: the slot is exactly this function type.
      // ConfirmationDecision is not a parameter, so the detail cannot decide.
      const presentation = ActionPresentation(
        confirmationDetail: _detailWithoutDecision,
      );
      final Widget? Function(BuildContext, ConfirmationDetailContext)? slot =
          presentation.confirmationDetail;
      expect(slot, same(_detailWithoutDecision));
    },
  );

  testWidgets('a detail widget replaces only the arguments block', (
    tester,
  ) async {
    ConfirmationDetailContext? seen;
    final chat = await _pumpPending(
      tester,
      actions: {
        'submit_request': ActionPresentation(
          confirmationDetail: (context, detail) {
            seen = detail;
            return const Text(keptDetail);
          },
        ),
      },
    );

    expect(seen, isNotNull);
    expect(seen!.actionName, 'submit_request');
    expect(seen!.arguments, {'id': 'abc123', 'note': 'hello'});
    expect(find.text(keptDetail), findsOneWidget);
    expect(find.text('id: abc123'), findsNothing);
    expect(find.text('note: hello'), findsNothing);
    expect(find.text(strings.argumentsHeading), findsNothing);
    expect(
      find.text(strings.confirmationTitle('Submit request')),
      findsOneWidget,
    );
    expect(find.text(strings.confirmationBody), findsOneWidget);
    expect(find.text(description), findsOneWidget);
    _expectControls(tester, strings);
    final labels = _labels(tester);
    final cardLabel = labels.firstWhere((label) => label.contains(keptDetail));
    expect(cardLabel, contains(strings.confirmationTitle('Submit request')));
    expect(cardLabel, contains(strings.confirmationBody));
    expect(cardLabel, contains(description));
    expect(
      cardLabel.indexOf(keptDetail),
      greaterThan(cardLabel.indexOf(strings.confirmationBody)),
    );
    expect(
      labels.indexOf(cardLabel),
      lessThan(labels.indexOf(strings.acceptLabel)),
    );

    await tester.tap(find.text(keptDetail));
    await tester.pump();
    expect(chat.controller!.phase, ChatPhase.awaitingConfirmation);
    expect(chat.submitExecutions, isEmpty);
  });

  testWidgets('a throwing builder falls back to the arguments block', (
    tester,
  ) async {
    await _pumpPending(
      tester,
      actions: {
        'submit_request': ActionPresentation(
          confirmationDetail: (context, detail) {
            throw StateError('detail failed');
          },
        ),
      },
    );

    expect(tester.takeException(), isNull);
    expect(find.text('id: abc123'), findsOneWidget);
    expect(find.text('note: hello'), findsOneWidget);
    expect(find.text(strings.argumentsHeading), findsOneWidget);
    _expectControls(tester, strings);
  });

  testWidgets('a null detail falls back to the arguments block', (
    tester,
  ) async {
    await _pumpPending(
      tester,
      actions: {
        'submit_request': ActionPresentation(
          confirmationDetail: (context, detail) => null,
        ),
      },
    );

    expect(find.text('id: abc123'), findsOneWidget);
    expect(find.text('note: hello'), findsOneWidget);
    expect(find.text(strings.argumentsHeading), findsOneWidget);
    _expectControls(tester, strings);
  });

  testWidgets('an accepted card keeps the detail it showed while pending', (
    tester,
  ) async {
    await _expectCachedDetail(
      tester,
      strings: strings,
      decide: () async {
        await tester.tap(button(strings.acceptLabel));
      },
      status: strings.statusApproved,
      executions: 1,
    );
  });

  testWidgets('a rejected card keeps the detail it showed while pending', (
    tester,
  ) async {
    await _expectCachedDetail(
      tester,
      strings: strings,
      decide: () async {
        await tester.tap(button(strings.rejectLabel));
      },
      status: strings.statusRejected,
      executions: 0,
    );
  });

  testWidgets('a not-approved card keeps the detail it showed while pending', (
    tester,
  ) async {
    await _expectCachedDetail(
      tester,
      strings: strings,
      decide: () async {
        await tester.tap(find.bySemanticsLabel(strings.stopLabel));
      },
      status: strings.statusNotApproved,
      executions: 0,
    );
  });
}

Future<void> _expectCachedDetail(
  WidgetTester tester, {
  required ShikKitStrings strings,
  required Future<void> Function() decide,
  required String status,
  required int executions,
}) async {
  var calls = 0;
  ActionPresentation presentation({required String marker}) {
    return ActionPresentation(
      confirmationDetail: (context, detail) {
        calls++;
        return Text(marker);
      },
    );
  }

  final chat = await _pumpPending(
    tester,
    responses: [_submit(), _reply('Done')],
    actions: {'submit_request': presentation(marker: 'kept-detail')},
  );
  expect(find.text('kept-detail'), findsOneWidget);
  expect(calls, 1);
  await tester.pump();
  expect(calls, 1);

  await decide();
  await untilPhase(chat.controller!, ChatPhase.idle);
  await tester.pump();

  await pumpChat(
    tester,
    fixture: chat,
    controller: chat.controller,
    actions: {'submit_request': presentation(marker: 'rewritten-detail')},
  );
  await tester.pump();

  expect(find.text('kept-detail'), findsOneWidget);
  expect(find.text('rewritten-detail'), findsNothing);
  expect(find.text(status), findsOneWidget);
  expect(calls, 1);
  _expectControls(tester, strings);
  expect(
    tester.widget<TextButton>(button(strings.acceptLabel)).onPressed,
    isNull,
  );
  expect(
    tester.widget<TextButton>(button(strings.rejectLabel)).onPressed,
    isNull,
  );
  expect(chat.submitExecutions, hasLength(executions));
}

Future<ChatFixture> _pumpPending(
  WidgetTester tester, {
  required Map<String, ActionPresentation> actions,
  List<ScriptedStreamResponse>? responses,
}) async {
  final chat = await pumpChat(
    tester,
    fixture: ChatFixture(responses: responses ?? [_submit()]),
    actions: actions,
  );
  addTearDown(chat.controller!.dispose);
  await typeAndSend(tester, 'Submit');
  await untilPhase(chat.controller!, ChatPhase.awaitingConfirmation);
  await tester.pump();
  return chat;
}

void _expectControls(WidgetTester tester, ShikKitStrings strings) {
  expect(button(strings.acceptLabel), findsOneWidget);
  expect(button(strings.rejectLabel), findsOneWidget);
  final accept = tester.getSize(button(strings.acceptLabel));
  final reject = tester.getSize(button(strings.rejectLabel));
  expect(accept.width, greaterThanOrEqualTo(48));
  expect(accept.height, greaterThanOrEqualTo(48));
  expect(reject.width, greaterThanOrEqualTo(48));
  expect(reject.height, greaterThanOrEqualTo(48));
}

List<String> _labels(WidgetTester tester) {
  return tester.semantics
      .simulatedAccessibilityTraversal()
      .map((node) => node.getSemanticsData().label)
      .where((label) => label.isNotEmpty)
      .toList();
}

Widget? _detailWithoutDecision(
  BuildContext context,
  ConfirmationDetailContext detail,
) {
  return Text(detail.actionName);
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
