import 'package:flutter_test/flutter_test.dart';
import 'package:shikkit_ui/shikkit_ui.dart';

void main() {
  group('reply strings', () {
    test('English values are fixed', () {
      expect(
        ShikKitStrings.en.connectionFailed,
        "Couldn't reach the assistant. Check your internet connection and try "
        'again.',
      );
      expect(ShikKitStrings.en.noReply, 'No reply arrived');
    });

    test('Arabic values are fixed', () {
      expect(
        ShikKitStrings.ar.connectionFailed,
        'تعذّر الوصول إلى المساعد. تأكد من اتصالك بالإنترنت وحاول مرة أخرى.',
      );
      expect(ShikKitStrings.ar.noReply, 'لم يصل رد');
    });

    test('copyWith overrides each string and keeps the rest', () {
      const base = ShikKitStrings.en;
      final connection = base.copyWith(
        connectionFailed: 'Check your connection.',
      );
      expect(connection.connectionFailed, 'Check your connection.');
      expect(connection.noReply, base.noReply);
      expect(connection.errorGeneric, base.errorGeneric);
      expect(base.connectionFailed, isNot('Check your connection.'));

      final noReply = base.copyWith(noReply: 'Nothing came back.');
      expect(noReply.noReply, 'Nothing came back.');
      expect(noReply.connectionFailed, base.connectionFailed);
    });

    test('equality and hashCode include both strings', () {
      const base = ShikKitStrings.en;
      final connection = base.copyWith(
        connectionFailed: 'Check your connection.',
      );
      final noReply = base.copyWith(noReply: 'Nothing came back.');
      for (final other in [connection, noReply]) {
        expect(other, isNot(base));
        expect(other.hashCode, isNot(base.hashCode));
      }
      expect(
        base.copyWith(
          connectionFailed: base.connectionFailed,
          noReply: base.noReply,
        ),
        base,
      );
    });
  });
}
