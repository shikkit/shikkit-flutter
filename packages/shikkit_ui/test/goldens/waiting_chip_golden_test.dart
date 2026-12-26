import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_relay.dart';
import '../support/flutter_sdk.dart';
import '../support/seed_schemes.dart';

/// The waiting quick-reply chip (CR-0038): the tapped reply shows the 18 dp
/// primary progress ring in its icon position, with and without an icon,
/// captured light/dark × LTR/RTL.
///
/// Byte-stability follows the golden sweep: the default test font, shadows
/// enabled, a fixed 400 ms past the state change. Regenerate with `fvm
/// flutter test test/goldens/waiting_chip_golden_test.dart --update-goldens`
/// on the capture SDK only.
void main() {
  for (final icon in [false, true]) {
    for (final brightness in Brightness.values) {
      for (final direction in TextDirection.values) {
        final label =
            'waiting_chip_${icon ? 'icon' : 'no_icon'}_${brightness.name}'
            '_${direction.name == 'rtl' ? 'rtl' : 'ltr'}';
        testWidgets('golden $label', (tester) async {
          debugDisableShadows = false;
          tester.view.physicalSize = const Size(390, 844);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final relay = FakeRelay();
          final pending = Completer<http.Response>();
          relay.onAllowances = () => pending.future;
          final conversation = relayConversation(
            relay,
            tools: [lookupStatusTool()],
            relaySwitchesActions: true,
          );
          final controller = AgentChatController(conversation: conversation);
          addTearDown(controller.dispose);
          final reply = QuickReply(
            id: 'lookup',
            label: 'Look up',
            actionName: 'lookup_status',
            arguments: const {'id': '42'},
            icon: icon ? Icons.search : null,
          );

          await tester.pumpWidget(
            MaterialApp(
              debugShowCheckedModeBanner: false,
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
                      quickReplies: [reply],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.widgetWithText(ActionChip, 'Look up'));
          for (
            var i = 0;
            i < 40 && find.byType(CircularProgressIndicator).evaluate().isEmpty;
            i++
          ) {
            await tester.pump();
          }
          await tester.pump(const Duration(milliseconds: 400));

          await expectLater(
            find.byType(AgentChatView),
            matchesGoldenFile('$label.png'),
          );

          pending.complete(
            http.Response(
              jsonEncode({'actions_off': <String>[]}),
              200,
              headers: const {'content-type': 'application/json'},
            ),
          );
          for (var i = 0; i < 20; i++) {
            await tester.pump();
          }
          debugDisableShadows = true;
        }, skip: skipUiGoldensOffCaptureSdk);
      }
    }
  }
}
