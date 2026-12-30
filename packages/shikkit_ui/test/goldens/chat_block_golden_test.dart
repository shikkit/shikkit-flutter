import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/flutter_sdk.dart';
import '../support/seed_schemes.dart';

/// The two themeable blocks, their buttons and the rounded status row
/// (0.11.0): both blocks styled, both plain, the three button arrangements
/// and the rounded status row, captured light/dark × LTR/RTL on a phone.
///
/// Byte-stability follows the golden sweep: the default test font, shadows
/// enabled, a fixed clock, and a fixed 400 ms past the state change.
/// Regenerate with `fvm flutter test
/// test/goldens/chat_block_golden_test.dart --update-goldens` on the capture
/// SDK only.
void main() {
  for (final scene in _BlockScene.values) {
    for (final brightness in Brightness.values) {
      for (final direction in TextDirection.values) {
        final label =
            'chat_block_${scene.label}_${brightness.name}'
            '_${direction.name == 'rtl' ? 'rtl' : 'ltr'}';
        testWidgets('golden $label', (tester) async {
          debugDisableShadows = false;
          tester.view.physicalSize = const Size(390, 844);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final fixture = ChatFixture(responses: scene.responses);
          final controller = AgentChatController(
            conversation: fixture.conversation,
          );
          addTearDown(controller.dispose);

          await tester.pumpWidget(
            MaterialApp(
              debugShowCheckedModeBanner: false,
              localizationsDelegates: const [
                _FixedClockLocalizationsDelegate(),
              ],
              supportedLocales: const [Locale('en')],
              theme: ThemeData(
                colorScheme: seedColorScheme(SeedScheme.baseline, brightness),
              ),
              home: Builder(
                builder: (context) => MediaQuery(
                  data: MediaQuery.of(context),
                  child: Directionality(
                    textDirection: direction,
                    child: AgentChatView(
                      controller: controller,
                      theme: scene.theme(brightness),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          await _typeAndSend(tester, 'Go');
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
}

enum _BlockScene {
  styled,
  plain,
  sideBySide,
  stacked,
  fullWidth,
  roundedStatus;

  String get label => switch (this) {
    _BlockScene.styled => 'styled',
    _BlockScene.plain => 'plain',
    _BlockScene.sideBySide => 'side_by_side',
    _BlockScene.stacked => 'stacked',
    _BlockScene.fullWidth => 'full_width',
    _BlockScene.roundedStatus => 'rounded_status',
  };

  List<ScriptedStreamResponse> get responses {
    if (this == _BlockScene.roundedStatus) {
      return const [_submitResponse];
    }
    return const [_lookupResponse, _submitResponse];
  }

  AgentChatTheme theme(Brightness brightness) {
    final action = ChatBlockStyle(
      backgroundColor: brightness == Brightness.light
          ? const Color(0xFFEAF2FF)
          : const Color(0xFF17283D),
      borderColor: brightness == Brightness.light
          ? const Color(0xFF3F6FB5)
          : const Color(0xFF6FA8DC),
      borderRadius: const BorderRadius.all(Radius.circular(14)),
      padding: const EdgeInsetsDirectional.fromSTEB(20, 10, 20, 14),
    );
    final confirmation = ChatBlockStyle(
      backgroundColor: brightness == Brightness.light
          ? const Color(0xFFFFF7E8)
          : const Color(0xFF2C2338),
      borderColor: brightness == Brightness.light
          ? const Color(0xFFB26A00)
          : const Color(0xFFC79BFF),
      borderRadius: const BorderRadius.all(Radius.circular(18)),
      padding: const EdgeInsetsDirectional.fromSTEB(18, 14, 18, 14),
    );
    final buttons = ConfirmationButtonsStyle(
      accept: ButtonStyle(
        backgroundColor: const WidgetStatePropertyAll(Color(0xFF2E7D32)),
        foregroundColor: const WidgetStatePropertyAll(Colors.white),
      ),
      reject: ButtonStyle(
        foregroundColor: WidgetStatePropertyAll(
          brightness == Brightness.light
              ? const Color(0xFFB3261E)
              : const Color(0xFFFFB4AB),
        ),
      ),
    );
    return switch (this) {
      _BlockScene.styled => AgentChatTheme(
        actionBlock: action,
        confirmationBlock: confirmation,
        confirmationButtons: buttons,
      ),
      _BlockScene.plain => const AgentChatTheme(
        actionBlock: ChatBlockStyle.plain(),
        confirmationBlock: ChatBlockStyle.plain(),
      ),
      _BlockScene.sideBySide => AgentChatTheme(
        confirmationBlock: confirmation,
        confirmationButtons: buttons.copyWith(
          layout: ConfirmationButtonsLayout.sideBySide,
        ),
      ),
      _BlockScene.stacked => AgentChatTheme(
        confirmationBlock: confirmation,
        confirmationButtons: buttons.copyWith(
          layout: ConfirmationButtonsLayout.stacked,
        ),
      ),
      _BlockScene.fullWidth => AgentChatTheme(
        confirmationBlock: confirmation,
        confirmationButtons: buttons.copyWith(
          layout: ConfirmationButtonsLayout.fullWidth,
        ),
      ),
      _BlockScene.roundedStatus => AgentChatTheme(
        statusWaitingSurface: brightness == Brightness.light
            ? const Color(0xFFFFE8E6)
            : const Color(0xFF4A2422),
        statusWaitingOn: brightness == Brightness.light
            ? const Color(0xFF8C1D18)
            : const Color(0xFFFFDAD6),
        statusRowBorderRadius: const BorderRadius.all(Radius.circular(14)),
      ),
    };
  }
}

const ScriptedStreamResponse _lookupResponse = ScriptedStreamResponse(
  response: ModelResponse(
    toolCalls: [
      ToolCall(
        id: 'call-lookup',
        name: 'lookup_status',
        argumentsJson: '{"id":"42"}',
      ),
    ],
    finishReason: 'tool_calls',
  ),
);

const ScriptedStreamResponse _submitResponse = ScriptedStreamResponse(
  response: ModelResponse(
    toolCalls: [
      ToolCall(
        id: 'call-submit',
        name: 'submit_request',
        argumentsJson: '{"id":"abc123","note":"hello"}',
      ),
    ],
    finishReason: 'tool_calls',
  ),
);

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

/// English localizations with a frozen time-of-day, so message timestamps are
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
}
