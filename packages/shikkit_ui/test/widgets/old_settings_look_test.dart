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

/// Locks the look of the old theme settings before the block refactor.
///
/// Every case renders the four block frames (live action group, restored row,
/// restored card with caption, confirmation), the two decision buttons and the
/// running and waiting status rows. Assertions read what is drawn (decorated
/// boxes, rows, columns, buttons, text) and never a private widget type, so
/// they remain valid when the frames are rebuilt on one shared block widget.
const Color _cardColor = Color(0xFF445566);
const Color _acceptColor = Color(0xFF303030);
const Color _rejectColor = Color(0xFF404040);

const RoundedRectangleBorder _cardRounded = RoundedRectangleBorder(
  borderRadius: BorderRadius.all(Radius.circular(4)),
  side: BorderSide(color: Color(0xFF606060), width: 3),
);
const BeveledRectangleBorder _cardBeveled = BeveledRectangleBorder(
  borderRadius: BorderRadius.all(Radius.circular(6)),
  side: BorderSide(color: Color(0xFF707070), width: 2),
);
const StadiumBorder _cardStadium = StadiumBorder(
  side: BorderSide(color: Color(0xFF808080), width: 2),
);
const RoundedRectangleBorder _confirmRounded = RoundedRectangleBorder(
  borderRadius: BorderRadius.all(Radius.circular(8)),
  side: BorderSide(color: Color(0xFF515151), width: 2),
);
const BeveledRectangleBorder _confirmBeveled = BeveledRectangleBorder(
  borderRadius: BorderRadius.all(Radius.circular(10)),
  side: BorderSide(color: Color(0xFF616161), width: 2),
);
const StadiumBorder _confirmStadium = StadiumBorder(
  side: BorderSide(color: Color(0xFF717171), width: 2),
);
const EdgeInsetsDirectional _cardPadding = EdgeInsetsDirectional.fromSTEB(
  11,
  7,
  13,
  9,
);

class _Config {
  const _Config({this.view, this.extension});

  final AgentChatTheme? view;
  final AgentChatTheme? extension;

  Color? get cardColor => view?.cardColor ?? extension?.cardColor;
  ShapeBorder? get cardShape => view?.cardShape ?? extension?.cardShape;
  EdgeInsetsGeometry? get cardPadding =>
      view?.cardPadding ?? extension?.cardPadding;
  ShapeBorder? get confirmationShape =>
      view?.confirmationShape ?? extension?.confirmationShape;
  Color? get acceptColor => view?.acceptColor ?? extension?.acceptColor;
  Color? get rejectColor => view?.rejectColor ?? extension?.rejectColor;
}

final Map<String, _Config> _configs = {
  'nothing set': const _Config(),
  'cardColor alone': const _Config(view: AgentChatTheme(cardColor: _cardColor)),
  'cardShape alone (rounded)': const _Config(
    view: AgentChatTheme(cardShape: _cardRounded),
  ),
  'cardShape alone (beveled)': const _Config(
    view: AgentChatTheme(cardShape: _cardBeveled),
  ),
  'cardShape alone (stadium)': const _Config(
    view: AgentChatTheme(cardShape: _cardStadium),
  ),
  'cardPadding alone': const _Config(
    view: AgentChatTheme(cardPadding: _cardPadding),
  ),
  'confirmationShape alone (rounded)': const _Config(
    view: AgentChatTheme(confirmationShape: _confirmRounded),
  ),
  'confirmationShape alone (beveled)': const _Config(
    view: AgentChatTheme(confirmationShape: _confirmBeveled),
  ),
  'confirmationShape alone (stadium)': const _Config(
    view: AgentChatTheme(confirmationShape: _confirmStadium),
  ),
  'acceptColor alone': const _Config(
    view: AgentChatTheme(acceptColor: _acceptColor),
  ),
  'rejectColor alone': const _Config(
    view: AgentChatTheme(rejectColor: _rejectColor),
  ),
  'all together': const _Config(
    view: AgentChatTheme(
      cardColor: _cardColor,
      cardShape: _cardRounded,
      cardPadding: _cardPadding,
      confirmationShape: _confirmRounded,
      acceptColor: _acceptColor,
      rejectColor: _rejectColor,
    ),
  ),
  'split, view wrap first half': const _Config(
    view: AgentChatTheme(
      cardColor: _cardColor,
      cardShape: _cardBeveled,
      acceptColor: _acceptColor,
    ),
    extension: AgentChatTheme(
      cardPadding: _cardPadding,
      confirmationShape: _confirmStadium,
      rejectColor: _rejectColor,
    ),
  ),
  'split, app theme extension first half': const _Config(
    view: AgentChatTheme(
      cardPadding: _cardPadding,
      confirmationShape: _confirmBeveled,
      rejectColor: _rejectColor,
    ),
    extension: AgentChatTheme(
      cardColor: _cardColor,
      cardShape: _cardStadium,
      acceptColor: _acceptColor,
    ),
  ),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final strings = ShikKitStrings.en;

  setUp(() {
    controller_src.chatRestoreClock = () => DateTime.now();
  });

  tearDown(() {
    controller_src.chatRestoreClock = DateTime.now;
  });

  for (final entry in _configs.entries) {
    testWidgets('old settings look: ${entry.key}', (tester) async {
      await _verifyOldLook(tester, entry.value, strings);
    });
  }
}

Future<void> _verifyOldLook(
  WidgetTester tester,
  _Config config,
  ShikKitStrings strings,
) async {
  final now = DateTime.now();
  controller_src.chatRestoreClock = () => now;
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final iso = now.toUtc().toIso8601String();
  final stored = StoredConversation(
    savedAt: now,
    lastActivityAt: now,
    rows: [
      {
        'kind': 'action',
        'name': 'lookup_status',
        'label': 'WRONG STORED LABEL',
        'arguments': {'id': 'a'},
        'status': 'succeeded',
        'at': iso,
      },
      {
        'kind': 'action',
        'name': 'update_note',
        'label': 'WRONG STORED LABEL',
        'arguments': {'id': 'a'},
        'status': 'succeeded',
        'at': iso,
        'result': {'id': 'a', 'status': 'ready'},
      },
    ],
  );

  final gate = Completer<void>();
  final provider = ScriptedStreamingProvider([
    const ScriptedStreamResponse(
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
    const ScriptedStreamResponse(
      chunks: ['Done'],
      response: ModelResponse(content: 'Done', finishReason: 'stop'),
    ),
    const ScriptedStreamResponse(
      response: ModelResponse(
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
  ]);
  final conversation = AgentConversation(
    provider: provider,
    tools: AgentToolRegistry()
      ..add(
        AgentTool(
          name: 'lookup_status',
          description: 'Look up the status of one item.',
          params: [ParamSpec.string('id', 'Item id.')],
          risk: Risk.read,
          handler: (args, _) async {
            await gate.future;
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
  );
  final controller = AgentChatController(
    conversation: conversation,
    persistence: ChatPersistence(
      store: FakeConversationStore(initial: {'u1': stored}),
      key: 'u1',
      mode: ConversationRestore.show,
    ),
  );
  addTearDown(controller.dispose);

  final themeData = ThemeData(
    colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF00695C)),
    extensions: config.extension == null ? const [] : [config.extension!],
  );
  final actions = <String, ActionPresentation>{
    'update_note': ActionPresentation(
      resultCodec: ResultCodec(
        toJson: (result) => result,
        fromJson: (json) => json,
      ),
      resultCard: (_, view) => Text('CARD ${(view.result as Map)['status']}'),
    ),
  };
  await pumpChat(
    tester,
    controller: controller,
    theme: themeData,
    chatTheme: config.view,
    actions: actions,
  );
  for (var i = 0; i < 40 && controller.entries.isEmpty; i++) {
    await tester.pump();
  }
  expect(controller.entries, isNotEmpty);
  await tester.pump();

  await _typeAndSend(tester, 'Check');
  await _untilPhase(controller, ChatPhase.runningAction);
  await tester.pump();

  final runningLabel = strings.runningAction('Lookup status');
  expect(find.text(runningLabel), findsOneWidget);
  final runningBackground = _statusBackground(tester, runningLabel);
  final runningText = _statusTextColor(tester, runningLabel);

  gate.complete();
  final liveDone = strings.actionDone('Lookup status');
  for (var i = 0; i < 60; i++) {
    await tester.pump(Duration.zero);
    if (controller.phase == ChatPhase.idle &&
        find.text(liveDone).evaluate().isNotEmpty) {
      break;
    }
  }
  expect(controller.phase, ChatPhase.idle);
  expect(find.text(liveDone), findsOneWidget);
  await tester.pump();

  await _typeAndSend(tester, 'Submit');
  await _untilPhase(controller, ChatPhase.awaitingConfirmation);
  await tester.pump();

  final scheme = Theme.of(
    tester.element(find.byType(AgentChatView)),
  ).colorScheme;
  final resolved = AgentChatTheme.of(
    tester.element(find.byType(AgentChatView)),
  );
  final cardColor = config.cardColor ?? scheme.surfaceContainerLow;
  final acceptColor = config.acceptColor ?? scheme.primary;
  final rejectColor = config.rejectColor ?? scheme.onSurface;
  final gap = resolved.gap!;
  final labelColor = resolved.labelStyle?.color ?? scheme.onSurface;

  // Running status row.
  expect(runningBackground, acceptColor);
  expect(runningText, labelColor);

  // Waiting status row.
  final waitingLabel = strings.waitingForConfirmation;
  expect(find.text(waitingLabel), findsOneWidget);
  expect(
    _statusBackground(tester, waitingLabel),
    Color.alphaBlend(rejectColor.withValues(alpha: 0.22), cardColor),
  );
  expect(_statusTextColor(tester, waitingLabel), labelColor);

  // Live action group frame.
  final liveFrame = _frameOf(tester, find.text(liveDone));
  expect(liveFrame.decoration.color, cardColor);
  _expectActionShape(liveFrame.decoration.shape, config, scheme);
  _expectInsets(
    liveFrame.widestRow!,
    liveFrame.rect,
    start: 16,
    top: 8,
    end: 16,
    bottom: 12,
    reason: 'live action group',
  );

  // Restored row frame.
  final restoredRowText = find.textContaining('Lookup status · ');
  expect(restoredRowText, findsOneWidget);
  final rowFrame = _frameOf(tester, restoredRowText);
  expect(rowFrame.decoration.color, cardColor);
  _expectActionShape(rowFrame.decoration.shape, config, scheme);
  _expectInsets(
    rowFrame.widestRow!,
    rowFrame.rect,
    start: 16,
    top: 8,
    end: 16,
    bottom: 8,
    reason: 'restored row',
  );

  // Restored card frame with caption.
  final captionText = find.textContaining('Update note · ');
  final cardBody = find.text('CARD ready');
  expect(captionText, findsOneWidget);
  expect(cardBody, findsOneWidget);
  final cardFrame = _frameOf(tester, captionText);
  expect(cardFrame.decoration.color, cardColor);
  _expectActionShape(cardFrame.decoration.shape, config, scheme);
  final captionRow = cardFrame.widestRow!;
  expect(
    captionRow.top - cardFrame.rect.top,
    closeTo(8, 0.5),
    reason: 'restored card top inset',
  );
  expect(
    captionRow.left - cardFrame.rect.left,
    closeTo(16, 0.5),
    reason: 'restored card start inset',
  );
  expect(
    cardFrame.rect.right - captionRow.right,
    closeTo(16, 0.5),
    reason: 'restored card end inset',
  );
  final bodyRect = tester.getRect(cardBody);
  expect(
    bodyRect.top - captionRow.bottom,
    closeTo(8, 0.5),
    reason: 'gap between restored caption and card',
  );
  expect(
    cardFrame.rect.bottom - bodyRect.bottom,
    closeTo(12, 0.5),
    reason: 'restored card bottom inset',
  );

  // Confirmation frame.
  final title = find.text(strings.confirmationTitle('Submit request'));
  expect(title, findsOneWidget);
  final confirmFrame = _frameOf(tester, title);
  expect(confirmFrame.decoration.color, cardColor);
  _expectConfirmationShape(confirmFrame.decoration.shape, config, scheme);
  final confirmPadding =
      (config.cardPadding ??
              const EdgeInsetsDirectional.symmetric(
                horizontal: 16,
                vertical: 12,
              ))
          .resolve(TextDirection.ltr);
  final confirmContent = confirmFrame.widestColumn!;
  expect(
    confirmContent.left - confirmFrame.rect.left,
    closeTo(confirmPadding.left, 0.5),
    reason: 'confirmation start inset',
  );
  expect(
    confirmContent.top - confirmFrame.rect.top,
    closeTo(confirmPadding.top, 0.5),
    reason: 'confirmation top inset',
  );
  expect(
    confirmFrame.rect.right - confirmContent.right,
    closeTo(confirmPadding.right, 0.5),
    reason: 'confirmation end inset',
  );
  expect(
    confirmFrame.rect.bottom - confirmContent.bottom,
    closeTo(confirmPadding.bottom, 0.5),
    reason: 'confirmation bottom inset',
  );

  // Decision buttons: colors, size, position.
  final acceptFinder = find.widgetWithText(TextButton, strings.acceptLabel);
  final rejectFinder = find.widgetWithText(TextButton, strings.rejectLabel);
  expect(acceptFinder, findsOneWidget);
  expect(rejectFinder, findsOneWidget);
  final acceptButton = tester.widget<TextButton>(acceptFinder);
  final rejectButton = tester.widget<TextButton>(rejectFinder);
  expect(
    acceptButton.style?.backgroundColor?.resolve(const <WidgetState>{}),
    acceptColor,
  );
  expect(
    _effectiveTextColor(tester, find.text(strings.acceptLabel)),
    scheme.onPrimary,
  );
  expect(
    rejectButton.style?.backgroundColor?.resolve(const <WidgetState>{}),
    isNull,
  );
  expect(
    rejectButton.style?.side?.resolve(const <WidgetState>{}),
    BorderSide(color: scheme.outline),
  );
  expect(
    _effectiveTextColor(tester, find.text(strings.rejectLabel)),
    rejectColor,
  );

  for (final finder in [acceptFinder, rejectFinder]) {
    final size = tester.getSize(finder);
    expect(size.width, greaterThanOrEqualTo(48));
    expect(size.height, 48);
  }
  final acceptRect = tester.getRect(acceptFinder);
  final rejectRect = tester.getRect(rejectFinder);
  expect(acceptRect.top, closeTo(rejectRect.top, 0.5));
  expect(acceptRect.right, lessThanOrEqualTo(rejectRect.left + 0.5));
  expect(rejectRect.left - acceptRect.right, closeTo(gap, 0.5));
  expect(
    acceptRect.left - confirmFrame.rect.left,
    closeTo(confirmPadding.left, 0.5),
    reason: 'accept button starts at the confirmation content start',
  );
}

void _expectActionShape(
  ShapeBorder? shape,
  _Config config,
  ColorScheme scheme,
) {
  final custom = config.cardShape;
  if (custom != null) {
    expect(shape, same(custom), reason: 'cardShape instance is passed through');
    return;
  }
  final rounded = shape! as RoundedRectangleBorder;
  expect(
    rounded.borderRadius.resolve(TextDirection.ltr),
    BorderRadius.circular(16),
  );
  expect(rounded.side, BorderSide(color: scheme.outlineVariant));
}

void _expectConfirmationShape(
  ShapeBorder? shape,
  _Config config,
  ColorScheme scheme,
) {
  final custom = config.confirmationShape ?? config.cardShape;
  if (custom != null) {
    expect(
      shape,
      same(custom),
      reason: 'confirmation shape instance is passed through',
    );
    return;
  }
  final rounded = shape! as RoundedRectangleBorder;
  expect(
    rounded.borderRadius.resolve(TextDirection.ltr),
    BorderRadius.circular(20),
  );
  expect(rounded.side, BorderSide.none);
}

void _expectInsets(
  Rect content,
  Rect frame, {
  required double start,
  required double top,
  required double end,
  required double bottom,
  required String reason,
}) {
  expect(
    content.left - frame.left,
    closeTo(start, 0.5),
    reason: '$reason start',
  );
  expect(content.top - frame.top, closeTo(top, 0.5), reason: '$reason top');
  expect(frame.right - content.right, closeTo(end, 0.5), reason: '$reason end');
  expect(
    frame.bottom - content.bottom,
    closeTo(bottom, 0.5),
    reason: '$reason bottom',
  );
}

class _FrameInfo {
  const _FrameInfo(this.decoration, this.rect, this.rows, this.columns);

  final ShapeDecoration decoration;
  final Rect rect;
  final List<Rect> rows;
  final List<Rect> columns;

  Rect? get widestRow => _widest(rows);
  Rect? get widestColumn => _widest(columns);

  static Rect? _widest(List<Rect> rects) {
    if (rects.isEmpty) return null;
    return rects.reduce((a, b) => b.width > a.width ? b : a);
  }
}

_FrameInfo _frameOf(WidgetTester tester, Finder content) {
  final rows = <Rect>[];
  final columns = <Rect>[];
  ShapeDecoration? decoration;
  Rect? frameRect;
  tester.element(content).visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    if (widget is DecoratedBox && widget.decoration is ShapeDecoration) {
      final box = ancestor.renderObject as RenderBox?;
      if (box != null && box.hasSize && box.size.width > 100) {
        decoration = widget.decoration as ShapeDecoration;
        frameRect = box.localToGlobal(Offset.zero) & box.size;
        return false;
      }
    }
    final box = ancestor.renderObject as RenderBox?;
    if (box != null && box.hasSize) {
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (widget is Row) rows.add(rect);
      if (widget is Column) columns.add(rect);
    }
    return true;
  });
  expect(decoration, isNotNull, reason: 'No block frame found for $content.');
  expect(frameRect, isNotNull);
  return _FrameInfo(decoration!, frameRect!, rows, columns);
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

Color? _effectiveTextColor(WidgetTester tester, Finder finder) {
  final text = tester.widget<Text>(finder);
  return text.style?.color ??
      DefaultTextStyle.of(tester.element(finder)).style.color;
}

Future<void> _typeAndSend(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
  await tester.tap(find.bySemanticsLabel(ShikKitStrings.en.sendLabel));
  await tester.pump();
}

Future<void> _untilPhase(
  AgentChatController controller,
  ChatPhase phase,
) async {
  for (var i = 0; i < 40 && controller.phase != phase; i++) {
    await (WidgetsBinding.instance as TestWidgetsFlutterBinding).pump(
      Duration.zero,
    );
  }
  expect(controller.phase, phase);
}
