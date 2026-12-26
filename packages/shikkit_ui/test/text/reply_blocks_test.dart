import 'package:flutter_test/flutter_test.dart';
import 'package:shikkit_ui/src/text/reply_blocks.dart';

String _blockText(ReplyBlock block) =>
    block.spans.map((span) => span.text).join();

String _text(List<ReplyBlock> blocks) => blocks.map(_blockText).join('\n');

List<ReplyBlock> _finished(String text) => readReply(text, arriving: false);

ReplySpan _span(ReplyBlock block, String text) =>
    block.spans.firstWhere((span) => span.text == text);

void _expectPlain(List<ReplyBlock> blocks, String text) {
  expect(_text(blocks), text);
  for (final block in blocks) {
    for (final span in block.spans) {
      expect(span.bold, isFalse, reason: 'bold in "${span.text}"');
      expect(span.italic, isFalse, reason: 'italic in "${span.text}"');
      expect(span.code, isFalse, reason: 'code in "${span.text}"');
    }
  }
}

void main() {
  group('paragraphs and blocks', () {
    test('paragraphs keep line breaks and end at a blank line', () {
      final blocks = _finished('first line\nsecond line\n\nnext paragraph');
      expect(blocks, hasLength(2));
      expect(blocks[0].kind, ReplyBlockKind.paragraph);
      expect(_blockText(blocks[0]), 'first line\nsecond line');
      expect(blocks[1].kind, ReplyBlockKind.paragraph);
      expect(_blockText(blocks[1]), 'next paragraph');
    });

    test('a block mark ends a paragraph', () {
      final blocks = _finished('before\n# After');
      expect(blocks, hasLength(2));
      expect(blocks[0].kind, ReplyBlockKind.paragraph);
      expect(_blockText(blocks[0]), 'before');
      expect(blocks[1].kind, ReplyBlockKind.heading);
      expect(_blockText(blocks[1]), 'After');
    });

    test('headings 1 to 6 drop their hashes and space', () {
      for (var level = 1; level <= 6; level++) {
        final hashes = '#' * level;
        final blocks = _finished('$hashes Heading $level');
        expect(blocks, hasLength(1), reason: 'level $level');
        expect(blocks.single.kind, ReplyBlockKind.heading);
        expect(_blockText(blocks.single), 'Heading $level');
        expect(blocks.single.marker, isNull);
        expect(blocks.single.spans.every((span) => !span.bold), isTrue);
      }
      final notHeading = _finished('####### Seven');
      expect(notHeading.single.kind, ReplyBlockKind.paragraph);
      expect(_blockText(notHeading.single), '####### Seven');
      final noSpace = _finished('#No space');
      expect(noSpace.single.kind, ReplyBlockKind.paragraph);
      expect(_blockText(noSpace.single), '#No space');
    });

    test('bullets are paragraphs items with a bullet marker', () {
      for (final mark in ['-', '*', '+']) {
        final blocks = _finished('$mark item');
        expect(blocks, hasLength(1));
        final item = blocks.single;
        expect(item.kind, ReplyBlockKind.listItem);
        expect(item.marker, '•');
        expect(item.level, 0);
        expect(_blockText(item), 'item');
      }
    });

    test('numbered items keep their number as written', () {
      final en = _finished('1. first');
      expect(en.single.kind, ReplyBlockKind.listItem);
      expect(en.single.marker, '1.');
      expect(_blockText(en.single), 'first');

      final paren = _finished('2) second');
      expect(paren.single.kind, ReplyBlockKind.listItem);
      expect(paren.single.marker, '2)');
      expect(_blockText(paren.single), 'second');

      final arabic = _finished('٣. ثلاثة');
      expect(arabic.single.kind, ReplyBlockKind.listItem);
      expect(arabic.single.marker, '٣.');
      expect(_blockText(arabic.single), 'ثلاثة');

      final persian = _finished('۴) چهار');
      expect(persian.single.kind, ReplyBlockKind.listItem);
      expect(persian.single.marker, '۴)');
      expect(_blockText(persian.single), 'چهار');
    });

    test('list level comes from indentation', () {
      final blocks = _finished('- one\n  - two\n    - three');
      expect(blocks, hasLength(3));
      expect(blocks.map((block) => block.level).toList(), [0, 1, 2]);
      expect(_blockText(blocks[0]), 'one');
      expect(_blockText(blocks[1]), 'two');
      expect(_blockText(blocks[2]), 'three');

      final numbered = _finished('1. one\n  1. nested');
      expect(numbered.map((block) => block.level).toList(), [0, 1]);
    });

    test('a line of only three or more markers stays text', () {
      for (final line in ['---', '***', '___', '----', '****', '_____']) {
        final blocks = _finished(line);
        expect(blocks, hasLength(1), reason: line);
        expect(blocks.single.kind, ReplyBlockKind.paragraph, reason: line);
        _expectPlain(blocks, line);
      }
      final spaced = _finished('- - -');
      expect(spaced.single.kind, ReplyBlockKind.paragraph);
      _expectPlain(spaced, '- - -');
    });

    test('fences of backticks and tildes make a code block', () {
      final backtick = _finished('```\ncode line\n```');
      expect(backtick, hasLength(1));
      expect(backtick.single.kind, ReplyBlockKind.code);
      expect(_blockText(backtick.single), 'code line');
      expect(backtick.single.spans.single.code, isTrue);

      final tilde = _finished('~~~\ncode line\n~~~');
      expect(tilde.single.kind, ReplyBlockKind.code);
      expect(_blockText(tilde.single), 'code line');

      final longer = _finished('````\n```\n````');
      expect(longer.single.kind, ReplyBlockKind.code);
      expect(_blockText(longer.single), '```');
    });

    test('code block content is content, not marks', () {
      final blocks = _finished('```\n**not bold** and `code`\n```');
      expect(blocks.single.kind, ReplyBlockKind.code);
      expect(_blockText(blocks.single), '**not bold** and `code`');
      final span = blocks.single.spans.single;
      expect(span.code, isTrue);
      expect(span.bold, isFalse);
      expect(span.italic, isFalse);
    });

    test('an unclosed fence in a finished reply stays as written', () {
      const raw = '```\n**bold** and `code`';
      final blocks = _finished(raw);
      expect(blocks, hasLength(1));
      expect(blocks.single.kind, ReplyBlockKind.paragraph);
      _expectPlain(blocks, raw);
    });

    test('table lines stay literal, one per line', () {
      const raw = '| a | b |\n|---|---|\n| **c** | d |';
      final blocks = _finished(raw);
      expect(_text(blocks), raw);
      for (final block in blocks) {
        expect(block.kind, ReplyBlockKind.paragraph);
      }
      _expectPlain(blocks, raw);
    });
  });

  group('inline marks', () {
    test('bold with ** and __', () {
      for (final mark in ['**', '__']) {
        final block = _finished('${mark}bold$mark').single;
        final span = _span(block, 'bold');
        expect(span.bold, isTrue);
        expect(span.italic, isFalse);
        expect(_blockText(block), 'bold');
      }
    });

    test('italic with * and _', () {
      for (final mark in ['*', '_']) {
        final block = _finished('${mark}italic$mark').single;
        final span = _span(block, 'italic');
        expect(span.italic, isTrue);
        expect(span.bold, isFalse);
        expect(_blockText(block), 'italic');
      }
    });

    test('triple runs set both bold and italic', () {
      for (final mark in ['***', '___']) {
        final block = _finished('${mark}both$mark').single;
        final span = _span(block, 'both');
        expect(span.bold, isTrue);
        expect(span.italic, isTrue);
        expect(_blockText(block), 'both');
      }
    });

    test('backtick runs of equal length make inline code', () {
      final single = _finished('a `code` b').single;
      final code = _span(single, 'code');
      expect(code.code, isTrue);
      expect(code.bold, isFalse);
      expect(code.italic, isFalse);
      expect(_blockText(single), 'a code b');

      final double = _finished('``a ` b``').single;
      expect(_span(double, 'a ` b').code, isTrue);
      expect(_blockText(double), 'a ` b');
    });

    test('marks inside inline code are content', () {
      final block = _finished('`**not bold** and *not italic*`').single;
      final span = _span(block, '**not bold** and *not italic*');
      expect(span.code, isTrue);
      expect(span.bold, isFalse);
      expect(span.italic, isFalse);
      expect(_blockText(block), '**not bold** and *not italic*');
    });

    test('bold and italic nest', () {
      final block = _finished('**bold *and italic* bold**').single;
      expect(_span(block, 'bold ').bold, isTrue);
      final inner = _span(block, 'and italic');
      expect(inner.bold, isTrue);
      expect(inner.italic, isTrue);
      expect(_span(block, ' bold').bold, isTrue);
      expect(_blockText(block), 'bold and italic bold');
    });

    test('flanking follows Unicode punctuation', () {
      final arabic = _finished('*نص*، ثم *آخر*.').single;
      expect(_span(arabic, 'نص').italic, isTrue);
      expect(_span(arabic, 'آخر').italic, isTrue);
      expect(_blockText(arabic), 'نص، ثم آخر.');

      final quoted = _finished('«**مرحبا**»').single;
      expect(_span(quoted, 'مرحبا').bold, isTrue);
      expect(_blockText(quoted), '«مرحبا»');

      final latin = _finished('(*word*)').single;
      expect(_span(latin, 'word').italic, isTrue);
      expect(_blockText(latin), '(word)');
    });

    test('underscore inside a word and star between digits never mark', () {
      _expectPlain(_finished('snake_case_name'), 'snake_case_name');
      _expectPlain(_finished('5*10'), '5*10');
      _expectPlain(_finished('*'), '*');
      _expectPlain(_finished('**bold'), '**bold');
      _expectPlain(_finished('*not closed'), '*not closed');
      _expectPlain(_finished('`not closed'), '`not closed');
      _expectPlain(_finished('__not closed'), '__not closed');
    });

    test('links, images, HTML tags and scheme addresses are literal runs', () {
      const samples = [
        '[label](https://example.com/a_b__c)',
        '[**label**](https://example.com)',
        '![alt **x**](https://example.com/img.png)',
        '<b>hi</b>',
        '<div class="**x**">text</div>',
        'https://example.com/a_b_c__d',
      ];
      for (final sample in samples) {
        _expectPlain(_finished(sample), sample);
      }
      final mixed = _finished(
        'see [the **label**](https://example.com/a_b)',
      ).single;
      expect(_blockText(mixed), 'see [the **label**](https://example.com/a_b)');
      for (final span in mixed.spans) {
        expect(span.bold || span.italic || span.code, isFalse);
      }
    });

    test('backslash escapes the listed characters', () {
      _expectPlain(_finished(r'\*not italic\*'), '*not italic*');
      _expectPlain(_finished(r'\_not italic\_'), '_not italic_');
      _expectPlain(_finished(r'\`not code\`'), '`not code`');
      _expectPlain(_finished(r'\#'), '#');
      _expectPlain(_finished(r'\+'), '+');
      _expectPlain(_finished(r'\-'), '-');
      _expectPlain(_finished(r'\\'), '\\');
    });

    test('escaped block marks do not start blocks', () {
      final heading = _finished(r'\# not a heading').single;
      expect(heading.kind, ReplyBlockKind.paragraph);
      expect(_blockText(heading), '# not a heading');

      final bullet = _finished(r'\- not a bullet').single;
      expect(bullet.kind, ReplyBlockKind.paragraph);
      expect(_blockText(bullet), '- not a bullet');

      final numberedDot = _finished(r'1\. not numbered').single;
      expect(numberedDot.kind, ReplyBlockKind.paragraph);
      expect(numberedDot.marker, isNull);
      expect(_blockText(numberedDot), '1. not numbered');

      final numberedParen = _finished(r'1\) not numbered').single;
      expect(numberedParen.kind, ReplyBlockKind.paragraph);
      expect(numberedParen.marker, isNull);
      expect(_blockText(numberedParen), '1) not numbered');
    });

    test('any other backslash is text', () {
      _expectPlain(_finished(r'\a'), r'\a');
      _expectPlain(_finished(r'\.'), r'\.');
      _expectPlain(_finished('a\\'), 'a\\');
    });

    test('Arabic reply with several forms', () {
      final blocks = _finished(
        '**مرحبا** و *بالعالم*\n\n- عنصر أول\n- عنصر ثانٍ',
      );
      expect(blocks, hasLength(3));
      expect(blocks[0].kind, ReplyBlockKind.paragraph);
      final bold = _span(blocks[0], 'مرحبا');
      expect(bold.bold, isTrue);
      final italic = _span(blocks[0], 'بالعالم');
      expect(italic.italic, isTrue);
      expect(_blockText(blocks[0]), 'مرحبا و بالعالم');
      expect(blocks[1].kind, ReplyBlockKind.listItem);
      expect(_blockText(blocks[1]), 'عنصر أول');
      expect(blocks[2].kind, ReplyBlockKind.listItem);
      expect(_blockText(blocks[2]), 'عنصر ثانٍ');
    });
  });

  group('line endings, fences and tables', () {
    test('CRLF line endings read like plain newlines', () {
      final blocks = _finished('# T\r\n\r\n- a\r\n```\r\nx\r\n```\r\n');
      expect(blocks.map((block) => block.kind), [
        ReplyBlockKind.heading,
        ReplyBlockKind.listItem,
        ReplyBlockKind.code,
      ]);
      expect(blocks.map(_blockText), ['T', 'a', 'x']);
    });

    test('backtick code at a line start is not a fence', () {
      final blocks = _finished('```x``` is the command\n\n**b**');
      expect(blocks, hasLength(2));
      expect(_span(blocks[0], 'x').code, isTrue);
      expect(_blockText(blocks[0]), 'x is the command');
      expect(_span(blocks[1], 'b').bold, isTrue);
    });

    test('a table without outer pipes stays as written', () {
      const table = 'a | b\n---|---\n**1** | _2_';
      _expectPlain(_finished(table), table);
      expect(_finished(table), hasLength(1));
    });
  });
}
