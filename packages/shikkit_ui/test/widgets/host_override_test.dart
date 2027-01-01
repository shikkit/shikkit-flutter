import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// Internal resolver, hidden from the package export.
// ignore: implementation_imports
import 'package:shikkit_ui/src/theme/agent_chat_theme.dart'
    show ResolvedChatStyles, resolveChatStyles;

import '../support/chat_harness.dart';

/// The host developer experience (US8): zero required host changes, explicit
/// overrides always win — including custom non-directional bubble shapes,
/// which must reach both roles unrewritten — and constructing
/// [AgentChatTheme] with no arguments yields the complete new default set.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a custom non-directional bubble shape is used as given', (
    tester,
  ) async {
    const shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(8)),
    );
    final chat = await pumpChat(
      tester,
      chatTheme: const AgentChatTheme(bubbleShape: shape),
      fixture: ChatFixture(responses: [_reply('Answer')]),
    );
    addTearDown(chat.controller!.dispose);

    await typeAndSend(tester, 'Question');
    await untilPhase(chat.controller!, ChatPhase.idle);
    await tester.pump();

    final userBubble = bubbleContaining(tester, 'Question');
    final assistantBubble = bubbleContaining(tester, 'Answer');
    expect(
      (userBubble.decoration as ShapeDecoration).shape,
      same(shape),
      reason: 'The user bubble must use the host shape as given.',
    );
    expect(
      (assistantBubble.decoration as ShapeDecoration).shape,
      same(shape),
      reason: 'The assistant bubble must use the host shape as given.',
    );
  });

  testWidgets('every re-pointed default yields to a host override', (
    tester,
  ) async {
    const host = AgentChatTheme(
      userBubbleColor: Color(0xFF111111),
      userTextColor: Color(0xFF121212),
      assistantBubbleColor: Color(0xFF131313),
      actionBlock: ChatBlockStyle(
        backgroundColor: Color(0xFF141414),
        borderRadius: BorderRadius.all(Radius.circular(3)),
      ),
      statusWaitingSurface: Color(0xFF151515),
      thinkingColor: Color(0xFF161616),
      bubbleShape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(8)),
      ),
      chipShape: StadiumBorder(),
      composerDecoration: InputDecoration(fillColor: Color(0xFF171717)),
      padding: EdgeInsets.all(33),
      gap: 33,
    );
    final resolved = await _resolveHostTheme(tester, host);

    expect(resolved.userBubbleColor, host.userBubbleColor);
    expect(resolved.userTextColor, host.userTextColor);
    expect(resolved.assistantBubbleColor, host.assistantBubbleColor);
    expect(resolved.actionBlock, host.actionBlock);
    expect(resolved.statusWaitingSurface, host.statusWaitingSurface);
    expect(resolved.thinkingColor, host.thinkingColor);
    expect(resolved.bubbleShape, host.bubbleShape);
    expect(resolved.chipShape, host.chipShape);
    expect(resolved.composerDecoration, host.composerDecoration);
    expect(resolved.padding, host.padding);
    expect(resolved.gap, host.gap);
  });

  testWidgets('overrides of every new token group win over the defaults', (
    tester,
  ) async {
    const tones = ActionToneColors(
      primarySurface: Color(0xFF210101),
      primaryOn: Color(0xFF220202),
      secondarySurface: Color(0xFF230303),
      secondaryOn: Color(0xFF240404),
      tertiarySurface: Color(0xFF250505),
      tertiaryOn: Color(0xFF260606),
    );
    const host = AgentChatTheme(
      // Colors.
      statusErrorSurface: Color(0xFF311111),
      statusErrorOn: Color(0xFF322222),
      statusBudgetSurface: Color(0xFF333333),
      statusBudgetOn: Color(0xFF344444),
      statusAuthSurface: Color(0xFF355555),
      statusAuthOn: Color(0xFF366666),
      hairlineColor: Color(0xFF377777),
      actionToneColors: tones,
      avatarBackground: Color(0xFF388888),
      avatarForeground: Color(0xFF399999),
      codeBackground: Color(0xFF401010),
      jumpSurface: Color(0xFF412222),
      jumpOn: Color(0xFF423333),
      // Shapes.
      tailRadius: 3,
      confirmationBlock: ChatBlockStyle(
        borderRadius: BorderRadius.all(Radius.circular(21)),
        padding: EdgeInsets.symmetric(horizontal: 25, vertical: 13),
      ),
      statusShape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(22)),
      ),
      actionTileShape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(23)),
      ),
      // Spacing.
      bubblePadding: EdgeInsets.symmetric(horizontal: 24, vertical: 11),
      chipPadding: EdgeInsets.symmetric(horizontal: 26),
      composerPadding: EdgeInsets.symmetric(horizontal: 27, vertical: 9),
      statusPadding: EdgeInsets.symmetric(horizontal: 28, vertical: 10),
      tightGap: 3,
      maxContentWidth: 333,
      bubbleMaxWidth: 222,
      // Elevation.
      confirmationElevation: 5,
      statusElevation: 6,
      jumpElevation: 7,
      shadowColor: Color(0xFF444444),
      // Typography.
      titleStyle: TextStyle(fontSize: 11),
      bodyStyle: TextStyle(fontSize: 12),
      codeStyle: TextStyle(fontSize: 13, fontFamily: 'test-mono'),
      emptyTitleStyle: TextStyle(fontSize: 14),
      // Motion.
      motion: AgentChatMotion(fast: Duration(milliseconds: 99)),
      respectDisableAnimations: false,
    );
    final resolved = await _resolveHostTheme(tester, host);

    expect(resolved.statusErrorSurface, host.statusErrorSurface);
    expect(resolved.statusErrorOn, host.statusErrorOn);
    expect(resolved.statusBudgetSurface, host.statusBudgetSurface);
    expect(resolved.statusBudgetOn, host.statusBudgetOn);
    expect(resolved.statusAuthSurface, host.statusAuthSurface);
    expect(resolved.statusAuthOn, host.statusAuthOn);
    expect(resolved.hairlineColor, host.hairlineColor);
    expect(resolved.actionToneColors, tones);
    expect(resolved.avatarBackground, host.avatarBackground);
    expect(resolved.avatarForeground, host.avatarForeground);
    expect(resolved.codeBackground, host.codeBackground);
    expect(resolved.jumpSurface, host.jumpSurface);
    expect(resolved.jumpOn, host.jumpOn);
    expect(resolved.tailRadius, host.tailRadius);
    expect(resolved.confirmationBlock, host.confirmationBlock);
    expect(resolved.statusShape, host.statusShape);
    expect(resolved.actionTileShape, host.actionTileShape);
    expect(resolved.bubblePadding, host.bubblePadding);
    expect(resolved.chipPadding, host.chipPadding);
    expect(resolved.composerPadding, host.composerPadding);
    expect(resolved.statusPadding, host.statusPadding);
    expect(resolved.tightGap, host.tightGap);
    expect(resolved.maxContentWidth, host.maxContentWidth);
    expect(resolved.bubbleMaxWidth, host.bubbleMaxWidth);
    expect(resolved.confirmationElevation, host.confirmationElevation);
    expect(resolved.statusElevation, host.statusElevation);
    expect(resolved.jumpElevation, host.jumpElevation);
    expect(resolved.shadowColor, host.shadowColor);
    expect(resolved.titleStyle, host.titleStyle);
    expect(resolved.bodyStyle, host.bodyStyle);
    expect(resolved.codeStyle, host.codeStyle);
    expect(resolved.emptyTitleStyle, host.emptyTitleStyle);
    expect(resolved.motion, host.motion);
    expect(resolved.respectDisableAnimations, false);
  });

  testWidgets('a theme with no arguments renders the full new defaults', (
    tester,
  ) async {
    final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF6750A4));
    final resolved = await _resolveHostTheme(
      tester,
      const AgentChatTheme(),
      scheme,
    );

    final styles = await _resolveHostStyles(
      tester,
      const AgentChatTheme(),
      scheme,
    );

    // Re-pointed fields all derive from the host scheme.
    expect(resolved.userBubbleColor, scheme.primary);
    expect(resolved.userTextColor, scheme.onPrimary);
    expect(resolved.assistantBubbleColor, scheme.surfaceContainerHigh);
    expect(resolved.thinkingColor, scheme.primary);
    expect(
      resolved.bubbleShape,
      const RoundedRectangleBorder(
        borderRadius: BorderRadiusDirectional.all(Radius.circular(20)),
      ),
    );
    expect(styles.actionBackground, scheme.surfaceContainerLow);
    expect(styles.confirmationBackground, scheme.surfaceContainerLow);
    expect(
      styles.reject!.foregroundColor!.resolve(const <WidgetState>{}),
      scheme.onSurface,
    );
    final actionShape = styles.actionShape! as RoundedRectangleBorder;
    expect(
      actionShape.borderRadius.resolve(TextDirection.ltr),
      BorderRadius.circular(16),
    );
    expect(actionShape.side, BorderSide(color: scheme.outlineVariant));
    expect(
      resolved.chipShape,
      StadiumBorder(side: BorderSide(color: scheme.outlineVariant)),
    );
    final composer = resolved.composerDecoration!;
    expect(composer.filled, isTrue);
    expect(composer.fillColor, scheme.surfaceContainerHigh);
    expect(
      (composer.enabledBorder as OutlineInputBorder).borderRadius,
      BorderRadius.circular(28),
    );
    expect(
      (composer.enabledBorder as OutlineInputBorder).borderSide,
      BorderSide.none,
    );
    expect(
      (composer.focusedBorder as OutlineInputBorder).borderSide,
      BorderSide(color: scheme.primary, width: 2),
    );
    expect(
      resolved.padding,
      const EdgeInsetsDirectional.symmetric(horizontal: 16, vertical: 8),
    );
    expect(resolved.gap, 12);

    // Every new token group carries its documented default.
    expect(resolved.statusErrorSurface, scheme.errorContainer);
    expect(resolved.hairlineColor, scheme.outlineVariant);
    expect(
      resolved.actionToneColors,
      ActionToneColors(
        primarySurface: scheme.primaryContainer,
        primaryOn: scheme.onPrimaryContainer,
        secondarySurface: scheme.secondaryContainer,
        secondaryOn: scheme.onSecondaryContainer,
        tertiarySurface: scheme.tertiaryContainer,
        tertiaryOn: scheme.onTertiaryContainer,
      ),
    );
    expect(resolved.jumpSurface, scheme.surfaceContainerHighest);
    expect(resolved.tailRadius, 6);
    expect(resolved.tightGap, 2);
    expect(resolved.maxContentWidth, 720);
    expect(resolved.bubbleMaxWidth, 560);
    expect(resolved.confirmationElevation, 1);
    expect(resolved.statusElevation, 1);
    expect(resolved.jumpElevation, 2);
    expect(resolved.shadowColor, scheme.shadow);
    expect(resolved.emptyTitleStyle!.fontSize, 24); // headlineSmall
    expect(resolved.motion, const AgentChatMotion());
    expect(resolved.respectDisableAnimations, isTrue);
  });
}

/// Resolves [host] exactly as a host app would: ambient [ThemeData], then the
/// widget-level [AgentChatTheme.wrap] override.
Future<AgentChatTheme> _resolveHostTheme(
  WidgetTester tester,
  AgentChatTheme host, [
  ColorScheme? scheme,
]) async {
  late AgentChatTheme resolved;
  await tester.pumpWidget(
    // A plain Theme, not MaterialApp: repumping MaterialApp with a new theme
    // does not propagate to dependents in widget tests.
    Theme(
      data: ThemeData(
        colorScheme:
            scheme ?? ColorScheme.fromSeed(seedColor: const Color(0xFF6750A4)),
      ),
      child: AgentChatTheme.wrap(
        theme: host,
        child: Builder(
          builder: (context) {
            resolved = AgentChatTheme.of(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    ),
  );
  return resolved;
}

Future<ResolvedChatStyles> _resolveHostStyles(
  WidgetTester tester,
  AgentChatTheme host, [
  ColorScheme? scheme,
]) async {
  late ResolvedChatStyles resolved;
  await tester.pumpWidget(
    Theme(
      data: ThemeData(
        colorScheme:
            scheme ?? ColorScheme.fromSeed(seedColor: const Color(0xFF6750A4)),
      ),
      child: AgentChatTheme.wrap(
        theme: host,
        child: Builder(
          builder: (context) {
            resolved = resolveChatStyles(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    ),
  );
  return resolved;
}

/// The message-bubble [DecoratedBox] whose subtree shows [text].
DecoratedBox bubbleContaining(WidgetTester tester, String text) {
  final matches = find
      .byWidgetPredicate(
        (widget) =>
            widget is DecoratedBox && widget.decoration is ShapeDecoration,
      )
      .evaluate()
      .where((element) => _containsText(element, text))
      .map((element) => element.widget as DecoratedBox)
      .toList();
  expect(matches, hasLength(1), reason: 'Expected one bubble for "$text".');
  return matches.single;
}

bool _containsText(Element element, String text) {
  var found = false;
  void visit(Element child) {
    if (found) return;
    final widget = child.widget;
    if (widget is SelectableText && widget.data == text ||
        widget is Text && widget.data == text) {
      found = true;
      return;
    }
    child.visitChildElements(visit);
  }

  element.visitChildElements(visit);
  return found;
}

ScriptedStreamResponse _reply(String text) {
  return ScriptedStreamResponse(
    chunks: [text],
    response: ModelResponse(content: text, finishReason: 'stop'),
  );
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
