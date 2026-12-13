import 'dart:async';
import 'dart:collection';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/semantics_flags.dart';

void main() {
  final strings = ShikKitStrings.en;

  testWidgets(
    'every interactive control has a semantic label from the strings',
    (tester) async {
      final stopGate = Completer<void>();
      final chatting = await pumpChat(
        tester,
        fixture: ChatFixture(
          responses: [
            ScriptedStreamResponse(
              chunks: ['Hello'],
              gates: [stopGate],
              response: const ModelResponse(
                content: 'Hello',
                finishReason: 'stop',
              ),
            ),
          ],
        ),
        quickReplies: [
          QuickReply(
            id: 'lookup',
            label: strings.showMore,
            actionName: 'lookup_status',
            arguments: const {'id': '1'},
          ),
        ],
      );
      addTearDown(chatting.controller!.dispose);

      expect(labelOf(tester, find.byType(EditableText)), strings.inputHint);
      await tester.enterText(find.byType(TextField), 'Hello');
      await tester.pump();
      expect(
        labelOf(tester, find.bySemanticsLabel(strings.sendLabel)),
        strings.sendLabel,
      );
      expect(
        labelOf(tester, find.bySemanticsLabel(strings.showMore)),
        strings.showMore,
      );
      expect(
        labelOf(tester, find.bySemanticsLabel(strings.quickRepliesHeading)),
        strings.quickRepliesHeading,
      );

      await tester.tap(find.bySemanticsLabel(strings.sendLabel));
      await untilPhase(chatting.controller!, ChatPhase.thinking);
      await tester.pump();
      expect(
        labelOf(tester, find.bySemanticsLabel(strings.stopLabel)),
        strings.stopLabel,
      );
      stopGate.complete();
      await untilPhase(chatting.controller!, ChatPhase.idle);

      final failed = await pumpChat(
        tester,
        fixture: ChatFixture(
          responses: [
            ScriptedStreamResponse(
              chunks: _FailingChunks(),
              response: const ModelResponse(
                content: 'Partial',
                finishReason: 'stop',
              ),
            ),
          ],
        ),
      );
      addTearDown(failed.controller!.dispose);
      await typeAndSend(tester, 'Break');
      await untilPhase(failed.controller!, ChatPhase.error);
      await tester.pump();
      expect(
        labelOf(tester, find.bySemanticsLabel(strings.errorRetryLabel)),
        strings.errorRetryLabel,
      );

      final history = List<String>.generate(
        40,
        (index) => 'history line $index',
      ).join('\n');
      final beforeTail = Completer<void>();
      final beforeDone = Completer<void>();
      final scrolling = await pumpChat(
        tester,
        fixture: ChatFixture(
          responses: [
            ScriptedStreamResponse(
              chunks: [history, '\nfresh tail'],
              gates: [beforeTail, beforeDone],
              response: ModelResponse(
                content: '$history\nfresh tail',
                finishReason: 'stop',
              ),
            ),
          ],
        ),
      );
      addTearDown(scrolling.controller!.dispose);
      await typeAndSend(tester, 'Scroll please');
      await untilPhase(scrolling.controller!, ChatPhase.thinking);
      beforeTail.complete();
      await untilPhase(scrolling.controller!, ChatPhase.responding);
      await tester.pump();
      await tester.drag(find.byType(ListView), const Offset(0, 600));
      await tester.pump();
      expect(
        labelOf(tester, find.bySemanticsLabel(strings.jumpToLatestLabel)),
        strings.jumpToLatestLabel,
      );
      beforeDone.complete();
      await untilPhase(scrolling.controller!, ChatPhase.idle);

      final confirming = await pumpChat(
        tester,
        fixture: ChatFixture(responses: [_submit()]),
      );
      addTearDown(confirming.controller!.dispose);
      await typeAndSend(tester, 'Submit the item');
      await untilPhase(confirming.controller!, ChatPhase.awaitingConfirmation);
      await tester.pump();
      expect(
        labelOf(tester, find.bySemanticsLabel(strings.acceptLabel)),
        strings.acceptLabel,
      );
      expect(
        labelOf(tester, find.bySemanticsLabel(strings.rejectLabel)),
        strings.rejectLabel,
      );
    },
  );

  testWidgets('status changes use a live region', (tester) async {
    final beforeChunk = Completer<void>();
    final beforeDone = Completer<void>();
    final chat = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: ['Hi'],
            gates: [beforeChunk, beforeDone],
            response: const ModelResponse(content: 'Hi', finishReason: 'stop'),
          ),
        ],
      ),
    );
    addTearDown(chat.controller!.dispose);

    await typeAndSend(tester, 'Hello');
    await untilPhase(chat.controller!, ChatPhase.thinking);
    await tester.pump();
    expect(liveRegionOf(tester, find.text(strings.thinking)), isTrue);

    beforeChunk.complete();
    await untilPhase(chat.controller!, ChatPhase.responding);
    await tester.pump();
    expect(liveRegionOf(tester, find.text(strings.responding)), isTrue);

    beforeDone.complete();
    await untilPhase(chat.controller!, ChatPhase.idle);
    await tester.pump();
  });

  testWidgets('accept and reject have different labels and 48 dp targets', (
    tester,
  ) async {
    final chat = await pumpChat(
      tester,
      fixture: ChatFixture(responses: [_submit()]),
    );
    addTearDown(chat.controller!.dispose);
    await typeAndSend(tester, 'Submit the item');
    await untilPhase(chat.controller!, ChatPhase.awaitingConfirmation);
    await tester.pump();

    final accept = tester
        .getSemantics(find.bySemanticsLabel(strings.acceptLabel))
        .getSemanticsData();
    final reject = tester
        .getSemantics(find.bySemanticsLabel(strings.rejectLabel))
        .getSemanticsData();
    expect(accept.label, strings.acceptLabel);
    expect(reject.label, strings.rejectLabel);
    expect(accept.label, isNot(reject.label));

    final acceptSize = tester.getSize(
      find.widgetWithText(TextButton, strings.acceptLabel),
    );
    final rejectSize = tester.getSize(
      find.widgetWithText(TextButton, strings.rejectLabel),
    );
    expect(acceptSize.width, greaterThanOrEqualTo(48));
    expect(acceptSize.height, greaterThanOrEqualTo(48));
    expect(rejectSize.width, greaterThanOrEqualTo(48));
    expect(rejectSize.height, greaterThanOrEqualTo(48));
  });

  testWidgets('resolved confirmation controls are disabled and not tappable', (
    tester,
  ) async {
    final approved = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: [
          _submit(),
          const ScriptedStreamResponse(
            chunks: ['Done'],
            response: ModelResponse(content: 'Done', finishReason: 'stop'),
          ),
        ],
      ),
    );
    addTearDown(approved.controller!.dispose);
    await typeAndSend(tester, 'Submit the item');
    await untilPhase(approved.controller!, ChatPhase.awaitingConfirmation);
    await tester.pump();
    await tester.tap(find.bySemanticsLabel(strings.acceptLabel));
    await tester.pump();

    expect(buttonEnabled(tester, strings.acceptLabel), isFalse);
    expect(buttonEnabled(tester, strings.rejectLabel), isFalse);
    expect(
      tester
          .widget<TextButton>(
            find.widgetWithText(TextButton, strings.acceptLabel),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<TextButton>(
            find.widgetWithText(TextButton, strings.rejectLabel),
          )
          .onPressed,
      isNull,
    );

    final executions = approved.submitExecutions.length;
    await tester.tap(find.bySemanticsLabel(strings.acceptLabel));
    await tester.tap(find.bySemanticsLabel(strings.rejectLabel));
    await tester.pump();
    expect(approved.submitExecutions, hasLength(executions));
    expect(find.text(strings.statusApproved), findsOneWidget);
    await untilPhase(approved.controller!, ChatPhase.idle);

    final rejected = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: [
          _submit(),
          const ScriptedStreamResponse(
            chunks: ['Closed'],
            response: ModelResponse(content: 'Closed', finishReason: 'stop'),
          ),
        ],
      ),
    );
    addTearDown(rejected.controller!.dispose);
    await typeAndSend(tester, 'Submit the item');
    await untilPhase(rejected.controller!, ChatPhase.awaitingConfirmation);
    await tester.pump();
    await tester.tap(find.bySemanticsLabel(strings.rejectLabel));
    await tester.pump();

    expect(buttonEnabled(tester, strings.acceptLabel), isFalse);
    expect(buttonEnabled(tester, strings.rejectLabel), isFalse);
    await tester.tap(find.bySemanticsLabel(strings.acceptLabel));
    await tester.pump();
    expect(rejected.submitExecutions, isEmpty);
    expect(find.text(strings.statusRejected), findsOneWidget);
    await untilPhase(rejected.controller!, ChatPhase.idle);
  });

  testWidgets('text scale 2.0 does not overflow in LTR or RTL', (tester) async {
    await _pumpScaled(tester, textDirection: TextDirection.ltr);
    await _pumpScaled(tester, textDirection: TextDirection.rtl);
  });

  testWidgets('a completed reply is announced once, not once per text delta', (
    tester,
  ) async {
    const direction = TextDirection.ltr;
    final announcements = <Map<Object?, Object?>>[];
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(
      SystemChannels.accessibility,
      (Object? message) async {
        final map = message! as Map<Object?, Object?>;
        if (map['type'] == 'announce') {
          announcements.add(map['data']! as Map<Object?, Object?>);
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<dynamic>(
            SystemChannels.accessibility,
            null,
          );
    });

    final afterFirst = Completer<void>();
    final afterSecond = Completer<void>();
    final beforeDone = Completer<void>();
    const reply = 'Alpha Beta';
    final chat = await pumpChat(
      tester,
      textDirection: direction,
      fixture: ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: ['Alpha ', 'Beta'],
            gates: [afterFirst, afterSecond, beforeDone],
            response: const ModelResponse(content: reply, finishReason: 'stop'),
          ),
          ScriptedStreamResponse(
            chunks: ['One', 'Two'],
            response: const ModelResponse(
              content: 'OneTwo',
              finishReason: 'stop',
            ),
          ),
        ],
      ),
    );
    addTearDown(chat.controller!.dispose);

    await typeAndSend(tester, 'Speak');
    await untilPhase(chat.controller!, ChatPhase.thinking);
    expect(announcements, isEmpty);

    afterFirst.complete();
    await untilPhase(chat.controller!, ChatPhase.responding);
    await tester.pump();
    expect(find.text('Alpha '), findsOneWidget);
    expect(announcements, isEmpty);

    afterSecond.complete();
    await tester.pump();
    expect(find.text(reply), findsOneWidget);
    expect(announcements, isEmpty);

    beforeDone.complete();
    await untilPhase(chat.controller!, ChatPhase.idle);
    await tester.pump();
    expect(announcements, hasLength(1));
    expectPoliteAnnouncement(
      announcements.single,
      message: '${strings.semanticsReplyComplete} $reply',
      textDirection: direction,
    );
    // The finished bubble is not a live region. Status and confirmation
    // surfaces own that flag; this announcement is the reply update.
    expect(liveRegionOf(tester, find.text(reply)), isFalse);

    await typeAndSend(tester, 'Again');
    await untilPhase(chat.controller!, ChatPhase.idle);
    await tester.pump();
    expect(announcements, hasLength(2));
    expectPoliteAnnouncement(
      announcements[0],
      message: '${strings.semanticsReplyComplete} $reply',
      textDirection: direction,
    );
    expectPoliteAnnouncement(
      announcements[1],
      message: '${strings.semanticsReplyComplete} OneTwo',
      textDirection: direction,
    );
  });
}

Future<void> _pumpScaled(
  WidgetTester tester, {
  required TextDirection textDirection,
}) async {
  final strings = ShikKitStrings.en;
  final gate = Completer<void>();
  final longValue = List<String>.filled(12, 'value').join(' ');
  final chat = await pumpChat(
    tester,
    textDirection: textDirection,
    textScale: 2,
    quickReplies: [
      QuickReply(
        id: 'lookup',
        label: strings.showMore,
        actionName: 'lookup_status',
        arguments: const {'id': '1'},
      ),
    ],
    fixture: ChatFixture(
      responses: [
        ScriptedStreamResponse(
          response: ModelResponse(
            toolCalls: [
              ToolCall(
                id: 'call-submit',
                name: 'submit_request',
                argumentsJson: '{"id":"item-7","note":"$longValue"}',
              ),
            ],
            finishReason: 'tool_calls',
          ),
        ),
        ScriptedStreamResponse(
          chunks: ['Short ', 'tail'],
          gates: [gate],
          response: const ModelResponse(
            content: 'Short tail',
            finishReason: 'stop',
          ),
        ),
      ],
    ),
  );
  addTearDown(chat.controller!.dispose);
  await tester.pump();
  expect(tester.takeException(), isNull);

  await typeAndSendLocalized(
    tester,
    'Please review this very long note before continuing',
    strings.sendLabel,
  );
  await untilPhase(chat.controller!, ChatPhase.awaitingConfirmation);
  await tester.pump();
  expect(find.text(strings.waitingForConfirmation), findsOneWidget);
  expect(find.text(strings.acceptLabel), findsOneWidget);
  expect(tester.takeException(), isNull);

  await tester.tap(find.bySemanticsLabel(strings.acceptLabel));
  await tester.pump();
  gate.complete();
  await untilPhase(chat.controller!, ChatPhase.idle);
  await tester.pump();
  expect(tester.takeException(), isNull);
}

ScriptedStreamResponse _submit() {
  return const ScriptedStreamResponse(
    response: ModelResponse(
      toolCalls: [
        ToolCall(
          id: 'call-submit',
          name: 'submit_request',
          argumentsJson: '{"id":"item-7","note":"ready"}',
        ),
      ],
      finishReason: 'tool_calls',
    ),
  );
}

String labelOf(WidgetTester tester, Finder finder) {
  return tester.getSemantics(finder).getSemanticsData().label;
}

bool buttonEnabled(WidgetTester tester, String label) {
  final data = tester
      .getSemantics(find.bySemanticsLabel(label))
      .getSemanticsData();
  return semanticsEnabled(data);
}

/// `AnnounceSemanticsEvent` omits `assertiveness` when it is polite, on both
/// the Flutter 3.32 floor and current stable. A present key must still be
/// the polite index.
void expectPoliteAnnouncement(
  Map<Object?, Object?> data, {
  required String message,
  required TextDirection textDirection,
}) {
  expect(data['message'], message);
  expect(data['textDirection'], textDirection.index);
  expect(data['assertiveness'], anyOf(isNull, Assertiveness.polite.index));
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

Future<void> typeAndSend(WidgetTester tester, String text) {
  return typeAndSendLocalized(tester, text, ShikKitStrings.en.sendLabel);
}

Future<void> typeAndSendLocalized(
  WidgetTester tester,
  String text,
  String sendLabel,
) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
  await tester.tap(find.bySemanticsLabel(sendLabel));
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

class _FailingChunks with ListMixin<String> {
  @override
  int get length => 2;

  @override
  set length(int newLength) => throw UnsupportedError('fixed');

  @override
  String operator [](int index) {
    if (index == 0) return 'Partial';
    throw StateError('provider down');
  }

  @override
  void operator []=(int index, String value) => throw UnsupportedError('fixed');
}
