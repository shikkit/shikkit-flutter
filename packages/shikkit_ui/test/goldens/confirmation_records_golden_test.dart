import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/flutter_sdk.dart';
import '../support/seed_schemes.dart';

/// The record confirmation card (CR-0019): a pending confirmation whose
/// argument is a list of two order lines, captured light/dark × LTR/RTL.
///
/// Byte-stability follows the golden sweep: the default test font, shadows
/// enabled, a fixed clock, and a fixed 400 ms past the state change.
/// Regenerate with `fvm flutter test
/// test/goldens/confirmation_records_golden_test.dart --update-goldens` on
/// the capture SDK only.
void main() {
  for (final brightness in Brightness.values) {
    for (final direction in TextDirection.values) {
      final label =
          'confirmation_records_${brightness.name}'
          '_${direction.name == 'rtl' ? 'rtl' : 'ltr'}';
      testWidgets('golden $label', (tester) async {
        debugDisableShadows = false;
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final conversation = _recordsConversation();
        final controller = AgentChatController(conversation: conversation);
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

        // The fixed-clock delegate loads asynchronously, so the first frame
        // after pumpWidget is empty; one more pump mounts the chat before
        // the test types into it.
        await tester.pump();
        await _typeAndSend(tester, 'Order both');
        await _untilPhase(controller, ChatPhase.awaitingConfirmation);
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

/// Conversation whose only action takes a list of records and requires
/// confirmation, so the pending card shows two numbered order lines.
AgentConversation _recordsConversation() {
  return AgentConversation(
    provider: ScriptedStreamingProvider(const [
      ScriptedStreamResponse(
        response: ModelResponse(
          toolCalls: [
            ToolCall(
              id: 'call-order',
              name: 'create_order',
              argumentsJson:
                  '{"lines":[{"productId":"P1","quantity":2},'
                  '{"productId":"P2","quantity":3}]}',
            ),
          ],
          finishReason: 'tool_calls',
        ),
      ),
    ]),
    tools: AgentToolRegistry()
      ..add(
        AgentTool(
          name: 'create_order',
          description: 'Create an order.',
          params: [
            ParamSpec.list(
              'lines',
              'The order lines.',
              'object',
              properties: [
                ParamSpec.string('productId', 'Product id.'),
                ParamSpec.integer('quantity', 'Quantity.'),
              ],
            ),
          ],
          risk: Risk.critical,
          handler: (args, _) => {'created': true},
        ),
      ),
    isAuthenticated: () => true,
  );
}

Future<void> _typeAndSend(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
  await tester.tap(find.bySemanticsLabel(ShikKitStrings.en.sendLabel));
  await tester.pump();
}

Future<void> _untilPhase(
  AgentChatController controller,
  ChatPhase phase,
) async {
  for (var i = 0; i < 30 && controller.phase != phase; i++) {
    await (WidgetsBinding.instance as TestWidgetsFlutterBinding).pump(
      Duration.zero,
    );
  }
  expect(controller.phase, phase);
}

/// English localizations with a frozen time-of-day, so timestamp captions
/// are byte-stable across runs and hour boundaries.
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
}
