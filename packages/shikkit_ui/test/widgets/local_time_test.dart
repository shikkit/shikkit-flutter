import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:shikkit_ui/src/view/message_bubble.dart';

/// CR-0041 (US4): a message's time is shown in the device's local time and
/// clock setting, restored messages included, with an `HH:mm` fallback when
/// no Material localizations are available.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final expectTz = Platform.environment['CI_EXPECT_TZ'] == '1';

  bool isCairoZone() {
    if (Platform.environment['TZ'] == 'Africa/Cairo') return true;
    try {
      if (File(
        '/etc/localtime',
      ).resolveSymbolicLinksSync().endsWith('Africa/Cairo')) {
        return true;
      }
    } catch (_) {
      // No readable /etc/localtime on every platform.
    }
    try {
      if (File('/etc/timezone').readAsStringSync().trim() == 'Africa/Cairo') {
        return true;
      }
    } catch (_) {
      // /etc/timezone is Linux-only.
    }
    return false;
  }

  void cairoTest(String description, WidgetTesterCallback callback) {
    testWidgets(description, (tester) async {
      if (!isCairoZone()) {
        if (expectTz) {
          fail(
            'CI_EXPECT_TZ=1 requires the Africa/Cairo zone; '
            'TZ=${Platform.environment['TZ']}',
          );
        }
        markTestSkipped('Run with TZ=Africa/Cairo');
        return;
      }
      await callback(tester);
    });
  }

  Future<void> pumpBubble(
    WidgetTester tester, {
    required DateTime at,
    bool use24HourFormat = false,
    bool withMaterialLocalizations = true,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final entry = UserMessageEntry(id: 'u1', createdAt: at, text: 'hello');
    final bubble = AgentChatTheme.wrap(
      theme: const AgentChatTheme(),
      child: MessageBubble(entry: entry),
    );
    if (withMaterialLocalizations) {
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(alwaysUse24HourFormat: use24HourFormat),
              child: Scaffold(body: bubble),
            ),
          ),
        ),
      );
    } else {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: MediaQueryData(alwaysUse24HourFormat: use24HourFormat),
            child: Theme(data: ThemeData(), child: bubble),
          ),
        ),
      );
    }
    await tester.pump();
  }

  // 13:50 UTC is 15:50 in Cairo in December (UTC+2, no daylight saving).
  final at = DateTime.utc(2026, 12, 26, 13, 50);

  cairoTest('a UTC stored time shows as Cairo local time in 12-hour format', (
    tester,
  ) async {
    await pumpBubble(tester, at: at);
    expect(
      find.descendant(
        of: find.byType(MessageBubble),
        matching: find.text('3:50 PM'),
      ),
      findsOneWidget,
    );
  });

  cairoTest('the 24-hour setting is honored in the bubble', (tester) async {
    await pumpBubble(tester, at: at, use24HourFormat: true);
    expect(
      find.descendant(
        of: find.byType(MessageBubble),
        matching: find.text('15:50'),
      ),
      findsOneWidget,
    );
  });

  cairoTest('without MaterialLocalizations the bubble falls back to HH:mm', (
    tester,
  ) async {
    await pumpBubble(tester, at: at, withMaterialLocalizations: false);
    expect(
      find.descendant(
        of: find.byType(MessageBubble),
        matching: find.text('15:50'),
      ),
      findsOneWidget,
    );
  });
}
