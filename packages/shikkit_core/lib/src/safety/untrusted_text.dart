/// Pure text cleanup for untrusted strings.
///
/// Exported through the package barrel. Callers sanitize before showing text
/// or sending it to a model.
abstract final class UntrustedText {
  /// Strips controls, hidden characters, and simple HTML, then truncates.
  ///
  /// C0 and C1 controls are removed except plain space. Tab and newline are
  /// treated as whitespace and collapsed. Zero-width characters (U+200B–U+200F,
  /// U+2060, U+FEFF) and bidi override or isolate characters (U+202A–U+202E,
  /// U+2066–U+2069) are removed. Simple HTML tags are removed and their inner
  /// text is kept. Runs of whitespace become one space, then the string is
  /// trimmed.
  ///
  /// Truncation counts runes and never splits a surrogate pair. When the text
  /// is shortened, the result ends with `…` and its rune length is [maxChars].
  static String sanitize(String input, {required int maxChars}) {
    final collapsed = _collapse(_stripTags(_stripHidden(input)));
    return _truncate(collapsed, maxChars);
  }

  /// True only for an absolute `http` or `https` URL that has a host.
  static bool isSafeImageUrl(String? url) {
    if (url == null || url.isEmpty) return false;
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return false;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return false;
    return uri.host.isNotEmpty;
  }
}

final RegExp _tag = RegExp('<[^>]*>');

String _stripHidden(String input) {
  final buffer = StringBuffer();
  for (final rune in input.runes) {
    if (_isZeroWidthOrBidi(rune) || _isDisallowedControl(rune)) continue;
    buffer.writeCharCode(rune);
  }
  return buffer.toString();
}

String _stripTags(String input) => input.replaceAll(_tag, '');

String _collapse(String input) {
  final buffer = StringBuffer();
  var started = false;
  var pendingSpace = false;
  for (final rune in input.runes) {
    if (_isCollapsibleWhitespace(rune)) {
      if (started) pendingSpace = true;
      continue;
    }
    if (pendingSpace) {
      buffer.writeCharCode(0x20);
      pendingSpace = false;
    }
    buffer.writeCharCode(rune);
    started = true;
  }
  return buffer.toString();
}

String _truncate(String text, int maxChars) {
  final runes = text.runes.toList();
  if (runes.length <= maxChars) return text;
  if (maxChars < 1) return '';
  final keep = maxChars - 1;
  return '${String.fromCharCodes(runes.take(keep))}…';
}

bool _isZeroWidthOrBidi(int rune) {
  return (rune >= 0x200B && rune <= 0x200F) ||
      rune == 0x2060 ||
      rune == 0xFEFF ||
      (rune >= 0x202A && rune <= 0x202E) ||
      (rune >= 0x2066 && rune <= 0x2069);
}

bool _isDisallowedControl(int rune) {
  if (_isCollapsibleWhitespace(rune)) return false;
  return rune <= 0x1F || rune == 0x7F || (rune >= 0x80 && rune <= 0x9F);
}

bool _isCollapsibleWhitespace(int rune) {
  return rune == 0x09 ||
      rune == 0x0A ||
      rune == 0x0B ||
      rune == 0x0C ||
      rune == 0x0D ||
      rune == 0x20;
}
