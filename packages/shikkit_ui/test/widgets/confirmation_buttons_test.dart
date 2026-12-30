import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
// Restore seam is hidden from the package export on purpose.
// ignore: implementation_imports
import 'package:shikkit_ui/src/controller/agent_chat_controller.dart'
    as controller_src;
// ignore: implementation_imports
import 'package:shikkit_ui/src/view/confirmation_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/contrast.dart';
import '../support/semantics_flags.dart';

const Color _confirmBg = Color(0xFF203040);
const Color _confirmBorder = Color(0xFFB07030);
const BorderRadiusGeometry _confirmRadius = BorderRadius.all(
  Radius.circular(7),
);
const EdgeInsetsGeometry _confirmPadding = EdgeInsetsDirectional.fromSTEB(
  11,
  7,
  13,
  9,
);
const ChatBlockStyle _styledConfirmation = ChatBlockStyle(
  backgroundColor: _confirmBg,
  borderColor: _confirmBorder,
  borderRadius: _confirmRadius,
  padding: _confirmPadding,
);

class _BlockFrame {
  const _BlockFrame({
    required this.decoration,
    required this.rect,
    required this.contentRect,
    required this.padding,
  });

  final Decoration decoration;
  final Rect rect;
  final Rect contentRect;
  final EdgeInsets padding;
}

_BlockFrame _blockOf(WidgetTester tester, Finder content) {
  Element? blockElement;
  Element? paddingElement;
  tester.element(content).visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    if (widget is Padding && paddingElement == null) {
      paddingElement = ancestor;
    }
    if (widget is DecoratedBox) {
      blockElement = ancestor;
      return false;
    }
    return true;
  });
  expect(blockElement, isNotNull, reason: 'No block frame around $content.');
  final box = blockElement!.renderObject! as RenderBox;
  final rect = box.localToGlobal(Offset.zero) & box.size;
  expect(
    paddingElement,
    isNotNull,
    reason: 'No block padding around $content.',
  );
  final padding = (paddingElement!.widget as Padding).padding.resolve(
    Directionality.of(paddingElement!),
  );
  Rect? contentRect;
  paddingElement!.visitChildElements((child) {
    final renderObject = child.renderObject;
    if (renderObject is RenderBox && renderObject.hasSize) {
      contentRect = renderObject.localToGlobal(Offset.zero) & renderObject.size;
    }
  });
  expect(contentRect, isNotNull, reason: 'No block child around $content.');
  return _BlockFrame(
    decoration: (blockElement!.widget as DecoratedBox).decoration,
    rect: rect,
    contentRect: contentRect!,
    padding: padding,
  );
}

void _expectInsets(
  _BlockFrame frame, {
  required double start,
  required double top,
  required double end,
  required double bottom,
}) {
  expect(
    frame.contentRect.left - frame.rect.left,
    closeTo(start, 0.5),
    reason: 'content start inset',
  );
  expect(
    frame.contentRect.top - frame.rect.top,
    closeTo(top, 0.5),
    reason: 'content top inset',
  );
  expect(
    frame.rect.right - frame.contentRect.right,
    closeTo(end, 0.5),
    reason: 'content end inset',
  );
  expect(
    frame.rect.bottom - frame.contentRect.bottom,
    closeTo(bottom, 0.5),
    reason: 'content bottom inset',
  );
}

void _expectPlain(_BlockFrame frame) {
  expect(frame.decoration, isA<BoxDecoration>());
  final decoration = frame.decoration as BoxDecoration;
  expect(decoration.color, isNull);
  expect(decoration.border, isNull);
  expect(decoration.boxShadow, anyOf(isNull, isEmpty));
}

Finder _button(String label) => find.widgetWithText(TextButton, label);

ButtonStyle _buttonStyle(WidgetTester tester, String label) {
  final button = tester.widget<TextButton>(_button(label));
  expect(button.style, isNotNull);
  return button.style!;
}

Color? _textColor(WidgetTester tester, String label) {
  final finder = find.text(label);
  final widget = tester.widget<Text>(finder);
  return widget.style?.color ??
      DefaultTextStyle.of(tester.element(finder)).style.color;
}

double _opacityAround(WidgetTester tester, String label) {
  final opacity = tester.widget<Opacity>(
    find.ancestor(of: _button(label), matching: find.byType(Opacity)).first,
  );
  return opacity.opacity;
}

bool _buttonEnabled(WidgetTester tester, String label) {
  final data = tester
      .getSemantics(find.bySemanticsLabel(label))
      .getSemanticsData();
  return semanticsEnabled(data);
}

Map<String, Object?> _visuals(ButtonStyle style, Set<WidgetState> states) {
  return <String, Object?>{
    'textStyle': style.textStyle?.resolve(states),
    'backgroundColor': style.backgroundColor?.resolve(states),
    'foregroundColor': style.foregroundColor?.resolve(states),
    'overlayColor': style.overlayColor?.resolve(states),
    'shadowColor': style.shadowColor?.resolve(states),
    'surfaceTintColor': style.surfaceTintColor?.resolve(states),
    'elevation': style.elevation?.resolve(states),
    'padding': style.padding?.resolve(states),
    'minimumSize': style.minimumSize?.resolve(states),
    'fixedSize': style.fixedSize?.resolve(states),
    'maximumSize': style.maximumSize?.resolve(states),
    'iconColor': style.iconColor?.resolve(states),
    'iconSize': style.iconSize?.resolve(states),
    'side': style.side?.resolve(states),
    'shape': style.shape?.resolve(states),
    'visualDensity': style.visualDensity,
    'tapTargetSize': style.tapTargetSize,
  };
}

Color _statusBackground(WidgetTester tester, String label) {
  final finder = find.text(label);
  Color? color;
  tester.element(finder).visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    if (widget is ColoredBox) {
      color = widget.color;
      return false;
    }
    if (widget is DecoratedBox && widget.decoration is BoxDecoration) {
      final boxColor = (widget.decoration as BoxDecoration).color;
      if (boxColor != null) {
        color = boxColor;
        return false;
      }
    }
    return true;
  });
  expect(color, isNotNull, reason: 'No status row background for "$label".');
  return color!;
}

Color _statusTextColor(WidgetTester tester, String label) {
  final style = tester.widget<Text>(find.text(label)).style;
  expect(style?.color, isNotNull, reason: 'No status text color for "$label".');
  return style!.color!;
}

ScriptedStreamResponse _submit() {
  return const ScriptedStreamResponse(
    response: ModelResponse(
      toolCalls: [
        ToolCall(
          id: 'call-submit',
          name: 'submit_request',
          argumentsJson: '{"id":"item-7","note":"ready"}',
        ),
      ],
      finishReason: 'tool_calls',
    ),
  );
}

ScriptedStreamResponse _lookup() {
  return const ScriptedStreamResponse(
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
  );
}

ScriptedStreamResponse _reply(String text) {
  return ScriptedStreamResponse(
    chunks: [text],
    response: ModelResponse(content: text, finishReason: 'stop'),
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

Future<void> _settleIdle(
  WidgetTester tester,
  AgentChatController controller,
) async {
  for (var i = 0; i < 80 && controller.phase != ChatPhase.idle; i++) {
    await tester.pump();
  }
  expect(controller.phase, ChatPhase.idle);
  await tester.pump();
}

void _setSize(WidgetTester tester, {Size size = const Size(800, 1800)}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<ChatFixture> _pumpPendingChat(
  WidgetTester tester, {
  AgentChatTheme? chatTheme,
  ThemeData? theme,
  TextDirection textDirection = TextDirection.ltr,
  double textScale = 1,
  List<ScriptedStreamResponse>? responses,
}) async {
  _setSize(tester);
  final fixture = ChatFixture(
    responses: responses ?? [_submit(), _reply('Done')],
  );
  await pumpChat(
    tester,
    fixture: fixture,
    chatTheme: chatTheme,
    theme: theme,
    textDirection: textDirection,
    textScale: textScale,
  );
  return fixture;
}

class _CardRun {
  _CardRun(this.entry, this.calls);

  final ConfirmationEntry entry;
  final List<int> calls;
}

var _nextCardId = 0;

Future<_CardRun> _pumpCard(
  WidgetTester tester, {
  AgentChatTheme? chatTheme,
  ThemeData? theme,
  ShikKitStrings strings = ShikKitStrings.en,
  TextDirection textDirection = TextDirection.ltr,
  double textScale = 1,
  double? width,
  Size viewSize = const Size(800, 1800),
}) async {
  _setSize(tester, size: viewSize);
  final calls = <int>[0, 0];
  final id = 'conf-${_nextCardId++}';
  final entry = ConfirmationEntry(
    id: id,
    request: const ConfirmationRequest(
      toolCallId: 'call-1',
      actionName: 'submit_request',
      description: 'Submit a request for one item.',
      arguments: {'id': 'item-7', 'note': 'ready'},
      idempotencyKey: 'idem-1',
    ),
  );
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme,
      home: Builder(
        builder: (context) {
          Widget child = ShikKitLocalizations(
            strings: strings,
            child: AgentChatTheme.wrap(
              theme: chatTheme ?? const AgentChatTheme(),
              child: ConfirmationCard(
                key: ValueKey(id),
                entry: entry,
                onAccept: () => calls[0]++,
                onReject: () => calls[1]++,
              ),
            ),
          );
          child = Directionality(textDirection: textDirection, child: child);
          child = MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child,
          );
          if (width != null) {
            child = Center(
              child: SizedBox(width: width, child: child),
            );
          }
          return Scaffold(body: child);
        },
      ),
    ),
  );
  await tester.pump();
  return _CardRun(entry, calls);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const strings = ShikKitStrings.en;

  setUp(() {
    controller_src.chatRestoreClock = () => DateTime.now();
  });

  tearDown(() {
    controller_src.chatRestoreClock = DateTime.now;
  });

  group('T018 gate and styles', () {
    testWidgets('only the confirmation changes when confirmationBlock is set', (
      tester,
    ) async {
      final fixture = await _pumpPendingChat(
        tester,
        chatTheme: const AgentChatTheme(confirmationBlock: _styledConfirmation),
        responses: [_lookup(), _reply('Done'), _submit()],
      );
      final controller = fixture.controller!;

      await _send(tester, 'Check');
      await _settleIdle(tester, controller);
      final done = find.text(strings.actionDone('Lookup status'));
      expect(done, findsOneWidget);
      final scheme = Theme.of(
        tester.element(find.byType(AgentChatView)),
      ).colorScheme;
      final actionFrame = _blockOf(tester, done);
      final actionDecoration = actionFrame.decoration as ShapeDecoration;
      expect(actionDecoration.color, scheme.surfaceContainerLow);
      final actionShape = actionDecoration.shape as RoundedRectangleBorder;
      expect(
        actionShape.borderRadius.resolve(TextDirection.ltr),
        BorderRadius.circular(16),
      );
      expect(actionShape.side, BorderSide(color: scheme.outlineVariant));
      _expectInsets(actionFrame, start: 16, top: 8, end: 16, bottom: 12);

      await _send(tester, 'Submit');
      await _untilPhase(tester, controller, ChatPhase.awaitingConfirmation);

      final title = find.text(strings.confirmationTitle('Submit request'));
      final confirmFrame = _blockOf(tester, title);
      final confirmDecoration = confirmFrame.decoration as ShapeDecoration;
      expect(confirmDecoration.color, _confirmBg);
      final confirmShape = confirmDecoration.shape as RoundedRectangleBorder;
      expect(
        confirmShape.borderRadius.resolve(TextDirection.ltr),
        _confirmRadius.resolve(TextDirection.ltr),
      );
      expect(
        confirmShape.side,
        const BorderSide(color: _confirmBorder, width: 1),
      );
      _expectInsets(confirmFrame, start: 11, top: 7, end: 13, bottom: 9);

      final waiting = strings.waitingForConfirmation;
      expect(
        _statusBackground(tester, waiting),
        Color.alphaBlend(
          scheme.onSurface.withValues(alpha: 0.22),
          scheme.surfaceContainerLow,
        ),
      );
      final resolved = AgentChatTheme.of(
        tester.element(find.byType(AgentChatView)),
      );
      expect(
        _statusTextColor(tester, waiting),
        resolved.labelStyle?.color ?? scheme.onSurface,
      );
    });

    testWidgets(
      'plain confirmation has no background, border or shadow and keeps the content offset',
      (tester) async {
        final plain = await _pumpCard(
          tester,
          width: 600,
          chatTheme: const AgentChatTheme(
            confirmationBlock: ChatBlockStyle.plain(padding: _confirmPadding),
          ),
        );
        final title = find.text(strings.confirmationTitle('Submit request'));
        final plainFrame = _blockOf(tester, title);
        _expectPlain(plainFrame);
        _expectInsets(plainFrame, start: 11, top: 7, end: 13, bottom: 9);
        final plainOffset =
            plainFrame.contentRect.topLeft - plainFrame.rect.topLeft;
        expect(plain.calls, [0, 0]);

        final container = await _pumpCard(
          tester,
          width: 600,
          chatTheme: const AgentChatTheme(
            confirmationBlock: _styledConfirmation,
          ),
        );
        final containerFrame = _blockOf(tester, title);
        expect(containerFrame.decoration, isA<ShapeDecoration>());
        final shape = containerFrame.decoration as ShapeDecoration;
        expect(shape.color, _confirmBg);
        expect(shape.shadows, isNotNull);
        expect(shape.shadows, isNotEmpty);
        _expectInsets(containerFrame, start: 11, top: 7, end: 13, bottom: 9);
        expect(
          containerFrame.contentRect.topLeft - containerFrame.rect.topLeft,
          plainOffset,
        );
        expect(container.calls, [0, 0]);
      },
    );

    final styleBuilders =
        <({String name, ButtonStyle Function(Color fg, Color? bg) build})>[
          (
            name: 'FilledButton.styleFrom',
            build: (fg, bg) => FilledButton.styleFrom(
              foregroundColor: fg,
              backgroundColor: bg,
              elevation: 2,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(6),
              ),
            ),
          ),
          (
            name: 'OutlinedButton.styleFrom',
            build: (fg, bg) => OutlinedButton.styleFrom(
              foregroundColor: fg,
              backgroundColor: bg,
              side: const BorderSide(color: Color(0xFF334455), width: 2),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ),
          (
            name: 'TextButton.styleFrom',
            build: (fg, bg) => TextButton.styleFrom(
              foregroundColor: fg,
              backgroundColor: bg,
              padding: const EdgeInsetsDirectional.symmetric(horizontal: 20),
            ),
          ),
        ];

    for (final builder in styleBuilders) {
      testWidgets(
        '${builder.name} style keeps its look after a decision at 55% opacity',
        (tester) async {
          final handle = tester.ensureSemantics();
          const acceptFg = Color(0xFF112233);
          const rejectFg = Color(0xFF445566);
          const acceptBg = Color(0xFFEEEEEE);
          await _pumpCard(
            tester,
            chatTheme: AgentChatTheme(
              confirmationButtons: ConfirmationButtonsStyle(
                accept: builder.build(acceptFg, acceptBg),
                reject: builder.build(rejectFg, null),
              ),
            ),
          );
          final beforeAccept = _visuals(
            _buttonStyle(tester, strings.acceptLabel),
            const <WidgetState>{},
          );
          final beforeReject = _visuals(
            _buttonStyle(tester, strings.rejectLabel),
            const <WidgetState>{},
          );
          expect(_textColor(tester, strings.acceptLabel), acceptFg);
          expect(_textColor(tester, strings.rejectLabel), rejectFg);

          await tester.tap(_button(strings.acceptLabel));
          await tester.pump();

          expect(_opacityAround(tester, strings.acceptLabel), 0.55);
          expect(_opacityAround(tester, strings.rejectLabel), 0.55);
          for (final label in [strings.acceptLabel, strings.rejectLabel]) {
            expect(tester.widget<TextButton>(_button(label)).onPressed, isNull);
            expect(_buttonEnabled(tester, label), isFalse);
          }
          for (final states in const [
            <WidgetState>{},
            <WidgetState>{WidgetState.disabled},
          ]) {
            expect(
              _visuals(_buttonStyle(tester, strings.acceptLabel), states),
              beforeAccept,
            );
            expect(
              _visuals(_buttonStyle(tester, strings.rejectLabel), states),
              beforeReject,
            );
          }
          expect(_textColor(tester, strings.acceptLabel), acceptFg);
          expect(_textColor(tester, strings.rejectLabel), rejectFg);

          await tester.tap(find.bySemanticsLabel(strings.rejectLabel));
          await tester.pump();
          expect(_buttonEnabled(tester, strings.rejectLabel), isFalse);
          handle.dispose();
        },
      );
    }

    testWidgets(
      'disabled colours in the app style (styleFrom and resolveWith) are not read',
      (tester) async {
        const acceptFg = Color(0xFF102030);
        const acceptBg = Color(0xFFF0E0D0);
        const rejectFg = Color(0xFF203040);
        const rejectBg = Color(0xFFD0E0F0);
        final acceptStyle = TextButton.styleFrom(
          foregroundColor: acceptFg,
          backgroundColor: acceptBg,
          disabledForegroundColor: Colors.transparent,
          disabledBackgroundColor: Colors.transparent,
        );
        final rejectStyle = ButtonStyle(
          foregroundColor: WidgetStateProperty.resolveWith<Color?>(
            (states) => states.contains(WidgetState.disabled)
                ? Colors.transparent
                : rejectFg,
          ),
          backgroundColor: WidgetStateProperty.resolveWith<Color?>(
            (states) => states.contains(WidgetState.disabled)
                ? Colors.transparent
                : rejectBg,
          ),
        );
        await _pumpCard(
          tester,
          chatTheme: AgentChatTheme(
            confirmationButtons: ConfirmationButtonsStyle(
              accept: acceptStyle,
              reject: rejectStyle,
            ),
          ),
        );
        await tester.tap(_button(strings.acceptLabel));
        await tester.pump();

        for (final states in const [
          <WidgetState>{},
          <WidgetState>{WidgetState.disabled},
        ]) {
          final accept = _visuals(
            _buttonStyle(tester, strings.acceptLabel),
            states,
          );
          expect(accept['foregroundColor'], acceptFg);
          expect(accept['backgroundColor'], acceptBg);
          final reject = _visuals(
            _buttonStyle(tester, strings.rejectLabel),
            states,
          );
          expect(reject['foregroundColor'], rejectFg);
          expect(reject['backgroundColor'], rejectBg);
        }
        expect(_textColor(tester, strings.acceptLabel), acceptFg);
        expect(_textColor(tester, strings.rejectLabel), rejectFg);
        expect(_opacityAround(tester, strings.acceptLabel), 0.55);
      },
    );

    testWidgets('accept runs once on a double tap; reject never runs it', (
      tester,
    ) async {
      final fixture = await _pumpPendingChat(tester);
      await _send(tester, 'Submit');
      await _untilPhase(
        tester,
        fixture.controller!,
        ChatPhase.awaitingConfirmation,
      );
      final accept = _button(strings.acceptLabel);
      await tester.tap(accept);
      await tester.tap(accept);
      await tester.pump();
      await _settleIdle(tester, fixture.controller!);
      expect(fixture.submitExecutions, hasLength(1));

      final rejected = await _pumpPendingChat(tester);
      await _send(tester, 'Submit');
      await _untilPhase(
        tester,
        rejected.controller!,
        ChatPhase.awaitingConfirmation,
      );
      await tester.tap(_button(strings.rejectLabel));
      await tester.pump();
      await _settleIdle(tester, rejected.controller!);
      expect(rejected.submitExecutions, isEmpty);
    });

    testWidgets(
      'a tap after a decision is ignored and screen readers hear disabled',
      (tester) async {
        final handle = tester.ensureSemantics();
        final run = await _pumpCard(tester);
        await tester.tap(_button(strings.acceptLabel));
        await tester.pump();
        expect(run.calls, [1, 0]);
        expect(_buttonEnabled(tester, strings.acceptLabel), isFalse);
        expect(_buttonEnabled(tester, strings.rejectLabel), isFalse);

        await tester.tap(find.bySemanticsLabel(strings.acceptLabel));
        await tester.tap(find.bySemanticsLabel(strings.rejectLabel));
        await tester.pump();
        expect(run.calls, [1, 0]);
        handle.dispose();
      },
    );

    testWidgets('backgroundBuilder and foregroundBuilder are not applied', (
      tester,
    ) async {
      ButtonStyle withBuilders(Color fg, Color bg) {
        return ButtonStyle(
          foregroundColor: WidgetStatePropertyAll(fg),
          backgroundColor: WidgetStatePropertyAll(bg),
          backgroundBuilder: (context, states, child) => Container(
            key: const Key('background-builder'),
            color: Colors.red,
            child: child,
          ),
          foregroundBuilder: (context, states, child) => Container(
            key: const Key('foreground-builder'),
            child: const Text('REPLACED LABEL'),
          ),
        );
      }

      await _pumpCard(
        tester,
        chatTheme: AgentChatTheme(
          confirmationButtons: ConfirmationButtonsStyle(
            accept: withBuilders(
              const Color(0xFF101010),
              const Color(0xFFF0F0F0),
            ),
            reject: withBuilders(
              const Color(0xFF202020),
              const Color(0xFFE0E0E0),
            ),
          ),
        ),
      );
      expect(find.byKey(const Key('background-builder')), findsNothing);
      expect(find.byKey(const Key('foreground-builder')), findsNothing);
      expect(find.text('REPLACED LABEL'), findsNothing);
      expect(find.text(strings.acceptLabel), findsOneWidget);
      expect(find.text(strings.rejectLabel), findsOneWidget);

      for (final label in [strings.acceptLabel, strings.rejectLabel]) {
        final style = _buttonStyle(tester, label);
        expect(style.backgroundBuilder, isNull);
        expect(style.foregroundBuilder, isNull);
      }
    });

    testWidgets('a given text colour is used as given', (tester) async {
      const acceptFg = Color(0xFF777777);
      const rejectFg = Color(0xFF888888);
      await _pumpCard(
        tester,
        chatTheme: const AgentChatTheme(
          confirmationButtons: ConfirmationButtonsStyle(
            accept: ButtonStyle(
              foregroundColor: WidgetStatePropertyAll(acceptFg),
              backgroundColor: WidgetStatePropertyAll(Colors.white),
            ),
            reject: ButtonStyle(
              foregroundColor: WidgetStatePropertyAll(rejectFg),
              backgroundColor: WidgetStatePropertyAll(Colors.black),
            ),
          ),
        ),
      );
      expect(_textColor(tester, strings.acceptLabel), acceptFg);
      expect(_textColor(tester, strings.rejectLabel), rejectFg);
    });
  });

  group('T019 contrast and touch area', () {
    for (final layout in ConfirmationButtonsLayout.values) {
      testWidgets('an infinite minimum width lays out in ${layout.name}', (
        tester,
      ) async {
        const style = ButtonStyle(
          minimumSize: WidgetStatePropertyAll(Size.fromHeight(56)),
        );
        await _pumpCard(
          tester,
          chatTheme: AgentChatTheme(
            confirmationButtons: ConfirmationButtonsStyle(
              accept: style,
              reject: style,
              layout: layout,
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        for (final label in [strings.acceptLabel, strings.rejectLabel]) {
          expect(
            tester.getSize(_button(label)).height,
            greaterThanOrEqualTo(56),
          );
        }
      });
    }

    testWidgets(
      'a given background without a text colour keeps text at 4.5:1 or more',
      (tester) async {
        final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF00695C));
        final theme = ThemeData(colorScheme: scheme);
        const backgrounds = <Color>[
          Colors.white,
          Colors.black,
          Color(0xFF6B6B6B),
          Color(0x80FF0000),
        ];
        const blockBg = Color(0xFF204060);

        for (final block in const [
          ChatBlockStyle.plain(),
          ChatBlockStyle(backgroundColor: blockBg),
        ]) {
          final base = block.isPlain
              ? scheme.surface
              : Color.alphaBlend(blockBg, scheme.surface);
          for (final background in backgrounds) {
            await _pumpCard(
              tester,
              theme: theme,
              chatTheme: AgentChatTheme(
                confirmationBlock: block,
                confirmationButtons: ConfirmationButtonsStyle(
                  accept: ButtonStyle(
                    backgroundColor: WidgetStatePropertyAll(background),
                  ),
                  reject: ButtonStyle(
                    backgroundColor: WidgetStatePropertyAll(background),
                  ),
                ),
              ),
            );
            final effectiveBackground = Color.alphaBlend(background, base);
            for (final label in [strings.acceptLabel, strings.rejectLabel]) {
              final color = _textColor(tester, label)!;
              expect(
                contrastRatio(color, effectiveBackground),
                greaterThanOrEqualTo(4.5),
                reason:
                    '$label on $background over $base '
                    '(block plain: ${block.isPlain})',
              );
            }
          }
        }
      },
    );

    testWidgets('backgrounds are checked per state', (tester) async {
      final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF00695C));
      const pressedBg = Color(0xFF101820);
      const defaultBg = Color(0xFFFFF3C4);
      await _pumpCard(
        tester,
        theme: ThemeData(colorScheme: scheme),
        chatTheme: AgentChatTheme(
          confirmationBlock: const ChatBlockStyle.plain(),
          confirmationButtons: ConfirmationButtonsStyle(
            accept: ButtonStyle(
              backgroundColor: WidgetStateProperty.resolveWith<Color?>(
                (states) => states.contains(WidgetState.pressed)
                    ? pressedBg
                    : defaultBg,
              ),
            ),
          ),
        ),
      );
      final style = _buttonStyle(tester, strings.acceptLabel);
      for (final states in const [
        <WidgetState>{},
        <WidgetState>{WidgetState.pressed},
        <WidgetState>{WidgetState.hovered},
      ]) {
        final background = style.backgroundColor?.resolve(states);
        final foreground = style.foregroundColor?.resolve(states);
        expect(background, isNotNull);
        expect(foreground, isNotNull);
        final effectiveBackground = background!.a == 1.0
            ? background
            : Color.alphaBlend(background, scheme.surface);
        expect(
          contrastRatio(foreground!, effectiveBackground),
          greaterThanOrEqualTo(4.5),
          reason: 'states $states',
        );
      }
    });

    testWidgets('old acceptColor alone keeps today\'s text colour', (
      tester,
    ) async {
      final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF00695C));
      const acceptColor = Color(0xFFD0D0D0);
      await _pumpCard(
        tester,
        theme: ThemeData(colorScheme: scheme),
        chatTheme: const AgentChatTheme(acceptColor: acceptColor),
      );
      expect(
        _buttonStyle(
          tester,
          strings.acceptLabel,
        ).backgroundColor?.resolve(const <WidgetState>{}),
        acceptColor,
      );
      expect(_textColor(tester, strings.acceptLabel), scheme.onPrimary);
      expect(_textColor(tester, strings.rejectLabel), scheme.onSurface);
    });

    testWidgets('scaffoldBackgroundColor does not change the contrast base', (
      tester,
    ) async {
      final scheme = ColorScheme.fromSeed(
        seedColor: const Color(0xFF00695C),
      ).copyWith(surface: Colors.white);
      final theme = ThemeData(
        colorScheme: scheme,
        scaffoldBackgroundColor: Colors.black,
      );
      const background = Color(0x80404040);
      await _pumpCard(
        tester,
        theme: theme,
        chatTheme: const AgentChatTheme(
          confirmationBlock: ChatBlockStyle.plain(),
          confirmationButtons: ConfirmationButtonsStyle(
            accept: ButtonStyle(
              backgroundColor: WidgetStatePropertyAll(background),
            ),
          ),
        ),
      );
      final effectiveBackground = Color.alphaBlend(background, scheme.surface);
      expect(
        contrastRatio(
          _textColor(tester, strings.acceptLabel)!,
          effectiveBackground,
        ),
        greaterThanOrEqualTo(4.5),
      );
    });

    testWidgets(
      'buttons keep a 48x48 touch area under a 20x20 style, compact density and shrinkWrap',
      (tester) async {
        final handle = tester.ensureSemantics();
        const smallStyle = ButtonStyle(
          fixedSize: WidgetStatePropertyAll(Size(20, 20)),
          minimumSize: WidgetStatePropertyAll(Size(20, 20)),
          maximumSize: WidgetStatePropertyAll(Size(20, 20)),
        );
        await _pumpCard(
          tester,
          theme: ThemeData(
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          chatTheme: const AgentChatTheme(
            confirmationButtons: ConfirmationButtonsStyle(
              accept: smallStyle,
              reject: smallStyle,
            ),
          ),
        );
        expect(
          tester.getSize(_button(strings.acceptLabel)),
          const Size(20, 20),
        );
        expect(
          tester.getSize(_button(strings.rejectLabel)),
          const Size(20, 20),
        );

        final acceptNode = tester.getSemantics(
          find.bySemanticsLabel(strings.acceptLabel),
        );
        final rejectNode = tester.getSemantics(
          find.bySemanticsLabel(strings.rejectLabel),
        );
        expect(acceptNode.rect.width, greaterThanOrEqualTo(48));
        expect(acceptNode.rect.height, greaterThanOrEqualTo(48));
        expect(rejectNode.rect.width, greaterThanOrEqualTo(48));
        expect(rejectNode.rect.height, greaterThanOrEqualTo(48));

        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        handle.dispose();
      },
    );

    testWidgets(
      'a tap in the margin outside the drawn button is one decision',
      (tester) async {
        const smallStyle = ButtonStyle(
          fixedSize: WidgetStatePropertyAll(Size(20, 20)),
          minimumSize: WidgetStatePropertyAll(Size(20, 20)),
          maximumSize: WidgetStatePropertyAll(Size(20, 20)),
        );
        final run = await _pumpCard(
          tester,
          theme: ThemeData(
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          chatTheme: const AgentChatTheme(
            confirmationButtons: ConfirmationButtonsStyle(
              accept: smallStyle,
              reject: smallStyle,
            ),
          ),
        );
        for (final entry in [
          (label: strings.acceptLabel, index: 0),
          (label: strings.rejectLabel, index: 1),
        ]) {
          final buttonRect = tester.getRect(_button(entry.label));
          final target = find.ancestor(
            of: _button(entry.label),
            matching: find.byType(MergeSemantics),
          );
          final targetRect = tester.getRect(target);
          expect(targetRect.width, greaterThanOrEqualTo(48));
          expect(targetRect.height, greaterThanOrEqualTo(48));
          final marginPoint = Offset(targetRect.center.dx, targetRect.top + 2);
          expect(buttonRect.contains(marginPoint), isFalse);
          await tester.tapAt(marginPoint);
          await tester.pump();
          final expected = <int>[0, 0];
          expected[entry.index] = 1;
          expect(run.calls, expected);
          break;
        }
        // The rejected margin tap in the same fresh card state:
        final second = await _pumpCard(
          tester,
          theme: ThemeData(
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          chatTheme: const AgentChatTheme(
            confirmationButtons: ConfirmationButtonsStyle(
              accept: smallStyle,
              reject: smallStyle,
            ),
          ),
        );
        final rejectButtonRect = tester.getRect(_button(strings.rejectLabel));
        final rejectTarget = tester.getRect(
          find.ancestor(
            of: _button(strings.rejectLabel),
            matching: find.byType(MergeSemantics),
          ),
        );
        final rejectMargin = Offset(
          rejectTarget.center.dx,
          rejectTarget.bottom - 2,
        );
        expect(rejectButtonRect.contains(rejectMargin), isFalse);
        await tester.tapAt(rejectMargin);
        await tester.pump();
        expect(second.calls, [0, 1]);
      },
    );
  });

  group('T020 arrangements', () {
    for (final direction in TextDirection.values) {
      testWidgets(
        'side by side is default, accept first, gap ${direction.name}',
        (tester) async {
          await _pumpCard(tester, width: 600, textDirection: direction);
          final frame = _blockOf(
            tester,
            find.text(strings.confirmationTitle('Submit request')),
          );
          final gap = AgentChatTheme.of(
            tester.element(find.byType(ConfirmationCard)),
          ).gap!;
          final accept = tester.getRect(_button(strings.acceptLabel));
          final reject = tester.getRect(_button(strings.rejectLabel));
          expect(accept.top, closeTo(reject.top, 0.5));
          if (direction == TextDirection.ltr) {
            expect(accept.left, lessThan(reject.left));
            expect(reject.left - accept.right, closeTo(gap, 0.5));
            expect(accept.left, closeTo(frame.contentRect.left, 0.5));
          } else {
            expect(accept.left, greaterThan(reject.left));
            expect(accept.left - reject.right, closeTo(gap, 0.5));
            expect(accept.right, closeTo(frame.contentRect.right, 0.5));
          }
        },
      );

      testWidgets(
        'side by side stacks when too narrow, accept on top, nothing cut ${direction.name}',
        (tester) async {
          await _pumpCard(tester, width: 140, textDirection: direction);
          expect(tester.takeException(), isNull);
          final frame = _blockOf(
            tester,
            find.text(strings.confirmationTitle('Submit request')),
          );
          final gap = AgentChatTheme.of(
            tester.element(find.byType(ConfirmationCard)),
          ).gap!;
          final accept = tester.getRect(_button(strings.acceptLabel));
          final reject = tester.getRect(_button(strings.rejectLabel));
          expect(accept.top, lessThan(reject.top));
          expect(reject.top - accept.bottom, closeTo(gap, 0.5));
          for (final rect in [accept, reject]) {
            expect(
              rect.left,
              greaterThanOrEqualTo(frame.contentRect.left - 0.5),
            );
            expect(
              rect.right,
              lessThanOrEqualTo(frame.contentRect.right + 0.5),
            );
          }
          if (direction == TextDirection.ltr) {
            expect(accept.left, closeTo(frame.contentRect.left, 0.5));
            expect(reject.left, closeTo(frame.contentRect.left, 0.5));
          } else {
            expect(accept.right, closeTo(frame.contentRect.right, 0.5));
            expect(reject.right, closeTo(frame.contentRect.right, 0.5));
          }
        },
      );

      testWidgets(
        'stacked keeps natural widths at the start side ${direction.name}',
        (tester) async {
          await _pumpCard(
            tester,
            width: 500,
            textDirection: direction,
            chatTheme: const AgentChatTheme(
              confirmationButtons: ConfirmationButtonsStyle(
                layout: ConfirmationButtonsLayout.stacked,
              ),
            ),
          );
          final frame = _blockOf(
            tester,
            find.text(strings.confirmationTitle('Submit request')),
          );
          final gap = AgentChatTheme.of(
            tester.element(find.byType(ConfirmationCard)),
          ).gap!;
          final accept = tester.getRect(_button(strings.acceptLabel));
          final reject = tester.getRect(_button(strings.rejectLabel));
          expect(accept.top, lessThan(reject.top));
          expect(reject.top - accept.bottom, closeTo(gap, 0.5));
          expect(accept.width, lessThan(frame.contentRect.width / 2));
          expect(reject.width, lessThan(frame.contentRect.width / 2));
          if (direction == TextDirection.ltr) {
            expect(accept.left, closeTo(frame.contentRect.left, 0.5));
            expect(reject.left, closeTo(frame.contentRect.left, 0.5));
          } else {
            expect(accept.right, closeTo(frame.contentRect.right, 0.5));
            expect(reject.right, closeTo(frame.contentRect.right, 0.5));
          }
        },
      );

      testWidgets(
        'full width gives equal widths and height ${direction.name}',
        (tester) async {
          await _pumpCard(
            tester,
            width: 500,
            textDirection: direction,
            chatTheme: const AgentChatTheme(
              confirmationButtons: ConfirmationButtonsStyle(
                layout: ConfirmationButtonsLayout.fullWidth,
              ),
            ),
          );
          final frame = _blockOf(
            tester,
            find.text(strings.confirmationTitle('Submit request')),
          );
          final gap = AgentChatTheme.of(
            tester.element(find.byType(ConfirmationCard)),
          ).gap!;
          final accept = tester.getRect(_button(strings.acceptLabel));
          final reject = tester.getRect(_button(strings.rejectLabel));
          final share = (frame.contentRect.width - gap) / 2;
          expect(accept.width, closeTo(share, 0.5));
          expect(reject.width, closeTo(share, 0.5));
          expect(accept.height, closeTo(reject.height, 0.5));
          expect(accept.top, closeTo(reject.top, 0.5));
          if (direction == TextDirection.ltr) {
            expect(accept.left, lessThan(reject.left));
            expect(reject.left - accept.right, closeTo(gap, 0.5));
          } else {
            expect(accept.left, greaterThan(reject.left));
            expect(accept.left - reject.right, closeTo(gap, 0.5));
          }
        },
      );

      testWidgets(
        'full width falls back to stacked when a label does not fit its share ${direction.name}',
        (tester) async {
          final custom = strings.copyWith(
            acceptLabel: 'Accept and confirm this action request',
            rejectLabel: 'Reject',
          );
          await _pumpCard(
            tester,
            width: 320,
            textDirection: direction,
            strings: custom,
            chatTheme: const AgentChatTheme(
              confirmationButtons: ConfirmationButtonsStyle(
                layout: ConfirmationButtonsLayout.fullWidth,
              ),
            ),
          );
          expect(tester.takeException(), isNull);
          final frame = _blockOf(
            tester,
            find.text(custom.confirmationTitle('Submit request')),
          );
          final accept = tester.getRect(_button(custom.acceptLabel));
          final reject = tester.getRect(_button(custom.rejectLabel));
          expect(accept.top, lessThan(reject.top));
          for (final rect in [accept, reject]) {
            expect(
              rect.left,
              greaterThanOrEqualTo(frame.contentRect.left - 0.5),
            );
            expect(
              rect.right,
              lessThanOrEqualTo(frame.contentRect.right + 0.5),
            );
          }
          if (direction == TextDirection.ltr) {
            expect(accept.left, closeTo(frame.contentRect.left, 0.5));
            expect(reject.left, closeTo(frame.contentRect.left, 0.5));
          } else {
            expect(accept.right, closeTo(frame.contentRect.right, 0.5));
            expect(reject.right, closeTo(frame.contentRect.right, 0.5));
          }
        },
      );
    }

    for (final layout in ConfirmationButtonsLayout.values) {
      for (final direction in TextDirection.values) {
        testWidgets('long labels at width 320 and text scale 2 do not overflow '
            '(${layout.name}, ${direction.name})', (tester) async {
          final custom = strings.copyWith(
            acceptLabel: 'Accept and confirm this action request',
            rejectLabel: 'Reject and dismiss this action request',
          );
          await _pumpCard(
            tester,
            width: 320,
            viewSize: const Size(320, 1800),
            textDirection: direction,
            textScale: 2,
            strings: custom,
            chatTheme: AgentChatTheme(
              confirmationButtons: ConfirmationButtonsStyle(layout: layout),
            ),
          );
          expect(tester.takeException(), isNull);
          final frame = _blockOf(
            tester,
            find.text(custom.confirmationTitle('Submit request')),
          );
          for (final label in [custom.acceptLabel, custom.rejectLabel]) {
            final button = _button(label);
            expect(button, findsOneWidget);
            final buttonRect = tester.getRect(button);
            final textRect = tester.getRect(find.text(label));
            expect(
              buttonRect.left,
              greaterThanOrEqualTo(frame.rect.left - 0.5),
            );
            expect(buttonRect.right, lessThanOrEqualTo(frame.rect.right + 0.5));
            expect(textRect.left, greaterThanOrEqualTo(buttonRect.left - 0.5));
            expect(textRect.right, lessThanOrEqualTo(buttonRect.right + 0.5));
          }
        });
      }
    }

    testWidgets('accept and reject work in English and Arabic', (tester) async {
      for (final entry in [
        (
          strings: ShikKitStrings.en,
          direction: TextDirection.ltr,
          acceptIndex: 0,
        ),
        (
          strings: ShikKitStrings.ar,
          direction: TextDirection.rtl,
          acceptIndex: 0,
        ),
      ]) {
        final accepted = await _pumpCard(
          tester,
          strings: entry.strings,
          textDirection: entry.direction,
        );
        expect(find.text(entry.strings.acceptLabel), findsOneWidget);
        expect(find.text(entry.strings.rejectLabel), findsOneWidget);
        await tester.tap(_button(entry.strings.acceptLabel));
        await tester.pump();
        expect(accepted.calls, [1, 0]);

        final rejected = await _pumpCard(
          tester,
          strings: entry.strings,
          textDirection: entry.direction,
        );
        await tester.tap(_button(entry.strings.rejectLabel));
        await tester.pump();
        expect(rejected.calls, [0, 1]);
      }
    });
  });
}
