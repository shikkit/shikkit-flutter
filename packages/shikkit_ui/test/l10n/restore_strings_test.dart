import 'package:flutter_test/flutter_test.dart';
import 'package:shikkit_ui/shikkit_ui.dart';

void main() {
  group('restore strings', () {
    test('English values are fixed', () {
      expect(ShikKitStrings.en.newChatLabel, 'New chat');
      expect(ShikKitStrings.en.earlierConversation, 'Earlier conversation');
      expect(
        ShikKitStrings.en.pastActionRow('Get status', '10:30'),
        'Get status · 10:30',
      );
      expect(ShikKitStrings.en.refreshLabel, 'Refresh');
    });

    test('Arabic values are fixed', () {
      expect(ShikKitStrings.ar.newChatLabel, 'محادثة جديدة');
      expect(ShikKitStrings.ar.earlierConversation, 'محادثة سابقة');
      expect(
        ShikKitStrings.ar.pastActionRow('حالة الطلب', '10:30'),
        'حالة الطلب · 10:30',
      );
      expect(ShikKitStrings.ar.refreshLabel, 'تحديث');
    });

    test('pastActionRow fills both placeholders', () {
      const base = ShikKitStrings.en;
      expect(base.pastActionRow('a', 'b'), 'a · b');
      expect(base.pastActionRow('{label}', '{time}'), '{label} · {time}');
    });

    test('copyWith overrides each restore string and keeps the rest', () {
      const base = ShikKitStrings.en;
      final changed = base.copyWith(
        newChatLabel: 'Start over',
        earlierConversation: 'Before',
        pastActionRow: '{label} at {time}',
        refreshLabel: 'Run again',
      );
      expect(changed.newChatLabel, 'Start over');
      expect(changed.earlierConversation, 'Before');
      expect(
        changed.pastActionRow('Get status', '10:30'),
        'Get status at 10:30',
      );
      expect(changed.refreshLabel, 'Run again');
      expect(changed.sendLabel, base.sendLabel);
      expect(base.pastActionRow('a', 'b'), 'a · b');
    });

    test('copyWith with no override returns an equal set', () {
      const base = ShikKitStrings.en;
      expect(base.copyWith(), base);
      expect(base.copyWith().hashCode, base.hashCode);
    });

    test('equality and hashCode include the restore strings', () {
      const base = ShikKitStrings.en;
      final newChat = base.copyWith(newChatLabel: 'Start over');
      final earlier = base.copyWith(earlierConversation: 'Before');
      final pastRow = base.copyWith(pastActionRow: '{label} at {time}');
      final refresh = base.copyWith(refreshLabel: 'Run again');
      for (final other in [newChat, earlier, pastRow, refresh]) {
        expect(other, isNot(base));
        expect(other.hashCode, isNot(base.hashCode));
      }
      expect(base.copyWith(newChatLabel: 'New chat'), base);
    });
  });
}
