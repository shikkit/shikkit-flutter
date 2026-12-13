import 'package:shikkit_core/shikkit_core.dart';
import 'package:flutter/widgets.dart';

import '../models/money.dart';

/// First-strong-character direction, matching the chat widget's rule.
///
/// Arabic, Hebrew, Syriac, Thaana, and NKo letters are right-to-left. Other
/// letters are left-to-right. Leading digits and punctuation are skipped.
/// When [text] has no strong character, [ambient] is returned.
TextDirection textDirectionFor(String text, TextDirection ambient) {
  for (final rune in text.runes) {
    if (_isRtlStrong(rune)) return TextDirection.rtl;
    if (_isLtrStrong(rune)) return TextDirection.ltr;
  }
  return ambient;
}

/// Wraps [value] in left-to-right isolates (U+2066 … U+2069).
///
/// Amounts, phone numbers, and order references stay in order inside
/// right-to-left text. The isolates are not the legacy override characters.
String isolateLtr(String value) => '$_lri$value$_pdi';

const String _lri = '\u2066';
const String _pdi = '\u2069';

/// Renders [Money.displayText] as plain text inside a left-to-right isolate.
class MoneyText extends StatelessWidget {
  /// Shows [money] verbatim when the host supplied `formatted`.
  const MoneyText(
    this.money, {
    super.key,
    this.style,
    this.rich = false,
    this.isolate = false,
  });

  /// Amount to show. Never recomputed.
  final Money money;

  /// Optional style. Defaults to the ambient [DefaultTextStyle].
  final TextStyle? style;

  /// When true, paints with [RichText] so a pinned total can be the only [Text].
  final bool rich;

  /// When true, wraps [Money.displayText] in left-to-right isolates.
  ///
  /// Product rows leave this off: a search card must not contain an isolate
  /// character after store text is sanitized. Order totals turn it on.
  final bool isolate;

  @override
  Widget build(BuildContext context) {
    final shown = isolate ? isolateLtr(money.displayText) : money.displayText;
    final direction = textDirectionFor(
      money.displayText,
      Directionality.of(context),
    );
    final resolved = style ?? DefaultTextStyle.of(context).style;
    if (rich) {
      return RichText(
        textDirection: direction,
        text: TextSpan(text: shown, style: resolved),
      );
    }
    return Text(shown, style: style, textDirection: direction);
  }
}

/// Store text rendered as plain [Text] after [UntrustedText.sanitize].
class SafeText extends StatelessWidget {
  /// Sanitizes [data] and shows it. Empty input still builds a [Text].
  const SafeText(
    this.data, {
    super.key,
    this.maxLines,
    this.style,
    this.maxChars = 500,
  });

  /// Untrusted store or shopper text.
  final String data;

  /// Line cap. Null wraps without a cap.
  final int? maxLines;

  /// Optional style.
  final TextStyle? style;

  /// Rune cap passed to [UntrustedText.sanitize].
  final int maxChars;

  @override
  Widget build(BuildContext context) {
    final cleaned = UntrustedText.sanitize(data, maxChars: maxChars);
    return Text(
      cleaned,
      style: style,
      maxLines: maxLines,
      overflow: maxLines == null ? TextOverflow.clip : TextOverflow.ellipsis,
      softWrap: true,
      textDirection: textDirectionFor(cleaned, Directionality.of(context)),
    );
  }
}

/// Sanitized [value], or null when it is missing or blank after cleanup.
String? sanitizedOrNull(String? value, {required int maxChars}) {
  if (value == null) return null;
  final cleaned = UntrustedText.sanitize(value, maxChars: maxChars);
  if (cleaned.isEmpty) return null;
  return cleaned;
}

bool _isRtlStrong(int rune) {
  if (!_inRtlRange(rune)) return false;
  return !_isDigit(rune);
}

bool _isLtrStrong(int rune) {
  if (_isDigit(rune)) return false;
  return (rune >= 0x41 && rune <= 0x5A) ||
      (rune >= 0x61 && rune <= 0x7A) ||
      (rune >= 0x00C0 && rune <= 0x024F) ||
      (rune >= 0x0370 && rune <= 0x052F) ||
      (rune >= 0x1E00 && rune <= 0x1EFF);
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

bool _isDigit(int rune) => rune >= 0x30 && rune <= 0x39;
