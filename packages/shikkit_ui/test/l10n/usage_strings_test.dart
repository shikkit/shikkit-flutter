import 'package:flutter_test/flutter_test.dart';
import 'package:shikkit_ui/shikkit_ui.dart';

void main() {
  group('usage strings', () {
    test('English output matches the table', () {
      const strings = ShikKitStrings.en;
      expect(
        strings.usageLeftIn(62, '1h 20m'),
        '62% of your usage limit left · renews in 1h 20m',
      );
      expect(
        strings.usageLeftUntil(62, 'Jan 2, 3:00 PM'),
        '62% of your usage limit left · renews Jan 2, 3:00 PM',
      );
      expect(strings.durationHoursMinutes(1, 20), '1h 20m');
      expect(strings.durationMinutes(45), '45m');
    });

    test('Arabic output matches the table', () {
      const strings = ShikKitStrings.ar;
      expect(
        strings.usageLeftIn(62, '1 س 20 د'),
        'متبقي 62% من حد الاستخدام · يتجدد بعد 1 س 20 د',
      );
      expect(
        strings.usageLeftUntil(62, '2 يناير 3:00 م'),
        'متبقي 62% من حد الاستخدام · يتجدد 2 يناير 3:00 م',
      );
      expect(strings.durationHoursMinutes(1, 20), '1 س 20 د');
      expect(strings.durationMinutes(45), '45 د');
    });

    test('copyWith replaces each pattern', () {
      for (final base in [ShikKitStrings.en, ShikKitStrings.ar]) {
        final leftIn = base.copyWith(usageLeftIn: '{percent}|{time}|in');
        expect(leftIn.usageLeftIn(62, 'today'), '62|today|in');
        expect(
          leftIn.usageLeftUntil(62, 'today'),
          base.usageLeftUntil(62, 'today'),
        );
        expect(
          leftIn.durationHoursMinutes(1, 20),
          base.durationHoursMinutes(1, 20),
        );
        expect(leftIn.durationMinutes(45), base.durationMinutes(45));

        final leftUntil = base.copyWith(usageLeftUntil: '{percent}|{time}|at');
        expect(leftUntil.usageLeftUntil(62, 'today'), '62|today|at');
        expect(
          leftUntil.usageLeftIn(62, 'today'),
          base.usageLeftIn(62, 'today'),
        );

        final hours = base.copyWith(
          durationHoursMinutes: '{hours}-{minutes}-hm',
        );
        expect(hours.durationHoursMinutes(1, 20), '1-20-hm');
        expect(hours.durationMinutes(45), base.durationMinutes(45));

        final minutes = base.copyWith(durationMinutes: '{minutes}-m');
        expect(minutes.durationMinutes(45), '45-m');
        expect(
          minutes.durationHoursMinutes(1, 20),
          base.durationHoursMinutes(1, 20),
        );
      }
    });

    test('equality and hashCode see each new pattern', () {
      const base = ShikKitStrings.en;
      final variants = [
        base.copyWith(usageLeftIn: '{percent}% left in {time}'),
        base.copyWith(usageLeftUntil: '{percent}% left until {time}'),
        base.copyWith(durationHoursMinutes: '{hours} hr {minutes} min'),
        base.copyWith(durationMinutes: '{minutes} min'),
      ];
      for (final variant in variants) {
        expect(variant, isNot(base));
        expect(variant.hashCode, isNot(base.hashCode));
      }
      expect(
        base.copyWith(
          usageLeftIn: '{percent}% of your usage limit left · renews in {time}',
          usageLeftUntil: '{percent}% of your usage limit left · renews {time}',
          durationHoursMinutes: '{hours}h {minutes}m',
          durationMinutes: '{minutes}m',
        ),
        base,
      );
    });
  });
}
