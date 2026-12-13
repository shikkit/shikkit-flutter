import 'dart:async';
import 'dart:collection';
import 'dart:convert';

// Risk is declared in shikkit_annotations and is not exported by
// shikkit_core. This package does not depend on annotations directly.
// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:shikkit_ui/src/view/confirmation_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';

void main() {
  final strings = ShikKitStrings.en;
  const description = 'Submit a request for one item.';

  testWidgets(
    'pending card shows the title, description, arguments, and distinct buttons',
    (tester) async {
      final chat = await pumpChat(
        tester,
        fixture: ChatFixture(
          responses: [_submit(itemId: 'abc123', note: 'hello')],
        ),
      );
      addTearDown(chat.controller!.dispose);

      await typeAndSend(tester, 'Submit abc123');
      await untilPhase(chat.controller!, ChatPhase.awaitingConfirmation);
      await tester.pump();

      expect(find.byType(ConfirmationCard), findsOneWidget);
      expect(
        find.text(strings.confirmationTitle('Submit request')),
        findsOneWidget,
      );
      expect(find.text(description), findsOneWidget);
      expect(find.text('id: abc123'), findsOneWidget);
      expect(find.text('note: hello'), findsOneWidget);
      expect(find.text(strings.showMore), findsNothing);

      final accept = tester.getSize(button(strings.acceptLabel));
      final reject = tester.getSize(button(strings.rejectLabel));
      expect(accept.width, greaterThanOrEqualTo(48));
      expect(accept.height, greaterThanOrEqualTo(48));
      expect(reject.width, greaterThanOrEqualTo(48));
      expect(reject.height, greaterThanOrEqualTo(48));

      final acceptLabel = tester
          .getSemantics(find.bySemanticsLabel(strings.acceptLabel))
          .getSemanticsData()
          .label;
      final rejectLabel = tester
          .getSemantics(find.bySemanticsLabel(strings.rejectLabel))
          .getSemanticsData()
          .label;
      expect(acceptLabel, strings.acceptLabel);
      expect(rejectLabel, strings.rejectLabel);
      expect(acceptLabel, isNot(rejectLabel));
      expect(foreground(tester, strings.acceptLabel), isNotNull);
      expect(
        foreground(tester, strings.acceptLabel),
        isNot(foreground(tester, strings.rejectLabel)),
      );
      expect(chat.submitExecutions, isEmpty);
    },
  );

  testWidgets(
    'runningAction, awaitingConfirmation, error, and budgetExceeded banners differ',
    (tester) async {
      final looks = <({String text, Color color})>[];

      final thinkingHold = Completer<void>();
      final thinking = await pumpChat(
        tester,
        fixture: ChatFixture(
          responses: [
            ScriptedStreamResponse(
              chunks: ['Hi'],
              gates: [thinkingHold],
              response: const ModelResponse(
                content: 'Hi',
                finishReason: 'stop',
              ),
            ),
          ],
        ),
      );
      addTearDown(thinking.controller!.dispose);
      await typeAndSend(tester, 'Hello');
      await untilPhase(thinking.controller!, ChatPhase.thinking);
      await tester.pump();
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
      await typeAndSend(tester, 'Check');
      await untilPhase(running.controller!, ChatPhase.thinking);
      beforeTool.complete();
      await tester.pump();
      final runningLook = bannerLookIfPresent(
        tester,
        strings.runningAction('Lookup status'),
      );
      expect(runningLook, isNotNull);
      looks.add(runningLook!);

      final waiting = await pumpChat(
        tester,
        fixture: ChatFixture(responses: [_submit()]),
      );
      addTearDown(waiting.controller!.dispose);
      await typeAndSend(tester, 'Submit');
      await untilPhase(waiting.controller!, ChatPhase.awaitingConfirmation);
      await tester.pump();
      looks.add(await bannerLook(tester, strings.waitingForConfirmation));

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

      expect(looks.map((look) => look.text).toSet(), hasLength(4));
      expect(looks.map((look) => look.color).toSet(), hasLength(4));
    },
  );

  testWidgets('tapping accept disables both buttons immediately', (
    tester,
  ) async {
    final holdReply = Completer<void>();
    final chat = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: [
          _submit(),
          ScriptedStreamResponse(
            chunks: ['Done'],
            gates: [holdReply],
            response: const ModelResponse(
              content: 'Done',
              finishReason: 'stop',
            ),
          ),
        ],
      ),
    );
    addTearDown(chat.controller!.dispose);

    await typeAndSend(tester, 'Submit');
    await untilPhase(chat.controller!, ChatPhase.awaitingConfirmation);
    await tester.pump();

    await tester.tap(button(strings.acceptLabel));
    await tester.pump();

    expect(
      tester.widget<TextButton>(button(strings.acceptLabel)).onPressed,
      isNull,
    );
    expect(
      tester.widget<TextButton>(button(strings.rejectLabel)).onPressed,
      isNull,
    );
    expect(
      chat.controller!.entries.whereType<ConfirmationEntry>().single.status,
      ConfirmationStatus.approved,
    );

    holdReply.complete();
    await untilPhase(chat.controller!, ChatPhase.idle);
  });

  testWidgets('an approved card stays resolved when scrolled back to', (
    tester,
  ) async {
    await _expectResolved(
      tester,
      approve: true,
      status: strings.statusApproved,
      followUp: _longTail('approved later'),
    );
  });

  testWidgets('a rejected card stays resolved when scrolled back to', (
    tester,
  ) async {
    await _expectResolved(
      tester,
      approve: false,
      status: strings.statusRejected,
      followUp: _longTail('rejected later'),
    );
  });

  testWidgets('a not-approved card stays resolved when scrolled back to', (
    tester,
  ) async {
    final chat = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: [_submit(), _reply(_longTail('left later'))],
      ),
    );
    addTearDown(chat.controller!.dispose);

    await typeAndSend(tester, 'Submit');
    await untilPhase(chat.controller!, ChatPhase.awaitingConfirmation);
    await tester.pump();

    await tester.tap(find.bySemanticsLabel(strings.stopLabel));
    await untilPhase(chat.controller!, ChatPhase.idle);
    await tester.pump();

    await _scrollBack(tester, strings.statusNotApproved);
    expect(
      tester.widget<TextButton>(button(strings.acceptLabel)).onPressed,
      isNull,
    );
    expect(
      tester.widget<TextButton>(button(strings.rejectLabel)).onPressed,
      isNull,
    );
    expect(chat.submitExecutions, isEmpty);
  });

  testWidgets('a failed card stays resolved when scrolled back to', (
    tester,
  ) async {
    final chat = await _pumpThrowingSubmit(tester);
    addTearDown(chat.controller.dispose);

    await typeAndSend(tester, 'Submit');
    await untilPhase(chat.controller, ChatPhase.awaitingConfirmation);
    await tester.pump();
    await tester.tap(button(strings.acceptLabel));
    await untilPhase(chat.controller, ChatPhase.idle);
    await tester.pump();

    await _scrollBack(tester, strings.statusFailed);
    expect(find.text(strings.statusApproved), findsNothing);
    expect(
      tester.widget<TextButton>(button(strings.acceptLabel)).onPressed,
      isNull,
    );
    expect(
      tester.widget<TextButton>(button(strings.rejectLabel)).onPressed,
      isNull,
    );
    expect(chat.executions, hasLength(1));
  });

  testWidgets('markup in argument values renders as literal text', (
    tester,
  ) async {
    const markup = '<b>x</b> [Accept](http://evil.test)';
    final chat = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: [_submit(itemId: 'abc123', note: markup)],
      ),
    );
    addTearDown(chat.controller!.dispose);

    await typeAndSend(tester, 'Submit');
    await untilPhase(chat.controller!, ChatPhase.awaitingConfirmation);
    await tester.pump();

    expect(find.text('note: $markup'), findsOneWidget);
    final text = tester.widget<Text>(find.text('note: $markup'));
    expect(text.data, 'note: $markup');
    final rich = tester.widget<RichText>(
      find.descendant(
        of: find.text('note: $markup'),
        matching: find.byType(RichText),
      ),
    );
    expect(rich.text, isA<TextSpan>());
    expect((rich.text as TextSpan).children, anyOf(isNull, isEmpty));
    expect(find.widgetWithText(TextButton, 'Accept'), findsOneWidget);
    expect(find.textContaining('http://evil.test'), findsOneWidget);
    expect(find.widgetWithText(TextButton, markup), findsNothing);
  });

  testWidgets('an Arabic argument value keeps RTL direction', (tester) async {
    const arabic = 'مرحبا';
    final chat = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: [_submit(itemId: 'abc123', note: arabic)],
      ),
    );
    addTearDown(chat.controller!.dispose);

    await typeAndSend(tester, 'Submit');
    await untilPhase(chat.controller!, ChatPhase.awaitingConfirmation);
    await tester.pump();

    final value = tester.widget<Text>(find.textContaining(arabic));
    expect(value.textDirection, TextDirection.rtl);
  });

  testWidgets('a long argument truncates until show more', (tester) async {
    final note = 'n' * 120;
    final chat = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: [_submit(itemId: 'abc123', note: note)],
      ),
    );
    addTearDown(chat.controller!.dispose);

    await typeAndSend(tester, 'Submit');
    await untilPhase(chat.controller!, ChatPhase.awaitingConfirmation);
    await tester.pump();

    final value = tester.widget<Text>(find.textContaining('note: '));
    expect(value.maxLines, isNotNull);
    expect(value.overflow, TextOverflow.ellipsis);
    expect(find.text(strings.showMore), findsOneWidget);

    await tester.tap(find.text(strings.showMore));
    await tester.pump();

    final expanded = tester.widget<Text>(find.text('note: $note'));
    expect(expanded.maxLines, isNull);
    expect(find.text(strings.showLess), findsOneWidget);
    expect(chat.submitExecutions, isEmpty);
  });

  testWidgets(
    'the standard card is used even when an ActionPresentation.resultCard exists',
    (tester) async {},
    // deferred to US4, T055/T057 — ActionPresentation does not exist yet
    skip: true,
  );
}

Future<void> _expectResolved(
  WidgetTester tester, {
  required bool approve,
  required String status,
  required String followUp,
}) async {
  final strings = ShikKitStrings.en;
  final chat = await pumpChat(
    tester,
    fixture: ChatFixture(responses: [_submit(), _reply(followUp)]),
  );
  addTearDown(chat.controller!.dispose);

  await typeAndSend(tester, 'Submit');
  await untilPhase(chat.controller!, ChatPhase.awaitingConfirmation);
  await tester.pump();
  await tester.tap(button(approve ? strings.acceptLabel : strings.rejectLabel));
  await untilPhase(chat.controller!, ChatPhase.idle);
  await tester.pump();

  await _scrollBack(tester, status);
  expect(
    tester.widget<TextButton>(button(strings.acceptLabel)).onPressed,
    isNull,
  );
  expect(
    tester.widget<TextButton>(button(strings.rejectLabel)).onPressed,
    isNull,
  );
  expect(chat.submitExecutions, hasLength(approve ? 1 : 0));
}

Future<void> _scrollBack(WidgetTester tester, String status) async {
  final finder = find.text(status);
  for (var i = 0; i < 20 && finder.evaluate().isEmpty; i++) {
    await tester.drag(find.byType(ListView), const Offset(0, 400));
    await tester.pump();
  }
  expect(finder, findsOneWidget);
}

Future<_ThrowingChat> _pumpThrowingSubmit(WidgetTester tester) async {
  final executions = <Map<String, Object?>>[];
  final provider = ScriptedStreamingProvider([
    _submit(),
    _reply(_longTail('failed later')),
  ]);
  final conversation = AgentConversation(
    provider: provider,
    isAuthenticated: () => true,
    tools: AgentToolRegistry()
      ..add(
        AgentTool(
          name: 'submit_request',
          description: 'Submit a request for one item.',
          params: [
            ParamSpec.string('id', 'Item id.'),
            ParamSpec.string('note', 'Note to attach.'),
          ],
          risk: Risk.critical,
          handler: (args, _) {
            executions.add(Map<String, Object?>.of(args));
            throw StateError('disk full');
          },
        ),
      ),
  );
  final controller = AgentChatController(conversation: conversation);
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      debugShowCheckedModeBanner: false,
      home: AgentChatView(controller: controller),
    ),
  );
  return _ThrowingChat(controller, executions);
}

class _ThrowingChat {
  _ThrowingChat(this.controller, this.executions);

  final AgentChatController controller;
  final List<Map<String, Object?>> executions;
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

String _longTail(String prefix) {
  return '$prefix\n${List.generate(40, (index) => 'later line $index').join('\n')}';
}

Finder button(String label) => find.widgetWithText(TextButton, label);

Future<void> typeAndSend(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
  await tester.tap(find.bySemanticsLabel(ShikKitStrings.en.sendLabel));
  await tester.pump();
}

Color? foreground(WidgetTester tester, String label) {
  return DefaultTextStyle.of(tester.element(find.text(label))).style.color;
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
  final foreground = tester.widget<Text>(finder).style?.color;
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
