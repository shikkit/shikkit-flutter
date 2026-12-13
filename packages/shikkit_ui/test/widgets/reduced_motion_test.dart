import 'dart:async';
import 'dart:collection';

// Risk is declared in shikkit_annotations and is not exported by
// shikkit_core. This package does not depend on annotations directly.
// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:shikkit_ui/src/view/message_bubble.dart';
import 'package:shikkit_ui/src/view/message_list.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';

/// The motion pass (US7): every animated affordance is gated on the
/// platform's reduced-motion setting — with `disableAnimations: true` no
/// ticker-driven animation plays and every state keeps a distinct static
/// presentation — while `AgentChatTheme.respectDisableAnimations: false`
/// lets a host opt out of the gate. Announcements are unaffected either way.
void main() {
  final strings = ShikKitStrings.en;
  TestWidgetsFlutterBinding.ensureInitialized();

  /// Frames still scheduled by an animation ticker: zero means nothing is
  /// animating.
  int playingTickers() => SchedulerBinding.instance.transientCallbackCount;

  /// Advances two seconds of frame time so transient platform chrome — the
  /// ink ripple of the send tap, scroll ballistics — finishes before a
  /// zero-ticker assertion. Kit loops (dots, caret) would still be running.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  group('disableAnimations: true', () {
    testWidgets('typing dots rest static with no ticker', (tester) async {
      await pumpReducedBubble(tester, AssistantMessageEntry(id: 'a', text: ''));
      await tester.pump(const Duration(milliseconds: 400));

      expect(playingTickers(), 0);
      // Distinct static presentation: three dots at three rest opacities.
      final bubble = find.byType(MessageBubble);
      expect(bubble, findsOneWidget);
      for (final (index, opacity) in [0.45, 0.70, 0.95].indexed) {
        expect(
          find.descendant(
            of: bubble,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Opacity && (widget.opacity - opacity).abs() < 0.01,
            ),
          ),
          findsOneWidget,
          reason: 'dot $index rests at opacity $opacity',
        );
      }
    });

    testWidgets('a streaming bubble shows a solid caret and instant text', (
      tester,
    ) async {
      await pumpReducedBubble(
        tester,
        AssistantMessageEntry(id: 'a', text: 'Partial'),
      );
      await tester.pump(const Duration(milliseconds: 400));

      // No token fade and no caret blink: nothing drives a frame.
      expect(playingTickers(), 0);
      expect(find.text('Partial'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(MessageBubble),
          matching: find.byType(AnimatedBuilder),
        ),
        findsNothing,
      );
      // The caret falls back to a solid 2 dp bar.
      expect(
        find.byWidgetPredicate(
          (widget) => widget is Container && widget.constraints?.maxWidth == 2,
        ),
        findsOneWidget,
      );
    });

    testWidgets('send⇄stop swaps immediately with no ticker', (tester) async {
      final hold = Completer<void>();
      final chat = await pumpChat(
        tester,
        disableAnimations: true,
        fixture: ChatFixture(
          responses: [
            ScriptedStreamResponse(
              chunks: ['Hi'],
              gates: [hold],
              response: const ModelResponse(
                content: 'Hi',
                finishReason: 'stop',
              ),
            ),
          ],
        ),
      );
      addTearDown(chat.controller!.dispose);

      await typeAndSend(tester, 'Hello');
      await untilPhase(chat.controller!, ChatPhase.thinking);
      await settle(tester);

      expect(find.text(strings.stopLabel), findsOneWidget);
      expect(find.text(strings.sendLabel), findsNothing);
      expect(playingTickers(), 0);
    });

    testWidgets('a running action shows the static ring, not a spin', (
      tester,
    ) async {
      final running = Completer<void>();
      final controller = AgentChatController(
        conversation: _gatedToolConversation(running),
      );
      addTearDown(controller.dispose);
      await pumpChat(tester, disableAnimations: true, controller: controller);

      await typeAndSend(tester, 'Look it up');
      await untilPhase(controller, ChatPhase.runningAction);
      await settle(tester);

      // The distinct static running glyph: a three-quarter ring.
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is CircularProgressIndicator && widget.value == 0.75,
        ),
        findsOneWidget,
      );
      expect(playingTickers(), 0);

      running.complete();
    });

    testWidgets('the jump pill appears at rest', (tester) async {
      final history = List.generate(40, (index) => 'line $index').join('\n');
      final chat = await pumpChat(
        tester,
        disableAnimations: true,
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
      await tester.drag(find.byType(ListView), const Offset(0, 600));
      await settle(tester);

      expect(find.text(strings.jumpToLatestLabel), findsOneWidget);
      expect(playingTickers(), 0);
    });

    testWidgets('the status strip appears at rest with its Retry', (
      tester,
    ) async {
      final chat = await pumpChat(
        tester,
        disableAnimations: true,
        fixture: ChatFixture(
          responses: const [
            ScriptedStreamResponse(
              chunks: _ChunksThatFailAfterFirst('Partial'),
              response: ModelResponse(content: 'Partial', finishReason: 'stop'),
            ),
          ],
        ),
      );
      addTearDown(chat.controller!.dispose);

      await typeAndSend(tester, 'Break');
      await untilPhase(chat.controller!, ChatPhase.error);
      await settle(tester);

      expect(find.text(strings.errorGeneric), findsOneWidget);
      expect(find.text(strings.errorRetryLabel), findsOneWidget);
      expect(playingTickers(), 0);
    });

    testWidgets('a resolved confirmation settles in a single frame', (
      tester,
    ) async {
      final chat = await pumpChat(
        tester,
        disableAnimations: true,
        fixture: ChatFixture(responses: [_submitResponse(), _reply('Done')]),
      );
      addTearDown(chat.controller!.dispose);

      await typeAndSend(tester, 'Submit it');
      await untilPhase(chat.controller!, ChatPhase.awaitingConfirmation);
      await settle(tester);
      chat.controller!.resolveConfirmation(
        chat.controller!.entries
            .whereType<ConfirmationEntry>()
            .singleWhere((entry) => entry.status == ConfirmationStatus.pending)
            .id,
        approve: true,
      );
      await untilPhase(chat.controller!, ChatPhase.idle);
      await tester.pump();

      // The chip and the full dim are present on the very first frame —
      // reduced motion settles the presentation in one step, no animation.
      expect(find.text(strings.statusApproved), findsOneWidget);
      for (final label in [strings.acceptLabel, strings.rejectLabel]) {
        final button = find.widgetWithText(TextButton, label);
        final opacity = tester.widget<Opacity>(
          find.ancestor(of: button, matching: find.byType(Opacity)).first,
        );
        expect(opacity.opacity, 0.55);
      }
      // Nothing of the kit keeps animating once the transient platform
      // chrome (the send tap's ink) has finished.
      await settle(tester);
      expect(playingTickers(), 0);
    });

    testWidgets('new rows render at rest', (tester) async {
      final chat = await pumpChat(tester, disableAnimations: true);
      addTearDown(chat.controller!.dispose);

      await typeAndSend(tester, 'Hello');
      await settle(tester);

      expect(find.text('Hello'), findsOneWidget);
      expect(playingTickers(), 0);
    });

    testWidgets('the empty state renders at rest', (tester) async {
      final chat = await pumpChat(tester, disableAnimations: true);
      addTearDown(chat.controller!.dispose);

      await settle(tester);

      expect(find.text(strings.emptyStateTitle), findsOneWidget);
      expect(playingTickers(), 0);
    });

    testWidgets('a completed reply is still announced exactly once', (
      tester,
    ) async {
      final announcements = <String>[];
      tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<dynamic>(SystemChannels.accessibility, (
            Object? message,
          ) async {
            final map = message! as Map<Object?, Object?>;
            if (map['type'] == 'announce') {
              final data = map['data']! as Map<Object?, Object?>;
              announcements.add(data['message']! as String);
            }
            return null;
          });
      addTearDown(() {
        tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<dynamic>(
              SystemChannels.accessibility,
              null,
            );
      });

      const reply = 'All done';
      final chat = await pumpChat(
        tester,
        disableAnimations: true,
        fixture: ChatFixture(
          responses: [
            ScriptedStreamResponse(
              chunks: [reply],
              response: const ModelResponse(
                content: reply,
                finishReason: 'stop',
              ),
            ),
          ],
        ),
      );
      addTearDown(chat.controller!.dispose);

      await typeAndSend(tester, 'Go');
      await untilPhase(chat.controller!, ChatPhase.idle);
      await tester.pump(const Duration(milliseconds: 300));

      expect(announcements, <String>[
        '${strings.semanticsReplyComplete} $reply',
      ]);
    });
  });

  group('respectDisableAnimations: false', () {
    testWidgets('typing dots animate despite the setting', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: AgentChatTheme.wrap(
                  theme: const AgentChatTheme(respectDisableAnimations: false),
                  child: MessageBubble(
                    entry: AssistantMessageEntry(id: 'a', text: ''),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));

      // The animated dots render through an AnimatedBuilder; the static
      // fallback renders the Opacity row directly.
      expect(
        find.descendant(
          of: find.byType(MessageBubble),
          matching: find.byType(AnimatedBuilder),
        ),
        findsOneWidget,
      );
      expect(playingTickers(), greaterThan(0));
    });

    testWidgets('the jump pill fades in despite the setting', (tester) async {
      final history = List.generate(40, (index) => 'line $index').join('\n');
      final chat = await pumpChat(
        tester,
        disableAnimations: true,
        chatTheme: const AgentChatTheme(respectDisableAnimations: false),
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
      await tester.drag(find.byType(ListView), const Offset(0, 600));
      await tester.pump(const Duration(milliseconds: 50));

      final pill = find.descendant(
        of: find.byType(MessageList),
        matching: find.byWidgetPredicate(
          (widget) => widget is Material && widget.elevation == 2,
        ),
      );
      expect(pill, findsOneWidget);
      // Mid-fade: the pill paints through an Opacity from EnterMotion.
      expect(
        find.ancestor(of: pill, matching: find.byType(Opacity)),
        findsOneWidget,
      );
      expect(playingTickers(), greaterThan(0));
    });
  });
}

/// Pumps one [MessageBubble] under the reduced-motion setting.
Future<void> pumpReducedBubble(WidgetTester tester, ChatEntry entry) {
  return tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: MessageBubble(entry: entry),
          ),
        ),
      ),
    ),
  );
}

/// Conversation whose single tool stays running until [gate] completes, so
/// the runningAction phase is observable.
AgentConversation _gatedToolConversation(Completer<void> gate) {
  return AgentConversation(
    provider: ScriptedStreamingProvider(const [
      ScriptedStreamResponse(
        response: ModelResponse(
          toolCalls: [
            ToolCall(
              id: 'call-lookup',
              name: 'lookup_status',
              argumentsJson: '{"id":"1"}',
            ),
          ],
          finishReason: 'tool_calls',
        ),
      ),
      ScriptedStreamResponse(
        response: ModelResponse(content: 'Done', finishReason: 'stop'),
      ),
    ]),
    tools: AgentToolRegistry()
      ..add(
        AgentTool(
          name: 'lookup_status',
          description: 'Check one item.',
          params: [ParamSpec.string('id', 'Item id.')],
          risk: Risk.read,
          handler: (args, _) async {
            await gate.future;
            return {'id': args['id'], 'status': 'ready'};
          },
        ),
      ),
    isAuthenticated: () => true,
  );
}

ScriptedStreamResponse _submitResponse() {
  return const ScriptedStreamResponse(
    response: ModelResponse(
      toolCalls: [
        ToolCall(
          id: 'call-submit',
          name: 'submit_request',
          argumentsJson: '{"id":"abc123","note":"hello"}',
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

/// Chunks whose second element throws mid-stream, forcing the error phase.
class _ChunksThatFailAfterFirst with ListMixin<String> {
  const _ChunksThatFailAfterFirst(this.opening);

  final String opening;

  @override
  int get length => 2;

  @override
  set length(int newLength) => throw UnsupportedError('fixed');

  @override
  String operator [](int index) =>
      index == 0 ? opening : throw StateError('stream broke');

  @override
  void operator []=(int index, String value) => throw UnsupportedError('fixed');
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
