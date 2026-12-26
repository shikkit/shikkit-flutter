import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/flutter_sdk.dart';
import '../support/seed_schemes.dart';

/// Formatted assistant replies (CR-0041): headings, bold, italics, inline
/// code, lists and code blocks in English and Arabic, light and dark.
///
/// Byte-stability follows the golden sweep: the default test font, shadows
/// enabled, a fixed time-of-day for bubble captions, and a settled frame.
/// Regenerate with `fvm flutter test
/// test/goldens/formatted_reply_golden_test.dart --update-goldens` on the
/// capture SDK only.
void main() {
  const enReply = '''# Ready to ship

Your **order** is *almost* ready (`#42`).

- Packed
  - Boxed

1. Pay
2. Ship

```dart
final ok = true;
```

Thanks!''';
  const arReply = '''# ملخص الطلب

طلبك **جاهز** تقريبًا (`#42`).

- تم التغليف
  - داخل الصندوق

1. ادفع
2. شحن

```dart
final ok = true;
```

شكرًا لك!''';

  for (final arabic in [false, true]) {
    for (final brightness in Brightness.values) {
      final label =
          'formatted_reply_${arabic ? 'ar' : 'en'}'
          '_${brightness.name}_${arabic ? 'rtl' : 'ltr'}';
      testWidgets('golden $label', (tester) async {
        debugDisableShadows = false;
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final strings = arabic ? ShikKitStrings.ar : ShikKitStrings.en;
        final reply = arabic ? arReply : enReply;
        final fixture = ChatFixture(
          responses: [
            ScriptedStreamResponse(
              chunks: [reply],
              response: ModelResponse(content: reply, finishReason: 'stop'),
            ),
          ],
        );
        final controller = AgentChatController(
          conversation: fixture.conversation,
        );
        fixture.controller = controller;
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            localizationsDelegates: const [_FixedClockLocalizationsDelegate()],
            supportedLocales: const [Locale('en')],
            theme: ThemeData(
              colorScheme: seedColorScheme(SeedScheme.baseline, brightness),
            ),
            home: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context),
                child: Directionality(
                  textDirection: arabic ? TextDirection.rtl : TextDirection.ltr,
                  child: AgentChatView(
                    controller: controller,
                    strings: arabic ? ShikKitStrings.ar : null,
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.pump();

        await tester.enterText(
          find.byType(TextField),
          arabic ? 'اعرض طلبي' : 'Show my order',
        );
        await tester.pump();
        await tester.tap(find.bySemanticsLabel(strings.sendLabel));
        await tester.pump();
        for (
          var i = 0;
          i < 80 &&
              (controller.phase != ChatPhase.idle ||
                  controller.entries.length < 2);
          i++
        ) {
          await tester.pump();
        }
        expect(controller.phase, ChatPhase.idle);
        expect(controller.entries.length, 2);
        await tester.pump(const Duration(milliseconds: 400));

        await expectLater(
          find.byType(AgentChatView),
          matchesGoldenFile('$label.png'),
        );
        debugDisableShadows = true;
      }, skip: skipUiGoldensOffCaptureSdk);
    }
  }
}

/// English localizations with a frozen time-of-day, so bubble captions are
/// byte-stable across runs and hour boundaries.
class _FixedClockLocalizationsDelegate
    extends LocalizationsDelegate<MaterialLocalizations> {
  const _FixedClockLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<_FixedClockLocalizations> load(Locale locale) async =>
      const _FixedClockLocalizations();

  @override
  bool shouldReload(_FixedClockLocalizationsDelegate oldDelegate) => false;
}

class _FixedClockLocalizations extends DefaultMaterialLocalizations {
  const _FixedClockLocalizations();

  @override
  String formatTimeOfDay(
    TimeOfDay timeOfDay, {
    bool alwaysUse24HourFormat = false,
  }) {
    return '10:24 AM';
  }

  @override
  String formatMediumDate(DateTime date) {
    return 'Dec 21, 2026';
  }
}
