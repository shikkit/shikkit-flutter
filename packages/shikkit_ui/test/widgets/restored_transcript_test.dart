import 'dart:ui' show SemanticsFlag;

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
// Restore seams are hidden from the package export on purpose.
// ignore: implementation_imports
import 'package:shikkit_ui/src/controller/agent_chat_controller.dart'
    as controller_src;
// Grouping helpers and the past row are internal to the view layer.
// ignore: implementation_imports
import 'package:shikkit_ui/src/view/message_list.dart' as message_list;
// ignore: implementation_imports
import 'package:shikkit_ui/src/view/past_action_row.dart' show PastActionRow;
import 'package:flutter/cupertino.dart'
    show CupertinoLocalizations, DefaultCupertinoLocalizations;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/fake_conversation_store.dart';

/// The restored transcript (CR-0025): the "Earlier conversation" divider
/// above the oldest restored row, past action rows with label, time, glyph
/// and semantics, grouping broken between the earlier and current parts,
/// nothing announced, and the whole layout correct in RTL Arabic.
void main() {
  var now = DateTime.now();

  setUp(() {
    now = DateTime.now();
    controller_src.chatRestoreClock = () => now;
  });

  tearDown(() {
    controller_src.chatRestoreClock = DateTime.now;
  });

  String iso(DateTime time) => time.toUtc().toIso8601String();

  ShikKitStrings strings() => ShikKitStrings.en;

  List<Map<String, Object>> defaultRows(DateTime at) {
    return [
      {'kind': 'user', 'text': 'Where is my order?', 'at': iso(at)},
      {'kind': 'assistant', 'text': 'Let me check.', 'at': iso(at)},
      {
        'kind': 'action',
        'name': 'lookup_status',
        'label': 'WRONG STORED LABEL',
        'arguments': {'id': 'a'},
        'status': 'succeeded',
        'at': iso(at),
      },
      {
        'kind': 'action',
        'name': 'submit_request',
        'label': 'Submit request',
        'arguments': {'id': 'a', 'note': 'n'},
        'status': 'declined',
        'at': iso(at),
      },
      {'kind': 'user', 'text': 'Thanks', 'at': iso(at)},
    ];
  }

  StoredConversation record({DateTime? at, List<Map<String, Object>>? rows}) {
    final time = at ?? now;
    return StoredConversation(
      savedAt: time,
      lastActivityAt: time,
      rows: rows ?? defaultRows(time),
    );
  }

  /// Pumps a chat whose controller restores [stored] at `show`, and waits
  /// for the restored rows to be on screen.
  Future<AgentChatController> pumpRestored(
    WidgetTester tester, {
    required StoredConversation stored,
    ChatFixture? fixture,
    Map<String, ActionPresentation> actions = const {},
    Locale locale = const Locale('en'),
    TextDirection textDirection = TextDirection.ltr,
    ShikKitStrings? strings,
  }) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = FakeConversationStore(initial: {'u1': stored});
    final chat = fixture ?? ChatFixture();
    final controller = AgentChatController(
      conversation: chat.conversation,
      persistence: ChatPersistence(
        store: store,
        key: 'u1',
        mode: ConversationRestore.show,
      ),
    );
    chat.controller = controller;
    final nonEnglish = locale != const Locale('en');
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        supportedLocales: [locale],
        debugShowCheckedModeBanner: false,
        localizationsDelegates: nonEnglish
            ? const [
                _PermissiveMaterialDelegate(),
                _PermissiveCupertinoDelegate(),
                _PermissiveWidgetsDelegate(),
              ]
            : null,
        home: Builder(
          builder: (context) => Directionality(
            textDirection: textDirection,
            child: AgentChatView(
              controller: controller,
              actions: actions,
              strings: strings,
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 40 && controller.entries.isEmpty; i++) {
      await tester.pump();
    }
    expect(controller.entries, isNotEmpty);
    await tester.pump();
    return controller;
  }

  testWidgets(
    'divider sits above the oldest restored row with header semantics',
    (tester) async {
      final controller = await pumpRestored(tester, stored: record());

      expect(find.text('Earlier conversation'), findsOneWidget);
      final dividerTop = tester
          .getTopLeft(find.text('Earlier conversation'))
          .dy;
      final oldestRowTop = tester
          .getTopLeft(find.text('Where is my order?'))
          .dy;
      expect(dividerTop, lessThan(oldestRowTop));
      // The newest restored row sits below the divider too.
      final newestTop = tester.getTopLeft(find.text('Thanks')).dy;
      expect(newestTop, greaterThan(dividerTop));

      final semantics = tester
          .getSemantics(find.text('Earlier conversation'))
          .getSemanticsData();
      // The flag's index is its single set bit in the flags field. The
      // replacement (flagsCollection) does not exist at the 3.32 floor.
      // ignore: deprecated_member_use
      expect(semantics.flags & SemanticsFlag.isHeader.index, isNot(0));
      controller.dispose();
    },
  );

  testWidgets('the divider breaks bubble grouping across the boundary', (
    tester,
  ) async {
    final controller = await pumpRestored(
      tester,
      stored: record(
        rows: [
          {'kind': 'assistant', 'text': 'Earlier reply', 'at': iso(now)},
          {'kind': 'user', 'text': 'Earlier ask', 'at': iso(now)},
        ],
      ),
    );

    final restored = controller.entries.map((entry) => entry.id).toSet();
    final entries = controller.entries;
    // Same-sender bubbles one minute apart: they would group inside one
    // side of the boundary, and the boundary rule alone keeps the answer
    // stable here (both rows are restored).
    expect(
      message_list.continuesMessageGroup(entries, 1, restoredIds: restored),
      isFalse,
    );
    final gap = message_list.gapBelowMessage(
      AgentChatTheme.of(tester.element(find.byType(AgentChatView))),
      entries,
      1,
      restoredIds: restored,
    );
    expect(gap, greaterThan(0));
    controller.dispose();
  });

  test(
    'grouping breaks between restored and new rows only at the boundary',
    () {
      final restoredEntry = UserMessageEntry(
        id: 'r1',
        createdAt: now,
        text: 'earlier',
      );
      final newEntry = UserMessageEntry(id: 'n1', createdAt: now, text: 'new');
      final entries = [restoredEntry, newEntry];
      const restoredIds = {'r1'};

      // Same sender, same minute: grouped without restore knowledge, split
      // across the earlier-conversation boundary with it.
      expect(message_list.continuesMessageGroup(entries, 1), isTrue);
      expect(
        message_list.continuesMessageGroup(
          entries,
          1,
          restoredIds: restoredIds,
        ),
        isFalse,
      );
    },
  );

  testWidgets('restored actions render as separate past rows, not one chain', (
    tester,
  ) async {
    final controller = await pumpRestored(tester, stored: record());

    expect(find.byType(PastActionRow), findsNWidgets(2));
    // The reverse list builds bottom-up, so tree order is visual order
    // reversed: the lookup row renders above the submit row, and the two
    // cards do not share one chain surface.
    final lookup = find.byType(PastActionRow).last;
    final submit = find.byType(PastActionRow).first;
    expect(
      tester.getBottomRight(lookup).dy,
      lessThan(tester.getTopLeft(submit).dy),
    );
    controller.dispose();
  });

  testWidgets('a past row shows label, time and status semantics', (
    tester,
  ) async {
    final controller = await pumpRestored(tester, stored: record());

    final material = MaterialLocalizations.of(
      tester.element(find.byType(PastActionRow).first),
    );
    final expectedTime = material.formatTimeOfDay(
      TimeOfDay.fromDateTime(now.toLocal()),
    );
    // The stored label is never shown; the humanized name is.
    expect(find.text('Lookup status · $expectedTime'), findsOneWidget);
    expect(find.textContaining('WRONG STORED LABEL'), findsNothing);

    final semantics = tester
        .getSemantics(find.byType(PastActionRow).last)
        .getSemanticsData();
    expect(semantics.label, contains('Lookup status is done'));
    expect(semantics.label, contains(expectedTime));

    final declined = tester
        .getSemantics(find.byType(PastActionRow).first)
        .getSemanticsData();
    expect(declined.label, contains('Submit request was declined'));

    // Only the read row carries a Refresh control (CR-0028): the critical
    // submit_request row has none.
    expect(
      find.descendant(
        of: find.byType(PastActionRow).first,
        matching: find.byType(TextButton),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(PastActionRow).last,
        matching: find.byType(TextButton),
      ),
      findsOneWidget,
    );
    controller.dispose();
  });

  testWidgets('a presentation label replaces the humanized name', (
    tester,
  ) async {
    final controller = await pumpRestored(
      tester,
      stored: record(),
      actions: {
        'lookup_status': ActionPresentation(label: (_) => 'Order status'),
      },
    );
    expect(find.textContaining('Order status ·'), findsOneWidget);
    expect(find.textContaining('Lookup status ·'), findsNothing);
    controller.dispose();
  });

  testWidgets('a past row from another day adds the date to the time', (
    tester,
  ) async {
    final controller = await pumpRestored(
      tester,
      stored: record(at: now.subtract(const Duration(hours: 25))),
    );

    // The row's own line is its first text; the Refresh control of a read
    // row adds a second one.
    final rowText = tester.widget<Text>(
      find
          .descendant(
            of: find.byType(PastActionRow).last,
            matching: find.byType(Text),
          )
          .first,
    );
    expect(rowText.data, startsWith('Lookup status · '));
    // A calendar day other than today: the medium date precedes the time.
    expect(rowText.data, matches(RegExp(r', [A-Z][a-z]{2} \d{1,2} \d{1,2}:')));
    controller.dispose();
  });

  testWidgets('restored replies are not announced as new', (tester) async {
    final announcements = <String>[];
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(
      SystemChannels.accessibility,
      (Object? message) async {
        final map = message! as Map<Object?, Object?>;
        if (map['type'] == 'announce') {
          final data = map['data']! as Map<Object?, Object?>;
          announcements.add(data['message']! as String);
        }
        return null;
      },
    );

    final fixture = ChatFixture(
      responses: const [
        ScriptedStreamResponse(
          response: ModelResponse(
            content: 'A fresh reply',
            finishReason: 'stop',
          ),
        ),
      ],
    );
    final controller = await pumpRestored(
      tester,
      stored: record(),
      fixture: fixture,
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(announcements, isEmpty);

    // A reply of this visit is still announced exactly once.
    await tester.enterText(find.byType(TextField), 'hello');
    await tester.pump();
    await tester.tap(find.bySemanticsLabel(ShikKitStrings.en.sendLabel));
    for (var i = 0; i < 30 && controller.phase != ChatPhase.idle; i++) {
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 300));
    expect(announcements, hasLength(1));
    expect(announcements.single, contains('A fresh reply'));
    controller.dispose();
  });

  testWidgets('a restored question with no reply shows the caption', (
    tester,
  ) async {
    final controller = await pumpRestored(
      tester,
      stored: record(
        rows: [
          {'kind': 'user', 'text': 'Where is my order?', 'at': iso(now)},
          {'kind': 'assistant', 'text': 'Let me check.', 'at': iso(now)},
          {'kind': 'user', 'text': 'Any news?', 'at': iso(now)},
        ],
      ),
    );

    expect(find.text(strings().noReply), findsOneWidget);
    final captionTop = tester.getTopLeft(find.text(strings().noReply)).dy;
    final bubbleBottom = tester.getBottomLeft(find.text('Any news?')).dy;
    expect(captionTop, greaterThanOrEqualTo(bubbleBottom));
    expect(find.bySemanticsLabel(strings().errorRetryLabel), findsNothing);
    expect(find.text(strings().errorGeneric), findsNothing);
    controller.dispose();
  });

  testWidgets('a restored question followed only by an action has no caption', (
    tester,
  ) async {
    final controller = await pumpRestored(
      tester,
      stored: record(
        rows: [
          {'kind': 'user', 'text': 'Check my order', 'at': iso(now)},
          {
            'kind': 'action',
            'name': 'lookup_status',
            'label': 'Look up',
            'arguments': {'id': 'a'},
            'status': 'succeeded',
            'at': iso(now),
          },
        ],
      ),
    );

    expect(find.text(strings().noReply), findsNothing);
    controller.dispose();
  });

  testWidgets('a restored stopped reply shows its mark and no Retry', (
    tester,
  ) async {
    final controller = await pumpRestored(
      tester,
      stored: record(
        rows: [
          {'kind': 'user', 'text': 'Tell me', 'at': iso(now)},
          {
            'kind': 'assistant',
            'text': 'Partial answer',
            'at': iso(now),
            'ended': 'stopped',
          },
        ],
      ),
    );

    expect(find.text(strings().stopped), findsOneWidget);
    expect(find.textContaining('Partial answer'), findsOneWidget);
    expect(find.bySemanticsLabel(strings().errorRetryLabel), findsNothing);
    expect(find.text(strings().errorGeneric), findsNothing);
    controller.dispose();
  });

  testWidgets('the no-reply caption is Arabic and RTL', (tester) async {
    final controller = await pumpRestored(
      tester,
      stored: record(
        rows: [
          {'kind': 'user', 'text': 'سؤال بلا رد', 'at': iso(now)},
        ],
      ),
      locale: const Locale('ar'),
      textDirection: TextDirection.rtl,
      strings: ShikKitStrings.ar,
    );

    expect(find.text('لم يصل رد'), findsOneWidget);
    expect(find.text('No reply arrived'), findsNothing);
    controller.dispose();
  });

  testWidgets('a host translation overrides the no-reply caption', (
    tester,
  ) async {
    final hostStrings = ShikKitStrings.en.copyWith(
      noReply: 'Nothing came back.',
    );
    final controller = await pumpRestored(
      tester,
      stored: record(
        rows: [
          {'kind': 'user', 'text': 'Unanswered', 'at': iso(now)},
        ],
      ),
      strings: hostStrings,
    );

    expect(find.text('Nothing came back.'), findsOneWidget);
    expect(find.text('No reply arrived'), findsNothing);
    controller.dispose();
  });

  testWidgets('Arabic RTL keeps the divider and past rows', (tester) async {
    final controller = await pumpRestored(
      tester,
      stored: record(),
      locale: const Locale('ar'),
      textDirection: TextDirection.rtl,
      strings: ShikKitStrings.ar,
    );

    expect(find.text('محادثة سابقة'), findsOneWidget);
    // The past row keeps the label · time shape with the Arabic template.
    expect(find.textContaining('Lookup status · '), findsOneWidget);
    final divider = tester.getTopLeft(find.text('محادثة سابقة')).dy;
    final oldest = tester.getTopLeft(find.text('Where is my order?')).dy;
    expect(divider, lessThan(oldest));
    controller.dispose();
  });
}

/// Localization delegates that accept any locale, so a non-English locale
/// renders without the app-level bundles — the same pattern as the
/// confirmation-card locale tests.
class _PermissiveMaterialDelegate
    extends LocalizationsDelegate<MaterialLocalizations> {
  const _PermissiveMaterialDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<MaterialLocalizations> load(Locale locale) {
    return DefaultMaterialLocalizations.load(locale);
  }

  @override
  bool shouldReload(_PermissiveMaterialDelegate oldDelegate) => false;
}

class _PermissiveCupertinoDelegate
    extends LocalizationsDelegate<CupertinoLocalizations> {
  const _PermissiveCupertinoDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<CupertinoLocalizations> load(Locale locale) {
    return DefaultCupertinoLocalizations.load(locale);
  }

  @override
  bool shouldReload(_PermissiveCupertinoDelegate oldDelegate) => false;
}

class _PermissiveWidgetsDelegate
    extends LocalizationsDelegate<WidgetsLocalizations> {
  const _PermissiveWidgetsDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<WidgetsLocalizations> load(Locale locale) {
    return DefaultWidgetsLocalizations.load(locale);
  }

  @override
  bool shouldReload(_PermissiveWidgetsDelegate oldDelegate) => false;
}
