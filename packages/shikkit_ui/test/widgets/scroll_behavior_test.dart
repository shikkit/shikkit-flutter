import 'dart:async';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// The refresh entry point is hidden from the package export on purpose.
// ignore: implementation_imports
import 'package:shikkit_ui/src/controller/agent_chat_controller.dart'
    as controller_src;

import '../support/chat_harness.dart';
import '../support/fake_conversation_store.dart';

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

  testWidgets(
    'a send while scrolled up shows the message and follows the reply',
    (tester) async {
      final gate = Completer<void>();
      final fixture = await _seededWith(
        tester,
        extra: [
          ScriptedStreamResponse(
            chunks: const ['Fresh ', 'reply'],
            gates: [null, gate],
            response: const ModelResponse(
              content: 'Fresh reply',
              finishReason: 'stop',
            ),
          ),
        ],
      );
      addTearDown(fixture.controller!.dispose);

      await _scrollUp(tester);
      expect(find.text(strings.jumpToLatestLabel), findsOneWidget);

      await typeAndSend(tester, 'New question');
      await untilPhase(fixture.controller!, ChatPhase.responding);
      await tester.pump();
      expect(
        bottomIsVisible(tester, find.textContaining('New question')),
        isTrue,
      );
      expect(find.text(strings.jumpToLatestLabel), findsNothing);

      gate.complete();
      await untilPhase(fixture.controller!, ChatPhase.idle);
      await tester.pump();
      expect(
        bottomIsVisible(tester, find.textContaining('Fresh reply')),
        isTrue,
      );
      expect(find.text(strings.jumpToLatestLabel), findsNothing);
    },
  );

  testWidgets('a quick reply tapped while scrolled up jumps to its result', (
    tester,
  ) async {
    final fixture = await _seededWith(
      tester,
      quickReplies: const [
        QuickReply(
          id: 'lookup-42',
          label: 'Look up',
          actionName: 'lookup_status',
          arguments: {'id': '42'},
        ),
      ],
    );
    addTearDown(fixture.controller!.dispose);

    await _scrollUp(tester);
    expect(find.text(strings.jumpToLatestLabel), findsOneWidget);

    await tester.tap(find.widgetWithText(ActionChip, 'Look up'));
    for (
      var i = 0;
      fixture.controller!.entries.whereType<ActionEntry>().isEmpty && i < 40;
      i++
    ) {
      await tester.pump();
    }
    await untilPhase(fixture.controller!, ChatPhase.idle);
    await tester.pump();

    expect(
      bottomIsVisible(tester, find.text(strings.actionDone('Lookup status'))),
      isTrue,
    );
    expect(find.text(strings.jumpToLatestLabel), findsNothing);
  });

  testWidgets('a send while the earlier run is still ending is visible', (
    tester,
  ) async {
    final hold = Completer<void>();
    final history = List.generate(
      40,
      (index) => 'history line $index',
    ).join('\n');
    final fixture = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: [history, '\nlate tail'],
            gates: [null, hold],
            response: ModelResponse(
              content: '$history\nlate tail',
              finishReason: 'stop',
            ),
          ),
          const ScriptedStreamResponse(
            chunks: ['Reply after stop'],
            response: ModelResponse(
              content: 'Reply after stop',
              finishReason: 'stop',
            ),
          ),
        ],
      ),
    );
    addTearDown(fixture.controller!.dispose);

    await typeAndSend(tester, 'first');
    await untilPhase(fixture.controller!, ChatPhase.responding);
    await tester.pump();

    await _scrollUp(tester);
    expect(find.text(strings.jumpToLatestLabel), findsOneWidget);

    fixture.controller!.stop();
    unawaited(fixture.controller!.send('second while stopping'));
    for (
      var i = 0;
      !fixture.controller!.entries.any(
            (entry) =>
                entry is UserMessageEntry &&
                entry.text == 'second while stopping',
          ) &&
          i < 40;
      i++
    ) {
      await tester.pump();
    }
    await tester.pump();

    expect(
      bottomIsVisible(tester, find.textContaining('second while stopping')),
      isTrue,
    );
    expect(find.text(strings.jumpToLatestLabel), findsNothing);

    hold.complete();
    for (
      var i = 0;
      fixture.controller!.phase != ChatPhase.idle && i < 60;
      i++
    ) {
      await tester.pump();
    }
    await tester.pump();
    expect(
      bottomIsVisible(tester, find.textContaining('Reply after stop')),
      isTrue,
    );
    expect(find.text(strings.jumpToLatestLabel), findsNothing);
  });

  testWidgets('a send that is not accepted (signed out) leaves the list', (
    tester,
  ) async {
    final fixture = await _seededWith(tester);
    addTearDown(fixture.controller!.dispose);
    final countBefore = fixture.controller!.entries.length;

    await _scrollUp(tester);
    expect(find.text(strings.jumpToLatestLabel), findsOneWidget);

    fixture.signedIn = false;
    await typeAndSend(tester, 'not accepted');
    for (
      var i = 0;
      fixture.controller!.phase != ChatPhase.signedOut && i < 40;
      i++
    ) {
      await tester.pump();
    }
    await tester.pump();

    expect(fixture.controller!.entries.length, countBefore);
    expect(find.text(strings.jumpToLatestLabel), findsOneWidget);
  });

  testWidgets('scrolling up during a reply still holds', (tester) async {
    final gate = Completer<void>();
    final long = List.generate(
      30,
      (index) => 'line $index ${List.filled(15, 'word').join(' ')}',
    ).join('\n');
    final fixture = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: [long, ' more words'],
            gates: [null, gate],
            response: ModelResponse(
              content: '$long more words',
              finishReason: 'stop',
            ),
          ),
        ],
      ),
    );
    addTearDown(fixture.controller!.dispose);

    await typeAndSend(tester, 'Tell me');
    await untilPhase(fixture.controller!, ChatPhase.responding);
    await tester.pump();

    await _scrollUp(tester);
    expect(find.text(strings.jumpToLatestLabel), findsOneWidget);

    gate.complete();
    await untilPhase(fixture.controller!, ChatPhase.idle);
    await tester.pump();
    expect(find.text(strings.jumpToLatestLabel), findsOneWidget);
    expect(bottomIsVisible(tester, find.textContaining('more words')), isFalse);
  });

  testWidgets('Retry does not move a scrolled-up list', (tester) async {
    final fixture = await _seededWith(
      tester,
      extra: [
        const ScriptedStreamResponse(
          chunks: ['Broken partial'],
          response: ModelResponse(
            content: 'Broken partial',
            finishReason: 'stop',
          ),
          failure: ProviderFailure(ProviderFailureKind.unavailable),
        ),
        const ScriptedStreamResponse(
          chunks: ['Recovered reply'],
          response: ModelResponse(
            content: 'Recovered reply',
            finishReason: 'stop',
          ),
        ),
      ],
    );
    addTearDown(fixture.controller!.dispose);

    await typeAndSend(tester, 'Will fail');
    await untilPhase(fixture.controller!, ChatPhase.error);
    await tester.pump();

    await _scrollUp(tester);
    expect(find.text(strings.jumpToLatestLabel), findsOneWidget);

    await tester.tap(
      find.bySemanticsLabel(strings.errorRetryLabel),
      warnIfMissed: false,
    );
    await tester.pump();
    for (
      var i = 0;
      fixture.controller!.phase != ChatPhase.idle && i < 60;
      i++
    ) {
      await tester.pump();
    }
    await tester.pump();

    expect(fixture.controller!.phase, ChatPhase.idle);
    expect(find.text(strings.jumpToLatestLabel), findsOneWidget);
    expect(
      bottomIsVisible(tester, find.textContaining('Recovered reply')),
      isFalse,
    );
  });

  testWidgets('past-row Refresh does not move a scrolled-up list', (
    tester,
  ) async {
    final controller = await _pumpRestoredLong(tester, withAction: true);
    addTearDown(controller.dispose);

    await _scrollUp(tester);
    expect(find.text(strings.jumpToLatestLabel), findsOneWidget);

    final old = controller.entries.whereType<ActionEntry>().single;
    controller_src.chatRefreshPastAction(controller, old);
    for (
      var i = 0;
      controller.entries.whereType<ActionEntry>().length < 2 && i < 60;
      i++
    ) {
      await tester.pump();
    }
    await tester.pump();

    expect(controller.entries.whereType<ActionEntry>().length, 2);
    expect(find.text(strings.jumpToLatestLabel), findsOneWidget);
  });

  testWidgets('restoring a long chat leaves the list where it is', (
    tester,
  ) async {
    final controller = await _pumpRestoredLong(tester);
    addTearDown(controller.dispose);

    await _scrollUp(tester);
    expect(find.text(strings.jumpToLatestLabel), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(strings.jumpToLatestLabel), findsOneWidget);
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
  final viewport = tester.getRect(_verticalList());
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

Future<ChatFixture> _seededWith(
  WidgetTester tester, {
  List<ScriptedStreamResponse> extra = const [],
  List<QuickReply> quickReplies = const [],
}) async {
  final fixture = ChatFixture(
    responses: [
      for (var i = 0; i < 10; i++)
        ScriptedStreamResponse(
          chunks: ['reply $i ${List.filled(18, 'word').join(' ')}'],
          response: ModelResponse(
            content: 'reply $i ${List.filled(18, 'word').join(' ')}',
            finishReason: 'stop',
          ),
        ),
      ...extra,
    ],
  );
  await pumpChat(tester, fixture: fixture, quickReplies: quickReplies);
  for (var i = 0; i < 10; i++) {
    await fixture.controller!.send('question $i');
  }
  await tester.pump();
  return fixture;
}

Finder _verticalList() {
  return find.byWidgetPredicate(
    (widget) => widget is ListView && widget.scrollDirection == Axis.vertical,
  );
}

Future<void> _scrollUp(WidgetTester tester) async {
  await tester.drag(_verticalList(), const Offset(0, 600));
  await tester.pump();
}

Future<AgentChatController> _pumpRestoredLong(
  WidgetTester tester, {
  bool withAction = false,
}) async {
  final now = DateTime.now().toUtc();
  String iso(DateTime time) => time.toIso8601String();
  final rows = <Map<String, Object?>>[
    for (var i = 0; i < 12; i++) ...[
      {
        'kind': 'user',
        'text': 'old question $i ${List.filled(18, 'word').join(' ')}',
        'at': iso(now.subtract(const Duration(minutes: 5))),
      },
      {
        'kind': 'assistant',
        'text': 'old reply $i ${List.filled(18, 'word').join(' ')}',
        'at': iso(now.subtract(const Duration(minutes: 5))),
      },
    ],
    if (withAction)
      {
        'kind': 'action',
        'name': 'lookup_status',
        'label': 'Look up',
        'arguments': {'id': 'a'},
        'status': 'succeeded',
        'at': iso(now),
      },
  ];
  final store = FakeConversationStore(
    initial: {
      'u1': StoredConversation(savedAt: now, lastActivityAt: now, rows: rows),
    },
  );
  final fixture = ChatFixture();
  final controller = AgentChatController(
    conversation: fixture.conversation,
    persistence: ChatPersistence(
      store: store,
      key: 'u1',
      mode: ConversationRestore.show,
    ),
  );
  await pumpChat(tester, fixture: fixture, controller: controller);
  for (var i = 0; i < 40 && controller.entries.isEmpty; i++) {
    await tester.pump();
  }
  await tester.pump();
  return controller;
}

Future<void> untilPhase(AgentChatController controller, ChatPhase phase) async {
  for (var i = 0; i < 30 && controller.phase != phase; i++) {
    await (WidgetsBinding.instance as TestWidgetsFlutterBinding).pump(
      Duration.zero,
    );
  }
  expect(controller.phase, phase);
}
