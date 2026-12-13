import 'dart:convert';

/// Reads a Server-Sent Events byte stream and yields each `data:` payload.
///
/// Comment lines and fields other than `data` are ignored. A leading space
/// after the colon is stripped. Several `data:` lines in one event are joined
/// with `\n`. A trailing event with no blank line is still delivered when
/// [bytes] closes.
class SseParser {
  /// Yields one string per SSE event that carried a `data` field.
  Stream<String> parse(Stream<List<int>> bytes) async* {
    final dataLines = <String>[];
    var sawData = false;
    final lines = bytes.transform(utf8.decoder).transform(const LineSplitter());
    await for (final line in lines) {
      if (line.isEmpty) {
        if (sawData) {
          yield dataLines.join('\n');
          dataLines.clear();
          sawData = false;
        }
        continue;
      }
      if (line.startsWith(':')) continue;
      final colon = line.indexOf(':');
      final field = colon < 0 ? line : line.substring(0, colon);
      if (field != 'data') continue;
      var value = colon < 0 ? '' : line.substring(colon + 1);
      if (value.startsWith(' ')) value = value.substring(1);
      sawData = true;
      dataLines.add(value);
    }
    if (sawData) yield dataLines.join('\n');
  }
}
