import 'dart:async';
import 'dart:collection';
import 'dart:io';

// Risk is declared in shikkit_annotations and is not exported by
// shikkit_core. This package does not depend on annotations directly.
// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/flutter_sdk.dart';
import '../support/seed_schemes.dart';

/// The golden sweep (US polish, SC-003): the 8 phase scenes rendered under
/// every seed scheme × light/dark × LTR/RTL × phone/wide — 320 assertions.
///
/// Byte-stability measures, per research D2:
/// - the default test font (Ahem) — no real fonts are loaded;
/// - shadows enabled (`debugDisableShadows = false`) so the three elevated
///   surfaces paint, restored after every test;
/// - a fixed clock for time-of-day captions (the only wall-clock-dependent
///   pixels), via a MaterialLocalizations override;
/// - every scene captures at a fixed 400 ms past its state change, so
///   enter transitions have settled and the loops (typing dots, caret) sit
///   at a deterministic point in their cycle.
///
/// Regenerate with `flutter test test/goldens/ --update-goldens` only for
/// intentional visual changes.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // CI guard (ui-goldens job sets CI_EXPECT_GOLDENS=1): fail when the capture
  // gate would skip everything, so a job named "goldens run" cannot silently
  // run zero goldens. Everywhere else this test does not even register.
  if (Platform.environment['CI_EXPECT_GOLDENS'] == '1') {
    test('goldens execute on this toolchain (CI guard)', () {
      expect(
        skipUiGoldensOffCaptureSdk,
        isFalse,
        reason:
            'CI_EXPECT_GOLDENS=1 but the running SDK is not the capture '
            'SDK $goldenCaptureFlutterVersion, so every golden would skip. '
            'Point the CI job at the capture SDK, or re-capture the goldens '
            'and bump goldenCaptureFlutterVersion together with the job (a '
            'newer engine rasterizes slightly differently, about 0.06% pixel '
            'drift, so goldens run only on the SDK that captured them).',
      );
    });
  }

  for (final seed in SeedScheme.values) {
    for (final brightness in Brightness.values) {
      for (final direction in TextDirection.values) {
        for (final wide in [false, true]) {
          final label =
              '${seed.name}_${brightness.name}'
              '_${direction.name == 'rtl' ? 'rtl' : 'ltr'}'
              '_${wide ? 'wide' : 'phone'}';
          testWidgets(
            'golden sweep $label',
            (tester) async {
              // Elevated surfaces (confirmation card, strips, pill) must
              // paint; the binding verifies the flag before teardowns run,
              // so it is restored at the end of the body.
              debugDisableShadows = false;
              tester.view.physicalSize = wide
                  ? const Size(1024, 900)
                  : const Size(390, 844);
              tester.view.devicePixelRatio = 1.0;
              addTearDown(tester.view.resetPhysicalSize);
              addTearDown(tester.view.resetDevicePixelRatio);
              final scheme = seedColorScheme(seed, brightness);

              await _capture(
                tester,
                scene: 'empty',
                label: label,
                scheme: scheme,
                direction: direction,
              );

              final thinkingHold = Completer<void>();
              await _capture(
                tester,
                scene: 'thinking',
                label: label,
                scheme: scheme,
                direction: direction,
                fixture: _thinkingFixture(thinkingHold),
              );

              final streamingHold = Completer<void>();
              await _capture(
                tester,
                scene: 'streaming',
                label: label,
                scheme: scheme,
                direction: direction,
                fixture: _streamingFixture(streamingHold),
              );

              await _capture(
                tester,
                scene: 'awaiting',
                label: label,
                scheme: scheme,
                direction: direction,
                fixture: ChatFixture(responses: [_submitResponse()]),
              );

              await _capture(
                tester,
                scene: 'resolved',
                label: label,
                scheme: scheme,
                direction: direction,
                fixture: ChatFixture(
                  responses: [_submitResponse(), _reply('Done')],
                ),
                resolve: true,
              );

              await _capture(
                tester,
                scene: 'chain',
                label: label,
                scheme: scheme,
                direction: direction,
                conversation: _chainConversation(),
              );

              await _capture(
                tester,
                scene: 'error',
                label: label,
                scheme: scheme,
                direction: direction,
                fixture: ChatFixture(
                  responses: const [
                    ScriptedStreamResponse(
                      chunks: _ChunksThatFailAfterFirst('Partial'),
                      response: ModelResponse(
                        content: 'Partial',
                        finishReason: 'stop',
                      ),
                    ),
                  ],
                ),
              );

              await _capture(
                tester,
                scene: 'budget',
                label: label,
                scheme: scheme,
                direction: direction,
                fixture: ChatFixture(
                  budget: ConversationBudgetGuard(
                    0,
                    const Pricing(
                      inputPerMillionTokens: 1,
                      outputPerMillionTokens: 1,
                    ),
                  ),
                ),
              );
              debugDisableShadows = true;
            },
            timeout: const Timeout(Duration(minutes: 2)),
            // Engine rasterization drifts across Flutter SDKs; goldens run
            // only on the capture SDK (see test/support/flutter_sdk.dart).
            skip: skipUiGoldensOffCaptureSdk,
          );
        }
      }
    }
  }
}

/// Pumps one scene to its settled state and matches it against its golden.
Future<void> _capture(
  WidgetTester tester, {
  required String scene,
  required String label,
  required ColorScheme scheme,
  required TextDirection direction,
  ChatFixture? fixture,
  AgentConversation? conversation,
  bool resolve = false,
}) async {
  final controller = conversation == null
      ? null
      : AgentChatController(conversation: conversation);
  final chat = fixture ?? ChatFixture();
  final viewController =
      controller ?? AgentChatController(conversation: chat.conversation);
  chat.controller = viewController;
  addTearDown(viewController.dispose);

  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      localizationsDelegates: const [_FixedClockLocalizationsDelegate()],
      supportedLocales: const [Locale('en')],
      theme: ThemeData(colorScheme: scheme),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context),
          child: Directionality(
            textDirection: direction,
            child: AgentChatView(controller: viewController),
          ),
        ),
      ),
    ),
  );

  if (scene == 'empty') {
    await tester.pump(const Duration(milliseconds: 400));
  } else {
    await _typeAndSend(tester, scene == 'chain' ? 'Run both' : 'Go');
    switch (scene) {
      case 'thinking':
        await _untilPhase(viewController, ChatPhase.thinking);
      case 'streaming':
        await _untilPhase(viewController, ChatPhase.responding);
      case 'awaiting':
        await _untilPhase(viewController, ChatPhase.awaitingConfirmation);
      case 'resolved':
        await _untilPhase(viewController, ChatPhase.awaitingConfirmation);
        viewController.resolveConfirmation(
          viewController.entries
              .whereType<ConfirmationEntry>()
              .singleWhere(
                (entry) => entry.status == ConfirmationStatus.pending,
              )
              .id,
          approve: true,
        );
        await _untilPhase(viewController, ChatPhase.idle);
      case 'chain':
        await _untilPhase(viewController, ChatPhase.error);
      case 'error':
        await _untilPhase(viewController, ChatPhase.error);
      case 'budget':
        await _untilPhase(viewController, ChatPhase.budgetExceeded);
    }
    await tester.pump(const Duration(milliseconds: 400));
  }

  await expectLater(
    find.byType(AgentChatView),
    matchesGoldenFile('$scene $label.png'),
  );
}

ChatFixture _thinkingFixture(Completer<void> hold) {
  return ChatFixture(
    responses: [
      ScriptedStreamResponse(
        chunks: ['Hi'],
        gates: [hold],
        response: const ModelResponse(content: 'Hi', finishReason: 'stop'),
      ),
    ],
  );
}

ChatFixture _streamingFixture(Completer<void> hold) {
  return ChatFixture(
    responses: [
      ScriptedStreamResponse(
        chunks: ['Hello ', 'there'],
        gates: [null, hold],
        response: const ModelResponse(
          content: 'Hello there',
          finishReason: 'stop',
        ),
      ),
    ],
  );
}

ScriptedStreamResponse _submitResponse() {
  return const ScriptedStreamResponse(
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
}

ScriptedStreamResponse _reply(String text) {
  return ScriptedStreamResponse(
    chunks: [text],
    response: ModelResponse(content: text, finishReason: 'stop'),
  );
}

/// Conversation whose two read-only tools chain in one turn: one succeeds and
/// one throws, so the transcript shows a succeeded and a failed action row.
AgentConversation _chainConversation() {
  return AgentConversation(
    provider: ScriptedStreamingProvider(const [
      ScriptedStreamResponse(
        response: ModelResponse(
          toolCalls: [
            ToolCall(
              id: 'call-ok',
              name: 'check_status',
              argumentsJson: '{"id":"1"}',
            ),
            ToolCall(
              id: 'call-bad',
              name: 'explode',
              argumentsJson: '{"id":"2"}',
            ),
          ],
          finishReason: 'tool_calls',
        ),
      ),
    ]),
    tools: AgentToolRegistry()
      ..add(
        AgentTool(
          name: 'check_status',
          description: 'Check one item.',
          params: [ParamSpec.string('id', 'Item id.')],
          risk: Risk.read,
          handler: (args, _) => {'id': args['id'], 'status': 'ready'},
        ),
      )
      ..add(
        AgentTool(
          name: 'explode',
          description: 'Always fails.',
          params: [ParamSpec.string('id', 'Item id.')],
          risk: Risk.read,
          handler: (args, _) => throw StateError('boom'),
        ),
      ),
    isAuthenticated: () => true,
  );
}

/// Chunks whose second element throws mid-stream, forcing the error phase.
class _ChunksThatFailAfterFirst with ListMixin<String> {
  const _ChunksThatFailAfterFirst(this.opening);

  final String opening;

  @override
  int get length => 2;

  @override
  set length(int newLength) => throw UnsupportedError('fixed');

  @override
  String operator [](int index) =>
      index == 0 ? opening : throw StateError('stream broke');

  @override
  void operator []=(int index, String value) => throw UnsupportedError('fixed');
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
  bool shouldReload(_FixedClockLocalizationsDelegate old) => false;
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
