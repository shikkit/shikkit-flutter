import 'package:flutter_test/flutter_test.dart';
import 'package:shikkit_ui/src/text/reply_blocks.dart';

String _blockText(ReplyBlock block) =>
    block.spans.map((span) => span.text).join();

String _text(List<ReplyBlock> blocks) => blocks.map(_blockText).join('\n');

List<ReplyBlock> _arriving(String text) => readReply(text, arriving: true);

void _expectNoVisibleMarks(List<ReplyBlock> blocks, String prefix) {
  final text = _text(blocks);
  for (final char in ['*', '_', '`', '#', '~', r'\']) {
    expect(
      text.contains(char),
      isFalse,
      reason: 'visible "$char" in "$text" for prefix "$prefix"',
    );
  }
  for (final block in blocks) {
    final marker = block.marker;
    if (marker == null || marker == '•') continue;
    expect(
      RegExp(r'^\p{Nd}+[.)]$', unicode: true).hasMatch(marker),
      isTrue,
      reason: 'half marker "$marker" for prefix "$prefix"',
    );
  }
}

void main() {
  group('arriving replies hide half marks', () {
    const englishSample = '''
# Heading

A **bold** and *italic* with `code` and ***both***.

- first
  - nested
1. one
2) two

```dart
final x = 1;
```
''';

    const arabicSample = '''
## عنوان

نص **عريض** و *مائل* و `كود`.

- عنصر
  1. أول
٢) ثان

~~~
سطر
~~~
''';

    test('every prefix of an English sample has no half mark visible', () {
      for (var end = 0; end <= englishSample.length; end++) {
        final prefix = englishSample.substring(0, end);
        _expectNoVisibleMarks(_arriving(prefix), prefix);
      }
    });

    test('every prefix of an Arabic sample has no half mark visible', () {
      for (var end = 0; end <= arabicSample.length; end++) {
        final prefix = arabicSample.substring(0, end);
        _expectNoVisibleMarks(_arriving(prefix), prefix);
      }
    });

    test('a last line that only starts a block mark is held', () {
      for (final prefix in [
        '#',
        '##',
        '-',
        '*',
        '+',
        '1',
        '1.',
        '1)',
        '١',
        '١.',
      ]) {
        expect(_text(_arriving(prefix)), '', reason: prefix);
      }
      expect(_text(_arriving('hello\n#')), 'hello');
      expect(_text(_arriving('hello\n1')), 'hello');
      expect(_text(_arriving('hello\n1.')), 'hello');
    });

    test('a fence opening line without a newline is held', () {
      expect(_text(_arriving('```')), '');
      expect(_text(_arriving('```dart')), '');
      expect(_text(_arriving('~~~')), '');
      expect(_text(_arriving('hello\n```')), 'hello');
    });

    test('an open fence is drawn as code', () {
      final open = _arriving('```\ncode here');
      expect(open, hasLength(1));
      expect(open.single.kind, ReplyBlockKind.code);
      expect(_blockText(open.single), 'code here');
      expect(open.single.spans.single.code, isTrue);

      final opened = _arriving('```dart\n');
      expect(opened, hasLength(1));
      expect(opened.single.kind, ReplyBlockKind.code);
    });

    test('a possible closing fence inside an open block is held', () {
      expect(_text(_arriving('```\ncode\n``')), 'code');
      expect(_text(_arriving('```\ncode\n```')), 'code');
      expect(_text(_arriving('~~~\ncode\n~~')), 'code');
      final stillCode = _arriving('```\ncode\n```');
      expect(stillCode.single.kind, ReplyBlockKind.code);
      expect(stillCode.single.spans.single.code, isTrue);

      final closed = _arriving('```\ncode\n```\n');
      expect(closed.single.kind, ReplyBlockKind.code);
      expect(_blockText(closed.single), 'code');
    });

    test(
      'a trailing run of stars, underscores, backticks or slashes is held',
      () {
        expect(_text(_arriving('hello *')), 'hello ');
        expect(_text(_arriving('hello **')), 'hello ');
        expect(_text(_arriving('hello _')), 'hello ');
        expect(_text(_arriving('hello __')), 'hello ');
        expect(_text(_arriving('hello `')), 'hello ');
        expect(_text(_arriving('hello ``')), 'hello ');
        expect(_text(_arriving('hello \\')), 'hello ');

        expect(_text(_arriving('word*')), 'word');
        expect(_text(_arriving('word_')), 'word');
        expect(_text(_arriving('word`')), 'word');
        expect(_text(_arriving('word\\')), 'word');
      },
    );

    test('an unclosed opener styles the text after it as closed', () {
      final bold = _arriving('**bold');
      expect(_blockText(bold.single), 'bold');
      expect(bold.single.spans.single.bold, isTrue);
      expect(bold.single.spans.single.italic, isFalse);

      final italic = _arriving('*italic');
      expect(_blockText(italic.single), 'italic');
      expect(italic.single.spans.single.italic, isTrue);

      final underscore = _arriving('__bold');
      expect(_blockText(underscore.single), 'bold');
      expect(underscore.single.spans.single.bold, isTrue);

      final triple = _arriving('***both');
      expect(_blockText(triple.single), 'both');
      expect(triple.single.spans.single.bold, isTrue);
      expect(triple.single.spans.single.italic, isTrue);

      final code = _arriving('`code');
      expect(_blockText(code.single), 'code');
      expect(code.single.spans.single.code, isTrue);

      final nested = _arriving('**bold *italic');
      final texts = nested.single.spans
          .map((span) => '${span.text}|${span.bold}|${span.italic}')
          .toList();
      expect(texts, contains('bold |true|false'));
      expect(texts, contains('italic|true|true'));
    });

    test('thousands of unclosed openers do not overflow the stack', () {
      for (final mark in ['*', '_']) {
        final blocks = _arriving('${mark}a ' * 5000);
        expect(blocks, hasLength(1), reason: mark);
        expect(_blockText(blocks.single), 'a ' * 5000, reason: mark);
        for (final span in blocks.single.spans) {
          expect(span.italic, isTrue, reason: mark);
        }
      }
    });

    test('a run that cannot open is text', () {
      final spaced = _arriving('a * b');
      expect(_blockText(spaced.single), 'a * b');
      expect(spaced.single.spans.every((span) => !span.italic), isTrue);

      final arithmetic = _arriving('5*10');
      expect(_blockText(arithmetic.single), '5*10');
      expect(arithmetic.single.spans.every((span) => !span.italic), isTrue);

      final snake = _arriving('snake_case_name');
      expect(_blockText(snake.single), 'snake_case_name');
      expect(snake.single.spans.every((span) => !span.italic), isTrue);

      final trailingThenText = _arriving('a *');
      expect(_blockText(trailingThenText.single), 'a ');
    });

    test('closed marks arriving are drawn closed', () {
      final bold = _arriving('**bold**');
      expect(_blockText(bold.single), 'bold');
      expect(bold.single.spans.single.bold, isTrue);

      final code = _arriving('`code`');
      expect(_blockText(code.single), 'code');
      expect(code.single.spans.single.code, isTrue);

      final partialClose = _arriving('**bold*');
      expect(_blockText(partialClose.single), 'bold');
      expect(partialClose.single.spans.single.bold, isTrue);
    });
  });
}
