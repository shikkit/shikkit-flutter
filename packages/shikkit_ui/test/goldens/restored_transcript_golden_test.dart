import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
// Restore seams are hidden from the package export on purpose.
// ignore: implementation_imports
import 'package:shikkit_ui/src/controller/agent_chat_controller.dart'
    as controller_src;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/fake_conversation_store.dart';
import '../support/flutter_sdk.dart';
import '../support/seed_schemes.dart';

/// The restored transcript (CR-0025): the "Earlier conversation" divider
/// heading a user row, an assistant row and a past action row, captured
/// light/dark × LTR/RTL.
///
/// Byte-stability follows the golden sweep: the default test font, shadows
/// enabled, a fixed restore clock, and localizations whose time and date
/// formatting ignore the wall clock, so the past row's caption is identical
/// across runs, hours and time zones. Regenerate with `fvm flutter test
/// test/goldens/restored_transcript_golden_test.dart --update-goldens` on
/// the capture SDK only.
void main() {
  for (final brightness in Brightness.values) {
    for (final direction in TextDirection.values) {
      final label =
          'restored_transcript_${brightness.name}'
          '_${direction.name == 'rtl' ? 'rtl' : 'ltr'}';
      testWidgets('golden $label', (tester) async {
        debugDisableShadows = false;
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // A fixed clock: yesterday 9:00 UTC relative to the restore clock,
        // so the past row shows the dated form everywhere.
        final restoreNow = DateTime.utc(2026, 12, 21, 12);
        final at = DateTime.utc(2026, 12, 20, 9);
        controller_src.chatRestoreClock = () => restoreNow;
        addTearDown(() => controller_src.chatRestoreClock = DateTime.now);

        final fixture = ChatFixture();
        final store = FakeConversationStore(
          initial: {
            'u1': StoredConversation(
              savedAt: at,
              lastActivityAt: at,
              rows: [
                {
                  'kind': 'user',
                  'text': 'Where is my order?',
                  'at': at.toIso8601String(),
                },
                {
                  'kind': 'assistant',
                  'text': 'Let me check.',
                  'at': at.toIso8601String(),
                },
                {
                  'kind': 'action',
                  'name': 'lookup_status',
                  'label': 'Stored label',
                  'arguments': {'id': 'a'},
                  'status': 'succeeded',
                  'at': at.toIso8601String(),
                },
              ],
            ),
          },
        );
        final controller = AgentChatController(
          conversation: fixture.conversation,
          persistence: ChatPersistence(
            store: store,
            key: 'u1',
            mode: ConversationRestore.show,
          ),
        );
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
                  textDirection: direction,
                  child: AgentChatView(controller: controller),
                ),
              ),
            ),
          ),
        );
        // The delegate loads asynchronously: one pump mounts the chat, the
        // restore lands in microtasks, then the row settles at rest.
        await tester.pump();
        for (var i = 0; i < 40 && controller.entries.isEmpty; i++) {
          await tester.pump();
        }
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

/// English localizations with frozen time and date strings, so the past
/// row's caption is byte-stable across runs, hour boundaries and the host
/// time zone.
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
    return '9:00 AM';
  }

  @override
  String formatMediumDate(DateTime date) {
    return 'Dec 20, 2026';
  }
}
