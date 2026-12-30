import 'dart:async';

// Risk is declared in shikkit_annotations and is not exported by
// shikkit_core. This package does not depend on annotations directly.
// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
// Restore seam is hidden from the package export on purpose.
// ignore: implementation_imports
import 'package:shikkit_ui/src/controller/agent_chat_controller.dart'
    as controller_src;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/fake_conversation_store.dart';

const Color _blockColor = Color(0xFF132A3B);
const Color _borderColor = Color(0xFFAA5500);
const BorderRadiusGeometry _radius = BorderRadius.all(Radius.circular(9));
const EdgeInsetsGeometry _padding = EdgeInsetsDirectional.fromSTEB(
  10,
  5,
  12,
  7,
);

const ChatBlockStyle _styledBlock = ChatBlockStyle(
  backgroundColor: _blockColor,
  borderColor: _borderColor,
  borderRadius: _radius,
  padding: _padding,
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
  final block = blockElement!;
  final box = block.renderObject! as RenderBox;
  final rect = box.localToGlobal(Offset.zero) & box.size;
  expect(
    paddingElement,
    isNotNull,
    reason: 'No block padding around $content.',
  );
  final paddingWidget = paddingElement!.widget as Padding;
  final padding = paddingWidget.padding.resolve(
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
    decoration: (block.widget as DecoratedBox).decoration,
    rect: rect,
    contentRect: contentRect!,
    padding: padding,
  );
}

void _expectStyled(
  _BlockFrame frame, {
  Color color = _blockColor,
  Color border = _borderColor,
  BorderRadiusGeometry radius = _radius,
  TextDirection direction = TextDirection.ltr,
}) {
  expect(frame.decoration, isA<ShapeDecoration>());
  final decoration = frame.decoration as ShapeDecoration;
  expect(decoration.color, color);
  final shape = decoration.shape;
  expect(shape, isA<RoundedRectangleBorder>());
  final rounded = shape as RoundedRectangleBorder;
  expect(rounded.side, BorderSide(color: border, width: 1));
  expect(rounded.borderRadius.resolve(direction), radius.resolve(direction));
}

void _expectPlain(_BlockFrame frame) {
  expect(frame.decoration, isA<BoxDecoration>());
  final decoration = frame.decoration as BoxDecoration;
  expect(decoration.color, isNull);
  expect(decoration.gradient, isNull);
  expect(decoration.image, isNull);
  expect(decoration.border, isNull);
  expect(decoration.boxShadow, anyOf(isNull, isEmpty));
}

void _expectInsets(
  _BlockFrame frame, {
  required double start,
  required double top,
  required double end,
  required double bottom,
  double tolerance = 0.5,
}) {
  expect(
    frame.contentRect.left - frame.rect.left,
    closeTo(start, tolerance),
    reason: 'content start inset',
  );
  expect(
    frame.contentRect.top - frame.rect.top,
    closeTo(top, tolerance),
    reason: 'content top inset',
  );
  expect(
    frame.rect.right - frame.contentRect.right,
    closeTo(end, tolerance),
    reason: 'content end inset',
  );
  expect(
    frame.rect.bottom - frame.contentRect.bottom,
    closeTo(bottom, tolerance),
    reason: 'content bottom inset',
  );
}

void _expectStyledInsets(
  _BlockFrame frame, {
  TextDirection direction = TextDirection.ltr,
}) {
  final resolved = _padding.resolve(direction);
  _expectInsets(
    frame,
    start: resolved.left,
    top: resolved.top,
    end: resolved.right,
    bottom: resolved.bottom,
  );
}

Rect _rowRectOf(Element element) {
  Element? row;
  element.visitAncestorElements((ancestor) {
    if (ancestor.widget is Row) {
      row = ancestor;
      return false;
    }
    return true;
  });
  expect(row, isNotNull, reason: 'No Row around the label.');
  final box = row!.renderObject! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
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
  for (var i = 0; i < 40 && controller.phase != phase; i++) {
    await tester.pump();
  }
  expect(controller.phase, phase);
}

Future<void> _settleIdle(
  WidgetTester tester,
  AgentChatController controller,
) async {
  for (var i = 0; i < 60 && controller.phase != ChatPhase.idle; i++) {
    await tester.pump();
  }
  expect(controller.phase, ChatPhase.idle);
  await tester.pump();
}

AgentConversation _conversation(
  List<ScriptedStreamResponse> responses, {
  void Function(AgentToolRegistry registry)? configureTools,
}) {
  final registry = AgentToolRegistry()
    ..add(
      AgentTool(
        name: 'lookup_status',
        description: 'Look up the status of one item.',
        params: [ParamSpec.string('id', 'Item id.')],
        risk: Risk.read,
        handler: (args, _) => {'id': args['id'], 'status': 'ready'},
      ),
    )
    ..add(
      AgentTool(
        name: 'explode',
        description: 'Always fails.',
        params: [ParamSpec.string('id', 'Item id.')],
        risk: Risk.read,
        handler: (args, _) => throw StateError('boom'),
      ),
    )
    ..add(
      AgentTool(
        name: 'custom_tool',
        description: 'Returns a result.',
        params: [ParamSpec.string('id', 'Item id.')],
        risk: Risk.read,
        handler: (args, _) => {'ok': true},
      ),
    );
  configureTools?.call(registry);
  return AgentConversation(
    provider: ScriptedStreamingProvider(responses),
    tools: registry,
    isAuthenticated: () => true,
  );
}

ScriptedStreamResponse _toolCalls(List<(String, String)> calls) {
  return ScriptedStreamResponse(
    response: ModelResponse(
      toolCalls: [
        for (final (name, id) in calls)
          ToolCall(
            id: 'call-$name-$id',
            name: name,
            argumentsJson: '{"id":"$id"}',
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

Widget _chatApp({
  required AgentChatController controller,
  AgentChatTheme? chatTheme,
  ThemeData? theme,
  Map<String, ActionPresentation> actions = const {},
  TextDirection direction = TextDirection.ltr,
  double textScale = 1,
}) {
  return MaterialApp(
    locale: const Locale('en'),
    supportedLocales: const [Locale('en')],
    theme: theme,
    debugShowCheckedModeBanner: false,
    home: Builder(
      builder: (context) {
        return MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: Directionality(
            textDirection: direction,
            child: AgentChatView(
              controller: controller,
              actions: actions,
              theme: chatTheme,
            ),
          ),
        );
      },
    ),
  );
}

Future<AgentChatController> _pumpCustom(
  WidgetTester tester, {
  required AgentConversation conversation,
  AgentChatTheme? chatTheme,
  ThemeData? theme,
  Map<String, ActionPresentation> actions = const {},
  StoredConversation? stored,
  TextDirection direction = TextDirection.ltr,
  double textScale = 1,
  Size size = const Size(800, 2400),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final controller = AgentChatController(
    conversation: conversation,
    persistence: stored == null
        ? null
        : ChatPersistence(
            store: FakeConversationStore(initial: {'u1': stored}),
            key: 'u1',
            mode: ConversationRestore.show,
          ),
  );
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    _chatApp(
      controller: controller,
      chatTheme: chatTheme,
      theme: theme,
      actions: actions,
      direction: direction,
      textScale: textScale,
    ),
  );
  if (stored != null) {
    for (var i = 0; i < 40 && controller.entries.isEmpty; i++) {
      await tester.pump();
    }
    expect(controller.entries, isNotEmpty);
    await tester.pump();
  }
  return controller;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final strings = ShikKitStrings.en;

  setUp(() {
    controller_src.chatRestoreClock = () => DateTime.now();
  });

  tearDown(() {
    controller_src.chatRestoreClock = DateTime.now;
  });

  testWidgets('actionBlock styles succeeded, failed and developer cards', (
    tester,
  ) async {
    final controller = await _pumpCustom(
      tester,
      chatTheme: const AgentChatTheme(actionBlock: _styledBlock),
      actions: {
        'custom_tool': ActionPresentation(
          resultCard: (context, view) => const Text('CUSTOM BODY'),
        ),
      },
      conversation: _conversation([
        _toolCalls([
          ('lookup_status', '1'),
          ('explode', '2'),
          ('custom_tool', '3'),
        ]),
        _reply('Done'),
      ]),
    );

    await _send(tester, 'Run all');
    await _settleIdle(tester, controller);

    final succeededLabel = find.text(strings.actionDone('Lookup status'));
    final failedLabel = find.text(strings.actionFailed('Explode'));
    final customLabel = find.text('CUSTOM BODY');
    expect(succeededLabel, findsOneWidget);
    expect(failedLabel, findsOneWidget);
    expect(customLabel, findsOneWidget);

    for (final label in [succeededLabel, failedLabel, customLabel]) {
      final frame = _blockOf(tester, label);
      _expectStyled(frame);
      _expectStyledInsets(frame);
    }
  });

  testWidgets('running action keeps the styled frame until it finishes', (
    tester,
  ) async {
    final gate = Completer<void>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    final controller = await _pumpCustom(
      tester,
      chatTheme: const AgentChatTheme(actionBlock: _styledBlock),
      conversation: _conversation(
        [
          _toolCalls([('slow_tool', '1')]),
          _reply('Done'),
        ],
        configureTools: (registry) {
          registry.add(
            AgentTool(
              name: 'slow_tool',
              description: 'Waits.',
              params: [ParamSpec.string('id', 'Item id.')],
              risk: Risk.read,
              handler: (args, _) async {
                await gate.future;
                return {'ok': true};
              },
            ),
          );
        },
      ),
    );

    await _send(tester, 'Wait');
    await _untilPhase(tester, controller, ChatPhase.runningAction);
    await tester.pump();

    final runningLabel = find.text(strings.actionRunning('Slow tool'));
    expect(runningLabel, findsOneWidget);
    final before = _blockOf(tester, runningLabel);
    _expectStyled(before);
    _expectStyledInsets(before);

    gate.complete();
    await _settleIdle(tester, controller);
    final doneLabel = find.text(strings.actionDone('Slow tool'));
    expect(doneLabel, findsOneWidget);
    final after = _blockOf(tester, doneLabel);
    _expectStyled(after);
    _expectStyledInsets(after);
    expect(after.rect.size, before.rect.size);
  });

  testWidgets('restored row and restored card share the action block style', (
    tester,
  ) async {
    final now = DateTime.now();
    controller_src.chatRestoreClock = () => now;
    final iso = now.toUtc().toIso8601String();
    final stored = StoredConversation(
      savedAt: now,
      lastActivityAt: now,
      rows: [
        {
          'kind': 'action',
          'name': 'lookup_status',
          'label': 'Lookup status',
          'arguments': {'id': 'a'},
          'status': 'succeeded',
          'at': iso,
        },
        {
          'kind': 'action',
          'name': 'submit_request',
          'label': 'Submit request',
          'arguments': {'id': 'b', 'note': 'n'},
          'status': 'declined',
          'at': iso,
        },
        {
          'kind': 'action',
          'name': 'update_note',
          'label': 'Update note',
          'arguments': {'id': 'c'},
          'status': 'succeeded',
          'at': iso,
          'result': {'status': 'ready'},
        },
      ],
    );

    await _pumpCustom(
      tester,
      stored: stored,
      chatTheme: const AgentChatTheme(actionBlock: _styledBlock),
      actions: {
        'update_note': ActionPresentation(
          resultCodec: ResultCodec(
            toJson: (result) => result,
            fromJson: (json) => json,
          ),
          resultCard: (context, view) =>
              Text('CARD ${(view.result as Map)['status']}'),
        ),
      },
      conversation: _conversation(const []),
    );

    final rowLabels = [
      find.textContaining('Lookup status · '),
      find.textContaining('Submit request · '),
      find.textContaining('Update note · '),
    ];
    for (final label in rowLabels) {
      expect(label, findsOneWidget);
      final frame = _blockOf(tester, label);
      _expectStyled(frame);
      _expectStyledInsets(frame);
    }
    final cardFrame = _blockOf(tester, find.text('CARD ready'));
    _expectStyled(cardFrame);
    _expectStyledInsets(cardFrame);
  });

  testWidgets('actionBlock leaves the confirmation unchanged', (tester) async {
    final chat = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: [
          ScriptedStreamResponse(
            response: const ModelResponse(
              toolCalls: [
                ToolCall(
                  id: 'call-submit',
                  name: 'submit_request',
                  argumentsJson: '{"id":"1","note":"hi"}',
                ),
              ],
              finishReason: 'tool_calls',
            ),
          ),
        ],
      ),
      chatTheme: const AgentChatTheme(actionBlock: _styledBlock),
    );
    addTearDown(chat.controller!.dispose);
    await _send(tester, 'Submit');
    await _untilPhase(tester, chat.controller!, ChatPhase.awaitingConfirmation);
    await tester.pump();

    final title = find.text(strings.confirmationTitle('Submit request'));
    final frame = _blockOf(tester, title);
    final scheme = Theme.of(
      tester.element(find.byType(AgentChatView)),
    ).colorScheme;
    expect(frame.decoration, isA<ShapeDecoration>());
    final decoration = frame.decoration as ShapeDecoration;
    expect(decoration.color, scheme.surfaceContainerLow);
    final shape = decoration.shape as RoundedRectangleBorder;
    expect(
      shape.borderRadius.resolve(TextDirection.ltr),
      BorderRadius.circular(20),
    );
    expect(shape.side, BorderSide.none);
    _expectInsets(frame, start: 16, top: 12, end: 16, bottom: 12);
  });

  for (final plain in [false, true]) {
    testWidgets('three actions share one block with a divider '
        '(${plain ? 'plain' : 'container'})', (tester) async {
      final controller = await _pumpCustom(
        tester,
        chatTheme: AgentChatTheme(
          actionBlock: plain
              ? const ChatBlockStyle.plain(padding: _padding)
              : _styledBlock,
        ),
        conversation: _conversation([
          _toolCalls([
            ('lookup_status', '1'),
            ('lookup_status', '2'),
            ('lookup_status', '3'),
          ]),
          _reply('Done'),
        ]),
      );

      await _send(tester, 'Check three');
      await _settleIdle(tester, controller);

      final labels = find.text(strings.actionDone('Lookup status'));
      expect(labels, findsNWidgets(3));
      final frame = _blockOf(tester, labels.first);
      if (plain) {
        _expectPlain(frame);
      } else {
        _expectStyled(frame);
      }
      _expectStyledInsets(frame);

      final resolved = AgentChatTheme.of(
        tester.element(find.byType(AgentChatView)),
      );
      final dividers = find.byWidgetPredicate(
        (widget) =>
            widget is ColoredBox && widget.color == resolved.hairlineColor,
      );
      final dividerRects = [
        for (final element in dividers.evaluate())
          (element.renderObject! as RenderBox).localToGlobal(Offset.zero) &
              (element.renderObject! as RenderBox).size,
      ].where((rect) => frame.rect.contains(rect.center)).toList();
      expect(dividerRects, hasLength(2));

      final rows = [
        for (final element in labels.evaluate()) _rowRectOf(element),
      ]..sort((a, b) => a.top.compareTo(b.top));
      dividerRects.sort((a, b) => a.top.compareTo(b.top));

      expect(dividerRects[0].top - rows[0].bottom, closeTo(8, 0.5));
      expect(rows[1].top - dividerRects[0].bottom, closeTo(8, 0.5));
      expect(dividerRects[1].top - rows[1].bottom, closeTo(8, 0.5));
      expect(rows[2].top - dividerRects[1].bottom, closeTo(8, 0.5));
      expect(rows[0].left, greaterThanOrEqualTo(frame.rect.left));
    });
  }

  testWidgets('zero padding leaves action content touching every edge', (
    tester,
  ) async {
    final controller = await _pumpCustom(
      tester,
      chatTheme: const AgentChatTheme(
        actionBlock: ChatBlockStyle(
          backgroundColor: _blockColor,
          borderColor: _borderColor,
          borderRadius: _radius,
          padding: EdgeInsets.zero,
        ),
      ),
      conversation: _conversation([
        _toolCalls([('lookup_status', '1')]),
        _reply('Done'),
      ]),
    );

    await _send(tester, 'Check');
    await _settleIdle(tester, controller);

    final frame = _blockOf(
      tester,
      find.text(strings.actionDone('Lookup status')),
    );
    _expectStyled(frame);
    _expectInsets(frame, start: 0, top: 0, end: 0, bottom: 0);
  });

  testWidgets('plain draws no decoration and keeps the same content offset', (
    tester,
  ) async {
    final containerController = await _pumpCustom(
      tester,
      chatTheme: const AgentChatTheme(
        actionBlock: ChatBlockStyle(
          backgroundColor: _blockColor,
          borderColor: _borderColor,
          borderRadius: _radius,
          padding: _padding,
        ),
      ),
      conversation: _conversation([
        _toolCalls([('lookup_status', '1')]),
        _reply('Done'),
      ]),
    );
    await _send(tester, 'Check');
    await _settleIdle(tester, containerController);
    final container = _blockOf(
      tester,
      find.text(strings.actionDone('Lookup status')),
    );
    _expectStyled(container);
    _expectStyledInsets(container);

    final plainController = await _pumpCustom(
      tester,
      chatTheme: const AgentChatTheme(
        actionBlock: ChatBlockStyle.plain(padding: _padding),
      ),
      conversation: _conversation([
        _toolCalls([('lookup_status', '1')]),
        _reply('Done'),
      ]),
    );
    await _send(tester, 'Check');
    await _settleIdle(tester, plainController);
    final plain = _blockOf(
      tester,
      find.text(strings.actionDone('Lookup status')),
    );
    _expectPlain(plain);
    expect(
      plain.contentRect.left - plain.rect.left,
      closeTo(_padding.resolve(TextDirection.ltr).left, 0.5),
    );
    expect(
      plain.contentRect.top - plain.rect.top,
      closeTo(_padding.resolve(TextDirection.ltr).top, 0.5),
    );
    expect(
      plain.rect.right - plain.contentRect.right,
      closeTo(_padding.resolve(TextDirection.ltr).right, 0.5),
    );
    expect(
      plain.rect.bottom - plain.contentRect.bottom,
      closeTo(_padding.resolve(TextDirection.ltr).bottom, 0.5),
    );
  });

  testWidgets('plain wins over background and border set through copyWith', (
    tester,
  ) async {
    final plainWithValues = const ChatBlockStyle.plain(padding: _padding)
        .copyWith(
          backgroundColor: _blockColor,
          borderColor: _borderColor,
          borderRadius: _radius,
        );
    expect(plainWithValues.isPlain, isTrue);
    final controller = await _pumpCustom(
      tester,
      chatTheme: AgentChatTheme(actionBlock: plainWithValues),
      conversation: _conversation([
        _toolCalls([('lookup_status', '1')]),
        _reply('Done'),
      ]),
    );
    await _send(tester, 'Check');
    await _settleIdle(tester, controller);

    final frame = _blockOf(
      tester,
      find.text(strings.actionDone('Lookup status')),
    );
    _expectPlain(frame);
    _expectStyledInsets(frame);
  });

  testWidgets('only a background set keeps the other old values', (
    tester,
  ) async {
    const oldShape = BeveledRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(6)),
      side: BorderSide(color: Color(0xFF707070), width: 2),
    );
    final controller = await _pumpCustom(
      tester,
      chatTheme: const AgentChatTheme(
        cardShape: oldShape,
        cardPadding: EdgeInsetsDirectional.all(3),
        actionBlock: ChatBlockStyle(backgroundColor: _blockColor),
      ),
      conversation: _conversation([
        _toolCalls([('lookup_status', '1')]),
        _reply('Done'),
      ]),
    );
    await _send(tester, 'Check');
    await _settleIdle(tester, controller);

    final frame = _blockOf(
      tester,
      find.text(strings.actionDone('Lookup status')),
    );
    expect(frame.decoration, isA<ShapeDecoration>());
    final decoration = frame.decoration as ShapeDecoration;
    expect(decoration.color, _blockColor);
    expect(decoration.shape, same(oldShape));
    _expectInsets(frame, start: 16, top: 8, end: 16, bottom: 12);
  });

  testWidgets('transparent borderColor removes only the border', (
    tester,
  ) async {
    final controller = await _pumpCustom(
      tester,
      chatTheme: const AgentChatTheme(
        actionBlock: ChatBlockStyle(
          borderColor: Colors.transparent,
          padding: _padding,
        ),
      ),
      conversation: _conversation([
        _toolCalls([('lookup_status', '1')]),
        _reply('Done'),
      ]),
    );
    await _send(tester, 'Check');
    await _settleIdle(tester, controller);

    final frame = _blockOf(
      tester,
      find.text(strings.actionDone('Lookup status')),
    );
    expect(frame.decoration, isA<ShapeDecoration>());
    final decoration = frame.decoration as ShapeDecoration;
    final shape = decoration.shape as RoundedRectangleBorder;
    expect(
      shape.borderRadius.resolve(TextDirection.ltr),
      BorderRadius.circular(16),
    );
    expect(shape.side.width, 1);
    expect(shape.side.color.a, 0);
    _expectStyledInsets(frame);
  });

  for (final direction in [TextDirection.ltr, TextDirection.rtl]) {
    testWidgets('per-side directional padding mirrors in ${direction.name}', (
      tester,
    ) async {
      final controller = await _pumpCustom(
        tester,
        direction: direction,
        chatTheme: const AgentChatTheme(actionBlock: _styledBlock),
        conversation: _conversation([
          _toolCalls([('lookup_status', '1')]),
          _reply('Done'),
        ]),
      );
      await _send(tester, 'Check');
      await _settleIdle(tester, controller);

      final frame = _blockOf(
        tester,
        find.text(strings.actionDone('Lookup status')),
      );
      _expectStyled(frame, direction: direction);
      final resolved = _padding.resolve(direction);
      expect(
        frame.contentRect.left - frame.rect.left,
        closeTo(resolved.left, 0.5),
      );
      expect(
        frame.rect.right - frame.contentRect.right,
        closeTo(resolved.right, 0.5),
      );
      expect(
        frame.contentRect.top - frame.rect.top,
        closeTo(resolved.top, 0.5),
      );
      expect(
        frame.rect.bottom - frame.contentRect.bottom,
        closeTo(resolved.bottom, 0.5),
      );
      if (direction == TextDirection.rtl) {
        expect(resolved.left, greaterThan(resolved.right));
        expect(frame.contentRect.left - frame.rect.left, 12);
        expect(frame.rect.right - frame.contentRect.right, 10);
      }
    });
  }

  testWidgets('a throwing developer card shows the default line in the block', (
    tester,
  ) async {
    final controller = await _pumpCustom(
      tester,
      chatTheme: const AgentChatTheme(actionBlock: _styledBlock),
      actions: {
        'custom_tool': ActionPresentation(
          resultCard: (context, view) => throw StateError('bad card'),
        ),
      },
      conversation: _conversation([
        _toolCalls([('custom_tool', '1')]),
        _reply('Done'),
      ]),
    );
    await _send(tester, 'Check');
    await _settleIdle(tester, controller);

    expect(tester.takeException(), isNull);
    final label = find.text(strings.actionDone('Custom tool'));
    expect(label, findsOneWidget);
    final frame = _blockOf(tester, label);
    _expectStyled(frame);
    _expectStyledInsets(frame);
  });

  testWidgets('a kept card keeps its state when the block becomes plain', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = AgentChatController(
      conversation: _conversation([
        _toolCalls([('custom_tool', '1')]),
        _reply('Done'),
      ]),
    );
    addTearDown(controller.dispose);
    final actions = <String, ActionPresentation>{
      'custom_tool': ActionPresentation(
        resultCard: (context, view) => const _StatefulCard(),
      ),
    };

    await tester.pumpWidget(
      _chatApp(
        controller: controller,
        chatTheme: const AgentChatTheme(actionBlock: _styledBlock),
        actions: actions,
      ),
    );
    await _send(tester, 'Check');
    await _settleIdle(tester, controller);

    final field = find.byKey(const Key('kept-field'));
    expect(field, findsOneWidget);
    await tester.enterText(field, 'typed');
    await tester.pump();

    var frame = _blockOf(tester, find.text('KEPT BODY'));
    _expectStyled(frame);

    await tester.pumpWidget(
      _chatApp(
        controller: controller,
        chatTheme: const AgentChatTheme(
          actionBlock: ChatBlockStyle.plain(padding: _padding),
        ),
        actions: actions,
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('kept-field')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('kept-field')))
          .controller!
          .text,
      'typed',
    );
    frame = _blockOf(tester, find.text('KEPT BODY'));
    _expectPlain(frame);

    await tester.pumpWidget(
      _chatApp(
        controller: controller,
        chatTheme: const AgentChatTheme(actionBlock: _styledBlock),
        actions: actions,
      ),
    );
    await tester.pump();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('kept-field')))
          .controller!
          .text,
      'typed',
    );
    frame = _blockOf(tester, find.text('KEPT BODY'));
    _expectStyled(frame);
  });

  for (final brightness in [Brightness.light, Brightness.dark]) {
    for (final direction in [TextDirection.ltr, TextDirection.rtl]) {
      testWidgets('styled blocks fit 320 wide at text scale 2 '
          '(${brightness.name}, ${direction.name})', (tester) async {
        tester.view.physicalSize = const Size(320, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final scheme = ColorScheme.fromSeed(
          seedColor: const Color(0xFF00695C),
          brightness: brightness,
        );
        final chat = await pumpChat(
          tester,
          fixture: ChatFixture(
            responses: [
              _toolCalls([('lookup_status', '1')]),
              _reply('Done'),
            ],
          ),
          theme: ThemeData(colorScheme: scheme),
          chatTheme: const AgentChatTheme(actionBlock: _styledBlock),
          textDirection: direction,
          textScale: 2,
        );
        addTearDown(chat.controller!.dispose);

        await _send(tester, 'Check');
        await _settleIdle(tester, chat.controller!);

        expect(tester.takeException(), isNull);
      });
    }
  }
}

class _StatefulCard extends StatefulWidget {
  const _StatefulCard();

  @override
  State<_StatefulCard> createState() => _StatefulCardState();
}

class _StatefulCardState extends State<_StatefulCard> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        TextField(key: const Key('kept-field'), controller: _controller),
        const Text('KEPT BODY'),
      ],
    );
  }
}
