import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
// Risk is declared in shikkit_annotations and is not exported by
// shikkit_core. This package does not depend on annotations directly.
// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
// The allowance clock and budget are internal test seams.
// ignore: implementation_imports
import 'package:shikkit_core/src/allowances/relay_allowances.dart'
    as allowances_src;
import 'package:shikkit_ui/shikkit_ui.dart';
// ignore: implementation_imports
import 'package:shikkit_ui/src/view/message_list.dart';
// ignore: implementation_imports
import 'package:shikkit_ui/src/view/quick_reply_bar.dart';
// ignore: implementation_imports
import 'package:shikkit_ui/src/view/status_banner.dart'
    show formatChatTimestamp;
// ignore: implementation_imports
import 'package:shikkit_ui/src/view/usage_ring.dart';
// ignore: implementation_imports
import 'package:shikkit_ui/src/view/usage_tracker.dart' as usage_src;

import '../support/chat_harness.dart';
import '../support/fake_conversation_store.dart';
import '../support/fake_relay.dart';
import '../support/semantics_flags.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final strings = ShikKitStrings.en;

  late DateTime now;
  final originalAllowancesClock = allowances_src.relayAllowancesClock;
  final originalReadBudget = allowances_src.relayAllowancesReadBudget;
  final originalUsageClock = usage_src.usageClock;

  setUp(() {
    now = DateTime.utc(2026, 12, 26, 12);
    allowances_src.relayAllowancesClock = () => now;
    allowances_src.relayAllowancesReadBudget = const Duration(seconds: 3);
    usage_src.usageClock = () => now;
  });

  tearDown(() {
    allowances_src.relayAllowancesClock = originalAllowancesClock;
    allowances_src.relayAllowancesReadBudget = originalReadBudget;
    usage_src.usageClock = originalUsageClock;
  });

  Map<String, Object?> usageFor(
    int usedPercent, {
    Duration until = const Duration(hours: 1),
  }) {
    return {
      'used_percent': usedPercent,
      'resets_at': now.add(until).toUtc().toIso8601String(),
    };
  }

  http.Response allowanceResponse(Map<String, Object?>? usage) => http.Response(
    jsonEncode({'actions_off': const <String>[], 'usage': ?usage}),
    200,
    headers: const {'content-type': 'application/json'},
  );

  http.Response limitReply(DateTime resetAt) => http.Response(
    jsonEncode({
      'error': {
        'code': 'usage_limit_reached',
        'reset_at': resetAt.toUtc().toIso8601String(),
      },
    }),
    429,
    headers: const {'content-type': 'application/json'},
  );

  Future<void> waitFor(
    WidgetTester tester,
    bool Function() predicate,
    String reason, {
    int turns = 100,
  }) async {
    for (var i = 0; i < turns && !predicate(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(predicate(), isTrue, reason: reason);
    await tester.pump();
  }

  Future<AgentChatController> pumpUsageChat(
    WidgetTester tester, {
    required FakeRelay relay,
    UsageIndicator usageIndicator = UsageIndicator.always,
    AgentConversation? conversation,
    Locale locale = const Locale('en'),
    TextDirection textDirection = TextDirection.ltr,
    double textScale = 1.0,
    Size? size,
    ThemeData? theme,
    AgentChatTheme? chatTheme,
    ShikKitStrings? chatStrings,
    List<QuickReply> quickReplies = const [],
  }) async {
    if (size != null) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
    }
    final controller = AgentChatController(
      conversation: conversation ?? relayConversation(relay),
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    });
    await pumpChat(
      tester,
      controller: controller,
      usageIndicator: usageIndicator,
      locale: locale,
      textDirection: textDirection,
      textScale: textScale,
      theme: theme,
      chatTheme: chatTheme,
      strings: chatStrings,
      quickReplies: quickReplies,
    );
    await tester.pump();
    return controller;
  }

  Future<void> sendAndWait(
    WidgetTester tester,
    AgentChatController controller,
    String text, {
    ChatPhase expected = ChatPhase.idle,
  }) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pump();
    await tester.tap(find.bySemanticsLabel(strings.sendLabel));
    await tester.pump();
    await waitFor(
      tester,
      () => controller.phase == expected,
      'turn reaches $expected',
    );
    await tester.pump(const Duration(milliseconds: 20));
  }

  UsageRing ring(WidgetTester tester) =>
      tester.widget<UsageRing>(find.byType(UsageRing));

  UsageRingPainter ringPainter(WidgetTester tester) {
    final paint = tester.widget<CustomPaint>(
      find.descendant(
        of: find.byType(UsageRing),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is CustomPaint && widget.painter is UsageRingPainter,
        ),
      ),
    );
    return paint.painter! as UsageRingPainter;
  }

  AgentConversation conversationWithAuth(
    FakeRelay relay,
    FutureOr<bool> Function() isAuthenticated, {
    List<AgentTool>? tools,
    bool relaySwitchesActions = false,
  }) {
    return AgentConversation(
      provider: relay.provider,
      tools: AgentToolRegistry()..addAll(tools ?? [lookupStatusTool()]),
      isAuthenticated: isAuthenticated,
      activityReports: const ActivityReports(),
      relaySwitchesActions: relaySwitchesActions,
    );
  }

  AgentTool slowTool(Completer<void> started, Completer<void> release) {
    return AgentTool(
      name: 'slow',
      description: 'Runs slow.',
      params: const [],
      risk: Risk.read,
      handler: (args, _) async {
        if (!started.isCompleted) started.complete();
        await release.future;
        return {'ok': true};
      },
    );
  }

  Future<void> settleWithoutRead(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    await tester.pump(const Duration(milliseconds: 50));
  }

  group('US1 the ring', () {
    testWidgets('one read when shown and one when a turn ends', (tester) async {
      final relay = FakeRelay(chat: [relayText('Done.')]);
      relay.usage = usageFor(38);
      final controller = await pumpUsageChat(tester, relay: relay);
      await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
      expect(find.byType(UsageRing), findsOneWidget);
      expect(ring(tester).usage.usedPercent, 38);

      relay.usage = usageFor(62);
      await sendAndWait(tester, controller, 'Hello');
      await waitFor(tester, () => relay.allowanceReads == 2, 'turn read');
      expect(ring(tester).usage.usedPercent, 62);
    });

    testWidgets('a turn that errors ends with one read', (tester) async {
      final relay = FakeRelay(chat: [http.Response('{}', 500)]);
      relay.usage = usageFor(20);
      final controller = await pumpUsageChat(tester, relay: relay);
      await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');

      await sendAndWait(tester, controller, 'Hello', expected: ChatPhase.error);
      await waitFor(tester, () => relay.allowanceReads == 2, 'error read');
    });

    testWidgets('a stopped turn ends with one read', (tester) async {
      final hold = Completer<http.Response>();
      final relay = FakeRelay(chat: [() => hold.future]);
      relay.usage = usageFor(20);
      final controller = await pumpUsageChat(tester, relay: relay);
      await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');

      await tester.enterText(find.byType(TextField), 'Hello');
      await tester.pump();
      await tester.tap(find.bySemanticsLabel(strings.sendLabel));
      await tester.pump();
      await waitFor(
        tester,
        () => controller.phase == ChatPhase.thinking,
        'thinking',
      );
      await tester.tap(find.bySemanticsLabel(strings.stopLabel));
      await tester.pump();
      await waitFor(
        tester,
        () => controller.phase == ChatPhase.idle,
        'stopped turn ends',
      );
      hold.complete(relayText('Done.'));
      await waitFor(tester, () => relay.allowanceReads == 2, 'stop read');
    });

    testWidgets('62% left fills 62% of the ring', (tester) async {
      final relay = FakeRelay()..usage = usageFor(38);
      await pumpUsageChat(tester, relay: relay);
      await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
      expect(ringPainter(tester).shareLeft, 62);
      expect(ringPainter(tester).mirrored, isFalse);
    });

    testWidgets('0% left keeps an empty ring and the usual limit message', (
      tester,
    ) async {
      final relay = FakeRelay(
        chat: [
          limitReply(DateTime.now().toUtc().add(const Duration(hours: 1))),
        ],
      )..usage = usageFor(100);
      final controller = await pumpUsageChat(tester, relay: relay);
      await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
      expect(find.byType(UsageRing), findsOneWidget);
      expect(ringPainter(tester).shareLeft, 0);
      final expectedLabel = strings.usageLeftUntil(
        0,
        formatChatTimestamp(
          tester.element(find.byType(UsageRing)),
          now.add(const Duration(hours: 1)),
          now: now,
        ),
      );
      expect(find.bySemanticsLabel(expectedLabel), findsOneWidget);

      await sendAndWait(tester, controller, 'Hello', expected: ChatPhase.error);
      expect(find.byType(UsageRing), findsOneWidget);
      expect(
        find.textContaining(strings.limitReached.split('.').first),
        findsOneWidget,
      );
    });

    testWidgets('ring stays level with send in LTR and mirrors in RTL', (
      tester,
    ) async {
      for (final rtl in [false, true]) {
        final relay = FakeRelay()..usage = usageFor(38);
        await pumpUsageChat(
          tester,
          relay: relay,
          locale: rtl ? const Locale('ar') : const Locale('en'),
          textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
          chatStrings: rtl ? ShikKitStrings.ar : ShikKitStrings.en,
        );
        await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
        final fieldRect = tester.getRect(find.byType(TextField));
        final ringRect = tester.getRect(find.byType(UsageRing));
        final sendRect = tester.getRect(
          find.widgetWithText(
            TextButton,
            (rtl ? ShikKitStrings.ar : ShikKitStrings.en).sendLabel,
          ),
        );
        expect(
          (ringRect.center.dy - sendRect.center.dy).abs(),
          lessThan(1),
          reason: 'ring is level with send',
        );
        if (rtl) {
          expect(ringRect.center.dx, lessThan(fieldRect.center.dx));
          expect(ringPainter(tester).mirrored, isTrue);
        } else {
          expect(ringRect.center.dx, greaterThan(fieldRect.center.dx));
        }
        expect(ringRect.right, lessThanOrEqualTo(fieldRect.right + 0.5));
      }
    });

    testWidgets('the bubble opens on tap, hover and keyboard and closes', (
      tester,
    ) async {
      final relay = FakeRelay()
        ..usage = usageFor(38, until: const Duration(minutes: 80));
      await pumpUsageChat(tester, relay: relay);
      await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
      final expected = strings.usageLeftIn(
        62,
        strings.durationHoursMinutes(1, 20),
      );
      final fieldRect = tester.getRect(find.byType(TextField));
      final sendRect = tester.getRect(
        find.widgetWithText(TextButton, strings.sendLabel),
      );

      await tester.tap(find.byType(TextField));
      await tester.pump();
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode
            .hasFocus,
        isTrue,
      );

      await tester.tap(find.byType(UsageRing));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text(expected), findsOneWidget);
      expect(tester.getRect(find.byType(TextField)), fieldRect);
      expect(
        tester.getRect(find.widgetWithText(TextButton, strings.sendLabel)),
        sendRect,
      );
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode
            .hasFocus,
        isTrue,
        reason: 'tapping the ring keeps the field focused',
      );

      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(expected), findsNothing);

      await tester.tap(find.byType(UsageRing));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text(expected), findsOneWidget);
      await tester.tapAt(const Offset(4, 4));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(expected), findsNothing);

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(
        location: tester.getCenter(find.byType(UsageRing)),
      );
      await gesture.moveTo(tester.getCenter(find.byType(UsageRing)));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text(expected), findsOneWidget);
      await gesture.moveTo(Offset.zero);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(expected), findsNothing);
      await gesture.removePointer();

      final focusFinder = find.descendant(
        of: find.byType(UsageRing),
        matching: find.byType(Focus),
      );
      final focusNode = tester.widget<Focus>(focusFinder).focusNode!;
      focusNode.requestFocus();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text(expected), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(expected), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text(expected), findsOneWidget);
    });

    testWidgets(
      'under 24 h rounds up, never shows zero, from 24 h shows date',
      (tester) async {
        final relay = FakeRelay();
        relay.usage = usageFor(38, until: const Duration(seconds: 10));
        await pumpUsageChat(tester, relay: relay);
        await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
        final expected = strings.usageLeftIn(62, strings.durationMinutes(1));
        await tester.tap(find.byType(UsageRing));
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text(expected), findsOneWidget);
        expect(find.text(expected.replaceFirst('1m', '0m')), findsNothing);

        await tester.pumpWidget(const SizedBox());
        final dayRelay = FakeRelay();
        dayRelay.usage = usageFor(
          38,
          until: const Duration(hours: 30, minutes: 5),
        );
        await pumpUsageChat(tester, relay: dayRelay);
        await waitFor(tester, () => dayRelay.allowanceReads == 1, 'shown read');
        final dayContext = tester.element(find.byType(UsageRing));
        final dayLabel = strings.usageLeftUntil(
          62,
          formatChatTimestamp(
            dayContext,
            now.add(const Duration(hours: 30, minutes: 5)),
            now: now,
          ),
        );
        expect(find.bySemanticsLabel(dayLabel), findsOneWidget);
        await tester.tap(find.byType(UsageRing));
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text(dayLabel), findsOneWidget);
        expect(find.bySemanticsLabel(dayLabel), findsOneWidget);
      },
    );

    testWidgets('the ring semantics label is not a live region', (
      tester,
    ) async {
      final relay = FakeRelay()..usage = usageFor(38);
      await pumpUsageChat(tester, relay: relay);
      await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
      final label = strings.usageLeftUntil(
        62,
        formatChatTimestamp(
          tester.element(find.byType(UsageRing)),
          now.add(const Duration(hours: 1)),
          now: now,
        ),
      );
      final finder = find.bySemanticsLabel(label);
      expect(finder, findsOneWidget);
      final data = tester.getSemantics(finder).getSemanticsData();
      expect(semanticsIsLiveRegion(data), isFalse);
    });

    testWidgets('the layout is identical with and without the ring', (
      tester,
    ) async {
      Future<Map<String, Rect>> capture({
        required bool showRing,
        Size size = const Size(390, 844),
        double textScale = 1,
        String? hint,
        AgentChatTheme? chatTheme,
        String? fieldText,
      }) async {
        final relay = FakeRelay(chat: [relayText('Done.')]);
        if (showRing) relay.usage = usageFor(38);
        final controller = await pumpUsageChat(
          tester,
          relay: relay,
          usageIndicator: showRing
              ? UsageIndicator.always
              : UsageIndicator.hidden,
          size: size,
          textScale: textScale,
          chatTheme: chatTheme,
          chatStrings: hint == null
              ? ShikKitStrings.en
              : ShikKitStrings.en.copyWith(inputHint: hint),
          quickReplies: const [lookupReply],
        );
        if (showRing) {
          await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
        }
        await sendAndWait(tester, controller, 'Hello');
        if (fieldText != null) {
          await tester.enterText(find.byType(TextField), fieldText);
          await tester.pump();
        }
        await tester.pump(const Duration(milliseconds: 20));

        return {
          'transcript': tester.getRect(find.byType(MessageList)),
          'quickReplies': tester.getRect(find.byType(QuickReplyBar)),
          'field': tester.getRect(find.byType(TextField)),
        };
      }

      Future<void> expectSame({
        required String reason,
        Size size = const Size(390, 844),
        double textScale = 1,
        String? hint,
        AgentChatTheme? chatTheme,
        String? fieldText,
      }) async {
        final plain = await capture(
          showRing: false,
          size: size,
          textScale: textScale,
          hint: hint,
          chatTheme: chatTheme,
          fieldText: fieldText,
        );
        final withRing = await capture(
          showRing: true,
          size: size,
          textScale: textScale,
          hint: hint,
          chatTheme: chatTheme,
          fieldText: fieldText,
        );
        expect(withRing, plain, reason: reason);
      }

      await expectSame(reason: 'default layout');

      await expectSame(
        reason: '320 wide, text scale 2, wrapping hint',
        size: const Size(320, 1000),
        textScale: 2,
        hint: 'Write a message',
      );

      await expectSame(
        reason: 'four lines of text',
        fieldText: 'one\ntwo\nthree\nfour',
      );

      final hostDecoration = InputDecoration(
        filled: true,
        suffixIcon: const Icon(Icons.attach_file),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(28),
          borderSide: BorderSide.none,
        ),
      );
      await expectSame(
        reason: 'host suffix icon',
        chatTheme: AgentChatTheme(composerDecoration: hostDecoration),
      );
      expect(find.byIcon(Icons.attach_file), findsOneWidget);

      final compactDecoration = InputDecoration(
        isDense: true,
        filled: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
      );
      await expectSame(
        reason: 'compact host decoration',
        chatTheme: AgentChatTheme(composerDecoration: compactDecoration),
      );

      await expectSame(
        reason: 'a host limit of one hint line',
        size: const Size(320, 1000),
        textScale: 2,
        hint: 'Write a long message to the assistant here',
        chatTheme: const AgentChatTheme(
          composerDecoration: InputDecoration(filled: true, hintMaxLines: 1),
        ),
      );
    });

    testWidgets(
      'a compact host field keeps its height and the ring stays tappable',
      (tester) async {
        final relay = FakeRelay()..usage = usageFor(38);
        final compactDecoration = InputDecoration(
          isDense: true,
          filled: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 8,
            vertical: 4,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
        );
        await pumpUsageChat(
          tester,
          relay: relay,
          chatTheme: AgentChatTheme(composerDecoration: compactDecoration),
        );
        await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
        expect(tester.getRect(find.byType(TextField)).height, lessThan(48));
        expect(tester.takeException(), isNull);

        await tester.tap(find.byType(UsageRing));
        await tester.pump(const Duration(milliseconds: 250));
        expect(
          find.text(
            strings.usageLeftIn(62, strings.durationHoursMinutes(1, 0)),
          ),
          findsOneWidget,
        );
        await tester.pumpWidget(const SizedBox());
      },
    );
  });

  group('US2 the setting', () {
    testWidgets(
      'nothing set sends no request and leaves the field decoration unchanged',
      (tester) async {
        final relay = FakeRelay(chat: [relayText('Done.')]);
        relay.usage = usageFor(38);
        final controller = await pumpUsageChat(
          tester,
          relay: relay,
          usageIndicator: UsageIndicator.hidden,
        );
        TextField field() => tester.widget<TextField>(find.byType(TextField));
        expect(field().decoration!.suffixIcon, isNull);
        expect(field().decoration!.hintMaxLines, isNull);
        expect(field().decoration!.suffixIconConstraints, isNull);

        await sendAndWait(tester, controller, 'Hello');
        expect(relay.allowanceReads, 0);
        expect(find.byType(UsageRing), findsNothing);
        expect(field().decoration!.suffixIcon, isNull);
        expect(field().decoration!.hintMaxLines, isNull);
        expect(field().decoration!.suffixIconConstraints, isNull);
      },
    );

    testWidgets('AgentChatScreen also defaults to hidden', (tester) async {
      final relay = FakeRelay(chat: [relayText('Done.')]);
      relay.usage = usageFor(38);
      final controller = AgentChatController(
        conversation: relayConversation(relay),
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      });
      await tester.pumpWidget(
        MaterialApp(home: AgentChatScreen(controller: controller)),
      );
      await tester.pump();
      await sendAndWait(tester, controller, 'Hello');
      expect(relay.allowanceReads, 0);
      expect(find.byType(UsageRing), findsNothing);
      expect(find.byType(AgentChatView), findsOneWidget);
    });

    testWidgets('nearLimit shows nothing at 26% left and the ring at 25%', (
      tester,
    ) async {
      final relay = FakeRelay(chat: [relayText('Done.'), relayText('Done.')]);
      relay.usage = usageFor(74);
      final controller = await pumpUsageChat(
        tester,
        relay: relay,
        usageIndicator: const UsageIndicator.nearLimit(percentLeft: 25),
      );
      await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
      expect(find.byType(UsageRing), findsNothing);

      relay.usage = usageFor(75);
      await sendAndWait(tester, controller, 'Hello');
      await waitFor(tester, () => relay.allowanceReads == 2, 'turn read');
      expect(find.byType(UsageRing), findsOneWidget);
      expect(ring(tester).usage.usedPercent, 75);
    });

    testWidgets('nearLimit defaults to 25 and validates the range', (
      tester,
    ) async {
      expect(
        const UsageIndicator.nearLimit(),
        const UsageIndicator.nearLimit(percentLeft: 25),
      );
      expect(
        () => UsageIndicator.nearLimit(percentLeft: -1),
        throwsAssertionError,
      );
      expect(
        () => UsageIndicator.nearLimit(percentLeft: 101),
        throwsAssertionError,
      );

      final relay = FakeRelay();
      relay.usage = usageFor(75);
      await pumpUsageChat(
        tester,
        relay: relay,
        usageIndicator: const UsageIndicator.nearLimit(),
      );
      await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
      expect(find.byType(UsageRing), findsOneWidget);
    });

    testWidgets('nearLimit 0 and 100 work at the edges', (tester) async {
      final zeroRelay = FakeRelay()..usage = usageFor(100);
      await pumpUsageChat(
        tester,
        relay: zeroRelay,
        usageIndicator: const UsageIndicator.nearLimit(percentLeft: 0),
      );
      await waitFor(tester, () => zeroRelay.allowanceReads == 1, 'shown read');
      expect(find.byType(UsageRing), findsOneWidget);

      final highRelay = FakeRelay()..usage = usageFor(0);
      await pumpUsageChat(
        tester,
        relay: highRelay,
        usageIndicator: const UsageIndicator.nearLimit(percentLeft: 100),
      );
      await waitFor(tester, () => highRelay.allowanceReads == 1, 'shown read');
      expect(find.byType(UsageRing), findsOneWidget);
    });

    testWidgets('hidden to always while open reads once and back removes it', (
      tester,
    ) async {
      final relay = FakeRelay();
      relay.usage = usageFor(38);
      final controller = AgentChatController(
        conversation: relayConversation(relay),
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      });
      await pumpChat(
        tester,
        controller: controller,
        usageIndicator: UsageIndicator.hidden,
      );
      await tester.pump();
      expect(relay.allowanceReads, 0);
      expect(find.byType(UsageRing), findsNothing);

      await pumpChat(
        tester,
        controller: controller,
        usageIndicator: UsageIndicator.always,
      );
      await tester.pump();
      await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
      expect(find.byType(UsageRing), findsOneWidget);

      await pumpChat(
        tester,
        controller: controller,
        usageIndicator: UsageIndicator.hidden,
      );
      await tester.pump();
      expect(find.byType(UsageRing), findsNothing);
      expect(relay.allowanceReads, 1);
    });

    testWidgets('going back to hidden ignores a late answer', (tester) async {
      final relay = FakeRelay();
      final pending = Completer<http.Response>();
      relay.onAllowances = () => pending.future;
      final controller = AgentChatController(
        conversation: relayConversation(relay),
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      });
      await pumpChat(
        tester,
        controller: controller,
        usageIndicator: UsageIndicator.always,
      );
      await tester.pump();
      expect(relay.allowanceReads, 1);
      await pumpChat(
        tester,
        controller: controller,
        usageIndicator: UsageIndicator.hidden,
      );
      await tester.pump();
      pending.complete(
        http.Response(
          jsonEncode({'actions_off': const <String>[], 'usage': usageFor(38)}),
          200,
          headers: const {'content-type': 'application/json'},
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(UsageRing), findsNothing);
    });

    testWidgets('always to nearLimit changes visibility only', (tester) async {
      final relay = FakeRelay()..usage = usageFor(38);
      final controller = AgentChatController(
        conversation: relayConversation(relay),
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      });
      await pumpChat(
        tester,
        controller: controller,
        usageIndicator: UsageIndicator.always,
      );
      await tester.pump();
      await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
      expect(find.byType(UsageRing), findsOneWidget);

      await pumpChat(
        tester,
        controller: controller,
        usageIndicator: const UsageIndicator.nearLimit(percentLeft: 50),
      );
      await tester.pump();
      expect(find.byType(UsageRing), findsNothing);
      expect(relay.allowanceReads, 1);

      await pumpChat(
        tester,
        controller: controller,
        usageIndicator: const UsageIndicator.nearLimit(percentLeft: 70),
      );
      await tester.pump();
      expect(find.byType(UsageRing), findsOneWidget);
      expect(relay.allowanceReads, 1);
    });

    testWidgets('a changed controller gives a fresh tracker', (tester) async {
      final firstRelay = FakeRelay()..usage = usageFor(38);
      final first = AgentChatController(
        conversation: relayConversation(firstRelay),
      );
      final secondRelay = FakeRelay();
      final secondPending = Completer<http.Response>();
      secondRelay.onAllowances = () => secondPending.future;
      final second = AgentChatController(
        conversation: relayConversation(secondRelay),
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        first.dispose();
        second.dispose();
      });
      await pumpChat(
        tester,
        controller: first,
        usageIndicator: UsageIndicator.always,
      );
      await tester.pump();
      await waitFor(tester, () => firstRelay.allowanceReads == 1, 'first read');
      expect(ring(tester).usage.usedPercent, 38);

      await pumpChat(
        tester,
        controller: second,
        usageIndicator: UsageIndicator.always,
      );
      await tester.pump();
      expect(find.byType(UsageRing), findsNothing);
      expect(secondRelay.allowanceReads, 1);

      secondPending.complete(
        http.Response(
          jsonEncode({'actions_off': const <String>[], 'usage': usageFor(70)}),
          200,
          headers: const {'content-type': 'application/json'},
        ),
      );
      await waitFor(
        tester,
        () => find.byType(UsageRing).evaluate().isNotEmpty,
        'second read',
      );
      expect(ring(tester).usage.usedPercent, 70);
    });
  });

  group('US3 never wrong, never in the way', () {
    testWidgets('no usage, an error, a timeout or a 404 removes the ring', (
      tester,
    ) async {
      // No usage: a turn-end read with no usage clears the held number.
      final noUsageRelay = FakeRelay()..usage = usageFor(38);
      final noUsageController = await pumpUsageChat(
        tester,
        relay: noUsageRelay,
      );
      await waitFor(
        tester,
        () => noUsageRelay.allowanceReads == 1,
        'shown read',
      );
      expect(find.byType(UsageRing), findsOneWidget);
      noUsageRelay.usage = null;
      await sendAndWait(tester, noUsageController, 'Hello');
      await waitFor(
        tester,
        () => noUsageRelay.allowanceReads == 2,
        'turn read',
      );
      expect(find.byType(UsageRing), findsNothing);

      // Error: another turn-end read failing clears it.
      final errorRelay = FakeRelay()..usage = usageFor(38);
      final errorController = await pumpUsageChat(tester, relay: errorRelay);
      await waitFor(tester, () => errorRelay.allowanceReads == 1, 'shown read');
      expect(find.byType(UsageRing), findsOneWidget);
      errorRelay.onAllowances = () async => http.Response('{}', 500);
      await sendAndWait(tester, errorController, 'Hello');
      await waitFor(tester, () => errorRelay.allowanceReads == 2, 'turn read');
      expect(find.byType(UsageRing), findsNothing);

      // Timeout: a read with no answer inside the budget clears it.
      final timeoutRelay = FakeRelay()..usage = usageFor(38);
      final timeoutController = await pumpUsageChat(
        tester,
        relay: timeoutRelay,
      );
      await waitFor(
        tester,
        () => timeoutRelay.allowanceReads == 1,
        'shown read',
      );
      expect(find.byType(UsageRing), findsOneWidget);
      final hanging = Completer<http.Response>();
      timeoutRelay.onAllowances = () => hanging.future;
      await sendAndWait(tester, timeoutController, 'Hello');
      await waitFor(
        tester,
        () => timeoutRelay.allowanceReads == 2,
        'turn read',
      );
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(find.byType(UsageRing), findsNothing);
      hanging.complete(http.Response('', 500));
      await tester.pump();

      // 404: no ring and no further requests in this conversation.
      final notFoundRelay = FakeRelay()
        ..usage = usageFor(38)
        ..onAllowances = () async => http.Response('', 404);
      final notFoundController = await pumpUsageChat(
        tester,
        relay: notFoundRelay,
      );
      await waitFor(
        tester,
        () => notFoundRelay.allowanceReads == 1,
        '404 read',
      );
      expect(find.byType(UsageRing), findsNothing);
      await sendAndWait(tester, notFoundController, 'Hello');
      await tester.pump(const Duration(milliseconds: 50));
      expect(notFoundRelay.allowanceReads, 1);
      expect(find.byType(UsageRing), findsNothing);
    });

    testWidgets(
      'a hanging read delays neither sending, the reply nor an action',
      (tester) async {
        final relay = FakeRelay(chat: [relayText('Done.')]);
        final pending = Completer<http.Response>();
        relay.onAllowances = () => pending.future;
        final controller = AgentChatController(
          conversation: relayConversation(relay),
        );
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox());
          controller.dispose();
        });
        await pumpChat(
          tester,
          controller: controller,
          usageIndicator: UsageIndicator.always,
          quickReplies: const [lookupReply],
        );
        await tester.pump();
        expect(relay.allowanceReads, 1);

        await sendAndWait(tester, controller, 'Hello');
        expect(relay.chatRequests, isNotEmpty);
        expect(
          controller.entries.whereType<AssistantMessageEntry>().single.text,
          'Done.',
        );

        await tester.tap(find.widgetWithText(ActionChip, 'Look up'));
        await waitFor(
          tester,
          () => controller.entries.whereType<ActionEntry>().isNotEmpty,
          'action runs while the read hangs',
        );
        expect(
          controller.entries.whereType<ActionEntry>().single.status,
          ActionEntryStatus.succeeded,
        );

        relay.onAllowances = () async => http.Response('', 404);
        pending.complete(http.Response('', 404));
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.byType(UsageRing), findsNothing);
      },
    );

    testWidgets('the old number stays while a newer read runs', (tester) async {
      final relay = FakeRelay()..usage = usageFor(38);
      final controller = await pumpUsageChat(tester, relay: relay);
      await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
      expect(ring(tester).usage.usedPercent, 38);

      final pending = Completer<http.Response>();
      relay.onAllowances = () => pending.future;
      await sendAndWait(tester, controller, 'Hello');
      await waitFor(tester, () => relay.allowanceReads == 2, 'turn read');
      expect(ring(tester).usage.usedPercent, 38);

      pending.complete(allowanceResponse(usageFor(62)));
      await waitFor(
        tester,
        () =>
            find.byType(UsageRing).evaluate().isNotEmpty &&
            ring(tester).usage.usedPercent == 62,
        'new number',
      );
    });

    testWidgets('a turn ending during a read discards it and reads once more', (
      tester,
    ) async {
      final relay = FakeRelay()..usage = usageFor(38);
      final controller = await pumpUsageChat(tester, relay: relay);
      await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');

      final pending = Completer<http.Response>();
      var calls = 0;
      relay.onAllowances = () {
        calls++;
        if (calls == 1) return pending.future;
        return Future.value(allowanceResponse(usageFor(60)));
      };

      await sendAndWait(tester, controller, 'One');
      await waitFor(tester, () => relay.allowanceReads == 2, 'first read');
      await sendAndWait(tester, controller, 'Two');
      await tester.pump(const Duration(milliseconds: 20));
      expect(relay.allowanceReads, 2);
      expect(ring(tester).usage.usedPercent, 38);

      pending.complete(allowanceResponse(usageFor(70)));
      await waitFor(tester, () => relay.allowanceReads == 3, 'one more read');
      await waitFor(
        tester,
        () => ring(tester).usage.usedPercent == 60,
        'newest answer',
      );
      expect(relay.allowanceReads, 3);
    });

    testWidgets('passing resetsAt clears the number and reads once', (
      tester,
    ) async {
      final relay = FakeRelay()
        ..usage = usageFor(38, until: const Duration(seconds: 30));
      await pumpUsageChat(tester, relay: relay);
      await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
      expect(find.byType(UsageRing), findsOneWidget);

      final pending = Completer<http.Response>();
      relay.onAllowances = () => pending.future;
      now = now.add(const Duration(seconds: 30));
      await tester.pump(const Duration(seconds: 30));
      await waitFor(tester, () => relay.allowanceReads == 2, 'renewal read');
      expect(find.byType(UsageRing), findsNothing);

      pending.complete(allowanceResponse(usageFor(20)));
      await waitFor(
        tester,
        () => find.byType(UsageRing).evaluate().isNotEmpty,
        'new number after renewal',
      );
      expect(ring(tester).usage.usedPercent, 20);
      expect(relay.allowanceReads, 2);
    });

    testWidgets('an answer already past does not loop', (tester) async {
      final relay = FakeRelay()
        ..usage = {
          'used_percent': 38,
          'resets_at': now.toUtc().toIso8601String(),
        };
      await pumpUsageChat(tester, relay: relay);
      await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
      expect(find.byType(UsageRing), findsNothing);
      await tester.pump(const Duration(minutes: 5));
      await tester.pump();
      expect(relay.allowanceReads, 1);
      expect(find.byType(UsageRing), findsNothing);
    });

    testWidgets('a number that goes up is shown', (tester) async {
      final relay = FakeRelay()..usage = usageFor(70);
      final controller = await pumpUsageChat(tester, relay: relay);
      await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
      expect(ringPainter(tester).shareLeft, 30);

      relay.usage = usageFor(20);
      await sendAndWait(tester, controller, 'Hello');
      await waitFor(tester, () => relay.allowanceReads == 2, 'turn read');
      expect(ring(tester).usage.usedPercent, 20);
      expect(ringPainter(tester).shareLeft, 80);
    });

    testWidgets('direct mode shows nothing', (tester) async {
      final fixture = ChatFixture(
        responses: [
          ScriptedStreamResponse(
            response: const ModelResponse(content: 'Hi', finishReason: 'stop'),
          ),
        ],
      );
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      });
      await pumpChat(
        tester,
        controller: controller,
        usageIndicator: UsageIndicator.always,
      );
      await tester.pump();
      await sendAndWait(tester, controller, 'Hello');
      expect(find.byType(UsageRing), findsNothing);
      expect(await fixture.conversation.readUsage(), isNull);
    });

    testWidgets(
      'a new chat or forget drops the number and ignores a late answer',
      (tester) async {
        final relay = FakeRelay()..usage = usageFor(38);
        final controller = await pumpUsageChat(tester, relay: relay);
        await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
        expect(find.byType(UsageRing), findsOneWidget);

        final pending = Completer<http.Response>();
        relay.onAllowances = () => pending.future;
        await sendAndWait(tester, controller, 'Hello');
        await waitFor(tester, () => relay.allowanceReads == 2, 'turn read');
        await controller.startNewChat();
        await tester.pump();
        expect(find.byType(UsageRing), findsNothing);
        expect(relay.allowanceReads, 2);

        final later = Completer<http.Response>();
        relay.onAllowances = () => later.future;
        pending.complete(allowanceResponse(usageFor(90)));
        await waitFor(tester, () => relay.allowanceReads == 3, 'one more read');
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.byType(UsageRing), findsNothing);
        expect(relay.allowanceReads, 3);

        later.complete(allowanceResponse(usageFor(55)));
        await waitFor(
          tester,
          () =>
              find.byType(UsageRing).evaluate().isNotEmpty &&
              ring(tester).usage.usedPercent == 55,
          'ring from the later read',
        );
        expect(relay.allowanceReads, 3);

        final forgetRelay = FakeRelay()..usage = usageFor(38);
        final forgetController = await pumpUsageChat(
          tester,
          relay: forgetRelay,
        );
        await waitFor(
          tester,
          () => forgetRelay.allowanceReads == 1,
          'shown read',
        );
        expect(find.byType(UsageRing), findsOneWidget);
        await forgetController.forgetConversation();
        await tester.pump();
        expect(find.byType(UsageRing), findsNothing);
        expect(forgetRelay.allowanceReads, 1);
      },
    );

    testWidgets('a run started before sign-out triggers no read after it', (
      tester,
    ) async {
      final hold = Completer<http.Response>();
      final relay = FakeRelay(chat: [() => hold.future])..usage = usageFor(38);
      final controller = AgentChatController(
        conversation: relayConversation(relay),
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      });
      await pumpChat(
        tester,
        controller: controller,
        usageIndicator: UsageIndicator.always,
      );
      await tester.pump();
      await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
      expect(find.byType(UsageRing), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'Hello');
      await tester.pump();
      await tester.tap(find.bySemanticsLabel(strings.sendLabel));
      await tester.pump();
      await waitFor(
        tester,
        () => controller.phase == ChatPhase.thinking,
        'thinking',
      );
      await controller.forgetConversation();
      await tester.pump();
      expect(find.byType(UsageRing), findsNothing);
      expect(relay.allowanceReads, 1);

      hold.complete(relayText('Done.'));
      await waitFor(
        tester,
        () => controller.phase == ChatPhase.idle,
        'turn ends after drop',
      );
      expect(relay.allowanceReads, 1);
      expect(find.byType(UsageRing), findsNothing);
    });

    testWidgets('shown while a saved chat loads gives one read after loading', (
      tester,
    ) async {
      final relay = FakeRelay()..usage = usageFor(38);
      final store = FakeConversationStore();
      final gate = Completer<void>();
      store.loadGate = gate;
      final controller = AgentChatController(
        conversation: relayConversation(relay),
        persistence: ChatPersistence(
          store: store,
          key: 'u1',
          mode: ConversationRestore.show,
        ),
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      });
      await pumpChat(
        tester,
        controller: controller,
        usageIndicator: UsageIndicator.always,
      );
      await tester.pump();
      expect(relay.allowanceReads, 0);
      expect(find.byType(UsageRing), findsNothing);

      gate.complete();
      await waitFor(tester, () => relay.allowanceReads == 1, 'read after load');
      await waitFor(
        tester,
        () => find.byType(UsageRing).evaluate().isNotEmpty,
        'ring after load',
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(relay.allowanceReads, 1);
      expect(ring(tester).usage.usedPercent, 38);
    });

    testWidgets('disposing the view leaves no pending timer', (tester) async {
      final relay = FakeRelay()..usage = usageFor(38);
      final controller = await pumpUsageChat(tester, relay: relay);
      await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
      expect(find.byType(UsageRing), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(controller.isDisposed, isFalse);
      expect(find.byType(UsageRing), findsNothing);
    });

    testWidgets('controller calls after dispose throw nothing', (tester) async {
      final controller = AgentChatController(
        conversation: relayConversation(FakeRelay()),
      );
      controller.dispose();
      await controller.forgetConversation();
      await controller.startNewChat();
      expect(tester.takeException(), isNull);
    });

    testWidgets('a new chat whose history clear ends after dispose is quiet', (
      tester,
    ) async {
      final relay = FakeRelay()..usage = usageFor(38);
      final store = FakeConversationStore();
      final controller = AgentChatController(
        conversation: relayConversation(relay),
        persistence: ChatPersistence(
          store: store,
          key: 'u1',
          mode: ConversationRestore.resume,
        ),
      );
      await tester.pump();
      final newChat = controller.startNewChat();
      controller.dispose();
      await newChat;
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });

  group('new chat', () {
    testWidgets('new chat drops the ring and reads once when ready', (
      tester,
    ) async {
      final relay = FakeRelay()..usage = usageFor(38);
      final controller = await pumpUsageChat(tester, relay: relay);
      await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
      expect(ring(tester).usage.usedPercent, 38);

      final pending = Completer<http.Response>();
      relay.onAllowances = () => pending.future;
      await controller.startNewChat();
      await tester.pump();
      expect(find.byType(UsageRing), findsNothing);
      await waitFor(tester, () => relay.allowanceReads == 2, 'new chat read');
      expect(find.byType(UsageRing), findsNothing);
      expect(relay.allowanceReads, 2);

      pending.complete(allowanceResponse(usageFor(62)));
      await waitFor(
        tester,
        () =>
            find.byType(UsageRing).evaluate().isNotEmpty &&
            ring(tester).usage.usedPercent == 62,
        'ring returns with the new number',
      );
      expect(relay.allowanceReads, 2);
    });

    testWidgets(
      'nearLimit after a new chat shows the ring at 20% left and hides it at 60% left',
      (tester) async {
        for (final usedPercent in [80, 40]) {
          final relay = FakeRelay()..usage = usageFor(90);
          final controller = await pumpUsageChat(
            tester,
            relay: relay,
            usageIndicator: const UsageIndicator.nearLimit(),
          );
          await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
          expect(find.byType(UsageRing), findsOneWidget);

          relay.usage = usageFor(usedPercent);
          await controller.startNewChat();
          await waitFor(
            tester,
            () => relay.allowanceReads == 2,
            'new chat read',
          );
          await tester.pump(const Duration(milliseconds: 50));
          if (usedPercent == 80) {
            await waitFor(
              tester,
              () => find.byType(UsageRing).evaluate().isNotEmpty,
              'ring shown at 20% left',
            );
            expect(ring(tester).usage.usedPercent, 80);
          } else {
            expect(find.byType(UsageRing), findsNothing);
          }
          expect(relay.allowanceReads, 2);
        }
      },
    );

    testWidgets('a new chat reads even when no ring was shown', (tester) async {
      final noUsageRelay = FakeRelay();
      final noUsageController = await pumpUsageChat(
        tester,
        relay: noUsageRelay,
      );
      await waitFor(
        tester,
        () => noUsageRelay.allowanceReads == 1,
        'shown read',
      );
      expect(find.byType(UsageRing), findsNothing);
      noUsageRelay.usage = usageFor(38);
      await noUsageController.startNewChat();
      await waitFor(
        tester,
        () => noUsageRelay.allowanceReads == 2,
        'new chat read after no usage',
      );
      await waitFor(
        tester,
        () => find.byType(UsageRing).evaluate().isNotEmpty,
        'ring after no usage',
      );
      expect(ring(tester).usage.usedPercent, 38);

      final aboveRelay = FakeRelay()..usage = usageFor(40);
      final aboveController = await pumpUsageChat(
        tester,
        relay: aboveRelay,
        usageIndicator: const UsageIndicator.nearLimit(),
      );
      await waitFor(tester, () => aboveRelay.allowanceReads == 1, 'shown read');
      expect(find.byType(UsageRing), findsNothing);
      aboveRelay.usage = usageFor(80);
      await aboveController.startNewChat();
      await waitFor(
        tester,
        () => aboveRelay.allowanceReads == 2,
        'new chat read above threshold',
      );
      await waitFor(
        tester,
        () => find.byType(UsageRing).evaluate().isNotEmpty,
        'ring after above threshold',
      );
      expect(ring(tester).usage.usedPercent, 80);
    });

    testWidgets(
      'a message sent while the new chat read is held is not delayed',
      (tester) async {
        final relay = FakeRelay(chat: [relayText('Done.')])
          ..usage = usageFor(38);
        final controller = await pumpUsageChat(tester, relay: relay);
        await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');

        final pending = Completer<http.Response>();
        var reads = 0;
        relay.onAllowances = () {
          reads++;
          if (reads == 1) return pending.future;
          return Future.value(allowanceResponse(usageFor(60)));
        };
        await controller.startNewChat();
        await waitFor(tester, () => relay.allowanceReads == 2, 'new chat read');

        await sendAndWait(tester, controller, 'Hello');
        expect(relay.chatRequests, hasLength(1));
        expect(
          controller.entries.whereType<AssistantMessageEntry>().single.text,
          'Done.',
        );
        expect(relay.allowanceReads, 2);
        expect(find.byType(UsageRing), findsNothing);

        pending.complete(allowanceResponse(usageFor(70)));
        await waitFor(tester, () => relay.allowanceReads == 3, 'one more read');
        await waitFor(
          tester,
          () =>
              find.byType(UsageRing).evaluate().isNotEmpty &&
              ring(tester).usage.usedPercent == 60,
          'ring from the newest read',
        );
        expect(relay.allowanceReads, 3);
      },
    );

    testWidgets(
      'an unusable new chat answer shows no ring and does not repeat',
      (tester) async {
        final noUsageRelay = FakeRelay()..usage = usageFor(38);
        final noUsageController = await pumpUsageChat(
          tester,
          relay: noUsageRelay,
        );
        await waitFor(
          tester,
          () => noUsageRelay.allowanceReads == 1,
          'shown read',
        );
        expect(find.byType(UsageRing), findsOneWidget);
        noUsageRelay.usage = null;
        await noUsageController.startNewChat();
        await waitFor(
          tester,
          () => noUsageRelay.allowanceReads == 2,
          'new chat read',
        );
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.byType(UsageRing), findsNothing);
        expect(noUsageRelay.allowanceReads, 2);
        expect(tester.takeException(), isNull);

        final errorRelay = FakeRelay()..usage = usageFor(38);
        final errorController = await pumpUsageChat(tester, relay: errorRelay);
        await waitFor(
          tester,
          () => errorRelay.allowanceReads == 1,
          'shown read',
        );
        expect(find.byType(UsageRing), findsOneWidget);
        errorRelay.onAllowances = () async => http.Response('{}', 500);
        await errorController.startNewChat();
        await waitFor(
          tester,
          () => errorRelay.allowanceReads == 2,
          'new chat read',
        );
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.byType(UsageRing), findsNothing);
        expect(errorRelay.allowanceReads, 2);
        expect(tester.takeException(), isNull);

        final notFoundRelay = FakeRelay(chat: [relayText('Done.')])
          ..usage = usageFor(38);
        final notFoundController = await pumpUsageChat(
          tester,
          relay: notFoundRelay,
        );
        await waitFor(
          tester,
          () => notFoundRelay.allowanceReads == 1,
          'shown read',
        );
        expect(find.byType(UsageRing), findsOneWidget);
        notFoundRelay.onAllowances = () async => http.Response('', 404);
        await notFoundController.startNewChat();
        await waitFor(
          tester,
          () => notFoundRelay.allowanceReads == 2,
          'new chat read',
        );
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.byType(UsageRing), findsNothing);
        expect(notFoundRelay.allowanceReads, 2);
        expect(tester.takeException(), isNull);

        await sendAndWait(tester, notFoundController, 'Hello');
        await tester.pump(const Duration(milliseconds: 50));
        expect(notFoundRelay.allowanceReads, 2);
        expect(find.byType(UsageRing), findsNothing);

        await notFoundController.startNewChat();
        await waitFor(
          tester,
          () => notFoundRelay.allowanceReads == 3,
          'next new chat read',
        );
        await tester.pump(const Duration(milliseconds: 50));
        expect(notFoundRelay.allowanceReads, 3);
        expect(find.byType(UsageRing), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('a new chat in direct mode shows no ring and throws nothing', (
      tester,
    ) async {
      final fixture = ChatFixture(
        responses: [
          ScriptedStreamResponse(
            response: const ModelResponse(content: 'Hi', finishReason: 'stop'),
          ),
        ],
      );
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      });
      await pumpChat(
        tester,
        controller: controller,
        usageIndicator: UsageIndicator.always,
      );
      await tester.pump();
      await controller.startNewChat();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(UsageRing), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'a new chat during a held reply reads once when the run unwinds',
      (tester) async {
        final started = Completer<void>();
        final release = Completer<void>();
        final relay = FakeRelay(chat: [relayCall('call_1', 'slow')])
          ..usage = usageFor(38);
        final conversation = relayConversation(
          relay,
          tools: [
            AgentTool(
              name: 'slow',
              description: 'Runs slow.',
              params: const [],
              risk: Risk.read,
              handler: (args, _) async {
                if (!started.isCompleted) started.complete();
                await release.future;
                return {'ok': true};
              },
            ),
          ],
        );
        final controller = await pumpUsageChat(
          tester,
          relay: relay,
          conversation: conversation,
        );
        await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
        expect(find.byType(UsageRing), findsOneWidget);

        await tester.enterText(find.byType(TextField), 'Hello');
        await tester.pump();
        await tester.tap(find.bySemanticsLabel(strings.sendLabel));
        await tester.pump();
        await waitFor(tester, () => started.isCompleted, 'action running');
        expect(controller.phase, ChatPhase.runningAction);

        relay.usage = usageFor(55);
        unawaited(controller.startNewChat());
        await tester.pump(const Duration(milliseconds: 50));
        expect(relay.allowanceReads, 1);
        expect(find.byType(UsageRing), findsNothing);

        release.complete();
        await waitFor(
          tester,
          () => relay.allowanceReads == 2,
          'one read after unwind',
        );
        await waitFor(
          tester,
          () =>
              find.byType(UsageRing).evaluate().isNotEmpty &&
              ring(tester).usage.usedPercent == 55,
          'ring after unwind',
        );
        await tester.pump(const Duration(milliseconds: 50));
        expect(relay.allowanceReads, 2);
      },
    );

    testWidgets('two new chats in a row read once and show the last answer', (
      tester,
    ) async {
      final relay = FakeRelay()..usage = usageFor(38);
      final controller = await pumpUsageChat(tester, relay: relay);
      await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
      expect(ring(tester).usage.usedPercent, 38);

      var open = 0;
      var maxOpen = 0;
      final pending = <Completer<http.Response>>[];
      relay.onAllowances = () {
        open++;
        if (open > maxOpen) maxOpen = open;
        final completer = Completer<http.Response>();
        pending.add(completer);
        return completer.future.whenComplete(() => open--);
      };

      unawaited(controller.startNewChat());
      unawaited(controller.startNewChat());
      await waitFor(
        tester,
        () => relay.allowanceReads == 2,
        'one read after two new chats',
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(relay.allowanceReads, 2);
      expect(maxOpen, lessThanOrEqualTo(1));
      expect(pending, hasLength(1));
      expect(find.byType(UsageRing), findsNothing);

      pending.single.complete(allowanceResponse(usageFor(55)));
      await waitFor(
        tester,
        () =>
            find.byType(UsageRing).evaluate().isNotEmpty &&
            ring(tester).usage.usedPercent == 55,
        'ring shows the last answer',
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(relay.allowanceReads, 2);
      expect(maxOpen, lessThanOrEqualTo(1));
    });

    testWidgets(
      'two new chats with a read held ignore it and read once after',
      (tester) async {
        final relay = FakeRelay()..usage = usageFor(38);
        final controller = await pumpUsageChat(tester, relay: relay);
        await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');

        final held = Completer<http.Response>();
        final later = Completer<http.Response>();
        var calls = 0;
        var open = 0;
        var maxOpen = 0;
        relay.onAllowances = () {
          calls++;
          open++;
          if (open > maxOpen) maxOpen = open;
          if (calls == 1) {
            return held.future.whenComplete(() => open--);
          }
          return later.future.whenComplete(() => open--);
        };

        await sendAndWait(tester, controller, 'Hello');
        await waitFor(
          tester,
          () => relay.allowanceReads == 2,
          'turn read held',
        );
        expect(open, 1);

        unawaited(controller.startNewChat());
        unawaited(controller.startNewChat());
        await tester.pump(const Duration(milliseconds: 50));
        expect(relay.allowanceReads, 2);
        expect(find.byType(UsageRing), findsNothing);

        held.complete(allowanceResponse(usageFor(90)));
        await waitFor(
          tester,
          () => relay.allowanceReads == 3,
          'one read after the held one',
        );
        await tester.pump(const Duration(milliseconds: 50));
        expect(relay.allowanceReads, 3);
        expect(find.byType(UsageRing), findsNothing);
        expect(maxOpen, lessThanOrEqualTo(1));

        later.complete(allowanceResponse(usageFor(60)));
        await waitFor(
          tester,
          () =>
              find.byType(UsageRing).evaluate().isNotEmpty &&
              ring(tester).usage.usedPercent == 60,
          'ring shows the later read',
        );
        expect(relay.allowanceReads, 3);
        expect(maxOpen, lessThanOrEqualTo(1));
      },
    );

    testWidgets(
      'a new chat while a saved chat loads reads once after loading',
      (tester) async {
        for (final mode in [
          ConversationRestore.show,
          ConversationRestore.resume,
        ]) {
          final relay = FakeRelay()..usage = usageFor(38);
          final store = FakeConversationStore();
          final gate = Completer<void>();
          store.loadGate = gate;
          final controller = AgentChatController(
            conversation: relayConversation(relay),
            persistence: ChatPersistence(store: store, key: 'u1', mode: mode),
          );
          addTearDown(() async {
            await tester.pumpWidget(const SizedBox());
            controller.dispose();
          });
          await pumpChat(
            tester,
            controller: controller,
            usageIndicator: UsageIndicator.always,
          );
          await tester.pump();
          expect(relay.allowanceReads, 0);
          expect(find.byType(UsageRing), findsNothing);

          unawaited(controller.startNewChat());
          await tester.pump(const Duration(milliseconds: 50));
          expect(relay.allowanceReads, 0);
          expect(find.byType(UsageRing), findsNothing);

          gate.complete();
          await waitFor(
            tester,
            () => relay.allowanceReads == 1,
            'one read after loading',
          );
          await waitFor(
            tester,
            () =>
                find.byType(UsageRing).evaluate().isNotEmpty &&
                ring(tester).usage.usedPercent == 38,
            'ring after loading',
          );
          await tester.pump(const Duration(milliseconds: 50));
          expect(relay.allowanceReads, 1);
          expect(ring(tester).usage.usedPercent, 38);
          await tester.pumpWidget(const SizedBox());
        }
      },
    );

    testWidgets(
      'a view opened or shown during a new chat reads once when it is ready',
      (tester) async {
        Future<void> run({required bool startHidden}) async {
          final started = Completer<void>();
          final release = Completer<void>();
          final relay = FakeRelay(chat: [relayCall('call_1', 'slow')])
            ..usage = usageFor(38);
          final conversation = relayConversation(
            relay,
            tools: [
              AgentTool(
                name: 'slow',
                description: 'Runs slow.',
                params: const [],
                risk: Risk.read,
                handler: (args, _) async {
                  if (!started.isCompleted) started.complete();
                  await release.future;
                  return {'ok': true};
                },
              ),
            ],
          );
          final controller = AgentChatController(conversation: conversation);
          addTearDown(() async {
            await tester.pumpWidget(const SizedBox());
            controller.dispose();
          });
          unawaited(controller.send('Go'));
          await waitFor(tester, () => started.isCompleted, 'action running');

          unawaited(controller.startNewChat());
          await tester.pump(const Duration(milliseconds: 20));

          if (startHidden) {
            await pumpChat(
              tester,
              controller: controller,
              usageIndicator: UsageIndicator.hidden,
            );
            await tester.pump();
            expect(relay.allowanceReads, 0);
            await pumpChat(
              tester,
              controller: controller,
              usageIndicator: UsageIndicator.always,
            );
          } else {
            await pumpChat(
              tester,
              controller: controller,
              usageIndicator: UsageIndicator.always,
            );
          }
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          expect(relay.allowanceReads, 0);

          release.complete();
          await waitFor(
            tester,
            () => relay.allowanceReads == 1,
            'one read once ready',
          );
          await waitFor(
            tester,
            () =>
                find.byType(UsageRing).evaluate().isNotEmpty &&
                ring(tester).usage.usedPercent == 38,
            'ring once ready',
          );
          await tester.pump(const Duration(milliseconds: 50));
          expect(relay.allowanceReads, 1);
        }

        await run(startHidden: false);
        await tester.pumpWidget(const SizedBox());
        await run(startHidden: true);
      },
    );

    testWidgets('forgetConversation alone makes no read and leaves no ring', (
      tester,
    ) async {
      final relay = FakeRelay()..usage = usageFor(38);
      final controller = await pumpUsageChat(tester, relay: relay);
      await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
      expect(find.byType(UsageRing), findsOneWidget);

      await controller.forgetConversation();
      await settleWithoutRead(tester);
      expect(relay.allowanceReads, 1);
      expect(find.byType(UsageRing), findsNothing);
    });

    testWidgets('sign-out before the new chat is ready makes no read', (
      tester,
    ) async {
      final started = Completer<void>();
      final release = Completer<void>();
      final relay = FakeRelay(chat: [relayCall('call_1', 'slow')])
        ..usage = usageFor(38);
      final controller = await pumpUsageChat(
        tester,
        relay: relay,
        conversation: relayConversation(
          relay,
          tools: [slowTool(started, release)],
        ),
      );
      await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
      expect(find.byType(UsageRing), findsOneWidget);

      unawaited(controller.send('Hello'));
      await waitFor(tester, () => started.isCompleted, 'action running');
      expect(controller.phase, ChatPhase.runningAction);

      var ready = false;
      final newChat = controller.startNewChat();
      unawaited(newChat.then((_) => ready = true));
      await tester.pump(const Duration(milliseconds: 20));
      expect(relay.allowanceReads, 1);
      await controller.forgetConversation();
      await tester.pump();

      release.complete();
      await waitFor(tester, () => ready, 'new chat ready');
      await settleWithoutRead(tester);
      expect(relay.allowanceReads, 1);
      expect(find.byType(UsageRing), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'forgetConversation while the sign-in check is held makes no read',
      (tester) async {
        final relay = FakeRelay()..usage = usageFor(38);
        final checkStarted = Completer<void>();
        final checkAnswer = Completer<bool>();
        var holdCheck = false;
        final conversation = conversationWithAuth(relay, () {
          if (holdCheck) {
            if (!checkStarted.isCompleted) checkStarted.complete();
            return checkAnswer.future;
          }
          return true;
        });
        final controller = await pumpUsageChat(
          tester,
          relay: relay,
          conversation: conversation,
        );
        await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
        expect(find.byType(UsageRing), findsOneWidget);

        holdCheck = true;
        await controller.startNewChat();
        await waitFor(tester, () => checkStarted.isCompleted, 'sign-in check');
        await controller.forgetConversation();
        await tester.pump();
        checkAnswer.complete(true);
        await settleWithoutRead(tester);
        expect(relay.allowanceReads, 1);
        expect(find.byType(UsageRing), findsNothing);
      },
    );

    testWidgets(
      'forgetConversation while the new chat read is held ignores it',
      (tester) async {
        final relay = FakeRelay()..usage = usageFor(38);
        final controller = await pumpUsageChat(tester, relay: relay);
        await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');

        final pending = Completer<http.Response>();
        relay.onAllowances = () => pending.future;
        await controller.startNewChat();
        await waitFor(
          tester,
          () => relay.allowanceReads == 2,
          'new chat read held',
        );
        await controller.forgetConversation();
        await tester.pump();
        pending.complete(allowanceResponse(usageFor(62)));
        await settleWithoutRead(tester);
        expect(relay.allowanceReads, 2);
        expect(find.byType(UsageRing), findsNothing);
      },
    );

    testWidgets('a new chat makes no read when the sign-in check is false', (
      tester,
    ) async {
      final relay = FakeRelay()..usage = usageFor(38);
      var signedIn = true;
      final conversation = conversationWithAuth(relay, () => signedIn);
      final controller = await pumpUsageChat(
        tester,
        relay: relay,
        conversation: conversation,
      );
      await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
      expect(find.byType(UsageRing), findsOneWidget);

      signedIn = false;
      await controller.startNewChat();
      await settleWithoutRead(tester);
      expect(relay.allowanceReads, 1);
      expect(find.byType(UsageRing), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'a new chat makes no read when the sign-in check turns false before it is ready',
      (tester) async {
        final started = Completer<void>();
        final release = Completer<void>();
        final relay = FakeRelay(chat: [relayCall('call_1', 'slow')])
          ..usage = usageFor(38);
        var signedIn = true;
        final conversation = conversationWithAuth(
          relay,
          () => signedIn,
          tools: [slowTool(started, release)],
        );
        final controller = await pumpUsageChat(
          tester,
          relay: relay,
          conversation: conversation,
        );
        await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
        expect(find.byType(UsageRing), findsOneWidget);

        unawaited(controller.send('Hello'));
        await waitFor(tester, () => started.isCompleted, 'action running');
        var ready = false;
        final newChat = controller.startNewChat();
        unawaited(newChat.then((_) => ready = true));
        await tester.pump(const Duration(milliseconds: 20));
        signedIn = false;
        release.complete();
        await waitFor(tester, () => ready, 'new chat ready');
        await settleWithoutRead(tester);
        expect(relay.allowanceReads, 1);
        expect(find.byType(UsageRing), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('a new chat makes no read when the sign-in check throws', (
      tester,
    ) async {
      final relay = FakeRelay()..usage = usageFor(38);
      var shouldThrow = false;
      final conversation = conversationWithAuth(relay, () {
        if (shouldThrow) throw StateError('sign-in check failed');
        return true;
      });
      final controller = await pumpUsageChat(
        tester,
        relay: relay,
        conversation: conversation,
      );
      await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
      expect(find.byType(UsageRing), findsOneWidget);

      shouldThrow = true;
      await controller.startNewChat();
      await settleWithoutRead(tester);
      expect(relay.allowanceReads, 1);
      expect(find.byType(UsageRing), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'a new chat makes no read in the signed-out phase even when the sign-in check says true',
      (tester) async {
        final relay = FakeRelay()..usage = usageFor(38);
        var signedIn = false;
        final conversation = conversationWithAuth(relay, () => signedIn);
        final controller = await pumpUsageChat(
          tester,
          relay: relay,
          conversation: conversation,
        );
        await waitFor(
          tester,
          () => controller.phase == ChatPhase.signedOut,
          'signed-out phase',
        );
        await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');

        signedIn = true;
        await controller.startNewChat();
        await settleWithoutRead(tester);
        expect(relay.allowanceReads, 1);
        expect(find.byType(UsageRing), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'a new chat after forgetConversation with a signed-in user reads once and shows the ring',
      (tester) async {
        final relay = FakeRelay()..usage = usageFor(38);
        final controller = await pumpUsageChat(tester, relay: relay);
        await waitFor(tester, () => relay.allowanceReads == 1, 'shown read');
        expect(ring(tester).usage.usedPercent, 38);

        await controller.forgetConversation();
        await tester.pump();
        expect(relay.allowanceReads, 1);
        expect(find.byType(UsageRing), findsNothing);

        relay.usage = usageFor(55);
        await controller.startNewChat();
        await waitFor(
          tester,
          () => relay.allowanceReads == 2,
          'one read for the new chat',
        );
        await waitFor(
          tester,
          () =>
              find.byType(UsageRing).evaluate().isNotEmpty &&
              ring(tester).usage.usedPercent == 55,
          'ring returns with the new number',
        );
        await tester.pump(const Duration(milliseconds: 50));
        expect(relay.allowanceReads, 2);
      },
    );

    testWidgets(
      'a new chat with the ring hidden or the view closed sends no request',
      (tester) async {
        final hiddenRelay = FakeRelay()..usage = usageFor(38);
        final hiddenController = await pumpUsageChat(
          tester,
          relay: hiddenRelay,
          usageIndicator: UsageIndicator.hidden,
        );
        await tester.pump();
        await hiddenController.startNewChat();
        await settleWithoutRead(tester);
        expect(hiddenRelay.allowanceReads, 0);
        expect(find.byType(UsageRing), findsNothing);
        await tester.pumpWidget(const SizedBox());

        final closedRelay = FakeRelay()..usage = usageFor(38);
        final closedController = await pumpUsageChat(
          tester,
          relay: closedRelay,
        );
        await waitFor(
          tester,
          () => closedRelay.allowanceReads == 1,
          'shown read',
        );
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        await closedController.startNewChat();
        await settleWithoutRead(tester);
        expect(closedRelay.allowanceReads, 1);
        expect(find.byType(UsageRing), findsNothing);
        await tester.pumpWidget(const SizedBox());

        final started = Completer<void>();
        final release = Completer<void>();
        final pendingRelay = FakeRelay(chat: [relayCall('call_1', 'slow')])
          ..usage = usageFor(38);
        final pendingController = await pumpUsageChat(
          tester,
          relay: pendingRelay,
          conversation: relayConversation(
            pendingRelay,
            tools: [slowTool(started, release)],
          ),
        );
        await waitFor(
          tester,
          () => pendingRelay.allowanceReads == 1,
          'shown read',
        );
        unawaited(pendingController.send('Hello'));
        await waitFor(tester, () => started.isCompleted, 'action running');
        var ready = false;
        final newChat = pendingController.startNewChat();
        unawaited(newChat.then((_) => ready = true));
        await tester.pump(const Duration(milliseconds: 20));
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        release.complete();
        await waitFor(tester, () => ready, 'new chat ready');
        await settleWithoutRead(tester);
        expect(pendingRelay.allowanceReads, 1);
        expect(find.byType(UsageRing), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'a new chat with relay switches adds one ring read only when shown',
      (tester) async {
        final deltas = <UsageIndicator, ({int whileHeld, int afterHeld})>{};
        for (final indicator in [
          UsageIndicator.hidden,
          UsageIndicator.always,
        ]) {
          final relay = FakeRelay(chat: [relayText('Done.')])
            ..usage = usageFor(38);
          final checkStarted = Completer<void>();
          final checkAnswer = Completer<bool>();
          var holdCheck = false;
          final conversation = conversationWithAuth(relay, () {
            if (holdCheck) {
              if (!checkStarted.isCompleted) checkStarted.complete();
              return checkAnswer.future;
            }
            return true;
          }, relaySwitchesActions: true);
          final controller = AgentChatController(conversation: conversation);
          addTearDown(() async {
            await tester.pumpWidget(const SizedBox());
            controller.dispose();
          });
          await pumpChat(
            tester,
            controller: controller,
            usageIndicator: indicator,
            quickReplies: const [lookupReply],
          );
          await tester.pump();
          await waitFor(
            tester,
            () =>
                relay.allowanceReads >=
                (indicator == UsageIndicator.hidden ? 1 : 2),
            'shown requests',
          );
          await sendAndWait(tester, controller, 'Hello');
          if (indicator == UsageIndicator.always) {
            await waitFor(tester, () => relay.allowanceReads >= 3, 'turn read');
          }
          await settleWithoutRead(tester);
          expect(
            relay.allowanceReads,
            indicator == UsageIndicator.hidden ? 1 : 3,
          );
          final before = relay.allowanceReads;

          holdCheck = true;
          await controller.startNewChat();
          await waitFor(
            tester,
            () => relay.allowanceReads >= before + 1,
            'list read after new chat',
          );
          if (indicator == UsageIndicator.always) {
            await waitFor(
              tester,
              () => checkStarted.isCompleted,
              'sign-in check held',
            );
          }
          await settleWithoutRead(tester);
          final whileHeld = relay.allowanceReads - before;

          checkAnswer.complete(true);
          await settleWithoutRead(tester);
          final afterHeld = relay.allowanceReads - before;
          deltas[indicator] = (whileHeld: whileHeld, afterHeld: afterHeld);
          await tester.pumpWidget(const SizedBox());
        }
        final hidden = deltas[UsageIndicator.hidden]!;
        final always = deltas[UsageIndicator.always]!;
        expect(always.whileHeld, hidden.whileHeld);
        expect(always.afterHeld, hidden.afterHeld + 1);
      },
    );
  });

  group('US5 host readUsage', () {
    testWidgets('reads the relay values with the indicator hidden', (
      tester,
    ) async {
      final relay = FakeRelay()..usage = usageFor(38);
      final conversation = relayConversation(relay);
      final controller = await pumpUsageChat(
        tester,
        relay: relay,
        conversation: conversation,
        usageIndicator: UsageIndicator.hidden,
      );
      expect(find.byType(UsageRing), findsNothing);
      expect(relay.allowanceReads, 0);

      final usage = await conversation.readUsage();
      expect(usage?.usedPercent, 38);
      expect(usage?.resetsAt, now.add(const Duration(hours: 1)));
      expect(relay.allowanceReads, 1);
      await tester.pump();
      expect(find.byType(UsageRing), findsNothing);
      expect(controller.phase, ChatPhase.idle);

      relay.onAllowances = () async => http.Response('{}', 500);
      final failed = await conversation.readUsage();
      expect(failed, isNull);
      expect(relay.allowanceReads, 2);
      expect(tester.takeException(), isNull);
    });
  });
}
