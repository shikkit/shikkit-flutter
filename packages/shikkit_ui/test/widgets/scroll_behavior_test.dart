import 'dart:async';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';

void main() {
  final strings = ShikKitStrings.en;

  testWidgets('the list follows the bottom until the user scrolls up', (
    tester,
  ) async {
    final beforeFirst = Completer<void>();
    final beforeSecond = Completer<void>();
    final beforeThird = Completer<void>();
    final beforeDone = Completer<void>();
    final history = List.generate(
      40,
      (index) => 'history line $index',
    ).join('\n');
    final chat = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: [history, '\nfresh tail', '\neven newer'],
            gates: [beforeFirst, beforeSecond, beforeThird, beforeDone],
            response: ModelResponse(
              content: '$history\nfresh tail\neven newer',
              finishReason: 'stop',
            ),
          ),
        ],
      ),
    );
    addTearDown(chat.controller!.dispose);

    await typeAndSend(tester, 'Scroll please');
    await untilPhase(chat.controller!, ChatPhase.thinking);
    beforeFirst.complete();
    await untilPhase(chat.controller!, ChatPhase.responding);
    await tester.pump();

    expect(
      bottomIsVisible(tester, find.textContaining('history line 39')),
      isTrue,
    );
    expect(find.text(strings.jumpToLatestLabel), findsNothing);

    await tester.drag(find.byType(ListView), const Offset(0, 600));
    await tester.pump();

    expect(find.text(strings.jumpToLatestLabel), findsOneWidget);
    beforeSecond.complete();
    await tester.pump();

    expect(bottomIsVisible(tester, find.textContaining('fresh tail')), isFalse);
    expect(find.text(strings.jumpToLatestLabel), findsOneWidget);

    await tester.tap(find.text(strings.jumpToLatestLabel));
    await tester.pump();

    expect(bottomIsVisible(tester, find.textContaining('fresh tail')), isTrue);
    expect(find.text(strings.jumpToLatestLabel), findsNothing);

    beforeThird.complete();
    await tester.pump();
    expect(bottomIsVisible(tester, find.textContaining('even newer')), isTrue);
    expect(find.text(strings.jumpToLatestLabel), findsNothing);
    beforeDone.complete();
  });

  testWidgets('the latest content stays reachable when the keyboard opens', (
    tester,
  ) async {
    addTearDown(() async {
      tester.view.resetViewInsets();
      await tester.binding.setSurfaceSize(null);
    });
    final chat = await seededChat(tester);
    addTearDown(chat.controller!.dispose);
    await tester.pump();

    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();

    await revealLatest(tester, 'reply 9');
    expect(bottomIsVisible(tester, find.textContaining('reply 9')), isTrue);
    expect(aboveInset(tester, find.textContaining('reply 9'), 300), isTrue);
    expect(aboveInset(tester, find.byType(TextField), 300), isTrue);
  });

  testWidgets('the latest content stays reachable in a 400 px tall parent', (
    tester,
  ) async {
    addTearDown(() async {
      await tester.binding.setSurfaceSize(null);
    });
    await tester.binding.setSurfaceSize(const Size(800, 400));
    final chat = await seededChat(tester);
    addTearDown(chat.controller!.dispose);
    await tester.pump();

    await revealLatest(tester, 'reply 9');
    expect(bottomIsVisible(tester, find.textContaining('reply 9')), isTrue);
    final viewport = tester.getRect(find.byType(ListView));
    expect(viewport.height, lessThanOrEqualTo(400));
  });
}

Future<ChatFixture> seededChat(WidgetTester tester) {
  return pumpChat(
    tester,
    fixture: ChatFixture(
      responses: [
        for (var i = 0; i < 10; i++)
          ScriptedStreamResponse(
            chunks: ['reply $i ${List.filled(18, 'word').join(' ')}'],
            response: ModelResponse(
              content: 'reply $i ${List.filled(18, 'word').join(' ')}',
              finishReason: 'stop',
            ),
          ),
      ],
    ),
  ).then((chat) async {
    for (var i = 0; i < 10; i++) {
      await chat.controller!.send('question $i');
    }
    return chat;
  });
}

Future<void> revealLatest(WidgetTester tester, String text) async {
  final latest = find.textContaining(text);
  if (latest.evaluate().isNotEmpty && bottomIsVisible(tester, latest)) return;
  final jump = find.text(ShikKitStrings.en.jumpToLatestLabel);
  if (jump.evaluate().isNotEmpty) {
    await tester.tap(jump);
    await tester.pump();
    return;
  }
  await tester.drag(find.byType(ListView), const Offset(0, -1200));
  await tester.pump();
}

bool bottomIsVisible(WidgetTester tester, Finder finder) {
  if (finder.evaluate().isEmpty) return false;
  final text = tester.getRect(finder);
  final viewport = tester.getRect(find.byType(ListView));
  return text.bottom <= viewport.bottom + 1 && text.bottom >= viewport.top;
}

bool aboveInset(WidgetTester tester, Finder finder, double inset) {
  final rect = tester.getRect(finder);
  final dpr = tester.view.devicePixelRatio;
  final screen = tester.view.physicalSize.height / dpr;
  // FakeViewPadding is physical pixels. MediaQuery.viewInsets is logical.
  return rect.bottom <= screen - (inset / dpr) + 1;
}

Future<void> typeAndSend(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
  await tester.tap(
    find.bySemanticsLabel(
      RegExp('^${RegExp.escape(ShikKitStrings.en.sendLabel)}\$'),
    ),
  );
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
