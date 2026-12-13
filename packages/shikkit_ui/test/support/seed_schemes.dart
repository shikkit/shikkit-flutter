import 'package:flutter/material.dart';

/// The five demo schemes from the design artifact, used as test seeds.
///
/// Four are exactly what `ColorScheme.fromSeed` produces for the artifact's
/// seed colors. The fifth ("mono") is the artifact's hand-rolled zero-chroma
/// host scheme (see `shikkit-scheme-mono.css`), reproduced verbatim here:
/// `fromSeed` always injects primary chroma, so a grey seed cannot produce it.
enum SeedScheme { baseline, teal, amber, slate, mono }

const _seedColors = <SeedScheme, int>{
  SeedScheme.baseline: 0xFF6750A4,
  SeedScheme.teal: 0xFF00796B,
  SeedScheme.amber: 0xFF8D6E00,
  SeedScheme.slate: 0xFF7A7F85,
};

/// Builds the [SeedScheme]'s scheme for [brightness].
ColorScheme seedColorScheme(SeedScheme seed, Brightness brightness) {
  final color = _seedColors[seed];
  if (color != null) {
    return ColorScheme.fromSeed(
      seedColor: Color(color),
      brightness: brightness,
    );
  }
  return _monoScheme(brightness);
}

// Mono scheme values copied from docs/design/shikkit-ui/shikkit-scheme-mono.css.
ColorScheme _monoScheme(Brightness brightness) {
  return brightness == Brightness.light
      ? const ColorScheme(
          brightness: Brightness.light,
          primary: Color(0xFF5E5E5E),
          onPrimary: Color(0xFFFFFFFF),
          primaryContainer: Color(0xFFE2E2E2),
          onPrimaryContainer: Color(0xFF1B1B1B),
          secondary: Color(0xFF5E5E5E),
          onSecondary: Color(0xFFFFFFFF),
          secondaryContainer: Color(0xFFE2E2E2),
          onSecondaryContainer: Color(0xFF1B1B1B),
          tertiary: Color(0xFF5E5E5E),
          onTertiary: Color(0xFFFFFFFF),
          tertiaryContainer: Color(0xFFE2E2E2),
          onTertiaryContainer: Color(0xFF1B1B1B),
          error: Color(0xFFBA1A1A),
          onError: Color(0xFFFFFFFF),
          errorContainer: Color(0xFFFFDAD6),
          onErrorContainer: Color(0xFF410002),
          surface: Color(0xFFF9F9F9),
          onSurface: Color(0xFF1B1B1B),
          onSurfaceVariant: Color(0xFF474747),
          outline: Color(0xFF777777),
          outlineVariant: Color(0xFFC6C6C6),
          shadow: Color(0xFF000000),
          scrim: Color(0xFF000000),
          inverseSurface: Color(0xFF303030),
          onInverseSurface: Color(0xFFF1F1F1),
          inversePrimary: Color(0xFFC6C6C6),
          surfaceContainerLowest: Color(0xFFFFFFFF),
          surfaceContainerLow: Color(0xFFF3F3F3),
          surfaceContainer: Color(0xFFEEEEEE),
          surfaceContainerHigh: Color(0xFFE8E8E8),
          surfaceContainerHighest: Color(0xFFE2E2E2),
        )
      : const ColorScheme(
          brightness: Brightness.dark,
          primary: Color(0xFFC6C6C6),
          onPrimary: Color(0xFF303030),
          primaryContainer: Color(0xFF474747),
          onPrimaryContainer: Color(0xFFE2E2E2),
          secondary: Color(0xFFC6C6C6),
          onSecondary: Color(0xFF303030),
          secondaryContainer: Color(0xFF474747),
          onSecondaryContainer: Color(0xFFE2E2E2),
          tertiary: Color(0xFFC6C6C6),
          onTertiary: Color(0xFF303030),
          tertiaryContainer: Color(0xFF474747),
          onTertiaryContainer: Color(0xFFE2E2E2),
          error: Color(0xFFFFB4AB),
          onError: Color(0xFF690005),
          errorContainer: Color(0xFF93000A),
          onErrorContainer: Color(0xFFFFDAD6),
          surface: Color(0xFF131313),
          onSurface: Color(0xFFE2E2E2),
          onSurfaceVariant: Color(0xFFC6C6C6),
          outline: Color(0xFF919191),
          outlineVariant: Color(0xFF474747),
          shadow: Color(0xFF000000),
          scrim: Color(0xFF000000),
          inverseSurface: Color(0xFFE2E2E2),
          onInverseSurface: Color(0xFF303030),
          inversePrimary: Color(0xFF5E5E5E),
          surfaceContainerLowest: Color(0xFF0E0E0E),
          surfaceContainerLow: Color(0xFF1B1B1B),
          surfaceContainer: Color(0xFF1F1F1F),
          surfaceContainerHigh: Color(0xFF2A2A2A),
          surfaceContainerHighest: Color(0xFF353535),
        );
}
