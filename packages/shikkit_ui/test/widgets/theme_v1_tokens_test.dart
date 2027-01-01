import 'package:shikkit_ui/src/theme/agent_chat_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('v1 tokens derive from the scheme and text theme', (
    tester,
  ) async {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      late AgentChatTheme chat;
      late ResolvedChatStyles styles;
      late ColorScheme scheme;
      late TextTheme text;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: Builder(
            builder: (context) {
              chat = AgentChatTheme.of(context);
              styles = resolveChatStyles(context);
              scheme = Theme.of(context).colorScheme;
              text = Theme.of(context).textTheme;
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      // Status color pairs.
      expect(chat.statusErrorSurface, scheme.errorContainer);
      expect(chat.statusErrorOn, scheme.onErrorContainer);
      expect(chat.statusBudgetSurface, scheme.tertiaryContainer);
      expect(chat.statusBudgetOn, scheme.onTertiaryContainer);
      expect(chat.statusAuthSurface, scheme.secondaryContainer);
      expect(chat.statusAuthOn, scheme.onSecondaryContainer);

      // Remaining color tokens.
      expect(chat.hairlineColor, scheme.outlineVariant);
      expect(chat.avatarBackground, scheme.surfaceContainerHighest);
      expect(chat.avatarForeground, scheme.primary);
      expect(chat.codeBackground, scheme.surfaceContainer);
      expect(chat.jumpSurface, scheme.surfaceContainerHighest);
      expect(chat.jumpOn, scheme.onSurface);
      expect(chat.shadowColor, scheme.shadow);

      // Action tones rotate over the three container pairs.
      final tones = chat.actionToneColors!;
      expect(tones.primarySurface, scheme.primaryContainer);
      expect(tones.primaryOn, scheme.onPrimaryContainer);
      expect(tones.secondarySurface, scheme.secondaryContainer);
      expect(tones.secondaryOn, scheme.onSecondaryContainer);
      expect(tones.tertiarySurface, scheme.tertiaryContainer);
      expect(tones.tertiaryOn, scheme.onTertiaryContainer);

      // Shape and geometry tokens.
      expect(chat.tailRadius, 6);
      final confirmation =
          styles.confirmationFrameShape! as RoundedRectangleBorder;
      expect(
        confirmation.borderRadius.resolve(TextDirection.ltr),
        BorderRadius.circular(20),
      );
      expect(confirmation.side, BorderSide.none);
      expect(
        styles.confirmationPadding,
        const EdgeInsetsDirectional.symmetric(horizontal: 16, vertical: 12),
      );
      expect(
        chat.statusShape,
        const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(16)),
        ),
      );
      expect(
        chat.actionTileShape,
        const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(10)),
        ),
      );

      // Spacing tokens.
      expect(
        chat.bubblePadding,
        const EdgeInsetsDirectional.symmetric(horizontal: 16, vertical: 10),
      );
      expect(
        chat.chipPadding,
        const EdgeInsetsDirectional.symmetric(horizontal: 16),
      );
      expect(
        chat.composerPadding,
        const EdgeInsetsDirectional.symmetric(horizontal: 16, vertical: 8),
      );
      expect(
        chat.statusPadding,
        const EdgeInsetsDirectional.symmetric(horizontal: 16, vertical: 8),
      );
      expect(chat.tightGap, 2);
      expect(chat.maxContentWidth, 720);
      expect(chat.bubbleMaxWidth, 560);

      // Elevation tokens (floating surfaces only).
      expect(chat.confirmationElevation, 1);
      expect(chat.statusElevation, 1);
      expect(chat.jumpElevation, 2);

      // Typography tokens.
      expect(chat.titleStyle, text.titleMedium);
      expect(chat.bodyStyle, text.bodyMedium);
      expect(chat.codeStyle!.fontFamily, 'monospace');
      expect(chat.codeStyle!.fontSize, 13);
      expect(chat.codeStyle!.height, closeTo(20 / 13, 1e-9));
      expect(chat.emptyTitleStyle, text.headlineSmall);

      // Motion tokens.
      expect(chat.motion, const AgentChatMotion());
      expect(chat.motion!.fast, const Duration(milliseconds: 150));
      expect(chat.motion!.base, const Duration(milliseconds: 200));
      expect(chat.motion!.emphasis, const Duration(milliseconds: 300));
      expect(chat.motion!.enterCurve, Easing.emphasizedDecelerate);
      expect(chat.motion!.exitCurve, Easing.emphasizedAccelerate);
      expect(chat.motion!.standardCurve, Easing.standard);
      expect(chat.respectDisableAnimations, isTrue);
    }
  });

  test('lerp is total between a pre-v1 theme and default construction', () {
    // Old defaults forced explicitly, per the pre-v1 _resolve table.
    const preV1 = AgentChatTheme(
      userBubbleColor: Color(0xFFEADDFF),
      userTextColor: Color(0xFF21005D),
      assistantBubbleColor: Color(0xFFE6E0E9),
      actionBlock: ChatBlockStyle(
        backgroundColor: Color(0xFFFDF8FF),
        borderRadius: BorderRadius.all(Radius.circular(12)),
      ),
      statusWaitingSurface: Color(0xFFB3261E),
      thinkingColor: Color(0xFF625B71),
      bubbleShape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(16)),
      ),
      chipShape: StadiumBorder(),
      padding: EdgeInsets.all(16),
      gap: 8,
      hairlineColor: Color(0xFF000000),
      tailRadius: 4,
      tightGap: 1,
      motion: AgentChatMotion(),
    );
    const v1 = AgentChatTheme();

    for (final t in [0.0, 0.25, 0.5, 0.75, 1.0]) {
      expect(() => preV1.lerp(v1, t), returnsNormally);
    }
    expect(identical(preV1.lerp(v1, 0), preV1), isTrue);
    expect(identical(preV1.lerp(v1, 1), v1), isTrue);
    expect(identical(v1.lerp(null, 0.25), v1), isTrue);
  });

  test('copyWith, ==, and hashCode round-trip the new tokens', () {
    const tones = ActionToneColors(
      primarySurface: Color(0xFF111111),
      primaryOn: Color(0xFF222222),
      secondarySurface: Color(0xFF333333),
      secondaryOn: Color(0xFF444444),
      tertiarySurface: Color(0xFF555555),
      tertiaryOn: Color(0xFF666666),
    );
    final theme = AgentChatTheme(
      statusErrorSurface: const Color(0xFFAAAAAA),
      statusBudgetOn: const Color(0xFFBBBBBB),
      statusAuthSurface: const Color(0xFFCCCCCC),
      hairlineColor: const Color(0xFFDDDDDD),
      actionToneColors: tones,
      avatarBackground: const Color(0xFFEEEEEE),
      codeBackground: const Color(0xFFFFFFFF),
      jumpSurface: const Color(0xFF999999),
      tailRadius: 3,
      confirmationBlock: const ChatBlockStyle(
        borderRadius: BorderRadius.all(Radius.circular(30)),
      ),
      bubblePadding: const EdgeInsets.all(4),
      tightGap: 5,
      maxContentWidth: 400,
      bubbleMaxWidth: 300,
      confirmationElevation: 7,
      shadowColor: const Color(0xFF888888),
      titleStyle: const TextStyle(fontSize: 10),
      motion: const AgentChatMotion().copyWith(
        fast: Duration(milliseconds: 100),
      ),
      respectDisableAnimations: false,
    );

    final copy = theme.copyWith();
    expect(copy, theme);
    expect(copy.hashCode, theme.hashCode);

    final changed = theme.copyWith(tailRadius: 9, tightGap: 6);
    expect(changed.tailRadius, 9);
    expect(changed.tightGap, 6);
    expect(changed.statusErrorSurface, theme.statusErrorSurface);
    expect(changed.actionToneColors, tones);
    expect(changed == theme, isFalse);

    // Value classes round-trip too.
    const motion = AgentChatMotion();
    expect(motion, motion.copyWith());
    expect(motion.hashCode, const AgentChatMotion().hashCode);
    expect(motion.copyWith(fast: Duration(milliseconds: 1)) == motion, isFalse);
    expect(tones, tones.copyWith(primarySurface: const Color(0xFF111111)));
    expect(
      tones.copyWith(tertiaryOn: const Color(0xFF000000)) == tones,
      isFalse,
    );

    // Action tones rotate across the three pairs.
    expect(tones.surfaceFor(0), tones.primarySurface);
    expect(tones.onFor(0), tones.primaryOn);
    expect(tones.surfaceFor(1), tones.secondarySurface);
    expect(tones.onFor(1), tones.secondaryOn);
    expect(tones.surfaceFor(2), tones.tertiarySurface);
    expect(tones.onFor(2), tones.tertiaryOn);
    expect(tones.surfaceFor(3), tones.primarySurface);
    expect(tones.onFor(6), tones.primaryOn);
    expect(tones.onFor(7), tones.secondaryOn);
  });

  testWidgets('explicit overrides of new tokens win over derived defaults', (
    tester,
  ) async {
    const tones = ActionToneColors(
      primarySurface: Color(0xFF102030),
      primaryOn: Color(0xFF304050),
      secondarySurface: Color(0xFF506070),
      secondaryOn: Color(0xFF708090),
      tertiarySurface: Color(0xFF90A0B0),
      tertiaryOn: Color(0xFFB0C0D0),
    );
    const override = AgentChatTheme(
      statusErrorSurface: Color(0xFF121212),
      statusErrorOn: Color(0xFF343434),
      statusBudgetSurface: Color(0xFF565656),
      statusBudgetOn: Color(0xFF787878),
      statusAuthSurface: Color(0xFF909090),
      statusAuthOn: Color(0xFF121212),
      hairlineColor: Color(0xFFABCDEF),
      actionToneColors: tones,
      avatarBackground: Color(0xFF112233),
      avatarForeground: Color(0xFF445566),
      codeBackground: Color(0xFF778899),
      jumpSurface: Color(0xFFAABBCC),
      jumpOn: Color(0xFFDDEEFF),
      tailRadius: 11,
      statusShape: StadiumBorder(),
      actionTileShape: StadiumBorder(),
      bubblePadding: EdgeInsets.all(2),
      confirmationBlock: ChatBlockStyle(padding: EdgeInsets.all(3)),
      chipPadding: EdgeInsets.all(4),
      composerPadding: EdgeInsets.all(5),
      statusPadding: EdgeInsets.all(6),
      tightGap: 7,
      maxContentWidth: 480,
      bubbleMaxWidth: 420,
      confirmationElevation: 8,
      statusElevation: 9,
      jumpElevation: 10,
      shadowColor: Color(0xFF010101),
      titleStyle: TextStyle(fontSize: 11),
      bodyStyle: TextStyle(fontSize: 12),
      codeStyle: TextStyle(fontSize: 14),
      emptyTitleStyle: TextStyle(fontSize: 15),
      motion: AgentChatMotion(fast: Duration(milliseconds: 99)),
      respectDisableAnimations: false,
    );

    late AgentChatTheme chat;
    await tester.pumpWidget(
      MaterialApp(
        home: AgentChatTheme.wrap(
          theme: override,
          child: Builder(
            builder: (context) {
              chat = AgentChatTheme.of(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );

    expect(chat.statusErrorSurface, const Color(0xFF121212));
    expect(chat.statusErrorOn, const Color(0xFF343434));
    expect(chat.statusBudgetSurface, const Color(0xFF565656));
    expect(chat.statusBudgetOn, const Color(0xFF787878));
    expect(chat.statusAuthSurface, const Color(0xFF909090));
    expect(chat.statusAuthOn, const Color(0xFF121212));
    expect(chat.hairlineColor, const Color(0xFFABCDEF));
    expect(chat.actionToneColors, tones);
    expect(chat.avatarBackground, const Color(0xFF112233));
    expect(chat.avatarForeground, const Color(0xFF445566));
    expect(chat.codeBackground, const Color(0xFF778899));
    expect(chat.jumpSurface, const Color(0xFFAABBCC));
    expect(chat.jumpOn, const Color(0xFFDDEEFF));
    expect(chat.tailRadius, 11);
    expect(chat.statusShape, StadiumBorder());
    expect(chat.actionTileShape, StadiumBorder());
    expect(chat.bubblePadding, const EdgeInsets.all(2));
    expect(chat.confirmationBlock?.padding, const EdgeInsets.all(3));
    expect(chat.chipPadding, const EdgeInsets.all(4));
    expect(chat.composerPadding, const EdgeInsets.all(5));
    expect(chat.statusPadding, const EdgeInsets.all(6));
    expect(chat.tightGap, 7);
    expect(chat.maxContentWidth, 480);
    expect(chat.bubbleMaxWidth, 420);
    expect(chat.confirmationElevation, 8);
    expect(chat.statusElevation, 9);
    expect(chat.jumpElevation, 10);
    expect(chat.shadowColor, const Color(0xFF010101));
    expect(chat.titleStyle, const TextStyle(fontSize: 11));
    expect(chat.bodyStyle, const TextStyle(fontSize: 12));
    expect(chat.codeStyle, const TextStyle(fontSize: 14));
    expect(chat.emptyTitleStyle, const TextStyle(fontSize: 15));
    expect(chat.motion!.fast, const Duration(milliseconds: 99));
    expect(chat.respectDisableAnimations, isFalse);
  });
}
