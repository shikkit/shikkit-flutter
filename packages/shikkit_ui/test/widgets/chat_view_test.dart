import 'dart:async';
import 'dart:collection';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/semantics_flags.dart';

void main() {
  final strings = ShikKitStrings.en;
  const lookupLabel = 'Lookup status';

  testWidgets(
    'happy path shows the user, thinking, the action card, then the reply',
    (tester) async {
      final beforeTool = Completer<void>();
      final beforeFirst = Completer<void>();
      final beforeSecond = Completer<void>();
      final beforeDone = Completer<void>();
      final fixture = ChatFixture(
        responses: [
          ScriptedStreamResponse(
            gates: [beforeTool],
            response: const ModelResponse(
              toolCalls: [
                ToolCall(
                  id: 'call-1',
                  name: 'lookup_status',
                  argumentsJson: '{"id":"42"}',
                ),
              ],
              finishReason: 'tool_calls',
            ),
          ),
          ScriptedStreamResponse(
            chunks: ['Status is ', 'ready'],
            gates: [beforeFirst, beforeSecond, beforeDone],
            response: const ModelResponse(
              content: 'Status is ready',
              finishReason: 'stop',
            ),
          ),
        ],
      );
      final chat = await pumpChat(tester, fixture: fixture);
      addTearDown(chat.controller!.dispose);

      await typeAndSend(tester, 'What is the status?');
      await untilPhase(chat.controller!, ChatPhase.thinking);

      expect(find.text('What is the status?'), findsOneWidget);
      expect(find.text(strings.thinking), findsOneWidget);
      expect(actionCard(), findsNothing);
      expect(find.text('Status is '), findsNothing);
      expect(labeled(strings.stopLabel), findsOneWidget);
      expect(labeled(strings.sendLabel), findsNothing);

      beforeTool.complete();
      await tester.pump();

      expect(actionCard(), findsOneWidget);
      expect(find.text('Status is '), findsNothing);

      beforeFirst.complete();
      await untilPhase(chat.controller!, ChatPhase.responding);
      await tester.pump();
      expect(find.text('Status is '), findsOneWidget);
      expect(find.text('Status is ready'), findsNothing);

      beforeSecond.complete();
      beforeDone.complete();
      await untilPhase(chat.controller!, ChatPhase.idle);
      await tester.pump();

      expect(find.text('Status is ready'), findsOneWidget);
      expect(actionCard(), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('What is the status?')).dy,
        lessThan(tester.getTopLeft(actionCard()).dy),
      );
      expect(
        tester.getTopLeft(actionCard()).dy,
        lessThan(tester.getTopLeft(find.text('Status is ready')).dy),
      );
    },
  );

  testWidgets('runningAction, error, and budgetExceeded banners differ', (
    tester,
  ) async {
    final looks = <({String text, Color color})>[];

    final thinkingHold = Completer<void>();
    final thinking = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: ['Hi'],
            gates: [thinkingHold],
            response: const ModelResponse(content: 'Hi', finishReason: 'stop'),
          ),
        ],
      ),
    );
    addTearDown(thinking.controller!.dispose);
    await typeAndSend(tester, 'Hello');
    await untilPhase(thinking.controller!, ChatPhase.thinking);
    await tester.pump();
    expectComposerReflectsCanSend(tester, thinking.controller!);
    thinkingHold.complete();
    await tester.pump();

    final beforeTool = Completer<void>();
    final running = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: [
          ScriptedStreamResponse(
            gates: [beforeTool],
            response: const ModelResponse(
              toolCalls: [
                ToolCall(
                  id: 'call-1',
                  name: 'lookup_status',
                  argumentsJson: '{"id":"1"}',
                ),
              ],
              finishReason: 'tool_calls',
            ),
          ),
          const ScriptedStreamResponse(
            chunks: ['Done'],
            response: ModelResponse(content: 'Done', finishReason: 'stop'),
          ),
        ],
      ),
    );
    addTearDown(running.controller!.dispose);
    final runningLabel = strings.runningAction(lookupLabel);
    ({String text, Color color})? runningLook;
    bool? canSendWhileRunning;
    bool? canStopWhileRunning;
    running.controller!.addListener(() {
      if (running.controller!.phase != ChatPhase.runningAction ||
          canSendWhileRunning != null) {
        return;
      }
      canSendWhileRunning = running.controller!.canSend;
      canStopWhileRunning = running.controller!.canStop;
    });
    await typeAndSend(tester, 'Check');
    await untilPhase(running.controller!, ChatPhase.thinking);
    beforeTool.complete();
    await tester.pump();
    runningLook = bannerLookIfPresent(tester, runningLabel);
    expect(runningLook, isNotNull);
    expect(canSendWhileRunning, isFalse);
    expect(canStopWhileRunning, isFalse);
    looks.add(runningLook!);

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
    looks.add(await bannerLook(tester, strings.errorGeneric));
    expectComposerReflectsCanSend(tester, failed.controller!);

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
    looks.add(await bannerLook(tester, strings.budgetExceeded));
    expectComposerReflectsCanSend(tester, budget.controller!);

    expect(looks.map((look) => look.text).toSet(), hasLength(3));
    expect(looks.map((look) => look.color).toSet(), hasLength(3));
  });

  testWidgets(
    'a tool spanning several frames leaves no running banner once idle',
    (tester) async {
      // The harness lookup_status handler returns synchronously, so a
      // bespoke conversation gates the handler itself: the phase stays
      // runningAction across pumped frames until the gate completes.
      final toolGate = Completer<void>();
      final controller = AgentChatController(
        conversation: AgentConversation(
          provider: ScriptedStreamingProvider([
            const ScriptedStreamResponse(
              response: ModelResponse(
                toolCalls: [
                  ToolCall(
                    id: 'call-1',
                    name: 'lookup_status',
                    argumentsJson: '{"id":"42"}',
                  ),
                ],
                finishReason: 'tool_calls',
              ),
            ),
            const ScriptedStreamResponse(
              chunks: ['Done'],
              response: ModelResponse(content: 'Done', finishReason: 'stop'),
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

      await typeAndSend(tester, 'Check');
      await untilPhase(controller, ChatPhase.runningAction);
      expect(find.text(strings.runningAction(lookupLabel)), findsOneWidget);

      // Frames pass while the tool is still running: the post-frame clear
      // fires mid-run, when the phase is still runningAction.
      await tester.pump();
      await tester.pump();
      expect(controller.phase, ChatPhase.runningAction);
      expect(find.text(strings.runningAction(lookupLabel)), findsOneWidget);

      toolGate.complete();
      await untilPhase(controller, ChatPhase.idle);
      await tester.pump();
      await tester.pump();

      expect(find.text('Done'), findsOneWidget);
      expect(find.text(strings.runningAction(lookupLabel)), findsNothing);
    },
  );

  testWidgets(
    'successive turns show only the current action and nothing at idle',
    (tester) async {
      final firstGate = Completer<void>();
      final secondGate = Completer<void>();
      final controller = gatedToolController(
        [('lookup_status', firstGate), ('check_stock', secondGate)],
        [
          toolCallResponse('lookup_status'),
          replyResponse('First done'),
          toolCallResponse('check_stock'),
          replyResponse('Second done'),
        ],
      );
      addTearDown(controller.dispose);
      await pumpChat(
        tester,
        controller: controller,
        actions: {
          'lookup_status': ActionPresentation(label: (_) => 'Item status'),
          'check_stock': ActionPresentation(label: (_) => 'Stock level'),
        },
      );

      await typeAndSend(tester, 'First');
      await untilPhase(controller, ChatPhase.runningAction);
      await tester.pump();
      expect(find.text(strings.runningAction('Item status')), findsOneWidget);
      expect(find.text(strings.runningAction('Stock level')), findsNothing);

      firstGate.complete();
      await untilPhase(controller, ChatPhase.idle);
      await tester.pump();
      expect(find.text(strings.runningAction('Item status')), findsNothing);

      await typeAndSend(tester, 'Second');
      await untilPhase(controller, ChatPhase.runningAction);
      await tester.pump();
      expect(find.text(strings.runningAction('Stock level')), findsOneWidget);
      expect(find.text(strings.runningAction('Item status')), findsNothing);

      secondGate.complete();
      await untilPhase(controller, ChatPhase.idle);
      await tester.pump();
      await tester.pump();
      expect(find.text(strings.runningAction('Stock level')), findsNothing);
      expect(find.text('Second done'), findsOneWidget);
    },
  );

  testWidgets('swapping controllers drops a held running line', (tester) async {
    final toolGate = Completer<void>();
    final first = gatedToolController(
      [('lookup_status', toolGate)],
      [toolCallResponse('lookup_status'), replyResponse('Done')],
    );
    addTearDown(first.dispose);
    addTearDown(() {
      if (!toolGate.isCompleted) toolGate.complete();
    });
    await pumpChat(tester, controller: first);

    await typeAndSend(tester, 'Check');
    await untilPhase(first, ChatPhase.runningAction);
    await tester.pump();
    expect(find.text(strings.runningAction(lookupLabel)), findsOneWidget);

    // Rebinding the view to an idle controller must drop the hold: the new
    // controller emits nothing, so nothing else would clear it.
    final second = await pumpChat(tester);
    addTearDown(second.controller!.dispose);
    await tester.pump();

    expect(find.text(strings.runningAction(lookupLabel)), findsNothing);
  });

  testWidgets('draft text is kept when sending is blocked', (tester) async {
    final fixture = ChatFixture();
    final chat = await pumpChat(tester, fixture: fixture);
    addTearDown(chat.controller!.dispose);

    await tester.enterText(find.byType(TextField), 'keep this draft');
    await tester.pump();
    fixture.signedIn = false;
    await chat.controller!.refreshAuth();
    await untilPhase(chat.controller!, ChatPhase.signedOut);
    await tester.pump();

    expect(fieldText(tester), 'keep this draft');
    expect(find.text('keep this draft'), findsWidgets);
    expect(find.text(strings.signInRequired), findsOneWidget);
    expect(chat.controller!.canSend, isFalse);
    expect(find.text('keep this draft'), findsWidgets);
  });

  testWidgets('budget exceeded explains the limit and offers no send control', (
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

    expect(find.text(strings.budgetExceeded), findsOneWidget);
    expect(labeled(strings.sendLabel), findsNothing);
    expect(chat.controller!.canSend, isFalse);
  });

  testWidgets('signed out shows the sign-in message', (tester) async {
    final chat = await pumpChat(tester, fixture: ChatFixture(signedIn: false));
    addTearDown(chat.controller!.dispose);
    await untilPhase(chat.controller!, ChatPhase.signedOut);
    await tester.pump();

    expect(find.text(strings.signInRequired), findsOneWidget);
    expect(chat.controller!.canSend, isFalse);
    expectComposerReflectsCanSend(tester, chat.controller!);
  });

  testWidgets('retry is shown only after a provider error', (tester) async {
    final thinkingHold = Completer<void>();
    final thinking = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: ['Hi'],
            gates: [thinkingHold],
            response: const ModelResponse(content: 'Hi', finishReason: 'stop'),
          ),
        ],
      ),
    );
    addTearDown(thinking.controller!.dispose);
    await typeAndSend(tester, 'Hello');
    await untilPhase(thinking.controller!, ChatPhase.thinking);
    await tester.pump();
    expect(find.text(strings.errorRetryLabel), findsNothing);
    thinkingHold.complete();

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
    expect(find.text(strings.errorRetryLabel), findsOneWidget);
    expect(find.text('Partial'), findsOneWidget);

    final limited = await pumpChat(
      tester,
      fixture: ChatFixture(
        limits: const AgentLimits(maxSteps: 1),
        responses: const [
          ScriptedStreamResponse(
            response: ModelResponse(
              toolCalls: [
                ToolCall(
                  id: 'call-1',
                  name: 'lookup_status',
                  argumentsJson: '{"id":"1"}',
                ),
              ],
              finishReason: 'tool_calls',
            ),
          ),
        ],
      ),
    );
    addTearDown(limited.controller!.dispose);
    await typeAndSend(tester, 'Loop');
    await untilPhase(limited.controller!, ChatPhase.error);
    await tester.pump();
    expect(find.text(strings.errorRetryLabel), findsNothing);
    expect(find.text(strings.stepLimitReached), findsOneWidget);
    expect(limited.controller!.canRetry, isFalse);
  });

  testWidgets('leaving the screen stops the run', (tester) async {
    final hold = Completer<void>();
    final chat = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: ['Partial', ' more'],
            gates: [null, hold],
            response: const ModelResponse(
              content: 'Partial more',
              finishReason: 'stop',
            ),
          ),
        ],
      ),
    );
    final controller = chat.controller!;
    addTearDown(controller.dispose);

    await typeAndSend(tester, 'Hello');
    await untilPhase(controller, ChatPhase.responding);
    await tester.pump();
    expect(find.text('Partial'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    expect(controller.phase, ChatPhase.idle);
    expect(chat.provider.aborted, isTrue);
    final reply = controller.entries.whereType<AssistantMessageEntry>().single;
    expect(reply.text, 'Partial');
    expect(reply.status, AssistantMessageStatus.stopped);
    expect(controller.canSend, isTrue);
    hold.complete();
  });

  testWidgets(
    'the status banner is a live region and the streaming bubble is not',
    (tester) async {
      final hold = Completer<void>();
      final chat = await pumpChat(
        tester,
        fixture: ChatFixture(
          responses: [
            ScriptedStreamResponse(
              chunks: ['Partial', ' more'],
              gates: [null, hold],
              response: const ModelResponse(
                content: 'Partial more',
                finishReason: 'stop',
              ),
            ),
          ],
        ),
      );
      addTearDown(chat.controller!.dispose);

      await typeAndSend(tester, 'Hello');
      await untilPhase(chat.controller!, ChatPhase.responding);
      await tester.pump();

      expect(selfOrAncestorLive(tester, find.text(strings.responding)), isTrue);
      expect(selfOrAncestorLive(tester, find.text('Partial')), isFalse);
      hold.complete();
    },
  );

  testWidgets('nothing overflows at 200% text scale', (tester) async {
    final chat = await pumpChat(
      tester,
      textScale: 2,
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
    expect(find.byType(ErrorWidget), findsNothing);
  });
}

Finder actionCard() {
  const label = 'Lookup status';
  final running = find.text(ShikKitStrings.en.actionRunning(label));
  if (running.evaluate().isNotEmpty) return running;
  return find.text(ShikKitStrings.en.actionDone(label));
}

/// Controller whose tools block on per-tool gates, for tools that outlive a
/// frame. Each gate's tool takes one `id` string parameter.
AgentChatController gatedToolController(
  Iterable<(String, Completer<void>)> tools,
  List<ScriptedStreamResponse> responses,
) {
  final registry = AgentToolRegistry();
  for (final (name, gate) in tools) {
    registry.add(
      AgentTool(
        name: name,
        description: 'A gated tool.',
        params: [ParamSpec.string('id', 'Item id.')],
        handler: (args, _) async {
          await gate.future;
          return {'id': args['id'], 'status': 'ready'};
        },
      ),
    );
  }
  return AgentChatController(
    conversation: AgentConversation(
      provider: ScriptedStreamingProvider(responses),
      tools: registry,
      isAuthenticated: () => true,
    ),
  );
}

/// A turn whose only content is one tool call to [name].
ScriptedStreamResponse toolCallResponse(String name) {
  return ScriptedStreamResponse(
    response: ModelResponse(
      toolCalls: [
        ToolCall(id: 'call-$name', name: name, argumentsJson: '{"id":"42"}'),
      ],
      finishReason: 'tool_calls',
    ),
  );
}

/// A turn that streams [text] and completes with it.
ScriptedStreamResponse replyResponse(String text) {
  return ScriptedStreamResponse(
    chunks: [text],
    response: ModelResponse(content: text, finishReason: 'stop'),
  );
}

Finder labeled(String label) {
  return find.bySemanticsLabel(RegExp('^${RegExp.escape(label)}\$'));
}

Future<void> typeAndSend(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
  await tester.tap(labeled(ShikKitStrings.en.sendLabel));
  await tester.pump();
}

String fieldText(WidgetTester tester) {
  // Selectable transcript bubbles also build an EditableText, so the composer
  // field is the one inside the TextField.
  final field = find.descendant(
    of: find.byType(TextField),
    matching: find.byType(EditableText),
  );
  return tester.widget<EditableText>(field).controller.text;
}

void expectComposerReflectsCanSend(
  WidgetTester tester,
  AgentChatController controller,
) {
  final strings = ShikKitStrings.en;
  final send = labeled(strings.sendLabel);
  final stop = labeled(strings.stopLabel);
  if (controller.canStop) {
    expect(stop, findsOneWidget);
    expect(send, findsNothing);
    return;
  }
  expect(stop, findsNothing);
  if (controller.phase == ChatPhase.budgetExceeded) {
    expect(send, findsNothing);
    expect(controller.canSend, isFalse);
    return;
  }
  if (!controller.canSend) {
    if (send.evaluate().isEmpty) return;
    expect(controlEnabled(tester, strings.sendLabel), isFalse);
    return;
  }
  final blank = fieldText(tester).trim().isEmpty;
  expect(controlEnabled(tester, strings.sendLabel), isNot(blank));
}

bool controlEnabled(WidgetTester tester, String label) {
  final data = tester.getSemantics(labeled(label)).getSemanticsData();
  return semanticsEnabled(data);
}

Future<({String text, Color color})> bannerLook(
  WidgetTester tester,
  String text,
) async {
  final look = bannerLookIfPresent(tester, text);
  expect(look, isNotNull, reason: text);
  return look!;
}

({String text, Color color})? bannerLookIfPresent(
  WidgetTester tester,
  String text,
) {
  final finder = find.text(text);
  if (finder.evaluate().isEmpty) return null;
  final color = bannerColor(tester, finder);
  expect(color, isNotNull, reason: text);
  return (text: text, color: color!);
}

Color? bannerColor(WidgetTester tester, Finder finder) {
  Color? background;
  var foreground = tester.widget<Text>(finder).style?.color;
  tester.element(finder).visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    if (widget is ColoredBox) {
      background = widget.color;
      return false;
    }
    if (widget is DecoratedBox && widget.decoration is BoxDecoration) {
      final color = (widget.decoration as BoxDecoration).color;
      if (color != null) {
        background = color;
        return false;
      }
    }
    if (widget is Material && widget.color != null) {
      background = widget.color;
      return false;
    }
    return true;
  });
  return background ?? foreground;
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

Future<void> untilPhase(AgentChatController controller, ChatPhase phase) async {
  for (var i = 0; i < 30 && controller.phase != phase; i++) {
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
