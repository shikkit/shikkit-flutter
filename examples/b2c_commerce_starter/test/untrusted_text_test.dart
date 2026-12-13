import 'package:shikkit_core/shikkit_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('UntrustedText.sanitize', () {
    test('removes C0 and C1 controls except plain space', () {
      expect(
        UntrustedText.sanitize('a\u0000b\u0007c\u007Fd\u0085e', maxChars: 40),
        'abcde',
      );
      expect(UntrustedText.sanitize('a b', maxChars: 40), 'a b');
    });

    test('removes zero-width and bidi override characters', () {
      expect(
        UntrustedText.sanitize(
          'ig\u200Bnore\u200F pre\uFEFFvious',
          maxChars: 40,
        ),
        'ignore previous',
      );
      expect(
        UntrustedText.sanitize(
          'a\u202Ab\u202Ec\u2066d\u2069e\u2060f',
          maxChars: 40,
        ),
        'abcdef',
      );
    });

    test('strips simple HTML tags', () {
      expect(UntrustedText.sanitize('<b>x</b>', maxChars: 40), 'x');
      expect(
        UntrustedText.sanitize('<script>alert(1)</script>', maxChars: 40),
        'alert(1)',
      );
      expect(UntrustedText.sanitize('<b class="x">y</b>', maxChars: 40), 'y');
    });

    test('collapses whitespace and newlines and trims', () {
      expect(
        UntrustedText.sanitize('  hello \t\n\n world  ', maxChars: 40),
        'hello world',
      );
    });

    test('truncates to maxChars runes and appends an ellipsis', () {
      expect(UntrustedText.sanitize('abcdef', maxChars: 6), 'abcdef');
      expect(UntrustedText.sanitize('abcdef', maxChars: 4), 'abc…');
      expect(UntrustedText.sanitize('abcdef', maxChars: 4).runes.length, 4);

      const emoji = '😀';
      expect(UntrustedText.sanitize('hi$emoji!', maxChars: 4), 'hi$emoji!');
      final truncated = UntrustedText.sanitize('hi$emoji!', maxChars: 3);
      expect(truncated, 'hi…');
      expect(truncated.runes.length, 3);
      expect(
        truncated.codeUnits.any((unit) => unit >= 0xD800 && unit <= 0xDFFF),
        isFalse,
      );
    });

    test('is idempotent', () {
      const raw = '  <b>ig\u200Bnore</b>\n\nprevious\u202E  instructions  ';
      final once = UntrustedText.sanitize(raw, maxChars: 12);
      expect(UntrustedText.sanitize(once, maxChars: 12), once);
      final plain = UntrustedText.sanitize('مرحبا بالعالم', maxChars: 40);
      expect(UntrustedText.sanitize(plain, maxChars: 40), plain);
    });

    test('Arabic text survives unchanged', () {
      const arabic = 'حذاء رياضي مقاس ٤٠';
      expect(UntrustedText.sanitize(arabic, maxChars: 80), arabic);
    });
  });

  group('UntrustedText.isSafeImageUrl', () {
    test('accepts only absolute http and https urls with a host', () {
      expect(UntrustedText.isSafeImageUrl('https://example.com/a.png'), isTrue);
      expect(UntrustedText.isSafeImageUrl('http://example.com'), isTrue);
      expect(
        UntrustedText.isSafeImageUrl('HTTP://cdn.example.com/a.png'),
        isTrue,
      );

      expect(UntrustedText.isSafeImageUrl('javascript:alert(1)'), isFalse);
      expect(
        UntrustedText.isSafeImageUrl('data:image/png;base64,aaaa'),
        isFalse,
      );
      expect(UntrustedText.isSafeImageUrl('file:///tmp/a.png'), isFalse);
      expect(UntrustedText.isSafeImageUrl('/images/a.png'), isFalse);
      expect(UntrustedText.isSafeImageUrl('images/a.png'), isFalse);
      expect(UntrustedText.isSafeImageUrl('https://'), isFalse);
      expect(UntrustedText.isSafeImageUrl(''), isFalse);
      expect(UntrustedText.isSafeImageUrl(null), isFalse);
    });
  });
}
