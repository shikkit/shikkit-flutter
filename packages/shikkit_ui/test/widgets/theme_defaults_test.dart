import 'dart:async';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// Internal resolver, hidden from the package export.
// ignore: implementation_imports
import 'package:shikkit_ui/src/theme/agent_chat_theme.dart'
    show ResolvedChatStyles, resolveChatStyles;

import '../support/chat_harness.dart';

void main() {
  testWidgets('of derives colors and text styles in light and dark themes', (
    tester,
  ) async {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      late AgentChatTheme chat;
      late ResolvedChatStyles styles;
      late ColorScheme scheme;
      late TextTheme textTheme;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: Builder(
            builder: (context) {
              chat = AgentChatTheme.of(context);
              styles = resolveChatStyles(context);
              scheme = Theme.of(context).colorScheme;
              textTheme = Theme.of(context).textTheme;
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      expect(chat.userBubbleColor, scheme.primary);
      expect(chat.userTextColor, scheme.onPrimary);
      expect(chat.assistantBubbleColor, scheme.surfaceContainerHigh);
      expect(chat.assistantTextColor, scheme.onSurface);
      expect(chat.thinkingColor, scheme.primary);
      expect(chat.errorColor, scheme.error);
      expect(chat.budgetColor, scheme.tertiary);
      expect(chat.messageStyle, textTheme.bodyLarge);
      expect(chat.labelStyle, textTheme.labelLarge);
      expect(chat.captionStyle, textTheme.bodySmall);
      expect(styles.actionBackground, scheme.surfaceContainerLow);
      expect(styles.confirmationBackground, scheme.surfaceContainerLow);
      expect(styles.statusRunning, scheme.primary);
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
        chat.chipShape,
        StadiumBorder(side: BorderSide(color: scheme.outlineVariant)),
      );
      expect(chat.composerDecoration?.fillColor, scheme.surfaceContainerHigh);
      expect(
        chat.padding,
        const EdgeInsetsDirectional.symmetric(horizontal: 16, vertical: 8),
      );
      expect(chat.gap, 12);
    }
  });

  testWidgets(
    'widget theme overrides the extension, which overrides defaults',
    (tester) async {
      const widgetTheme = AgentChatTheme(userBubbleColor: Color(0xFF112233));
      const extensionTheme = AgentChatTheme(
        userBubbleColor: Color(0xFFAABBCC),
        actionBlock: ChatBlockStyle(backgroundColor: Color(0xFF445566)),
      );

      late AgentChatTheme withExtension;
      late ColorScheme scheme;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF00695C),
            ),
            extensions: const [extensionTheme],
          ),
          home: Builder(
            builder: (context) {
              withExtension = AgentChatTheme.of(context);
              scheme = Theme.of(context).colorScheme;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(withExtension.userBubbleColor, const Color(0xFFAABBCC));
      expect(
        withExtension.actionBlock?.backgroundColor,
        const Color(0xFF445566),
      );
      expect(withExtension.assistantBubbleColor, scheme.surfaceContainerHigh);
      expect(withExtension.errorColor, scheme.error);

      late AgentChatTheme withWidget;
      late TextTheme textTheme;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF00695C),
            ),
            extensions: const [extensionTheme],
          ),
          home: AgentChatTheme.wrap(
            theme: widgetTheme,
            child: Builder(
              builder: (context) {
                withWidget = AgentChatTheme.of(context);
                scheme = Theme.of(context).colorScheme;
                textTheme = Theme.of(context).textTheme;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      expect(withWidget.userBubbleColor, const Color(0xFF112233));
      expect(withWidget.actionBlock?.backgroundColor, const Color(0xFF445566));
      expect(withWidget.assistantBubbleColor, scheme.surfaceContainerHigh);
      expect(withWidget.messageStyle, textTheme.bodyLarge);
    },
  );

  test('copyWith replaces only the given fields', () {
    const original = AgentChatTheme(userBubbleColor: Color(0xFF111111), gap: 4);
    final copied = original.copyWith(userBubbleColor: const Color(0xFF222222));
    expect(copied.userBubbleColor, const Color(0xFF222222));
    expect(copied.gap, 4);
    expect(copied.assistantBubbleColor, isNull);
    expect(copied.actionBlock, isNull);
    expect(copied.messageStyle, isNull);
  });

  test('lerp interpolates colors and returns this or other for null', () {
    const start = AgentChatTheme(
      userBubbleColor: Color(0xFF000000),
      statusRunningSurface: Color(0xFFFF0000),
      gap: 0,
    );
    const end = AgentChatTheme(
      userBubbleColor: Color(0xFFFFFFFF),
      statusRunningSurface: Color(0xFF0000FF),
      gap: 10,
    );

    final mid = start.lerp(end, 0.5);
    expect(
      mid.userBubbleColor,
      Color.lerp(start.userBubbleColor, end.userBubbleColor, 0.5),
    );
    expect(
      mid.statusRunningSurface,
      Color.lerp(start.statusRunningSurface, end.statusRunningSurface, 0.5),
    );
    expect(mid.gap, 5);

    expect(identical(start.lerp(null, 0.25), start), isTrue);
    expect(identical(start.lerp(null, 1), start), isTrue);
    expect(identical(start.lerp(end, 0), start), isTrue);
    expect(identical(start.lerp(end, 1), end), isTrue);
  });

  group('statusForegroundColor token contract', () {
    const token = Color(0xFF123456);

    test('copyWith changes only the token', () {
      const original = AgentChatTheme(
        thinkingColor: Color(0xFF111111),
        labelStyle: TextStyle(fontSize: 13),
        gap: 4,
      );
      final copied = original.copyWith(statusForegroundColor: token);
      expect(copied.statusForegroundColor, token);
      expect(copied.thinkingColor, original.thinkingColor);
      expect(copied.labelStyle, original.labelStyle);
      expect(copied.gap, 4);
      // No sentinel-clearing: an omitted field keeps the value.
      expect(copied.copyWith().statusForegroundColor, token);
      expect(original.statusForegroundColor, isNull);
    });

    test('lerp interpolates the token, including the null side', () {
      const start = AgentChatTheme(statusForegroundColor: Color(0xFF000000));
      const end = AgentChatTheme(statusForegroundColor: Color(0xFFFFFFFF));
      expect(
        start.lerp(end, 0.5).statusForegroundColor,
        Color.lerp(start.statusForegroundColor, end.statusForegroundColor, 0.5),
      );

      // null → color and color → null must interpolate, not throw.
      const bare = AgentChatTheme();
      expect(
        bare.lerp(end, 0.5).statusForegroundColor,
        Color.lerp(null, end.statusForegroundColor, 0.5),
      );
      expect(
        end.lerp(bare, 0.5).statusForegroundColor,
        Color.lerp(end.statusForegroundColor, null, 0.5),
      );
    });

    test('equality and hash follow the token', () {
      const base = AgentChatTheme(thinkingColor: Color(0xFF111111));
      final withToken = base.copyWith(statusForegroundColor: token);
      final withOther = base.copyWith(
        statusForegroundColor: const Color(0xFF654321),
      );
      final withSame = base.copyWith(statusForegroundColor: token);

      expect(withToken, isNot(withOther));
      expect(withToken.hashCode, isNot(withOther.hashCode));
      expect(withToken, withSame);
      expect(withToken.hashCode, withSame.hashCode);
    });

    testWidgets(
      'unset token defaults to onSurface at the row, not in _resolve',
      (tester) async {
        // FR-007 pins _resolve to leave the token null when unset (filling it
        // with onSurface would dead-end the row's labelStyle fallback and
        // recolor hosts with a colored labelStyle). The onSurface default
        // therefore lives in the presence row's own chain — asserted here on
        // the rendered label.
        final hold = Completer<void>();
        final chat = await pumpChat(
          tester,
          fixture: ChatFixture(
            responses: [
              ScriptedStreamResponse(
                chunks: ['Hi'],
                gates: [hold],
                response: const ModelResponse(
                  content: 'Hi',
                  finishReason: 'stop',
                ),
              ),
            ],
          ),
          chatTheme: const AgentChatTheme(
            // No color on the label style, so the row must fall through to
            // the scheme's onSurface.
            labelStyle: TextStyle(fontSize: 13),
          ),
        );
        addTearDown(chat.controller!.dispose);
        await tester.enterText(find.byType(TextField), 'Hello');
        await tester.pump();
        await tester.tap(find.bySemanticsLabel(ShikKitStrings.en.sendLabel));
        await tester.pump();
        for (
          var i = 0;
          i < 40 && chat.controller!.phase != ChatPhase.thinking;
          i++
        ) {
          await tester.pump(Duration.zero);
        }
        await tester.pump();

        final scheme = Theme.of(
          tester.element(find.byType(AgentChatView)),
        ).colorScheme;
        final resolved = AgentChatTheme.of(
          tester.element(find.byType(AgentChatView)),
        );
        expect(resolved.statusForegroundColor, isNull);
        expect(
          tester
              .widget<Text>(find.text(ShikKitStrings.en.thinking))
              .style!
              .color,
          scheme.onSurface,
        );

        hold.complete();
        for (
          var i = 0;
          i < 40 && chat.controller!.phase != ChatPhase.idle;
          i++
        ) {
          await tester.pump(Duration.zero);
        }
      },
    );
  });
}
