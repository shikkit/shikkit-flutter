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
      expect(
        ShikKitStrings.en.replyUnfinished,
        "The assistant couldn't finish its reply. Please try again.",
      );
      expect(
        ShikKitStrings.en.replyFiltered,
        "The assistant can't answer this message. Try asking in a different "
        'way.',
      );
    });

    test('Arabic values are fixed', () {
      expect(
        ShikKitStrings.ar.connectionFailed,
        'تعذّر الوصول إلى المساعد. تأكد من اتصالك بالإنترنت وحاول مرة أخرى.',
      );
      expect(ShikKitStrings.ar.noReply, 'لم يصل رد');
      expect(
        ShikKitStrings.ar.replyUnfinished,
        'لم يتمكن المساعد من إكمال الرد. حاول مرة أخرى.',
      );
      expect(
        ShikKitStrings.ar.replyFiltered,
        'لا يستطيع المساعد الرد على هذه الرسالة. حاول صياغتها بطريقة أخرى.',
      );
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

      final unfinished = base.copyWith(replyUnfinished: 'Could not finish.');
      expect(unfinished.replyUnfinished, 'Could not finish.');
      expect(unfinished.replyFiltered, base.replyFiltered);

      final filtered = base.copyWith(replyFiltered: 'Cannot answer that.');
      expect(filtered.replyFiltered, 'Cannot answer that.');
      expect(filtered.replyUnfinished, base.replyUnfinished);
    });

    test('equality and hashCode include both strings', () {
      const base = ShikKitStrings.en;
      final connection = base.copyWith(
        connectionFailed: 'Check your connection.',
      );
      final noReply = base.copyWith(noReply: 'Nothing came back.');
      final unfinished = base.copyWith(replyUnfinished: 'Could not finish.');
      final filtered = base.copyWith(replyFiltered: 'Cannot answer that.');
      for (final other in [connection, noReply, unfinished, filtered]) {
        expect(other, isNot(base));
        expect(other.hashCode, isNot(base.hashCode));
      }
      expect(
        base.copyWith(
          connectionFailed: base.connectionFailed,
          noReply: base.noReply,
          replyUnfinished: base.replyUnfinished,
          replyFiltered: base.replyFiltered,
        ),
        base,
      );
    });
  });
}
