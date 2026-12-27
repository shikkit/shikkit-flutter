import 'dart:convert';

import 'request_record.dart';

/// Most UTF-16 code units kept for one logged text.
const int maxContentUnits = 8000;

/// Drops a high surrogate left at the end of [text].
///
/// A cut may fall between the two halves of a surrogate pair, and a stream
/// may stop there. The lone half is not a character and is left out.
String withoutHalfCharacter(String text) {
  if (text.isEmpty) return text;
  final last = text.codeUnitAt(text.length - 1);
  if (last >= 0xD800 && last <= 0xDBFF) {
    return text.substring(0, text.length - 1);
  }
  return text;
}

/// The text of the user's last message in [body], cut when it is too long.
///
/// Only a `message` request has user text: its last message, and nothing
/// earlier. `content` is a string, or a list whose `text` parts join with a
/// newline; anything else gives no text. A text longer than [maxContentUnits]
/// is cut there, never inside a character, and [cut] is true.
({String? text, bool cut}) userTextOf(Map<String, Object?> body) {
  if (requestKindOf(body) != 'message') return (text: null, cut: false);
  final messages = body['messages'];
  if (messages is! List || messages.isEmpty) return (text: null, cut: false);
  final last = messages.last;
  if (last is! Map) return (text: null, cut: false);
  final content = last['content'];
  final String? raw;
  if (content is String) {
    raw = content;
  } else if (content is List) {
    final parts = <String>[];
    for (final part in content) {
      if (part is! Map) continue;
      if (part['type'] != 'text') continue;
      final text = part['text'];
      if (text is String) parts.add(text);
    }
    raw = parts.join('\n');
  } else {
    raw = null;
  }
  if (raw == null || raw.isEmpty) return (text: null, cut: false);
  if (raw.length > maxContentUnits) {
    final cut = withoutHalfCharacter(raw.substring(0, maxContentUnits));
    return (text: cut.isEmpty ? null : cut, cut: true);
  }
  return (text: raw, cut: false);
}

/// JSON for a log line that holds content.
///
/// Same as [jsonEncode], except that every U+007F to U+009F, U+2028 and
/// U+2029 is written as a `\uXXXX` escape, so no log reader takes one for a
/// line break. Decoded values are unchanged.
String encodeContentLine(Map<String, Object?> line) {
  return jsonEncode(line).replaceAllMapped(_lineBreakers, (match) {
    final unit = match.group(0)!.codeUnitAt(0);
    return '\\u${unit.toRadixString(16).padLeft(4, '0')}';
  });
}

final RegExp _lineBreakers = RegExp(r'[\u007F-\u009F\u2028\u2029]');
