import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';

void main() {
  final strings = ShikKitStrings.en;

  QuickReply lookup({
    Object? label,
    bool Function()? isAvailable,
    String id = 'lookup',
  }) {
    return QuickReply(
      id: id,
      label: label ?? 'Look up',
      actionName: 'lookup_status',
      arguments: const {'id': '42'},
      isAvailable: isAvailable,
    );
  }

  const submit = QuickReply(
    id: 'submit',
    label: 'Submit item',
    actionName: 'submit_request',
    arguments: {'id': 'abc123', 'note': 'hello'},
    icon: Icons.send,
  );

  testWidgets('chips render above the composer and a tap runs once', (
    tester,
  ) async {
    final chat = await pumpChat(tester, quickReplies: [lookup(), submit]);
    addTearDown(chat.controller!.dispose);
    await untilPhase(chat.controller!, ChatPhase.idle);

    expect(find.text('Look up'), findsOneWidget);
    expect(find.text('Submit item'), findsOneWidget);
    expect(find.byIcon(Icons.send), findsOneWidget);
    expect(find.byType(ActionChip), findsNWidgets(2));
    expect(
      tester.getBottomLeft(find.text('Look up')).dy,
      lessThan(tester.getTopLeft(find.byType(TextField)).dy),
    );
    expect(find.bySemanticsLabel(strings.quickRepliesHeading), findsOneWidget);

    await tester.tap(find.widgetWithText(ActionChip, 'Look up'));
    await untilPhase(chat.controller!, ChatPhase.idle);
    await tester.pump();

    expect(chat.provider.requests, isEmpty);
    expect(chat.controller!.entries.whereType<ActionEntry>(), hasLength(1));
  });

  testWidgets('builder labels are shown and an empty list hides the row', (
    tester,
  ) async {
    final chat = await pumpChat(
      tester,
      quickReplies: [
        lookup(
          label: (context) => ShikKitLocalizations.of(context).acceptLabel,
        ),
      ],
    );
    addTearDown(chat.controller!.dispose);

    expect(find.text(strings.acceptLabel), findsOneWidget);
    expect(find.text('Look up'), findsNothing);

    await _pumpReplies(tester, chat.controller!, const []);
    expect(find.byType(ActionChip), findsNothing);
    expect(find.bySemanticsLabel(strings.quickRepliesHeading), findsNothing);
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets('rebuilding the list replaces the chips', (tester) async {
    final chat = await pumpChat(tester, quickReplies: [lookup(id: 'one')]);
    addTearDown(chat.controller!.dispose);
    expect(find.text('Look up'), findsOneWidget);
    expect(find.text('Other'), findsNothing);

    await _pumpReplies(tester, chat.controller!, [
      lookup(id: 'two', label: 'Other'),
    ]);

    expect(find.text('Look up'), findsNothing);
    expect(find.text('Other'), findsOneWidget);
    expect(find.byType(ActionChip), findsOneWidget);
  });

  testWidgets('chips are disabled while a run is in progress', (tester) async {
    final chat = await pumpChat(tester, quickReplies: [lookup(), submit]);
    addTearDown(chat.controller!.dispose);
    await untilPhase(chat.controller!, ChatPhase.idle);

    final enabledColor = _labelColor(tester, 'Look up');
    await tester.tap(find.widgetWithText(ActionChip, 'Submit item'));
    await untilPhase(chat.controller!, ChatPhase.awaitingConfirmation);
    await tester.pump();

    expect(_chip(tester, 'Look up').onPressed, isNull);
    expect(_chip(tester, 'Submit item').onPressed, isNull);
    expect(_labelColor(tester, 'Look up'), isNot(enabledColor));

    await tester.tap(find.widgetWithText(ActionChip, 'Look up'));
    await tester.pump();
    expect(chat.controller!.entries.whereType<ActionEntry>(), isEmpty);
    expect(chat.submitExecutions, isEmpty);
  });

  testWidgets('a chip is disabled when isAvailable returns false', (
    tester,
  ) async {
    final chat = await pumpChat(
      tester,
      quickReplies: [
        lookup(),
        lookup(id: 'later', label: 'Later', isAvailable: () => false),
      ],
    );
    addTearDown(chat.controller!.dispose);
    await untilPhase(chat.controller!, ChatPhase.idle);
    await tester.pump();

    expect(_chip(tester, 'Look up').onPressed, isNotNull);
    expect(_chip(tester, 'Later').onPressed, isNull);
    expect(_labelColor(tester, 'Later'), isNot(_labelColor(tester, 'Look up')));

    await tester.tap(find.widgetWithText(ActionChip, 'Later'));
    await tester.pump();
    expect(chat.controller!.entries.whereType<ActionEntry>(), isEmpty);
  });

  testWidgets('the row scrolls horizontally and RTL starts at the end side', (
    tester,
  ) async {
    final replies = [
      for (var i = 0; i < 12; i++)
        lookup(id: 'chip-$i', label: 'Chip $i label text'),
    ];
    final ltr = await pumpChat(tester, quickReplies: replies);
    addTearDown(ltr.controller!.dispose);

    final ltrScroll = _horizontalScrollable(tester);
    expect(ltrScroll.axisDirection, AxisDirection.right);
    expect(tester.getTopLeft(find.text('Chip 0 label text')).dx, lessThan(80));

    final rtl = await pumpChat(
      tester,
      textDirection: TextDirection.rtl,
      quickReplies: replies,
    );
    addTearDown(rtl.controller!.dispose);

    final rtlScroll = _horizontalScrollable(tester);
    expect(rtlScroll.axisDirection, AxisDirection.left);
    final viewRight = tester.getTopRight(find.byType(AgentChatView)).dx;
    expect(
      tester.getTopRight(find.text('Chip 0 label text')).dx,
      greaterThan(viewRight - 80),
    );
  });

  testWidgets('AgentChatScreen places the same chips above the composer', (
    tester,
  ) async {
    final fixture = ChatFixture();
    final controller = AgentChatController(conversation: fixture.conversation);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: AgentChatScreen(controller: controller, quickReplies: [lookup()]),
      ),
    );
    await untilPhase(controller, ChatPhase.idle);

    expect(find.text('Look up'), findsOneWidget);
    expect(
      tester.getBottomLeft(find.text('Look up')).dy,
      lessThan(tester.getTopLeft(find.byType(TextField)).dy),
    );
  });
}

ActionChip _chip(WidgetTester tester, String label) {
  return tester.widget<ActionChip>(find.widgetWithText(ActionChip, label));
}

Color _labelColor(WidgetTester tester, String label) {
  return tester.widget<Text>(find.text(label)).style!.color!;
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

Future<void> _pumpReplies(
  WidgetTester tester,
  AgentChatController controller,
  List<QuickReply> replies,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: AgentChatView(controller: controller, quickReplies: replies),
    ),
  );
}

Future<void> untilPhase(AgentChatController controller, ChatPhase phase) async {
  for (var i = 0; i < 40 && controller.phase != phase; i++) {
    await testerPump();
  }
  expect(controller.phase, phase);
}

Future<void> testerPump() async {
  final binding = WidgetsBinding.instance;
  if (binding is TestWidgetsFlutterBinding && binding.inTest) {
    await binding.pump(Duration.zero);
    return;
  }
  await Future<void>.delayed(Duration.zero);
}
