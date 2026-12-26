import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:shikkit_ui/src/view/message_bubble.dart';

import '../support/chat_harness.dart';

class _Run {
  const _Run(this.text, this.style, this.direction);

  final String text;
  final TextStyle style;
  final TextDirection? direction;
}

Iterable<_Run> _walkSpan(
  InlineSpan span,
  TextStyle inherited,
  TextDirection? direction,
) sync* {
  if (span is TextSpan) {
    final style = span.style == null ? inherited : inherited.merge(span.style);
    final text = span.text;
    if (text != null && text.isNotEmpty) {
      yield _Run(text, style, direction);
    }
    for (final child in span.children ?? const <InlineSpan>[]) {
      yield* _walkSpan(child, style, direction);
    }
  }
}

Iterable<_Run> _runs(WidgetTester tester) sync* {
  final bubble = find.byType(MessageBubble);
  for (final widget in tester.widgetList<SelectableText>(
    find.descendant(of: bubble, matching: find.byType(SelectableText)),
  )) {
    final base = widget.style ?? const TextStyle();
    if (widget.textSpan != null) {
      yield* _walkSpan(widget.textSpan!, base, widget.textDirection);
    } else if (widget.data != null && widget.data!.isNotEmpty) {
      yield _Run(widget.data!, base, widget.textDirection);
    }
  }
  for (final widget in tester.widgetList<Text>(
    find.descendant(of: bubble, matching: find.byType(Text)),
  )) {
    final base = widget.style ?? const TextStyle();
    if (widget.textSpan != null) {
      yield* _walkSpan(widget.textSpan!, base, widget.textDirection);
    } else if (widget.data != null && widget.data!.isNotEmpty) {
      yield _Run(widget.data!, base, widget.textDirection);
    }
  }
}

String _visibleText(WidgetTester tester) {
  final buffer = StringBuffer();
  for (final run in _runs(tester)) {
    buffer.write(run.text);
  }
  return buffer.toString();
}

_Run _runContaining(WidgetTester tester, String text) {
  return _runs(tester).firstWhere(
    (run) => run.text.contains(text),
    orElse: () => throw TestFailure('no run contains "$text"'),
  );
}

_Run _runExact(WidgetTester tester, String text) {
  return _runs(tester).firstWhere(
    (run) => run.text == text,
    orElse: () => throw TestFailure('no run is "$text"'),
  );
}

Future<AgentChatTheme> _pumpLiveEntry(
  WidgetTester tester,
  AssistantMessageEntry entry, {
  bool disableAnimations = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Builder(
        builder: (context) {
          return MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(disableAnimations: disableAnimations),
            child: Scaffold(
              body: SingleChildScrollView(
                child: AgentChatTheme.wrap(
                  theme: const AgentChatTheme(),
                  child: MessageBubble(key: ValueKey(entry.id), entry: entry),
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
  await tester.pump();
  return AgentChatTheme.of(tester.element(find.byType(MessageBubble)));
}

Finder _textWidget(WidgetTester tester, String plain) {
  return find.descendant(
    of: find.byType(MessageBubble),
    matching: find.byWidgetPredicate((widget) {
      if (widget is SelectableText) {
        final value = widget.data ?? widget.textSpan?.toPlainText();
        return value == plain;
      }
      if (widget is Text) {
        final value = widget.data ?? widget.textSpan?.toPlainText();
        return value == plain;
      }
      return false;
    }),
  );
}

Future<AgentChatTheme> _pumpReply(
  WidgetTester tester,
  String text, {
  AssistantMessageStatus status = AssistantMessageStatus.complete,
  bool truncated = false,
  ThemeData? theme,
  AgentChatTheme? chatTheme,
  TextDirection direction = TextDirection.ltr,
  double textScale = 1.0,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);

  final entry = AssistantMessageEntry(
    id: 'a1',
    text: text,
    status: status,
    truncated: truncated,
  );
  addTearDown(entry.dispose);
  await tester.pumpWidget(
    MaterialApp(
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
              child: Scaffold(
                body: SingleChildScrollView(
                  child: AgentChatTheme.wrap(
                    theme: chatTheme ?? const AgentChatTheme(),
                    child: MessageBubble(entry: entry),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
  await tester.pump();
  return AgentChatTheme.of(tester.element(find.byType(MessageBubble)));
}

Future<String> _copyAll(WidgetTester tester) async {
  final calls = <MethodCall>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        calls.add(call);
      }
      return null;
    },
  );
  addTearDown(() {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
  });
  final state = tester.state<SelectionAreaState>(find.byType(SelectionArea));
  state.selectableRegion.selectAll();
  await tester.pump();
  // ignore: deprecated_member_use
  state.selectableRegion.copySelection(SelectionChangedCause.toolbar);
  await tester.pump();
  await tester.pump();
  expect(calls, isNotEmpty, reason: 'copy must reach the clipboard');
  return (calls.last.arguments as Map<Object?, Object?>)['text']! as String;
}

List<String> _semanticsLabels(WidgetTester tester) {
  final labels = <String>[];
  void visit(SemanticsNode node) {
    final label = node.getSemanticsData().label;
    if (label.isNotEmpty) labels.add(label);
    node.visitChildren((child) {
      visit(child);
      return true;
    });
  }

  visit(tester.getSemantics(find.byType(MessageBubble)));
  return labels;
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('each supported form is drawn without its marks', (tester) async {
    const reply = '''
# Heading

**bold** *italic* `inline`

- bullet one
1. number one

```dart
final x = 1;
```''';
    await _pumpReply(tester, reply);

    final visible = _visibleText(tester);
    expect(visible, isNot(contains('*')));
    expect(visible, isNot(contains('`')));
    expect(visible, isNot(contains('#')));
    expect(visible, contains('Heading'));
    expect(visible, contains('bold'));
    expect(visible, contains('italic'));
    expect(visible, contains('inline'));
    expect(visible, contains('bullet one'));
    expect(visible, contains('1.'));
    expect(visible, contains('number one'));
    expect(visible, contains('final x = 1;'));
    expect(find.byType(SelectableText), findsNothing);
    expect(find.byType(SelectionArea), findsOneWidget);

    final heading = _runContaining(tester, 'Heading');
    expect(heading.style.fontWeight, FontWeight.bold);

    final bold = _runContaining(tester, 'bold');
    expect(bold.style.fontWeight, FontWeight.bold);

    final italic = _runContaining(tester, 'italic');
    expect(italic.style.fontStyle, FontStyle.italic);

    final inline = _runContaining(tester, 'inline');
    expect(inline.style.fontFamily, 'monospace');

    final code = _runContaining(tester, 'final x = 1;');
    expect(code.style.fontFamily, 'monospace');
  });

  testWidgets('a heading uses the message size in bold', (tester) async {
    final theme = await _pumpReply(tester, '# A heading');
    final heading = _runContaining(tester, 'A heading');
    expect(heading.style.fontWeight, FontWeight.bold);
    expect(heading.style.fontSize, theme.messageStyle!.fontSize);
  });

  testWidgets('each paragraph takes its own direction', (tester) async {
    await _pumpReply(tester, 'English first\n\nمرحبا بالعالم');
    final english = _runContaining(tester, 'English first');
    final arabic = _runContaining(tester, 'مرحبا بالعالم');
    expect(english.direction, TextDirection.ltr);
    expect(arabic.direction, TextDirection.rtl);
  });

  testWidgets('mixed-language list numbers stay on the reply side', (
    tester,
  ) async {
    await _pumpReply(tester, 'Intro\n\n1. مرحبا');
    final marker = find.descendant(
      of: find.byType(MessageBubble),
      matching: find.text('1.'),
    );
    final item = _textWidget(tester, 'مرحبا');
    expect(marker, findsOneWidget);
    expect(item, findsOneWidget);
    expect(
      tester.getCenter(marker).dx,
      lessThan(tester.getCenter(item).dx),
      reason: 'an LTR reply keeps its numbers on the left',
    );

    await _pumpReply(tester, 'مقدمة\n\n1. Hello');
    final rtlMarker = find.descendant(
      of: find.byType(MessageBubble),
      matching: find.text('1.'),
    );
    final rtlItem = _textWidget(tester, 'Hello');
    expect(rtlMarker, findsOneWidget);
    expect(rtlItem, findsOneWidget);
    expect(
      tester.getCenter(rtlMarker).dx,
      greaterThan(tester.getCenter(rtlItem).dx),
      reason: 'an RTL reply keeps its numbers on the right',
    );
  });

  testWidgets('nested list indent follows the reply direction', (tester) async {
    await _pumpReply(tester, '- أ\n  - ب', direction: TextDirection.ltr);
    var markers = find.descendant(
      of: find.byType(MessageBubble),
      matching: find.text('•'),
    );
    expect(markers, findsNWidgets(2));
    expect(
      tester.getCenter(markers.at(1)).dx,
      lessThan(tester.getCenter(markers.at(0)).dx),
      reason: 'an RTL reply indents its nested list on the right',
    );

    await _pumpReply(tester, '- one\n  - two', direction: TextDirection.rtl);
    markers = find.descendant(
      of: find.byType(MessageBubble),
      matching: find.text('•'),
    );
    expect(markers, findsNWidgets(2));
    expect(
      tester.getCenter(markers.at(1)).dx,
      greaterThan(tester.getCenter(markers.at(0)).dx),
      reason: 'an LTR reply indents its nested list on the left',
    );
  });

  testWidgets('a long code line wraps without overflow', (tester) async {
    final line = List.filled(200, 'x').join();
    await _pumpReply(tester, '```\n$line\n```');
    await tester.pump();
    expect(tester.takeException(), isNull);
    final code = _textWidget(tester, line);
    expect(code, findsOneWidget);
    expect(tester.getSize(code).width, lessThanOrEqualTo(390));
  });

  testWidgets('code blocks are left to right and bordered with the hairline', (
    tester,
  ) async {
    final theme = await _pumpReply(
      tester,
      '```\ncode here\n```',
      direction: TextDirection.rtl,
    );
    final code = _textWidget(tester, 'code here');
    expect(code, findsOneWidget);
    final text = tester.widget<Text>(code);
    expect(text.textDirection, TextDirection.ltr);

    final boxes = tester
        .widgetList<DecoratedBox>(
          find.ancestor(of: code, matching: find.byType(DecoratedBox)),
        )
        .toList();
    expect(
      boxes.any((box) {
        final decoration = box.decoration;
        if (decoration is! BoxDecoration) return false;
        final border = decoration.border;
        return decoration.color == theme.codeBackground &&
            border != null &&
            border.top.color == theme.hairlineColor;
      }),
      isTrue,
    );
  });

  testWidgets('the host code-font fallback list wins', (tester) async {
    await _pumpReply(
      tester,
      '`code`',
      chatTheme: AgentChatTheme(
        codeStyle: TextStyle(
          fontFamily: 'HostMono',
          fontFamilyFallback: const ['HostFallback'],
        ),
      ),
    );
    final host = _runContaining(tester, 'code');
    expect(host.style.fontFamily, 'HostMono');
    expect(host.style.fontFamilyFallback, ['HostFallback']);

    await _pumpReply(tester, '`code`');
    final fallback = _runContaining(tester, 'code');
    expect(
      fallback.style.fontFamilyFallback,
      containsAll(['Menlo', 'Courier', 'Noto Sans Arabic', 'Geeza Pro']),
    );
  });

  testWidgets('selection across blocks copies words and numbers per block', (
    tester,
  ) async {
    const reply = '''
# Title

1. First item

- Bullet item

```dart
final x = 1;
```''';
    await _pumpReply(tester, reply);
    expect(
      await _copyAll(tester),
      'Title\n1. First item\nBullet item\nfinal x = 1;',
    );

    const rtlReply = '''
# عنوان

1. أول

- عنصر

```dart
final x = 1;
```''';
    await _pumpReply(tester, rtlReply, direction: TextDirection.rtl);
    expect(await _copyAll(tester), 'عنوان\n1. أول\nعنصر\nfinal x = 1;');
  });

  testWidgets('semantics carry the words without marks', (tester) async {
    final handle = tester.ensureSemantics();
    const reply = '''
# Title

1. First item

- Bullet item

```dart
final x = 1;
```''';
    await _pumpReply(tester, reply);
    final labels = _semanticsLabels(tester).join('\n');
    expect(labels, contains('Title'));
    expect(labels, contains('1.'));
    expect(labels, contains('First item'));
    expect(labels, contains('Bullet item'));
    expect(labels, contains('final x = 1;'));
    expect(labels, isNot(contains('#')));
    expect(labels, isNot(contains('*')));
    expect(labels, isNot(contains('`')));
    expect(labels, isNot(contains('•')));
    handle.dispose();
  });

  testWidgets('the reply complete announcement speaks without marks', (
    tester,
  ) async {
    final announcements = <String>[];
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(
      SystemChannels.accessibility,
      (Object? message) async {
        final map = message! as Map<Object?, Object?>;
        if (map['type'] == 'announce') {
          final data = map['data']! as Map<Object?, Object?>;
          announcements.add(data['message']! as String);
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<dynamic>(
            SystemChannels.accessibility,
            null,
          );
    });

    const reply = '# Title\n\n1. First item\n\n- Bullet item';
    final chat = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: [reply],
            response: const ModelResponse(content: reply, finishReason: 'stop'),
          ),
        ],
      ),
    );
    addTearDown(chat.controller!.dispose);

    await typeAndSend(tester, 'Go');
    await untilPhase(chat.controller!, ChatPhase.idle);
    await tester.pump(const Duration(milliseconds: 300));

    expect(announcements, [
      '${ShikKitStrings.en.semanticsReplyComplete} '
          'Title\n1. First item\nBullet item',
    ]);
  });

  testWidgets('large text scale does not overflow a formatted reply', (
    tester,
  ) async {
    const reply = '''
# A fairly long heading for a narrow phone

A paragraph with **bold** and *italic* words that wraps across lines.

1. First numbered item with enough words to wrap.

- A bullet item with enough words to wrap.

```dart
final value = "a long code line that also has to wrap on a narrow phone";
```''';
    await _pumpReply(tester, reply, textScale: 2.0);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('formatted replies are readable in light, dark and host themes', (
    tester,
  ) async {
    const reply = '# Heading\n\nHello **bold** `code`';
    final themes = <({ThemeData? material, AgentChatTheme? chat})>[
      (material: null, chat: null),
      (material: ThemeData.dark(), chat: null),
      (
        material: ThemeData(),
        chat: const AgentChatTheme(
          assistantBubbleColor: Color(0xFF102030),
          assistantTextColor: Color(0xFFF1F2F3),
          codeBackground: Color(0xFF203040),
          hairlineColor: Color(0xFF405060),
          codeStyle: TextStyle(fontFamily: 'HostMono'),
        ),
      ),
    ];
    for (final entry in themes) {
      final theme = await _pumpReply(
        tester,
        reply,
        theme: entry.material,
        chatTheme: entry.chat,
      );
      expect(tester.takeException(), isNull);
      final heading = _runContaining(tester, 'Heading');
      expect(heading.style.color, theme.assistantTextColor);
      final code = _runContaining(tester, 'code');
      expect(code.style.backgroundColor, theme.codeBackground);
      expect(code.style.fontFamily, theme.codeStyle!.fontFamily);
    }
  });

  testWidgets('one unmarked paragraph keeps the plain SelectableText', (
    tester,
  ) async {
    const reply = 'Just a plain reply';
    await _pumpReply(tester, reply);
    final selectable = tester.widget<SelectableText>(
      find.descendant(
        of: find.byType(MessageBubble),
        matching: find.byType(SelectableText),
      ),
    );
    expect(selectable.data, reply);
    expect(selectable.textSpan, isNull);
    expect(find.byType(SelectionArea), findsNothing);
  });

  testWidgets('stopped, broken-off and truncated replies show open marks', (
    tester,
  ) async {
    const reply = '**bold and `code and *italic';
    final cases = [
      (status: AssistantMessageStatus.stopped, truncated: false),
      (status: AssistantMessageStatus.incomplete, truncated: false),
      (status: AssistantMessageStatus.complete, truncated: true),
    ];
    for (final item in cases) {
      await _pumpReply(
        tester,
        reply,
        status: item.status,
        truncated: item.truncated,
      );
      final visible = _visibleText(tester);
      expect(visible, contains(reply));
      for (final run in _runs(tester)) {
        expect(run.style.fontWeight, isNot(FontWeight.bold));
        expect(run.style.fontStyle, isNot(FontStyle.italic));
        expect(run.style.fontFamily, isNot('monospace'));
      }
    }
  });

  testWidgets('the newest words fade from the common prefix of visible text', (
    tester,
  ) async {
    // A held trailing character resolves: the old visible text was "word"
    // (the underscore held back), the new one is "word_x", so only "_x"
    // fades even though the old raw text was longer than "word".
    final held = AssistantMessageEntry(id: 'a1', text: 'word_');
    addTearDown(held.dispose);
    final theme = await _pumpLiveEntry(tester, held);
    final full = theme.assistantTextColor!;
    held.appendText('x');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(_runExact(tester, 'word').style.color, full);
    final faded = _runExact(tester, '_x').style.color!;
    expect(faded, isNot(full));
    expect(faded.a, greaterThan(0));
    expect(faded.a, lessThan(full.a));
    await tester.pump(const Duration(milliseconds: 250));
    expect(_runExact(tester, 'word_x').style.color, full);

    // Across blocks: the previous visible text stays settled and the new list
    // item's words fade from the first character of the new block.
    final across = AssistantMessageEntry(id: 'a2', text: 'First');
    addTearDown(across.dispose);
    await _pumpLiveEntry(tester, across);
    across.appendText('\n\n- item');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(_runExact(tester, 'First').style.color, full);
    final itemColor = _runExact(tester, 'item').style.color!;
    expect(itemColor, isNot(full));
    expect(itemColor.a, greaterThan(0));
    expect(itemColor.a, lessThan(full.a));

    // Closing a mark does not grow the visible text, so it must not fade.
    final closed = AssistantMessageEntry(id: 'a3', text: '**bold*');
    addTearDown(closed.dispose);
    await _pumpLiveEntry(tester, closed);
    closed.appendText('*');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(_runExact(tester, 'bold').style.color, full);
    // The next real growth fades from after the words, not the mark.
    closed.appendText(' more');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(_runExact(tester, 'bold').style.color, full);
    final more = _runExact(tester, ' more').style.color!;
    expect(more, isNot(full));
    expect(more.a, lessThan(full.a));

    // Reduced motion keeps formatted replies fully painted at every step.
    final reduced = AssistantMessageEntry(id: 'a4', text: 'Hello **bold**');
    addTearDown(reduced.dispose);
    await _pumpLiveEntry(tester, reduced, disableAnimations: true);
    reduced.appendText(' more');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(
      find.descendant(
        of: find.byType(MessageBubble),
        matching: find.byType(AnimatedBuilder),
      ),
      findsNothing,
    );
    expect(_runExact(tester, 'Hello ').style.color, full);
    expect(_runExact(tester, 'bold').style.color, full);
    expect(_runExact(tester, ' more').style.color, full);
  });

  testWidgets('a mark that is all that arrived so far is not shown', (
    tester,
  ) async {
    var id = 0;
    for (final partial in ['*', '**', '`', '``', '```', '#', '-', '1.']) {
      final entry = AssistantMessageEntry(id: 'p${id++}', text: partial);
      addTearDown(entry.dispose);
      await _pumpLiveEntry(tester, entry);
      expect(_visibleText(tester), isNot(contains(partial)), reason: partial);
    }
  });

  testWidgets('blocks are spaced and the items of one list are not', (
    tester,
  ) async {
    final theme = await _pumpReply(tester, 'One\n\nTwo\n\n- three\n- four');
    final space = theme.tightGap! * 4;
    Rect box(String text) => tester.getRect(_textWidget(tester, text));
    expect(box('Two').top - box('One').bottom, space);
    expect(box('three').top - box('Two').bottom, space);
    expect(box('four').top - box('three').bottom, 0);

    await _pumpReply(tester, '- five\n  - six\n1. seven');
    expect(box('six').top - box('five').bottom, 0);
    expect(box('seven').top - box('six').bottom, space);
  });
}
