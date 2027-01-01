import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
// Risk is declared in shikkit_annotations and is not exported by
// shikkit_core. This package does not depend on annotations directly.
// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
// The allowance clock is an internal test seam.
// ignore: implementation_imports
import 'package:shikkit_core/src/allowances/relay_allowances.dart'
    as allowances_src;
import 'package:shikkit_ui/shikkit_ui.dart';
// Hidden controller seams used by the view and tests.
// ignore: implementation_imports
import 'package:shikkit_ui/src/controller/agent_chat_controller.dart'
    as controller_src;
// The usage clock is an internal test seam.
// ignore: implementation_imports
import 'package:shikkit_ui/src/view/usage_tracker.dart' as usage_src;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/fake_relay.dart';

void main() {
  final strings = ShikKitStrings.en;

  group('quick replies against the relay', () {
    testWidgets('chips are present at once with a hanging relay', (
      tester,
    ) async {
      final relay = FakeRelay();
      final hanging = Completer<http.Response>();
      relay.onAllowances = () => hanging.future;
      final controller = AgentChatController(
        conversation: _conversation(relay, [
          _tool('lookup_status'),
          _tool('other_status'),
        ]),
      );
      addTearDown(controller.dispose);

      await pumpChat(
        tester,
        controller: controller,
        quickReplies: [
          _reply('Look up', 'lookup_status'),
          _reply('Other', 'other_status'),
        ],
      );

      expect(find.text('Look up'), findsOneWidget);
      expect(find.text('Other'), findsOneWidget);
      expect(find.byType(ActionChip), findsNWidgets(2));
      expect(relay.chatRequests, isEmpty);

      hanging.complete(_list([]));
      await _settle(tester);
    });

    testWidgets('a chip goes away when the list arrives while others stay', (
      tester,
    ) async {
      final relay = FakeRelay();
      final pending = Completer<http.Response>();
      relay.onAllowances = () => pending.future;
      final controller = AgentChatController(
        conversation: _conversation(relay, [
          _tool('lookup_status'),
          _tool('other_status'),
        ]),
      );
      addTearDown(controller.dispose);

      await pumpChat(
        tester,
        controller: controller,
        quickReplies: [
          _reply('Look up', 'lookup_status'),
          _reply('Other', 'other_status'),
        ],
      );
      expect(find.text('Look up'), findsOneWidget);
      expect(find.text('Other'), findsOneWidget);

      pending.complete(_list(['lookup_status']));
      await _settle(tester);

      expect(find.text('Look up'), findsNothing);
      expect(find.text('Other'), findsOneWidget);
      expect(_chip(tester, 'Other').onPressed, isNotNull);
      expect(relay.chatRequests, isEmpty);
    });

    testWidgets(
      'a disabled chip is shown when the developer chose disable and the list arrives',
      (tester) async {
        final relay = FakeRelay();
        final pending = Completer<http.Response>();
        relay.onAllowances = () => pending.future;
        final controller = AgentChatController(
          conversation: _conversation(relay, [
            _tool('lookup_status'),
            _tool('other_status'),
          ]),
        );
        addTearDown(controller.dispose);

        await pumpChat(
          tester,
          controller: controller,
          unavailableQuickReplies: UnavailableQuickReply.disable,
          quickReplies: [
            _reply('Look up', 'lookup_status'),
            _reply('Other', 'other_status'),
          ],
        );
        expect(find.text('Look up'), findsOneWidget);
        expect(_chip(tester, 'Look up').onPressed, isNotNull);

        pending.complete(_list(['lookup_status']));
        await _settle(tester);

        expect(find.text('Look up'), findsOneWidget);
        expect(_chip(tester, 'Look up').onPressed, isNull);
        expect(find.text('Other'), findsOneWidget);
        expect(_chip(tester, 'Other').onPressed, isNotNull);
      },
    );

    testWidgets(
      'a tapped waiting chip shows a ring and no chip can be tapped',
      (tester) async {
        final relay = FakeRelay();
        final pending = Completer<http.Response>();
        relay.onAllowances = () => pending.future;
        var lookupRuns = 0;
        var otherRuns = 0;
        final controller = AgentChatController(
          conversation: _conversation(relay, [
            _tool('lookup_status', onRun: () => {'runs': ++lookupRuns}),
            _tool('other_status', onRun: () => {'runs': ++otherRuns}),
          ]),
        );
        addTearDown(controller.dispose);
        final quickReplies = [
          _reply('Look up', 'lookup_status'),
          _reply('Other', 'other_status'),
        ];

        await pumpChat(
          tester,
          controller: controller,
          quickReplies: quickReplies,
        );
        await tester.tap(find.widgetWithText(ActionChip, 'Look up'));
        await _waitUntil(
          tester,
          () =>
              controller_src.chatWaitingQuickReply(controller) != null &&
              find.byType(CircularProgressIndicator).evaluate().isNotEmpty,
          'waiting ring',
        );

        expect(
          find.descendant(
            of: find.widgetWithText(ActionChip, 'Look up'),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.widgetWithText(ActionChip, 'Other'),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsNothing,
        );
        expect(
          find.bySemanticsLabel(strings.runningAction('Look up')),
          findsOneWidget,
        );
        expect(_chip(tester, 'Other').onPressed, isNull);
        // The waiting chip takes no tap, and its ring is not dimmed by a
        // disabled chip.
        expect(find.text('Look up').hitTestable(), findsNothing);

        await tester.tap(find.widgetWithText(ActionChip, 'Other'));
        await _settle(tester);
        expect(otherRuns, 0);
        expect(lookupRuns, 0);

        pending.complete(_list([]));
        await _waitUntil(
          tester,
          () => lookupRuns == 1 && controller.phase == ChatPhase.idle,
          'waiting action runs after the list arrives',
        );
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(otherRuns, 0);
        expect(relay.chatRequests, isEmpty);
      },
    );

    testWidgets('reduced motion shows a static three-quarter ring', (
      tester,
    ) async {
      final relay = FakeRelay();
      final pending = Completer<http.Response>();
      relay.onAllowances = () => pending.future;
      final controller = AgentChatController(
        conversation: _conversation(relay, [_tool('lookup_status')]),
      );
      addTearDown(controller.dispose);

      await pumpChat(
        tester,
        controller: controller,
        disableAnimations: true,
        quickReplies: [_reply('Look up', 'lookup_status')],
      );
      await tester.tap(find.widgetWithText(ActionChip, 'Look up'));
      await _waitUntil(
        tester,
        () =>
            controller_src.chatWaitingQuickReply(controller) != null &&
            find.byType(CircularProgressIndicator).evaluate().isNotEmpty,
        'waiting ring',
      );

      final ring = tester.widget<CircularProgressIndicator>(
        find.byType(CircularProgressIndicator),
      );
      expect(ring.value, 0.75);
      expect(
        find.descendant(
          of: find.widgetWithText(ActionChip, 'Look up'),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is CircularProgressIndicator && widget.value == 0.75,
          ),
        ),
        findsOneWidget,
      );

      pending.complete(_list([]));
      await _settle(tester);
    });
  });

  group('usage indicator with switched-off actions', () {
    testWidgets(
      'one turn end causes one /allowances request that serves both',
      (tester) async {
        final now = DateTime.utc(2026, 12, 26, 12);
        final originalClock = allowances_src.relayAllowancesClock;
        final originalUsageClock = usage_src.usageClock;
        allowances_src.relayAllowancesClock = () => now;
        usage_src.usageClock = () => now;
        addTearDown(() {
          allowances_src.relayAllowancesClock = originalClock;
          usage_src.usageClock = originalUsageClock;
        });

        final relay = FakeRelay();
        relay.usage = {
          'used_percent': 38,
          'resets_at': now.add(const Duration(hours: 1)).toIso8601String(),
        };
        final controller = AgentChatController(
          conversation: _conversation(relay, [_tool('lookup_status')]),
        );
        addTearDown(controller.dispose);

        await pumpChat(
          tester,
          controller: controller,
          usageIndicator: UsageIndicator.always,
          quickReplies: [_reply('Look up', 'lookup_status')],
        );
        await _waitUntil(
          tester,
          () => relay.allowanceReads >= 2 && controller.phase == ChatPhase.idle,
          'startup reads',
        );
        await _settle(tester);
        expect(find.text('Look up'), findsOneWidget);

        relay.actionsOff = ['lookup_status'];
        relay.usage = {
          'used_percent': 75,
          'resets_at': now.add(const Duration(hours: 1)).toIso8601String(),
        };
        final before = relay.allowanceReads;
        await tester.showKeyboard(find.byType(TextField));
        tester.testTextInput.enterText('Hello');
        await tester.pump();
        await tester.tap(find.bySemanticsLabel(ShikKitStrings.en.sendLabel));
        await _waitReal(
          tester,
          () => controller.phase == ChatPhase.idle,
          'turn ends',
        );
        await _waitReal(
          tester,
          () => relay.allowanceReads == before + 1,
          'one request on turn end',
        );
        await _settle(tester);

        expect(relay.allowanceReads, before + 1);
        expect(relay.chatRequests, hasLength(1));
        expect(find.text('Look up'), findsNothing);
        expect(find.bySemanticsLabel(RegExp('25% .* left')), findsOneWidget);
      },
    );
  });

  group('refusal banner', () {
    for (final arabic in [false, true]) {
      testWidgets(
        'shows the ${arabic ? 'Arabic' : 'English'} message for a relay refusal with no Retry',
        (tester) async {
          final locale = arabic ? const Locale('ar') : const Locale('en');
          final direction = arabic ? TextDirection.rtl : TextDirection.ltr;
          final localStrings = arabic ? ShikKitStrings.ar : ShikKitStrings.en;
          final relay = FakeRelay();
          final pending = Completer<http.Response>();
          relay.onAllowances = () => pending.future;
          final controller = AgentChatController(
            conversation: _conversation(relay, [_tool('lookup_status')]),
          );
          addTearDown(controller.dispose);

          await pumpChat(
            tester,
            controller: controller,
            locale: locale,
            textDirection: direction,
            quickReplies: [_reply('Look up', 'lookup_status')],
          );
          await tester.tap(find.widgetWithText(ActionChip, 'Look up'));
          pending.complete(_list(['lookup_status']));
          await _waitUntil(
            tester,
            () => controller.phase == ChatPhase.error,
            'relay refusal',
          );

          expect(find.text(localStrings.actionUnavailable), findsOneWidget);
          expect(
            Directionality.of(
              tester.element(find.text(localStrings.actionUnavailable)),
            ),
            direction,
          );
          expect(find.text(localStrings.errorGeneric), findsNothing);
          expect(find.text(localStrings.errorRetryLabel), findsNothing);
          expect(
            find.bySemanticsLabel(
              localStrings.semanticsStatusChanged(
                localStrings.actionUnavailable,
              ),
            ),
            findsOneWidget,
          );
          expect(relay.chatRequests, isEmpty);
        },
      );
    }

    for (final settingOn in [true, false]) {
      for (final arabic in [false, true]) {
        testWidgets(
          'shows the ${arabic ? 'Arabic' : 'English'} message for an own condition '
          'refusal with the setting ${settingOn ? 'on' : 'off'} and no Retry',
          (tester) async {
            final locale = arabic ? const Locale('ar') : const Locale('en');
            final direction = arabic ? TextDirection.rtl : TextDirection.ltr;
            final localStrings = arabic ? ShikKitStrings.ar : ShikKitStrings.en;
            final relay = FakeRelay();
            var allowed = true;
            final controller = AgentChatController(
              conversation: relayConversation(
                relay,
                tools: [_tool('lookup_status', availableWhen: () => allowed)],
                relaySwitchesActions: settingOn,
              ),
            );
            addTearDown(controller.dispose);

            await pumpChat(
              tester,
              controller: controller,
              locale: locale,
              textDirection: direction,
              quickReplies: [_reply('Look up', 'lookup_status')],
            );
            await _waitUntil(
              tester,
              () => find.text('Look up').evaluate().isNotEmpty,
              'chip becomes available',
            );

            allowed = false;
            await tester.tap(find.widgetWithText(ActionChip, 'Look up'));
            await _waitUntil(
              tester,
              () => controller.phase == ChatPhase.error,
              'own condition refusal',
            );

            expect(find.text(localStrings.actionUnavailable), findsOneWidget);
            expect(
              Directionality.of(
                tester.element(find.text(localStrings.actionUnavailable)),
              ),
              direction,
            );
            expect(find.text(localStrings.errorGeneric), findsNothing);
            expect(find.text(localStrings.errorRetryLabel), findsNothing);
            if (!settingOn) expect(relay.allowanceReads, 0);
          },
        );
      }
    }
  });
}

AgentConversation _conversation(FakeRelay relay, List<AgentTool> tools) {
  return relayConversation(relay, tools: tools, relaySwitchesActions: true);
}

AgentTool _tool(
  String name, {
  FutureOr<bool> Function()? availableWhen,
  FutureOr<Object?> Function()? onRun,
}) {
  return AgentTool(
    name: name,
    description: 'Runs $name.',
    params: const [],
    risk: Risk.read,
    availableWhen: availableWhen,
    handler: (args, _) => onRun == null ? {'ok': true} : onRun(),
  );
}

QuickReply _reply(String label, String actionName) {
  return QuickReply(id: actionName, label: label, actionName: actionName);
}

ActionChip _chip(WidgetTester tester, String label) {
  return tester.widget<ActionChip>(find.widgetWithText(ActionChip, label));
}

http.Response _list(List<String> off) => http.Response(
  jsonEncode({'actions_off': off}),
  200,
  headers: const {'content-type': 'application/json'},
);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump();
  }
}

Future<void> _waitReal(
  WidgetTester tester,
  bool Function() predicate,
  String reason,
) async {
  for (var i = 0; i < 100 && !predicate(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
  expect(predicate(), isTrue, reason: reason);
  await tester.pump();
}

Future<void> _waitUntil(
  WidgetTester tester,
  bool Function() predicate,
  String reason,
) async {
  for (var i = 0; i < 80 && !predicate(); i++) {
    await tester.pump();
  }
  expect(predicate(), isTrue, reason: reason);
  await tester.pump();
}
