import 'package:flutter/widgets.dart';

final RegExp _number = RegExp(r'\p{N}', unicode: true);
final RegExp _letter = RegExp(r'\p{L}', unicode: true);

/// Direction of [text] from its first strong character.
///
/// Arabic, Hebrew, Syriac, Thaana, and NKo letters, including presentation
/// forms, are RTL. Other letters are LTR. Leading digits, punctuation, emoji,
/// and whitespace are skipped. When [text] has no strong character, [ambient]
/// is returned.
TextDirection detectTextDirection(String text, TextDirection ambient) {
  for (final rune in text.runes) {
    if (_isRtlStrong(rune)) return TextDirection.rtl;
    if (_isLtrStrong(rune)) return TextDirection.ltr;
  }
  return ambient;
}

bool _isRtlStrong(int rune) {
  if (!_inRtlRange(rune)) return false;
  return !_number.hasMatch(String.fromCharCodes([rune]));
}

bool _isLtrStrong(int rune) {
  return _letter.hasMatch(String.fromCharCodes([rune]));
}

bool _inRtlRange(int rune) {
  return (rune >= 0x0590 && rune <= 0x05FF) ||
      (rune >= 0x0600 && rune <= 0x06FF) ||
      (rune >= 0x0700 && rune <= 0x074F) ||
      (rune >= 0x0750 && rune <= 0x077F) ||
      (rune >= 0x0780 && rune <= 0x07BF) ||
      (rune >= 0x07C0 && rune <= 0x07FF) ||
      (rune >= 0x0870 && rune <= 0x089F) ||
      (rune >= 0x08A0 && rune <= 0x08FF) ||
      (rune >= 0xFB1D && rune <= 0xFDFF) ||
      (rune >= 0xFE70 && rune <= 0xFEFF);
}
