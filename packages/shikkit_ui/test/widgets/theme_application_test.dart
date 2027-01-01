import 'dart:async';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';

const _userBubble = Color(0xFF101010);
const _assistantBubble = Color(0xFF202020);
const _accept = Color(0xFF303030);
const _reject = Color(0xFF404040);
const _thinking = Color(0xFF505050);
const _gap = 20.0;
const _padding = EdgeInsetsDirectional.fromSTEB(5, 6, 7, 8);
const _cardBorder = Color(0xFF606060);
const _cardRadius = BorderRadius.all(Radius.circular(4));
const _cardShape = RoundedRectangleBorder(
  borderRadius: _cardRadius,
  side: BorderSide(color: _cardBorder, width: 1),
);
const _messageStyle = TextStyle(
  fontSize: 21,
  height: 1.1,
  fontFamily: 'ChatMessage',
);
const _labelStyle = TextStyle(fontSize: 17, fontFamily: 'ChatLabel');
const _captionStyle = TextStyle(fontSize: 11, fontFamily: 'ChatCaption');
const _composer = InputDecoration(
  filled: true,
  fillColor: Color(0xFF707070),
  hintStyle: TextStyle(color: Color(0xFF808080), fontSize: 19),
  border: OutlineInputBorder(
    borderSide: BorderSide(color: Color(0xFF909090), width: 4),
  ),
);

const _chatTheme = AgentChatTheme(
  userBubbleColor: _userBubble,
  assistantBubbleColor: _assistantBubble,
  thinkingColor: _thinking,
  actionBlock: ChatBlockStyle(
    borderColor: _cardBorder,
    borderRadius: _cardRadius,
  ),
  confirmationBlock: ChatBlockStyle(
    borderColor: _cardBorder,
    borderRadius: _cardRadius,
  ),
  confirmationButtons: ConfirmationButtonsStyle(
    accept: ButtonStyle(
      foregroundColor: WidgetStatePropertyAll<Color>(_accept),
    ),
    reject: ButtonStyle(
      foregroundColor: WidgetStatePropertyAll<Color>(_reject),
    ),
  ),
  statusRunningSurface: _accept,
  statusWaitingSurface: _reject,
  messageStyle: _messageStyle,
  labelStyle: _labelStyle,
  captionStyle: _captionStyle,
  composerDecoration: _composer,
  padding: _padding,
  gap: _gap,
);

void main() {
  final strings = ShikKitStrings.en;

  testWidgets(
    'a widget AgentChatTheme changes bubbles, cards, banner, composer, text, and spacing',
    (tester) async {
      await expectThemedTree(
        tester,
        strings: strings,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF00695C)),
        ),
        chatTheme: _chatTheme,
      );
    },
  );

  testWidgets(
    'a ThemeData extension AgentChatTheme changes bubbles, cards, banner, composer, text, and spacing',
    (tester) async {
      await expectThemedTree(
        tester,
        strings: strings,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF00695C)),
          extensions: const [_chatTheme],
        ),
      );
    },
  );

  testWidgets(
    'with no theme the view follows light and dark themes without losing entries',
    (tester) async {
      final light = ThemeData(brightness: Brightness.light);
      final dark = ThemeData(brightness: Brightness.dark);
      final fixture = ChatFixture(
        responses: const [
          ScriptedStreamResponse(
            chunks: ['Assistant line'],
            response: ModelResponse(
              content: 'Assistant line',
              finishReason: 'stop',
            ),
          ),
        ],
      );
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      addTearDown(controller.dispose);
      final host = GlobalKey<_ThemeHostState>();
      await tester.pumpWidget(
        _ThemeHost(key: host, controller: controller, light: light, dark: dark),
      );

      await typeAndSend(tester, 'User line');
      await untilPhase(controller, ChatPhase.idle);
      await tester.pump();

      final lightScheme = Theme.of(
        tester.element(find.byType(AgentChatView)),
      ).colorScheme;
      final lightText = Theme.of(
        tester.element(find.byType(AgentChatView)),
      ).textTheme;
      expect(bubbleColor(tester, 'User line'), lightScheme.primary);
      expect(
        bubbleColor(tester, 'Assistant line'),
        lightScheme.surfaceContainerHigh,
      );
      expect(
        tester
            .widget<SelectableText>(
              find.widgetWithText(SelectableText, 'User line'),
            )
            .style
            ?.fontSize,
        lightText.bodyLarge?.fontSize,
      );
      expect(
        tester
            .widget<SelectableText>(
              find.widgetWithText(SelectableText, 'User line'),
            )
            .style
            ?.color,
        lightScheme.onPrimary,
      );
      expect(composerFill(tester), lightScheme.surfaceContainerHigh);
      final count = controller.entries.length;

      host.currentState!.showDark();
      await tester.pump();

      final darkScheme = Theme.of(
        tester.element(find.byType(AgentChatView)),
      ).colorScheme;
      expect(controller.entries, hasLength(count));
      expect(find.text('User line'), findsOneWidget);
      expect(find.text('Assistant line'), findsOneWidget);
      expect(bubbleColor(tester, 'User line'), darkScheme.primary);
      expect(
        bubbleColor(tester, 'Assistant line'),
        darkScheme.surfaceContainerHigh,
      );
      expect(
        tester
            .widget<SelectableText>(
              find.widgetWithText(SelectableText, 'User line'),
            )
            .style
            ?.color,
        darkScheme.onPrimary,
      );
      expect(composerFill(tester), darkScheme.surfaceContainerHigh);
      expect(
        bubbleColor(tester, 'User line'),
        isNot(lightScheme.primaryContainer),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('an animated ThemeData change interpolates without errors', (
    tester,
  ) async {
    const startBubble = Color(0xFF000000);
    const endBubble = Color(0xFFFFFFFF);
    final light = ThemeData(
      brightness: Brightness.light,
      extensions: const [
        AgentChatTheme(
          userBubbleColor: startBubble,
          confirmationBlock: ChatBlockStyle(
            borderRadius: BorderRadius.all(Radius.zero),
          ),
        ),
      ],
    );
    final dark = ThemeData(
      brightness: Brightness.dark,
      extensions: const [
        AgentChatTheme(
          userBubbleColor: endBubble,
          confirmationBlock: ChatBlockStyle(
            borderRadius: BorderRadius.all(Radius.circular(20)),
          ),
        ),
      ],
    );
    final fixture = ChatFixture(
      responses: [
        toolResponse(
          name: 'submit_request',
          arguments: const {'id': 'abc123', 'note': 'hello'},
        ),
      ],
    );
    final controller = AgentChatController(conversation: fixture.conversation);
    addTearDown(controller.dispose);
    final host = GlobalKey<_AnimatingThemeState>();
    await tester.pumpWidget(
      _AnimatingTheme(
        key: host,
        controller: controller,
        light: light,
        dark: dark,
      ),
    );

    await typeAndSend(tester, 'User line');
    await untilPhase(controller, ChatPhase.awaitingConfirmation);
    await tester.pump();

    expect(bubbleColor(tester, 'User line'), startBubble);
    expect(cardRadius(tester), 0);
    final count = controller.entries.length;

    host.currentState!.showDark();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final midBubble = bubbleColor(tester, 'User line');
    final lerped = Color.lerp(startBubble, endBubble, 0.5)!;
    expect(midBubble, isNot(startBubble));
    expect(midBubble, isNot(endBubble));
    expect((midBubble.r - lerped.r).abs(), lessThan(0.25));
    expect(cardRadius(tester), inInclusiveRange(6, 14));
    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump();

    expect(bubbleColor(tester, 'User line'), endBubble);
    expect(cardRadius(tester), 20);
    expect(controller.entries, hasLength(count));
    expect(find.text('User line'), findsOneWidget);
    expect(find.text('Confirm Submit request'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

Future<void> expectThemedTree(
  WidgetTester tester, {
  required ShikKitStrings strings,
  ThemeData? theme,
  AgentChatTheme? chatTheme,
}) async {
  useTallSurface(tester);
  final chat = await pumpChat(
    tester,
    theme: theme,
    chatTheme: chatTheme,
    fixture: ChatFixture(
      responses: [
        const ScriptedStreamResponse(
          chunks: ['Assistant line'],
          response: ModelResponse(
            content: 'Assistant line',
            finishReason: 'stop',
          ),
        ),
        toolResponse(
          name: 'submit_request',
          arguments: const {'id': 'abc123', 'note': 'hello'},
        ),
      ],
    ),
  );
  addTearDown(chat.controller!.dispose);

  await typeAndSend(tester, 'User line');
  await untilPhase(chat.controller!, ChatPhase.idle);
  await tester.pump();
  await typeAndSend(tester, 'Please submit');
  await untilPhase(chat.controller!, ChatPhase.awaitingConfirmation);
  await tester.pump();

  expect(bubbleColor(tester, 'User line'), _userBubble);
  expect(bubbleColor(tester, 'Assistant line'), _assistantBubble);
  expect(cardShapeOf(tester), _cardShape);
  expect(buttonForeground(tester, strings.acceptLabel), _accept);
  expect(buttonForeground(tester, strings.rejectLabel), _reject);

  final userStyle = tester
      .widget<SelectableText>(find.widgetWithText(SelectableText, 'User line'))
      .style;
  expect(userStyle?.fontSize, _messageStyle.fontSize);
  expect(userStyle?.fontFamily, _messageStyle.fontFamily);
  expect(
    tester
        .widget<Text>(find.text('Submit a request for one item.'))
        .style
        ?.fontFamily,
    _messageStyle.fontFamily,
  );
  expect(
    tester
        .widget<Text>(find.text(strings.confirmationTitle('Submit request')))
        .style
        ?.fontFamily,
    _labelStyle.fontFamily,
  );
  expect(
    tester
        .widget<Text>(find.text(strings.confirmationTitle('Submit request')))
        .style
        ?.fontSize,
    _labelStyle.fontSize,
  );
  expect(
    tester.widget<Text>(find.text(strings.confirmationBody)).style?.fontFamily,
    _captionStyle.fontFamily,
  );
  expect(
    tester.widget<Text>(find.text(strings.confirmationBody)).style?.fontSize,
    _captionStyle.fontSize,
  );

  final decoration = tester
      .widget<TextField>(find.byType(TextField))
      .decoration!;
  expect(decoration.fillColor, _composer.fillColor);
  expect(decoration.hintStyle, _composer.hintStyle);
  expect(decoration.hintText, strings.inputHint);
  expect(
    (decoration.border! as OutlineInputBorder).borderSide,
    (_composer.border! as OutlineInputBorder).borderSide,
  );

  final bubblePads = find.ancestor(
    of: find.widgetWithText(SelectableText, 'User line'),
    matching: find.byType(Padding),
  );
  expect(tester.widget<Padding>(bubblePads.at(0)).padding, _padding);
  expect(
    tester.widget<Padding>(bubblePads.at(1)).padding,
    const EdgeInsetsDirectional.only(bottom: _gap),
  );
  expect(
    tester.getTopLeft(find.text(strings.confirmationBody)).dy -
        tester
            .getBottomLeft(
              find.text(strings.confirmationTitle('Submit request')),
            )
            .dy,
    closeTo(_gap, 0.5),
  );

  final hold = Completer<void>();
  final thinking = await pumpChat(
    tester,
    theme: theme,
    chatTheme: chatTheme,
    fixture: ChatFixture(
      responses: [
        ScriptedStreamResponse(
          chunks: const ['Hi'],
          gates: [hold],
          response: const ModelResponse(content: 'Hi', finishReason: 'stop'),
        ),
      ],
    ),
  );
  addTearDown(thinking.controller!.dispose);
  addTearDown(() {
    if (!hold.isCompleted) hold.complete();
  });
  await typeAndSend(tester, 'Hello');
  await untilPhase(thinking.controller!, ChatPhase.thinking);
  await tester.pump();

  expect(bannerColor(tester, find.text(strings.thinking)), _thinking);
  expect(
    tester.widget<Text>(find.text(strings.thinking)).style?.fontFamily,
    _labelStyle.fontFamily,
  );
  hold.complete();
  await tester.pump();
  expect(tester.takeException(), isNull);
}

class _ThemeHost extends StatefulWidget {
  const _ThemeHost({
    super.key,
    required this.controller,
    required this.light,
    required this.dark,
  });

  final AgentChatController controller;
  final ThemeData light;
  final ThemeData dark;

  @override
  State<_ThemeHost> createState() => _ThemeHostState();
}

class _ThemeHostState extends State<_ThemeHost> {
  var _dark = false;

  void showDark() => setState(() => _dark = true);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Theme(
        data: _dark ? widget.dark : widget.light,
        child: AgentChatView(controller: widget.controller),
      ),
    );
  }
}

class _AnimatingTheme extends StatefulWidget {
  const _AnimatingTheme({
    super.key,
    required this.controller,
    required this.light,
    required this.dark,
  });

  final AgentChatController controller;
  final ThemeData light;
  final ThemeData dark;

  @override
  State<_AnimatingTheme> createState() => _AnimatingThemeState();
}

class _AnimatingThemeState extends State<_AnimatingTheme> {
  var _dark = false;

  void showDark() => setState(() => _dark = true);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: AnimatedTheme(
        data: _dark ? widget.dark : widget.light,
        duration: const Duration(milliseconds: 200),
        child: AgentChatView(controller: widget.controller),
      ),
    );
  }
}

Color bubbleColor(WidgetTester tester, String text) {
  Color? color;
  tester.element(find.text(text)).visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    if (widget is DecoratedBox && widget.decoration is ShapeDecoration) {
      color = (widget.decoration as ShapeDecoration).color;
      return false;
    }
    return true;
  });
  expect(color, isNotNull, reason: text);
  return color!;
}

ShapeBorder cardShapeOf(WidgetTester tester) {
  final title = find.text(
    ShikKitStrings.en.confirmationTitle('Submit request'),
  );
  ShapeBorder? shape;
  tester.element(title).visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    if (widget is DecoratedBox && widget.decoration is ShapeDecoration) {
      shape = (widget.decoration as ShapeDecoration).shape;
      return false;
    }
    return true;
  });
  expect(shape, isNotNull);
  return shape!;
}

double cardRadius(WidgetTester tester) {
  final shape = cardShapeOf(tester) as RoundedRectangleBorder;
  return shape.borderRadius.resolve(TextDirection.ltr).topLeft.x;
}

Color? buttonForeground(WidgetTester tester, String label) {
  return DefaultTextStyle.of(tester.element(find.text(label))).style.color;
}

Color? composerFill(WidgetTester tester) {
  return tester.widget<TextField>(find.byType(TextField)).decoration?.fillColor;
}

Color? bannerColor(WidgetTester tester, Finder finder) {
  Color? background;
  tester.element(finder).visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    if (widget is ColoredBox) {
      background = widget.color;
      return false;
    }
    return true;
  });
  return background;
}

ScriptedStreamResponse toolResponse({
  required String name,
  required Map<String, Object?> arguments,
}) {
  return ScriptedStreamResponse(
    response: ModelResponse(
      toolCalls: [
        ToolCall(
          id: 'call-1',
          name: name,
          argumentsJson:
              '{"id":"${arguments['id']}","note":"${arguments['note'] ?? ''}"}',
        ),
      ],
      finishReason: 'tool_calls',
    ),
  );
}

void useTallSurface(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(800, 2400);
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
