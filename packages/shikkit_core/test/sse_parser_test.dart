import 'dart:convert';

import 'package:shikkit_core/src/provider/sse_parser.dart';
import 'package:test/test.dart';

void main() {
  final parser = SseParser();

  Future<List<String>> parseChunks(List<List<int>> chunks) {
    return parser.parse(Stream<List<int>>.fromIterable(chunks)).toList();
  }

  Future<List<String>> parseText(String text) {
    return parseChunks([utf8.encode(text)]);
  }

  test('delivers one data frame and several data frames', () async {
    expect(await parseText('data: hello\n\n'), ['hello']);
    expect(await parseText('data: one\n\ndata: two\n\n'), ['one', 'two']);
  });

  test('rejoins a frame split at every byte offset', () async {
    final bytes = utf8.encode('data: hello\n\ndata: world\n\n');
    for (var offset = 0; offset <= bytes.length; offset++) {
      final payloads = await parseChunks([
        bytes.sublist(0, offset),
        bytes.sublist(offset),
      ]);
      expect(payloads, ['hello', 'world'], reason: 'split at $offset');
    }
  });

  test('accepts CRLF and LF line endings', () async {
    expect(await parseText('data: crlf\r\n\r\n'), ['crlf']);
    expect(await parseText('data: lf\n\n'), ['lf']);
  });

  test('ignores comment lines and blank lines', () async {
    const raw = ': keep-alive\n\n\ndata: hi\n\n: trailing\n\n';
    expect(await parseText(raw), ['hi']);
  });

  test('decodes multi-byte UTF-8 split inside a character', () async {
    const text = 'مرحبا 😀';
    final bytes = utf8.encode('data: $text\n\n');
    for (var offset = 0; offset <= bytes.length; offset++) {
      final payloads = await parseChunks([
        bytes.sublist(0, offset),
        bytes.sublist(offset),
      ]);
      expect(payloads, [text], reason: 'split at $offset');
    }
  });

  test('surfaces data: [DONE] as a terminator payload', () async {
    expect(await parseText('data: [DONE]\n\n'), ['[DONE]']);
  });

  test('ignores unknown event and id fields', () async {
    const raw = 'event: message\nid: 7\ndata: hi\n\n';
    expect(await parseText(raw), ['hi']);
  });

  test('joins multi-line data fields with a newline', () async {
    expect(await parseText('data: a\ndata: b\n\n'), ['a\nb']);
  });

  test('flushes a trailing frame that has no blank line', () async {
    expect(await parseText('data: tail'), ['tail']);
    expect(await parseText('data: one\n\ndata: two'), ['one', 'two']);
  });
}
