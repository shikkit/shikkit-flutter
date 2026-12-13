import 'dart:io';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';

const _userText = 'Hello from you';
const _assistantText = 'Ready now';

void main() {
  final strings = ShikKitStrings.en;

  testWidgets(
    'user and assistant bubbles mirror and the send control switches ends',
    (tester) async {
      final ltr = await _settled(tester, TextDirection.ltr);
      final rtl = await _settled(tester, TextDirection.rtl);

      expect(ltr.user, greaterThan(ltr.assistant));
      expect(rtl.user, lessThan(rtl.assistant));
      expect(ltr.user - rtl.user, greaterThan(100));
      expect(rtl.assistant - ltr.assistant, greaterThan(100));
      expect(ltr.send, greaterThan(ltr.field));
      expect(rtl.send, lessThan(rtl.field));
      expect(ltr.send - rtl.send, greaterThan(100));

      await _settled(tester, TextDirection.ltr);
      _expectSendArrowMirrors(tester, TextDirection.ltr);
      await _settled(tester, TextDirection.rtl);
      _expectSendArrowMirrors(tester, TextDirection.rtl);
    },
  );

  testWidgets('quick-reply chips start from the end side', (tester) async {
    final replies = [
      for (var i = 0; i < 12; i++)
        QuickReply(
          id: 'chip-$i',
          label: 'Chip $i label text',
          actionName: 'lookup_status',
          arguments: const {'id': '42'},
        ),
    ];

    await pumpChat(tester, quickReplies: replies);
    final ltrScroll = _horizontalScrollable(tester);
    expect(ltrScroll.axisDirection, AxisDirection.right);
    expect(tester.getTopLeft(find.text('Chip 0 label text')).dx, lessThan(80));

    await pumpChat(
      tester,
      textDirection: TextDirection.rtl,
      quickReplies: replies,
    );
    final rtlScroll = _horizontalScrollable(tester);
    expect(rtlScroll.axisDirection, AxisDirection.left);
    final viewRight = tester.getTopRight(find.byType(AgentChatView)).dx;
    expect(
      tester.getTopRight(find.text('Chip 0 label text')).dx,
      greaterThan(viewRight - 80),
    );

    _expectSendArrowMirrors(tester, TextDirection.rtl);
  });

  testWidgets('confirmation accept and reject buttons swap sides', (
    tester,
  ) async {
    final ltr = await _confirmation(tester, TextDirection.ltr);
    final rtl = await _confirmation(tester, TextDirection.rtl);

    expect(ltr.accept, lessThan(ltr.reject));
    expect(rtl.accept, greaterThan(rtl.reject));
    expect(ltr.reject - ltr.accept, greaterThan(20));
    expect(rtl.accept - rtl.reject, greaterThan(20));

    await _settled(tester, TextDirection.rtl);
    _expectSendArrowMirrors(tester, TextDirection.rtl);
  });

  testWidgets(
    'the send arrow icon mirrors and the jump to latest icon does not',
    (tester) async {
      final history = List.generate(
        40,
        (index) => 'history line $index',
      ).join('\n');
      for (final direction in [TextDirection.ltr, TextDirection.rtl]) {
        final chat = await pumpChat(
          tester,
          textDirection: direction,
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

        _expectSendArrowMirrors(tester, direction);

        await tester.drag(find.byType(ListView), const Offset(0, 600));
        await tester.pump();
        expect(find.text(strings.jumpToLatestLabel), findsOneWidget);
        _expectJumpIconStaysUpright(tester);
      }
    },
  );

  testWidgets('nothing is clipped or overlapping at 200% text scale', (
    tester,
  ) async {
    for (final direction in [TextDirection.ltr, TextDirection.rtl]) {
      final chat = await pumpChat(
        tester,
        textDirection: direction,
        textScale: 2,
        quickReplies: const [
          QuickReply(
            id: 'lookup',
            label: 'Look up a long chip label',
            actionName: 'lookup_status',
            arguments: {'id': '42'},
          ),
        ],
        fixture: ChatFixture(
          responses: const [
            ScriptedStreamResponse(
              chunks: [
                'A long reply that wraps across several lines at large text.',
              ],
              response: ModelResponse(
                content:
                    'A long reply that wraps across several lines at large text.',
                finishReason: 'stop',
              ),
            ),
          ],
        ),
      );
      addTearDown(chat.controller!.dispose);
      await typeAndSend(
        tester,
        'Please answer with a sentence that has to wrap on a narrow phone.',
      );
      await untilPhase(chat.controller!, ChatPhase.idle);
      await tester.pump();

      expect(tester.takeException(), isNull);
      final view = tester.getRect(find.byType(AgentChatView));
      final user = tester.getRect(
        find.text(
          'Please answer with a sentence that has to wrap on a narrow phone.',
        ),
      );
      final assistant = tester.getRect(
        find.text(
          'A long reply that wraps across several lines at large text.',
        ),
      );
      expect(user.overlaps(assistant), isFalse);
      expect(user.left, greaterThanOrEqualTo(view.left - 1));
      expect(user.right, lessThanOrEqualTo(view.right + 1));
      expect(assistant.left, greaterThanOrEqualTo(view.left - 1));
      expect(assistant.right, lessThanOrEqualTo(view.right + 1));
      _expectSendArrowMirrors(tester, direction);

      final pending = await pumpChat(
        tester,
        textDirection: direction,
        textScale: 2,
        fixture: ChatFixture(responses: [_submit(note: 'n' * 40)]),
      );
      addTearDown(pending.controller!.dispose);
      await typeAndSend(tester, 'Submit the item for review');
      await untilPhase(pending.controller!, ChatPhase.awaitingConfirmation);
      await tester.pump();

      expect(tester.takeException(), isNull);
      final accept = tester.getRect(
        find.widgetWithText(TextButton, strings.acceptLabel),
      );
      final reject = tester.getRect(
        find.widgetWithText(TextButton, strings.rejectLabel),
      );
      expect(accept.overlaps(reject), isFalse);
      expect(accept.height, greaterThanOrEqualTo(48));
      expect(reject.height, greaterThanOrEqualTo(48));
    }
  });

  test('view sources avoid physical left and right geometry', () {
    final directory = _viewDirectory();
    const patterns = <String>[
      'EdgeInsets.only(left',
      'EdgeInsets.only(right',
      'Alignment.centerLeft',
      'Alignment.centerRight',
      'TextAlign.left',
      'TextAlign.right',
      'Positioned(left',
      'Positioned(right',
    ];
    final hits = <String>[];
    for (final entity in directory.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final text = entity.readAsStringSync();
      for (final pattern in patterns) {
        if (text.contains(pattern)) {
          hits.add('${entity.path}: $pattern');
        }
      }
    }
    expect(hits, isEmpty);
  });
}

Future<({double user, double assistant, double send, double field})> _settled(
  WidgetTester tester,
  TextDirection direction,
) async {
  final chat = await pumpChat(
    tester,
    textDirection: direction,
    fixture: ChatFixture(
      responses: const [
        ScriptedStreamResponse(
          chunks: [_assistantText],
          response: ModelResponse(
            content: _assistantText,
            finishReason: 'stop',
          ),
        ),
      ],
    ),
  );
  addTearDown(chat.controller!.dispose);
  await typeAndSend(tester, _userText);
  await untilPhase(chat.controller!, ChatPhase.idle);
  await tester.pump();
  return (
    user: tester.getCenter(find.text(_userText)).dx,
    assistant: tester.getCenter(find.text(_assistantText)).dx,
    send: tester
        .getCenter(find.bySemanticsLabel(ShikKitStrings.en.sendLabel))
        .dx,
    field: tester.getCenter(find.byType(TextField)).dx,
  );
}

Future<({double accept, double reject})> _confirmation(
  WidgetTester tester,
  TextDirection direction,
) async {
  final chat = await pumpChat(
    tester,
    textDirection: direction,
    fixture: ChatFixture(responses: [_submit()]),
  );
  addTearDown(chat.controller!.dispose);
  await typeAndSend(tester, 'Submit');
  await untilPhase(chat.controller!, ChatPhase.awaitingConfirmation);
  await tester.pump();
  final strings = ShikKitStrings.en;
  return (
    accept: tester
        .getCenter(find.widgetWithText(TextButton, strings.acceptLabel))
        .dx,
    reject: tester
        .getCenter(find.widgetWithText(TextButton, strings.rejectLabel))
        .dx,
  );
}

void _expectSendArrowMirrors(WidgetTester tester, TextDirection direction) {
  final button = find.bySemanticsLabel(ShikKitStrings.en.sendLabel);
  final icon = find.descendant(of: button, matching: find.byType(Icon));
  expect(icon, findsOneWidget);
  expect(tester.widget<Icon>(icon).icon!.matchTextDirection, isTrue);
  final flipped = find.descendant(
    of: icon,
    matching: find.byWidgetPredicate(
      (widget) => widget is Transform && widget.transform.entry(0, 0) < 0,
    ),
  );
  expect(
    flipped,
    direction == TextDirection.rtl ? findsOneWidget : findsNothing,
  );
}

void _expectJumpIconStaysUpright(WidgetTester tester) {
  final button = find.bySemanticsLabel(ShikKitStrings.en.jumpToLatestLabel);
  final icon = find.descendant(of: button, matching: find.byType(Icon));
  expect(icon, findsOneWidget);
  expect(tester.widget<Icon>(icon).icon!.matchTextDirection, isFalse);
  final flipped = find.descendant(
    of: icon,
    matching: find.byWidgetPredicate(
      (widget) => widget is Transform && widget.transform.entry(0, 0) < 0,
    ),
  );
  expect(flipped, findsNothing);
}

Scrollable _horizontalScrollable(WidgetTester tester) {
  final finder = find.byWidgetPredicate(
    (widget) =>
        widget is Scrollable &&
        widget.axisDirection != AxisDirection.down &&
        widget.axisDirection != AxisDirection.up,
  );
  return tester.widget<Scrollable>(finder);
}

Directory _viewDirectory() {
  const candidates = ['lib/src/view', 'packages/shikkit_ui/lib/src/view'];
  for (final path in candidates) {
    final directory = Directory(path);
    if (directory.existsSync()) return directory;
  }
  fail('Could not find lib/src/view from ${Directory.current.path}');
}

ScriptedStreamResponse _submit({String note = 'hello'}) {
  return ScriptedStreamResponse(
    response: ModelResponse(
      toolCalls: [
        ToolCall(
          id: 'call-1',
          name: 'submit_request',
          argumentsJson: '{"id":"abc123","note":"$note"}',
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
