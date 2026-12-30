import 'dart:async';
import 'dart:collection';

// Risk is declared in shikkit_annotations and is not exported by
// shikkit_core. This package does not depend on annotations directly.
// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
// ignore: implementation_imports
import 'package:shikkit_ui/src/view/status_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';

/// The status row's own settings (US3): running and waiting colours plus one
/// corner radius shared by every routine row, separate from the strips and
/// from the new block and button settings.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('status row colours', () {
    testWidgets('statusRunningSurface colours the running and held rows only', (
      tester,
    ) async {
      const runningColor = Color(0xFF123456);
      const thinkingColor = Color(0xFF778899);
      const waitingSurface = Color(0xFFABCDEF);
      const waitingOn = Color(0xFF102030);
      const fullOn = Color(0xFFF0F0F0);
      const labelColor = Color(0xFF404040);
      final looks = await _captureRoutine(
        tester,
        chatTheme: const AgentChatTheme(
          statusRunningSurface: runningColor,
          thinkingColor: thinkingColor,
          statusWaitingSurface: waitingSurface,
          statusWaitingOn: waitingOn,
          statusForegroundColor: fullOn,
          labelStyle: TextStyle(color: labelColor),
        ),
      );

      expect(looks['running']!.background, runningColor);
      expect(looks['held']!.background, runningColor);
      expect(looks['thinking']!.background, thinkingColor);
      expect(looks['responding']!.background, thinkingColor);
      expect(looks['waiting']!.background, waitingSurface);

      expect(looks['running']!.labelColor, fullOn);
      expect(looks['held']!.labelColor, fullOn);
      expect(looks['thinking']!.labelColor, fullOn);
      expect(looks['responding']!.labelColor, fullOn);
      expect(looks['waiting']!.labelColor, waitingOn);
    });

    testWidgets(
      'statusWaitingSurface and statusWaitingOn change only the waiting row',
      (tester) async {
        const runningColor = Color(0xFF2A3B4C);
        const thinkingColor = Color(0xFF51606E);
        const waitingSurface = Color(0xFFFDECEA);
        const waitingOn = Color(0xFF8A1C1C);
        const fullOn = Color(0xFFFDFDFD);
        const labelColor = Color(0xFF333333);
        final looks = await _captureRoutine(
          tester,
          chatTheme: const AgentChatTheme(
            statusRunningSurface: runningColor,
            thinkingColor: thinkingColor,
            statusWaitingSurface: waitingSurface,
            statusWaitingOn: waitingOn,
            statusForegroundColor: fullOn,
            labelStyle: TextStyle(color: labelColor),
          ),
        );

        final waiting = looks['waiting']!;
        expect(waiting.background, waitingSurface);
        expect(waiting.labelColor, waitingOn);
        expect(waiting.dotsColor, waitingOn);

        for (final phase in ['thinking', 'running', 'held', 'responding']) {
          final look = looks[phase]!;
          expect(look.background, isNot(waitingSurface), reason: phase);
          expect(look.labelColor, fullOn, reason: phase);
          expect(look.dotsColor, fullOn, reason: phase);
          expect(look.background, isNot(waitingOn), reason: phase);
        }
        expect(looks['thinking']!.background, thinkingColor);
        expect(looks['responding']!.background, thinkingColor);
        expect(looks['running']!.background, runningColor);
        expect(looks['held']!.background, runningColor);
      },
    );

    testWidgets(
      'actionBlock, confirmationBlock and confirmationButtons change no row',
      (tester) async {
        final looks = await _captureRoutine(
          tester,
          chatTheme: const AgentChatTheme(
            actionBlock: ChatBlockStyle(
              backgroundColor: Color(0xFF102030),
              borderColor: Color(0xFF405060),
              borderRadius: BorderRadius.all(Radius.circular(3)),
              padding: EdgeInsets.all(17),
            ),
            confirmationBlock: ChatBlockStyle(
              backgroundColor: Color(0xFF203040),
              borderColor: Color(0xFF506070),
              borderRadius: BorderRadius.all(Radius.circular(5)),
              padding: EdgeInsets.all(19),
            ),
            confirmationButtons: ConfirmationButtonsStyle(
              accept: ButtonStyle(
                backgroundColor: WidgetStatePropertyAll(Color(0xFF304050)),
              ),
              reject: ButtonStyle(
                foregroundColor: WidgetStatePropertyAll(Color(0xFF607080)),
              ),
              layout: ConfirmationButtonsLayout.stacked,
            ),
          ),
        );
        final context = tester.element(find.byType(AgentChatView));
        final resolved = AgentChatTheme.of(context);
        final scheme = Theme.of(context).colorScheme;
        final fullOn =
            resolved.statusForegroundColor ??
            resolved.labelStyle?.color ??
            scheme.onSurface;
        final waitingBackground = Color.alphaBlend(
          resolved.rejectColor!.withValues(alpha: 0.22),
          resolved.cardColor!,
        );
        final waitingOn =
            resolved.statusWaitingOn ??
            resolved.labelStyle?.color ??
            scheme.onSurface;

        expect(looks['thinking']!.background, resolved.thinkingColor);
        expect(looks['responding']!.background, resolved.thinkingColor);
        expect(looks['running']!.background, resolved.acceptColor);
        expect(looks['held']!.background, resolved.acceptColor);
        expect(looks['waiting']!.background, waitingBackground);
        for (final phase in ['thinking', 'running', 'held', 'responding']) {
          expect(looks[phase]!.labelColor, fullOn, reason: phase);
          expect(looks[phase]!.dotsColor, fullOn, reason: phase);
        }
        expect(looks['waiting']!.labelColor, waitingOn);
        expect(looks['waiting']!.dotsColor, waitingOn);
        for (final look in looks.values) {
          expect(look.hasDecoratedBox, isFalse);
          expect(look.radius, isNull);
        }
      },
    );
  });

  group('status row radius', () {
    testWidgets('unset radius keeps square corners on every routine row', (
      tester,
    ) async {
      final looks = await _captureRoutine(
        tester,
        chatTheme: const AgentChatTheme(),
      );
      for (final phase in [
        'thinking',
        'running',
        'held',
        'responding',
        'waiting',
      ]) {
        final look = looks[phase]!;
        expect(look.hasDecoratedBox, isFalse, reason: phase);
        expect(look.radius, isNull, reason: phase);
      }
    });

    const directionalRadius = BorderRadiusDirectional.only(
      topStart: Radius.circular(11),
      bottomEnd: Radius.circular(4),
    );

    for (final source in ['view', 'ThemeData']) {
      for (final direction in TextDirection.values) {
        testWidgets(
          'statusRowBorderRadius applies to every routine row ($source, ${direction.name})',
          (tester) async {
            final scheme = ColorScheme.fromSeed(
              seedColor: const Color(0xFF00695C),
            );
            final looks = await _captureRoutine(
              tester,
              chatTheme: source == 'view'
                  ? const AgentChatTheme(
                      statusRowBorderRadius: directionalRadius,
                    )
                  : null,
              theme: source == 'ThemeData'
                  ? ThemeData(
                      colorScheme: scheme,
                      extensions: const [
                        AgentChatTheme(
                          statusRowBorderRadius: directionalRadius,
                        ),
                      ],
                    )
                  : null,
              direction: direction,
            );
            final expected = directionalRadius.resolve(direction);
            for (final phase in [
              'thinking',
              'running',
              'held',
              'responding',
              'waiting',
            ]) {
              final look = looks[phase]!;
              expect(look.hasDecoratedBox, isTrue, reason: phase);
              expect(look.radius, isNotNull, reason: phase);
              expect(look.radius!.resolve(direction), expected, reason: phase);
            }
          },
        );
      }
    }

    for (final source in ['view', 'ThemeData']) {
      for (final direction in TextDirection.values) {
        testWidgets(
          'statusRowBorderRadius applies on two-line rows ($source, ${direction.name})',
          (tester) async {
            final scheme = ColorScheme.fromSeed(
              seedColor: const Color(0xFF00695C),
            );
            final looks = await _captureRoutine(
              tester,
              chatTheme: source == 'view'
                  ? const AgentChatTheme(
                      statusRowBorderRadius: directionalRadius,
                    )
                  : null,
              theme: source == 'ThemeData'
                  ? ThemeData(
                      colorScheme: scheme,
                      extensions: const [
                        AgentChatTheme(
                          statusRowBorderRadius: directionalRadius,
                        ),
                      ],
                    )
                  : null,
              direction: direction,
              textScale: 2,
              size: const Size(320, 1800),
              actionLabel: 'Look up the status of one item in the warehouse',
            );
            final expected = directionalRadius.resolve(direction);
            for (final phase in [
              'thinking',
              'running',
              'held',
              'responding',
              'waiting',
            ]) {
              final look = looks[phase]!;
              expect(look.hasDecoratedBox, isTrue, reason: phase);
              expect(look.radius!.resolve(direction), expected, reason: phase);
            }
            // The one-line thinking row and the two-line action and waiting
            // rows all keep their radius.
            expect(looks['thinking']!.labelHeight, lessThanOrEqualTo(40));
            for (final phase in ['running', 'held', 'waiting']) {
              expect(
                looks[phase]!.labelHeight,
                greaterThan(40),
                reason: '$phase wraps onto at least two lines',
              );
            }
          },
        );
      }
    }

    testWidgets(
      'statusRowBorderRadius leaves the error, budget and sign-in strips alone',
      (tester) async {
        const rowRadius = BorderRadius.all(Radius.circular(3));
        Future<void> checkStrip(
          WidgetTester tester, {
          required ChatFixture fixture,
          required String label,
          required Color Function(ColorScheme scheme) expectedColor,
          required ChatPhase phase,
        }) async {
          await pumpChat(
            tester,
            fixture: fixture,
            chatTheme: const AgentChatTheme(statusRowBorderRadius: rowRadius),
          );
          final controller = fixture.controller!;
          addTearDown(controller.dispose);
          if (controller.phase != phase) {
            await _send(tester, 'Go');
          }
          for (var i = 0; i < 60 && controller.phase != phase; i++) {
            await tester.pump();
          }
          expect(controller.phase, phase);
          await tester.pump();
          final strip = find.descendant(
            of: find.byType(StatusBanner),
            matching: find.byWidgetPredicate(
              (widget) => widget is Material && widget.elevation > 0,
            ),
          );
          expect(strip, findsOneWidget, reason: label);
          final material = tester.widget<Material>(strip);
          final context = tester.element(find.byType(AgentChatView));
          final resolved = AgentChatTheme.of(context);
          final scheme = Theme.of(context).colorScheme;
          expect(material.shape, same(resolved.statusShape), reason: label);
          expect(material.color, expectedColor(scheme), reason: label);
          final shape = material.shape as RoundedRectangleBorder;
          expect(
            shape.borderRadius.resolve(TextDirection.ltr),
            BorderRadius.circular(16),
            reason: label,
          );
        }

        final failed = ChatFixture(
          responses: [
            ScriptedStreamResponse(
              chunks: _ChunksThatFailAfterFirst('Partial'),
              response: const ModelResponse(
                content: 'Partial',
                finishReason: 'stop',
              ),
            ),
          ],
        );
        await checkStrip(
          tester,
          fixture: failed,
          label: 'error',
          phase: ChatPhase.error,
          expectedColor: (scheme) => scheme.errorContainer,
        );
        final budget = ChatFixture(
          budget: ConversationBudgetGuard(
            0,
            const Pricing(inputPerMillionTokens: 1, outputPerMillionTokens: 1),
          ),
        );
        await checkStrip(
          tester,
          fixture: budget,
          label: 'budget',
          phase: ChatPhase.budgetExceeded,
          expectedColor: (scheme) => scheme.tertiaryContainer,
        );
        final signedOut = ChatFixture(signedIn: false);
        await checkStrip(
          tester,
          fixture: signedOut,
          label: 'signed out',
          phase: ChatPhase.signedOut,
          expectedColor: (scheme) => scheme.secondaryContainer,
        );
      },
    );
  });
}

class _RowLook {
  const _RowLook({
    required this.label,
    required this.background,
    required this.radius,
    required this.hasDecoratedBox,
    required this.labelColor,
    required this.dotsColor,
    required this.labelHeight,
  });

  final String label;
  final Color background;
  final BorderRadiusGeometry? radius;
  final bool hasDecoratedBox;
  final Color labelColor;
  final Color dotsColor;
  final double labelHeight;
}

Finder _rowLabel(String label) {
  return find.descendant(
    of: find.byType(StatusBanner),
    matching: find.text(label),
  );
}

_RowLook _look(WidgetTester tester, String label) {
  final labelFinder = _rowLabel(label);
  expect(labelFinder, findsOneWidget, reason: 'status row "$label"');
  Color? color;
  BorderRadiusGeometry? radius;
  var hasDecoratedBox = false;
  tester.element(labelFinder).visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    if (widget is ColoredBox) {
      color = widget.color;
      return false;
    }
    if (widget is DecoratedBox && widget.decoration is BoxDecoration) {
      final decoration = widget.decoration as BoxDecoration;
      if (decoration.color != null) {
        color = decoration.color;
        radius = decoration.borderRadius;
        hasDecoratedBox = true;
        return false;
      }
    }
    return true;
  });
  expect(color, isNotNull, reason: 'background for "$label"');
  final dots = find.descendant(
    of: find.byType(StatusBanner),
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is Container &&
          widget.decoration is BoxDecoration &&
          (widget.decoration as BoxDecoration).shape == BoxShape.circle,
    ),
  );
  expect(dots, findsWidgets);
  final dotDecoration =
      tester.widget<Container>(dots.first).decoration as BoxDecoration;
  final text = tester.widget<Text>(labelFinder);
  return _RowLook(
    label: label,
    background: color!,
    radius: radius,
    hasDecoratedBox: hasDecoratedBox,
    labelColor: text.style!.color!,
    dotsColor: dotDecoration.color!,
    labelHeight: tester.getSize(labelFinder).height,
  );
}

Future<void> _send(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField).first, text);
  await tester.pump();
  await tester.tap(find.bySemanticsLabel(ShikKitStrings.en.sendLabel));
  await tester.pump();
}

Future<void> _untilPhase(
  WidgetTester tester,
  AgentChatController controller,
  ChatPhase phase,
) async {
  for (var i = 0; i < 60 && controller.phase != phase; i++) {
    await tester.pump();
  }
  expect(controller.phase, phase);
  await tester.pump();
}

Future<Map<String, _RowLook>> _captureRoutine(
  WidgetTester tester, {
  AgentChatTheme? chatTheme,
  ThemeData? theme,
  TextDirection direction = TextDirection.ltr,
  double textScale = 1,
  Size size = const Size(800, 1800),
  String? actionLabel,
}) async {
  const strings = ShikKitStrings.en;
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final beforeTool = Completer<void>();
  final beforeChunk = Completer<void>();
  final beforeDone = Completer<void>();
  final toolGate = Completer<void>();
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
                argumentsJson: '{"id":"1"}',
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
        const ScriptedStreamResponse(
          response: ModelResponse(
            toolCalls: [
              ToolCall(
                id: 'call-submit',
                name: 'submit_request',
                argumentsJson: '{"id":"1","note":"ready"}',
              ),
            ],
            finishReason: 'tool_calls',
          ),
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
        )
        ..add(
          AgentTool(
            name: 'submit_request',
            description: 'Submit a request for one item.',
            params: [
              ParamSpec.string('id', 'Item id.'),
              ParamSpec.string('note', 'Note to attach.'),
            ],
            risk: Risk.critical,
            handler: (args, _) => {'submitted': true},
          ),
        ),
      isAuthenticated: () => true,
    ),
  );
  addTearDown(controller.dispose);
  final actions = actionLabel == null
      ? const <String, ActionPresentation>{}
      : {'lookup_status': ActionPresentation(label: (context) => actionLabel)};
  await pumpChat(
    tester,
    controller: controller,
    chatTheme: chatTheme,
    theme: theme,
    textDirection: direction,
    textScale: textScale,
    actions: actions,
  );
  final looks = <String, _RowLook>{};

  await _send(tester, 'Hello');
  await _untilPhase(tester, controller, ChatPhase.thinking);
  await tester.pump();
  looks['thinking'] = _look(tester, strings.thinking);

  beforeTool.complete();
  await _untilPhase(tester, controller, ChatPhase.runningAction);
  await tester.pump();
  final actionName = actionLabel ?? 'Lookup status';
  final runningLabel = strings.runningAction(actionName);
  looks['running'] = _look(tester, runningLabel);

  toolGate.complete();
  var sawHeld = false;
  for (var i = 0; i < 80 && !sawHeld; i++) {
    await tester.pump(Duration.zero);
    if (controller.phase != ChatPhase.runningAction &&
        _rowLabel(runningLabel).evaluate().isNotEmpty) {
      looks['held'] = _look(tester, runningLabel);
      sawHeld = true;
    }
  }
  expect(sawHeld, isTrue, reason: 'held action-finished line appears');

  await _untilPhase(tester, controller, ChatPhase.thinking);
  for (
    var i = 0;
    i < 20 && _rowLabel(strings.thinking).evaluate().isEmpty;
    i++
  ) {
    await tester.pump();
  }
  expect(_rowLabel(strings.thinking), findsOneWidget);

  beforeChunk.complete();
  await _untilPhase(tester, controller, ChatPhase.responding);
  await tester.pump();
  looks['responding'] = _look(tester, strings.responding);

  beforeDone.complete();
  await _untilPhase(tester, controller, ChatPhase.idle);
  await tester.pump();

  unawaited(controller.send('Submit'));
  await _untilPhase(tester, controller, ChatPhase.awaitingConfirmation);
  await tester.pump();
  looks['waiting'] = _look(tester, strings.waitingForConfirmation);
  return looks;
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
