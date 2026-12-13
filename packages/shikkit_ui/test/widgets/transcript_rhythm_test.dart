import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:shikkit_ui/src/view/message_bubble.dart';
import 'package:shikkit_ui/src/view/message_list.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';

/// The transcript's reading rhythm (US2): time-grouped gaps, tail-rule
/// geometry, bubble max width, timestamp captions, and the wide-viewport
/// clamp.
///
/// Geometry tests pump [MessageBubble] directly so crafted `createdAt`
/// values drive the grouping; one end-to-end test drives a real multi-round
/// turn through the controller to prove the list wiring.
void main() {
  final clock0 = DateTime(2026, 1, 1, 10, 0);

  group('time-group computation', () {
    final entries = <ChatEntry>[
      UserMessageEntry(id: 'u1', createdAt: clock0, text: 'one'),
      AssistantMessageEntry(
        id: 'a1',
        createdAt: clock0.add(const Duration(seconds: 5)),
        text: 'two',
        status: AssistantMessageStatus.complete,
      ),
      AssistantMessageEntry(
        id: 'a2',
        createdAt: clock0.add(const Duration(seconds: 10)),
        text: 'three',
        status: AssistantMessageStatus.complete,
      ),
      ActionEntry(
        id: 't1',
        createdAt: clock0.add(const Duration(seconds: 12)),
        toolCallId: 'call-1',
        actionName: 'lookup_status',
        status: ActionEntryStatus.succeeded,
      ),
      AssistantMessageEntry(
        id: 'a3',
        createdAt: clock0.add(const Duration(seconds: 100)),
        text: 'four',
        status: AssistantMessageStatus.complete,
      ),
      UserMessageEntry(
        id: 'u2',
        createdAt: clock0.add(const Duration(seconds: 130)),
        text: 'five',
      ),
      AssistantMessageEntry(
        id: 'a4',
        createdAt: clock0.add(const Duration(seconds: 150)),
        text: 'six',
        status: AssistantMessageStatus.complete,
      ),
    ];
    const theme = AgentChatTheme(gap: 12, tightGap: 2);

    test('same-sender messages within the window continue a group', () {
      // u1 opens the transcript.
      expect(continuesMessageGroup(entries, 0), isFalse);
      // a1 follows the other party — new group.
      expect(continuesMessageGroup(entries, 1), isFalse);
      // a2 is the same sender 5 s later — continues.
      expect(continuesMessageGroup(entries, 2), isTrue);
      // a3 skips the interstitial action row but is 90 s after a2 — the
      // window has closed.
      expect(continuesMessageGroup(entries, 4), isFalse);
      // a4 is 20 s after u2 — cross-role interruption broke the group.
      expect(continuesMessageGroup(entries, 6), isFalse);
    });

    test('the 60 s boundary is inclusive', () {
      final boundary = <ChatEntry>[
        AssistantMessageEntry(
          id: 'b1',
          createdAt: clock0,
          text: 'first',
          status: AssistantMessageStatus.complete,
        ),
        AssistantMessageEntry(
          id: 'b2',
          createdAt: clock0.add(const Duration(seconds: 60)),
          text: 'second',
          status: AssistantMessageStatus.complete,
        ),
        AssistantMessageEntry(
          id: 'b3',
          createdAt: clock0.add(const Duration(seconds: 121)),
          text: 'third',
          status: AssistantMessageStatus.complete,
        ),
      ];
      expect(continuesMessageGroup(boundary, 1), isTrue);
      expect(continuesMessageGroup(boundary, 2), isFalse);
    });

    test('the gap below is tight only between grouped bubbles', () {
      // u1 → a1: group boundary.
      expect(gapBelowMessage(theme, entries, 0), 12);
      // a1 → a2: same group.
      expect(gapBelowMessage(theme, entries, 1), 2);
      // a2 → action row: not a grouped bubble pair.
      expect(gapBelowMessage(theme, entries, 2), 12);
      // a3 → u2: group boundary.
      expect(gapBelowMessage(theme, entries, 4), 12);
      // The last row keeps the between-group gap.
      expect(gapBelowMessage(theme, entries, 6), 12);
    });
  });

  group('tail-rule geometry', () {
    testWidgets('an assistant group-start bubble drops only its bottom-start '
        'corner', (tester) async {
      await pumpBubble(
        tester,
        AssistantMessageEntry(
          id: 'a1',
          createdAt: clock0,
          text: 'Hello',
          status: AssistantMessageStatus.complete,
        ),
      );
      final radius = bubbleRadiusOf(tester, 'Hello');
      expect(radius.topStart, const Radius.circular(20));
      expect(radius.topEnd, const Radius.circular(20));
      expect(radius.bottomEnd, const Radius.circular(20));
      expect(radius.bottomStart, const Radius.circular(6));
    });

    testWidgets('a continuing assistant bubble also drops its top-start '
        'corner', (tester) async {
      await pumpBubble(
        tester,
        AssistantMessageEntry(
          id: 'a2',
          createdAt: clock0,
          text: 'Again',
          status: AssistantMessageStatus.complete,
        ),
        continuesGroup: true,
      );
      final radius = bubbleRadiusOf(tester, 'Again');
      expect(radius.topStart, const Radius.circular(6));
      expect(radius.bottomStart, const Radius.circular(6));
      expect(radius.topEnd, const Radius.circular(20));
    });

    testWidgets('user bubbles drop the end-side corners', (tester) async {
      await pumpBubble(
        tester,
        UserMessageEntry(id: 'u1', createdAt: clock0, text: 'User'),
      );
      var radius = bubbleRadiusOf(tester, 'User');
      expect(radius.bottomEnd, const Radius.circular(6));
      expect(radius.topEnd, const Radius.circular(20));
      expect(radius.bottomStart, const Radius.circular(20));

      await pumpBubble(
        tester,
        UserMessageEntry(id: 'u2', createdAt: clock0, text: 'User'),
        continuesGroup: true,
      );
      radius = bubbleRadiusOf(tester, 'User');
      expect(radius.topEnd, const Radius.circular(6));
    });

    testWidgets('a non-directional host shape is used as given for both '
        'roles', (tester) async {
      const hostShape = RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(8)),
      );
      await pumpBubble(
        tester,
        AssistantMessageEntry(
          id: 'a1',
          createdAt: clock0,
          text: 'Host',
          status: AssistantMessageStatus.complete,
        ),
        chatTheme: const AgentChatTheme(bubbleShape: hostShape),
      );
      expect(bubbleShapeOf(tester, 'Host'), hostShape);
    });

    testWidgets('the tail never exceeds the host radius', (tester) async {
      await pumpBubble(
        tester,
        AssistantMessageEntry(
          id: 'a1',
          createdAt: clock0,
          text: 'Small',
          status: AssistantMessageStatus.complete,
        ),
        chatTheme: const AgentChatTheme(
          bubbleShape: RoundedRectangleBorder(
            borderRadius: BorderRadiusDirectional.all(Radius.circular(4)),
          ),
        ),
      );
      expect(
        bubbleRadiusOf(tester, 'Small').bottomStart,
        const Radius.circular(4),
      );
    });
  });

  group('timestamp captions', () {
    testWidgets('a group-start bubble shows a quiet clock caption', (
      tester,
    ) async {
      final at = DateTime(2026, 1, 1, 9, 41);
      await pumpBubble(
        tester,
        UserMessageEntry(id: 'u1', createdAt: at, text: 'Hi'),
      );
      final expected = MaterialLocalizations.of(
        tester.element(find.byType(Center)),
      ).formatTimeOfDay(const TimeOfDay(hour: 9, minute: 41));
      final caption = tester.widget<Text>(find.text(expected));
      expect(caption.style!.fontSize, lessThan(16));
    });

    testWidgets('a continuing bubble shows no caption', (tester) async {
      await pumpBubble(
        tester,
        AssistantMessageEntry(
          id: 'a2',
          createdAt: clock0,
          text: 'Second',
          status: AssistantMessageStatus.complete,
        ),
        continuesGroup: true,
      );
      expect(
        find.textContaining(RegExp(r'^\d{1,2}:\d{2}( AM| PM)?$')),
        findsNothing,
      );
    });
  });

  group('bubble width and wide layout', () {
    testWidgets('a bubble never exceeds bubbleMaxWidth', (tester) async {
      useSurface(tester, const Size(1200, 800));
      await pumpBubble(
        tester,
        UserMessageEntry(
          id: 'u1',
          createdAt: clock0,
          text: 'long message ' * 40,
        ),
      );
      final bubble = find
          .ancestor(
            of: selectable('long message ' * 40),
            matching: find.byType(DecoratedBox),
          )
          .first;
      expect(tester.getSize(bubble).width, lessThanOrEqualTo(560));
    });

    testWidgets('the transcript clamps to 720 centered on wide viewports and '
        'pads 24 at ≥600 dp', (tester) async {
      useSurface(tester, const Size(1000, 800));
      final chat = await pumpChat(
        tester,
        fixture: ChatFixture(
          responses: [
            const ScriptedStreamResponse(
              chunks: ['Wide reply'],
              response: ModelResponse(
                content: 'Wide reply',
                finishReason: 'stop',
              ),
            ),
          ],
        ),
      );
      addTearDown(chat.controller!.dispose);
      await typeAndSend(tester, 'Wide please');
      await untilPhase(chat.controller!, ChatPhase.idle);
      await tester.pump();

      final listRect = tester.getRect(find.byType(ListView));
      expect(listRect.width, 720);
      expect(listRect.left, 140);
      expect(listRect.center.dx, 500);
      expect(
        tester.widget<ListView>(find.byType(ListView)).padding,
        const EdgeInsetsDirectional.symmetric(horizontal: 24),
      );
    });

    testWidgets('a narrow transcript keeps 16 dp padding and no clamp', (
      tester,
    ) async {
      useSurface(tester, const Size(390, 844));
      final chat = await pumpChat(
        tester,
        fixture: ChatFixture(
          responses: [
            const ScriptedStreamResponse(
              chunks: ['Narrow reply'],
              response: ModelResponse(
                content: 'Narrow reply',
                finishReason: 'stop',
              ),
            ),
          ],
        ),
      );
      addTearDown(chat.controller!.dispose);
      await typeAndSend(tester, 'Narrow please');
      await untilPhase(chat.controller!, ChatPhase.idle);
      await tester.pump();

      expect(tester.getRect(find.byType(ListView)).width, 390);
      expect(
        tester.widget<ListView>(find.byType(ListView)).padding,
        const EdgeInsetsDirectional.symmetric(horizontal: 16),
      );
    });

    testWidgets('at 200% text scale bubble heights grow and nothing '
        'overflows', (tester) async {
      for (final scale in [1.0, 2.0]) {
        useSurface(tester, const Size(390, 844));
        final chat = await pumpChat(
          tester,
          textScale: scale,
          fixture: ChatFixture(
            responses: [
              const ScriptedStreamResponse(
                chunks: ['Scaled reply'],
                response: ModelResponse(
                  content: 'Scaled reply',
                  finishReason: 'stop',
                ),
              ),
            ],
          ),
        );
        addTearDown(chat.controller!.dispose);
        await typeAndSend(tester, 'Scaled');
        await untilPhase(chat.controller!, ChatPhase.idle);
        await tester.pump();

        expect(tester.takeException(), isNull);
        final userBubble = find
            .ancestor(
              of: selectable('Scaled'),
              matching: find.byType(DecoratedBox),
            )
            .first;
        final height = tester.getSize(userBubble).height;
        if (scale == 1.0) {
          _unscaledBubbleHeight = height;
        } else {
          expect(height, greaterThan(_unscaledBubbleHeight));
        }
      }
    });
  });

  group('grouping through a real multi-round turn', () {
    testWidgets('the assistant bubble after an action row continues the time '
        'group', (tester) async {
      useSurface(tester, const Size(600, 1200));
      final chat = await pumpChat(
        tester,
        fixture: ChatFixture(
          responses: [
            ScriptedStreamResponse(
              chunks: ['First part'],
              response: const ModelResponse(
                content: 'First part',
                toolCalls: [
                  ToolCall(
                    id: 'call-lookup',
                    name: 'lookup_status',
                    argumentsJson: '{"id":"abc123"}',
                  ),
                ],
                finishReason: 'tool_calls',
              ),
            ),
            const ScriptedStreamResponse(
              chunks: ['Second part'],
              response: ModelResponse(
                content: 'Second part',
                finishReason: 'stop',
              ),
            ),
          ],
        ),
      );
      addTearDown(chat.controller!.dispose);
      await typeAndSend(tester, 'Please look');
      await untilPhase(chat.controller!, ChatPhase.idle);
      await tester.pump();

      // Entries: user, assistant('First part'), action, assistant('Second
      // part') — the second bubble continues the sender's group across the
      // interstitial action row.
      final first = bubbleRadiusOf(tester, 'First part');
      expect(first.topStart, const Radius.circular(20));
      final second = bubbleRadiusOf(tester, 'Second part');
      expect(second.topStart, const Radius.circular(6));
      // Captions only on group starts: the user bubble and the first
      // assistant bubble.
      expect(
        find.textContaining(RegExp(r'^\d{1,2}:\d{2}( AM| PM)?$')),
        findsNWidgets(2),
      );
    });
  });
}

var _unscaledBubbleHeight = 0.0;

Finder selectable(String text) => find.widgetWithText(SelectableText, text);

Future<void> pumpBubble(
  WidgetTester tester,
  ChatEntry entry, {
  bool continuesGroup = false,
  AgentChatTheme? chatTheme,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Material(
        child: AgentChatTheme.wrap(
          theme: chatTheme ?? const AgentChatTheme(),
          child: Center(
            child: MessageBubble(entry: entry, continuesGroup: continuesGroup),
          ),
        ),
      ),
    ),
  );
}

ShapeBorder bubbleShapeOf(WidgetTester tester, String text) {
  final bubble = find
      .ancestor(of: selectable(text), matching: find.byType(DecoratedBox))
      .first;
  final decoration =
      tester.widget<DecoratedBox>(bubble).decoration as ShapeDecoration;
  return decoration.shape;
}

BorderRadiusDirectional bubbleRadiusOf(WidgetTester tester, String text) {
  return (bubbleShapeOf(tester, text) as RoundedRectangleBorder).borderRadius
      as BorderRadiusDirectional;
}

void useSurface(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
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
