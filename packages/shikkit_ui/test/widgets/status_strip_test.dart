import 'dart:async';
import 'dart:collection';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:shikkit_ui/src/view/action_card.dart';
import 'package:shikkit_ui/src/view/status_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/semantics_flags.dart';

/// The status strip and the inline routine presence (US5).
///
/// The strip — a slim elevated tonal surface — appears for exactly three
/// states: error (with Retry), budget exceeded, and signed out. Every routine
/// phase renders as an inline presence row instead: no strip, no slab. Both
/// surfaces inherit the banner's live-region semantics.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final strings = ShikKitStrings.en;

  Finder stripSurface() {
    // The strip is the only elevated surface the status area may draw.
    return find.descendant(
      of: find.byType(StatusBanner),
      matching: find.byWidgetPredicate(
        (widget) => widget is Material && widget.elevation > 0,
      ),
    );
  }

  Finder inlineRow() {
    return find.descendant(
      of: find.byType(StatusBanner),
      matching: find.byType(ColoredBox),
    );
  }

  Finder dotsFinder() {
    return find.descendant(
      of: inlineRow(),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Container &&
            widget.decoration is BoxDecoration &&
            (widget.decoration as BoxDecoration).shape == BoxShape.circle,
      ),
    );
  }

  Color labelColor(WidgetTester tester, Finder label) {
    return tester.widget<Text>(label).style!.color!;
  }

  Color dotsColor(WidgetTester tester) {
    final decoration =
        tester.widget<Container>(dotsFinder().first).decoration
            as BoxDecoration;
    return decoration.color!;
  }

  testWidgets('idle renders nothing at all', (tester) async {
    final chat = await pumpChat(tester);
    addTearDown(chat.controller!.dispose);
    await untilPhase(chat.controller!, ChatPhase.idle);
    await tester.pump();

    expect(find.byType(StatusBanner), findsOneWidget);
    expect(stripSurface(), findsNothing);
    expect(inlineRow(), findsNothing);
    expect(find.text(strings.thinking), findsNothing);
  });

  testWidgets('routine phases render an inline presence row, never a strip', (
    tester,
  ) async {
    // A gated tool holds the run in runningAction across pumped frames, the
    // same way chat_view_test does; the harness tool returns synchronously.
    final toolGate = Completer<void>();
    final beforeTool = Completer<void>();
    final beforeChunk = Completer<void>();
    final beforeDone = Completer<void>();
    final controller = AgentChatController(
      conversation: AgentConversation(
        provider: ScriptedStreamingProvider([
          ScriptedStreamResponse(
            gates: [beforeTool],
            response: const ModelResponse(
              toolCalls: [
                ToolCall(
                  id: 'call-1',
                  name: 'lookup_status',
                  argumentsJson: '{"id": "1"}',
                ),
              ],
              finishReason: 'tool_calls',
            ),
          ),
          ScriptedStreamResponse(
            chunks: ['Hi'],
            gates: [beforeChunk, beforeDone],
            response: const ModelResponse(content: 'Hi', finishReason: 'stop'),
          ),
        ]),
        tools: AgentToolRegistry()
          ..add(
            AgentTool(
              name: 'lookup_status',
              description: 'Look up the status of one item.',
              params: [ParamSpec.string('id', 'Item id.')],
              handler: (args, _) async {
                await toolGate.future;
                return {'id': args['id'], 'status': 'ready'};
              },
            ),
          ),
        isAuthenticated: () => true,
      ),
    );
    addTearDown(controller.dispose);
    await pumpChat(tester, controller: controller);

    // thinking
    await typeAndSend(tester, 'Hello');
    await untilPhase(controller, ChatPhase.thinking);
    await tester.pump();
    expect(find.text(strings.thinking), findsOneWidget);
    expect(inlineRow(), findsOneWidget);
    expect(stripSurface(), findsNothing);

    // runningAction
    beforeTool.complete();
    await untilPhase(controller, ChatPhase.runningAction);
    await tester.pump();
    expect(
      find.text(strings.runningAction('Lookup status')),
      findsOneWidget,
      reason: 'running action reads inline, with its action label',
    );
    expect(stripSurface(), findsNothing);

    toolGate.complete();
    // The follow-up turn thinks while its first chunk is held at the gate.
    await untilPhase(controller, ChatPhase.thinking);
    await tester.pump();
    expect(find.text(strings.thinking), findsOneWidget);
    expect(stripSurface(), findsNothing);

    beforeChunk.complete();
    await untilPhase(controller, ChatPhase.responding);
    await tester.pump();
    expect(find.text(strings.responding), findsOneWidget);
    expect(inlineRow(), findsOneWidget);
    expect(stripSurface(), findsNothing);

    beforeDone.complete();
    await untilPhase(controller, ChatPhase.idle);
  });

  testWidgets('statusForegroundColor recolors every full-tone presence row', (
    tester,
  ) async {
    // Saturated status tones with a white token: the classic on-tone contrast
    // setup from the spec. The labelStyle stays dark so a white label proves
    // the token won, not an inherited style color.
    final toolGate = Completer<void>();
    final beforeTool = Completer<void>();
    final beforeChunk = Completer<void>();
    final beforeDone = Completer<void>();
    final controller = AgentChatController(
      conversation: AgentConversation(
        provider: ScriptedStreamingProvider([
          ScriptedStreamResponse(
            gates: [beforeTool],
            response: const ModelResponse(
              toolCalls: [
                ToolCall(
                  id: 'call-1',
                  name: 'lookup_status',
                  argumentsJson: '{"id": "1"}',
                ),
              ],
              finishReason: 'tool_calls',
            ),
          ),
          ScriptedStreamResponse(
            chunks: ['Hi'],
            gates: [beforeChunk, beforeDone],
            response: const ModelResponse(content: 'Hi', finishReason: 'stop'),
          ),
        ]),
        tools: AgentToolRegistry()
          ..add(
            AgentTool(
              name: 'lookup_status',
              description: 'Look up the status of one item.',
              params: [ParamSpec.string('id', 'Item id.')],
              handler: (args, _) async {
                await toolGate.future;
                return {'id': args['id'], 'status': 'ready'};
              },
            ),
          ),
        isAuthenticated: () => true,
      ),
    );
    addTearDown(controller.dispose);
    await pumpChat(
      tester,
      controller: controller,
      chatTheme: AgentChatTheme(
        thinkingColor: Colors.blue.shade800,
        statusRunningSurface: Colors.blue.shade800,
        labelStyle: const TextStyle(color: Colors.black),
        statusForegroundColor: Colors.white,
      ),
    );
    final runningLabel = strings.runningAction('Lookup status');

    // thinking
    await typeAndSend(tester, 'Hello');
    await untilPhase(controller, ChatPhase.thinking);
    await tester.pump();
    expect(labelColor(tester, find.text(strings.thinking)), Colors.white);
    expect(dotsColor(tester), Colors.white);

    // runningAction
    beforeTool.complete();
    await untilPhase(controller, ChatPhase.runningAction);
    await tester.pump();
    expect(labelColor(tester, find.text(runningLabel)), Colors.white);
    expect(dotsColor(tester), Colors.white);

    // Held action-finished: the running line stays up for the frame the
    // phase leaves runningAction, and that held line carries the token too.
    toolGate.complete();
    var sawHeld = false;
    for (var i = 0; i < 40 && !sawHeld; i++) {
      await tester.pump(Duration.zero);
      if (controller.phase != ChatPhase.runningAction &&
          find.text(runningLabel).evaluate().isNotEmpty) {
        expect(labelColor(tester, find.text(runningLabel)), Colors.white);
        expect(dotsColor(tester), Colors.white);
        sawHeld = true;
      }
    }
    expect(sawHeld, isTrue, reason: 'the held action-finished line renders');

    // responding (the follow-up turn)
    beforeChunk.complete();
    await untilPhase(controller, ChatPhase.responding);
    await tester.pump();
    expect(labelColor(tester, find.text(strings.responding)), Colors.white);
    expect(dotsColor(tester), Colors.white);

    beforeDone.complete();
    await untilPhase(controller, ChatPhase.idle);
  });

  testWidgets('an unset statusForegroundColor keeps the labelStyle color', (
    tester,
  ) async {
    final hold = Completer<void>();
    final chat = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: ['Hi'],
            gates: [hold],
            response: const ModelResponse(content: 'Hi', finishReason: 'stop'),
          ),
        ],
      ),
      chatTheme: const AgentChatTheme(
        labelStyle: TextStyle(color: Colors.deepPurple),
      ),
    );
    addTearDown(chat.controller!.dispose);
    await typeAndSend(tester, 'Hello');
    await untilPhase(chat.controller!, ChatPhase.thinking);
    await tester.pump();

    expect(labelColor(tester, find.text(strings.thinking)), Colors.deepPurple);
    expect(dotsColor(tester), Colors.deepPurple);

    hold.complete();
    await untilPhase(chat.controller!, ChatPhase.idle);
  });

  testWidgets('card labels ignore statusForegroundColor', (tester) async {
    // The token is scoped to the presence row: the confirmation card and the
    // action card keep labelStyle's color, which they share with the row.
    final chat = await pumpChat(
      tester,
      fixture: ChatFixture(responses: [_lookup(), _submit()]),
      chatTheme: const AgentChatTheme(
        labelStyle: TextStyle(color: Colors.deepPurple),
        statusForegroundColor: Colors.white,
      ),
    );
    addTearDown(chat.controller!.dispose);
    await typeAndSend(tester, 'Submit');
    await untilPhase(chat.controller!, ChatPhase.awaitingConfirmation);
    await tester.pump();

    expect(
      labelColor(
        tester,
        find.text(strings.confirmationTitle('Submit request')),
      ),
      Colors.deepPurple,
    );
    // The action card (already-resolved tool) keeps labelStyle too. Its
    // status line is the row-style label consumer (action_card.dart:118).
    expect(
      find.descendant(
        of: find.byType(ActionCard),
        matching: find.byWidgetPredicate(
          (w) => w is Text && w.style?.color == Colors.deepPurple,
        ),
      ),
      findsWidgets,
    );
  });

  testWidgets('the awaiting-confirmation row ignores statusForegroundColor', (
    tester,
  ) async {
    // US2: the awaiting row sits on a light tint of onSurface over
    // surfaceContainerLow, so the token must never reach it — a consumer-set
    // white would wash out the confirmation prompt.
    final chat = await pumpChat(
      tester,
      fixture: ChatFixture(responses: [_submit()]),
      chatTheme: const AgentChatTheme(
        labelStyle: TextStyle(color: Colors.deepPurple),
        statusForegroundColor: Colors.white,
      ),
    );
    addTearDown(chat.controller!.dispose);
    await typeAndSend(tester, 'Submit');
    await untilPhase(chat.controller!, ChatPhase.awaitingConfirmation);
    await tester.pump();

    expect(
      labelColor(tester, find.text(strings.waitingForConfirmation)),
      Colors.deepPurple,
      reason: 'the awaiting label keeps labelStyle.color, not the token',
    );
    expect(dotsColor(tester), Colors.deepPurple);
  });

  testWidgets('awaiting confirmation reads inline, exactly once', (
    tester,
  ) async {
    final chat = await pumpChat(
      tester,
      fixture: ChatFixture(responses: [_submit()]),
    );
    addTearDown(chat.controller!.dispose);
    await typeAndSend(tester, 'Submit');
    await untilPhase(chat.controller!, ChatPhase.awaitingConfirmation);
    await tester.pump();

    expect(find.text(strings.waitingForConfirmation), findsOneWidget);
    expect(stripSurface(), findsNothing);
  });

  testWidgets('error renders the tonal strip with a wired Retry', (
    tester,
  ) async {
    final chat = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: _ChunksThatFailAfterFirst('Partial'),
            response: const ModelResponse(
              content: 'Partial',
              finishReason: 'stop',
            ),
          ),
          const ScriptedStreamResponse(
            chunks: ['Recovered'],
            response: ModelResponse(content: 'Recovered', finishReason: 'stop'),
          ),
        ],
      ),
    );
    addTearDown(chat.controller!.dispose);
    await typeAndSend(tester, 'Break');
    await untilPhase(chat.controller!, ChatPhase.error);
    await tester.pump();

    expect(stripSurface(), findsOneWidget);
    expect(inlineRow(), findsNothing);
    // The strip paints the error container pair, not a raw hue.
    final material = tester.widget<Material>(stripSurface());
    final scheme = Theme.of(
      tester.element(find.byType(AgentChatView)),
    ).colorScheme;
    expect(material.color, scheme.errorContainer);
    expect(material.elevation, 1);
    // Glyph + label: never color alone.
    expect(
      find.descendant(
        of: find.byType(StatusBanner),
        matching: find.byType(Icon),
      ),
      findsOneWidget,
    );
    expect(find.text(strings.errorGeneric), findsOneWidget);

    // Retry re-sends the last request.
    await tester.tap(find.bySemanticsLabel(strings.errorRetryLabel));
    await untilPhase(chat.controller!, ChatPhase.idle);
    expect(chat.provider.requests, hasLength(2));
    expect(find.text('Recovered'), findsOneWidget);
  });

  testWidgets('budget exceeded renders the budget strip and hides Send', (
    tester,
  ) async {
    final chat = await pumpChat(
      tester,
      fixture: ChatFixture(
        budget: ConversationBudgetGuard(
          0,
          const Pricing(inputPerMillionTokens: 1, outputPerMillionTokens: 1),
        ),
      ),
    );
    addTearDown(chat.controller!.dispose);
    await typeAndSend(tester, 'Spend');
    await untilPhase(chat.controller!, ChatPhase.budgetExceeded);
    await tester.pump();

    expect(stripSurface(), findsOneWidget);
    final scheme = Theme.of(
      tester.element(find.byType(AgentChatView)),
    ).colorScheme;
    expect(
      tester.widget<Material>(stripSurface()).color,
      scheme.tertiaryContainer,
    );
    // Frozen: Send is hidden while the budget is exhausted.
    expect(find.bySemanticsLabel(strings.sendLabel), findsNothing);
  });

  testWidgets('signed out renders a copy-only auth strip', (tester) async {
    final chat = await pumpChat(tester, fixture: ChatFixture(signedIn: false));
    addTearDown(chat.controller!.dispose);
    await untilPhase(chat.controller!, ChatPhase.signedOut);
    await tester.pump();

    expect(stripSurface(), findsOneWidget);
    final scheme = Theme.of(
      tester.element(find.byType(AgentChatView)),
    ).colorScheme;
    expect(
      tester.widget<Material>(stripSurface()).color,
      scheme.secondaryContainer,
    );
    expect(find.text(strings.signInRequired), findsOneWidget);
    // Copy-only: no sign-in callback exists, so no control joins the strip.
    expect(
      find.descendant(
        of: find.byType(StatusBanner),
        matching: find.byType(TextButton),
      ),
      findsNothing,
    );
  });

  testWidgets('every status surface is a live region', (tester) async {
    // Routine phase: inline presence row.
    final hold = Completer<void>();
    final thinking = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: ['Hi'],
            gates: [hold],
            response: const ModelResponse(content: 'Hi', finishReason: 'stop'),
          ),
        ],
      ),
    );
    addTearDown(thinking.controller!.dispose);
    await typeAndSend(tester, 'Hello');
    await untilPhase(thinking.controller!, ChatPhase.thinking);
    await tester.pump();
    expect(selfOrAncestorLive(tester, find.text(strings.thinking)), isTrue);
    hold.complete();
    await untilPhase(thinking.controller!, ChatPhase.idle);

    // Exceptional phase: strip.
    final failed = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: _ChunksThatFailAfterFirst('Partial'),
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
    expect(selfOrAncestorLive(tester, find.text(strings.errorGeneric)), isTrue);
  });

  testWidgets('the three strips paint three distinct tonal surfaces', (
    tester,
  ) async {
    final colors = <Color>[];

    final failed = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: _ChunksThatFailAfterFirst('Partial'),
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
    colors.add(tester.widget<Material>(stripSurface()).color!);

    final budget = await pumpChat(
      tester,
      fixture: ChatFixture(
        budget: ConversationBudgetGuard(
          0,
          const Pricing(inputPerMillionTokens: 1, outputPerMillionTokens: 1),
        ),
      ),
    );
    addTearDown(budget.controller!.dispose);
    await typeAndSend(tester, 'Spend');
    await untilPhase(budget.controller!, ChatPhase.budgetExceeded);
    await tester.pump();
    colors.add(tester.widget<Material>(stripSurface()).color!);

    final signedOut = await pumpChat(
      tester,
      fixture: ChatFixture(signedIn: false),
    );
    addTearDown(signedOut.controller!.dispose);
    await untilPhase(signedOut.controller!, ChatPhase.signedOut);
    await tester.pump();
    colors.add(tester.widget<Material>(stripSurface()).color!);

    expect(colors.toSet(), hasLength(3));
  });
}

ScriptedStreamResponse _lookup() {
  return const ScriptedStreamResponse(
    response: ModelResponse(
      toolCalls: [
        ToolCall(
          id: 'call-lookup',
          name: 'lookup_status',
          argumentsJson: '{"id": "1"}',
        ),
      ],
      finishReason: 'tool_calls',
    ),
  );
}

ScriptedStreamResponse _submit() {
  return const ScriptedStreamResponse(
    response: ModelResponse(
      toolCalls: [
        ToolCall(
          id: 'call-submit',
          name: 'submit_request',
          argumentsJson: '{"id": "item-7", "note": "ready"}',
        ),
      ],
      finishReason: 'tool_calls',
    ),
  );
}

bool selfOrAncestorLive(WidgetTester tester, Finder finder) {
  for (
    SemanticsNode? node = tester.getSemantics(finder);
    node != null;
    node = node.parent
  ) {
    if (semanticsIsLiveRegion(node.getSemanticsData())) return true;
  }
  return false;
}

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

class _ChunksThatFailAfterFirst with ListMixin<String> {
  _ChunksThatFailAfterFirst(this.opening);

  final String opening;

  @override
  int get length => 2;

  @override
  set length(int newLength) => throw UnsupportedError('fixed');

  @override
  String operator [](int index) {
    if (index == 0) return opening;
    throw StateError('provider down');
  }

  @override
  void operator []=(int index, String value) => throw UnsupportedError('fixed');
}
