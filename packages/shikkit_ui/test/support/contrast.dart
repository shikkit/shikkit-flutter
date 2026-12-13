import 'dart:math' as math;

import 'package:flutter/material.dart';

/// WCAG 2.x contrast math for spot-checking the tonal pairs the restyle
/// introduces. Both colors are assumed opaque — scheme containers are.
///
/// Normal-text AA is 4.5:1; graphical objects (glyphs, icons) are 3:1.

double _linearize(double channel) {
  return channel <= 0.03928
      ? channel / 12.92
      : math.pow((channel + 0.055) / 1.055, 2.4).toDouble();
}

/// WCAG relative luminance of [color], in 0..1.
double relativeLuminance(Color color) {
  return 0.2126 * _linearize(color.r) +
      0.7152 * _linearize(color.g) +
      0.0722 * _linearize(color.b);
}

/// WCAG contrast ratio between [a] and [b], in 1..21.
double contrastRatio(Color a, Color b) {
  final la = relativeLuminance(a);
  final lb = relativeLuminance(b);
  final lighter = math.max(la, lb);
  final darker = math.min(la, lb);
  return (lighter + 0.05) / (darker + 0.05);
}
