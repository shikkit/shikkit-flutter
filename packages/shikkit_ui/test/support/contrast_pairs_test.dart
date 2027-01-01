import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'contrast.dart';
import 'seed_schemes.dart';

/// Contrast spot-check (handoff §7): every container/on pair the restyle
/// introduces meets WCAG AA — 4.5:1 for text pairs, 3:1 for glyph pairs —
/// across the design artifact's five schemes × light/dark.
///
/// "AA by construction" still gets proven once, here, so a future token
/// re-pointing cannot silently drop below the bar.
void main() {
  for (final seed in SeedScheme.values) {
    for (final brightness in Brightness.values) {
      testWidgets('${seed.name} ${brightness.name} pairs meet AA', (
        tester,
      ) async {
        final scheme = seedColorScheme(seed, brightness);
        final theme = await _resolveTheme(tester, scheme);
        final label = '${seed.name}/${brightness.name}';

        void aaText(Color foreground, Color background, String pair) {
          final ratio = contrastRatio(foreground, background);
          expect(
            ratio,
            greaterThanOrEqualTo(4.5),
            reason:
                '$label $pair text contrast $ratio is below WCAG AA 4.5:1 '
                '($foreground on $background)',
          );
        }

        void aaGlyph(Color foreground, Color background, String pair) {
          final ratio = contrastRatio(foreground, background);
          expect(
            ratio,
            greaterThanOrEqualTo(3.0),
            reason:
                '$label $pair glyph contrast $ratio is below WCAG AA 3:1 '
                '($foreground on $background)',
          );
        }

        // Status strip pairs.
        aaText(theme.statusErrorOn!, theme.statusErrorSurface!, 'error');
        aaText(theme.statusBudgetOn!, theme.statusBudgetSurface!, 'budget');
        aaText(theme.statusAuthOn!, theme.statusAuthSurface!, 'auth');

        // Rotating action-tone pairs.
        final tones = theme.actionToneColors!;
        aaText(tones.primaryOn, tones.primarySurface, 'action primary');
        aaText(tones.secondaryOn, tones.secondarySurface, 'action secondary');
        aaText(tones.tertiaryOn, tones.tertiarySurface, 'action tertiary');

        // Avatar glyph and jump pill label.
        aaGlyph(theme.avatarForeground!, theme.avatarBackground!, 'avatar');
        aaText(theme.jumpOn!, theme.jumpSurface!, 'jump pill');

        // The person's bubble and the filled Approve share the primary pair.
        aaText(theme.userTextColor!, theme.userBubbleColor!, 'user bubble');

        // Backgrounds of hairline-bordered surfaces must still carry AA text:
        // cards, the composer field, code blocks, and the chips' bar surface.
        aaText(scheme.onSurface, scheme.surfaceContainerLow, 'card');
        aaText(
          scheme.onSurface,
          theme.composerDecoration!.fillColor!,
          'composer field',
        );
        aaText(scheme.onSurface, theme.codeBackground!, 'code block');
        aaText(scheme.onSurface, scheme.surface, 'chip bar');
      });
    }
  }
}

/// Resolves the default [AgentChatTheme] under [scheme], exactly as the
/// running app would.
Future<AgentChatTheme> _resolveTheme(WidgetTester tester, ColorScheme scheme) {
  late AgentChatTheme resolved;
  return tester
      .pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(colorScheme: scheme),
          home: Builder(
            builder: (context) {
              resolved = AgentChatTheme.of(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      )
      .then((_) => resolved);
}
