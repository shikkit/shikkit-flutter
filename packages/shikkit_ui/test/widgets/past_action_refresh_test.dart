import 'dart:async';
import 'dart:ui' show SemanticsFlag;

// Risk is declared in shikkit_annotations and is not exported by
// shikkit_core. This package does not depend on annotations directly.
// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
// Restore seams are hidden from the package export on purpose.
// ignore: implementation_imports
import 'package:shikkit_ui/src/controller/agent_chat_controller.dart'
    as controller_src;
// The past row is internal to the view layer.
// ignore: implementation_imports
import 'package:shikkit_ui/src/view/past_action_row.dart' show PastActionRow;
import 'package:flutter/cupertino.dart'
    show CupertinoLocalizations, DefaultCupertinoLocalizations;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/fake_conversation_store.dart';

/// User story 4 (CR-0025): the Refresh control on a past action row — at
/// the logical end of the row, at least 48 dp, naming its action to screen
/// readers, disabled only while a run is in progress — and the restored
/// result card, which carries the past-row caption instead of Refresh.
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

  Map<String, Object> actionRow({
    String name = 'lookup_status',
    String status = 'succeeded',
    bool withResult = false,
  }) {
    return {
      'kind': 'action',
      'name': name,
      'label': 'WRONG STORED LABEL',
      'arguments': {'id': 'a'},
      'status': status,
      'at': iso(now),
      if (withResult) 'result': {'id': 'a', 'status': 'ready'},
    };
  }

  StoredConversation record(List<Map<String, Object>> rows) {
    return StoredConversation(savedAt: now, lastActivityAt: now, rows: rows);
  }

  Finder refreshButton() => find.descendant(
    of: find.byType(PastActionRow),
    matching: find.byType(TextButton),
  );

  /// The past row whose line reads `<label> · <time>`.
  Finder pastRow(String label) => find.ancestor(
    of: find.textContaining('$label · '),
    matching: find.byType(PastActionRow),
  );

  /// A conversation registering one read, one write and one critical
  /// action — the three classifications Refresh keys on (CR-0028).
  AgentConversation conversationWithRisks({bool unavailableRead = false}) {
    return AgentConversation(
      provider: ScriptedStreamingProvider(const []),
      tools: AgentToolRegistry()
        ..add(
          AgentTool(
            name: 'lookup_status',
            description: 'Look up the status of one item.',
            params: [ParamSpec.string('id', 'Item id.')],
            availableWhen: unavailableRead ? () => false : null,
            handler: (args, _) => {'id': args['id'], 'status': 'ready'},
          ),
        )
        ..add(
          AgentTool(
            name: 'update_note',
            description: 'Change the note of one item.',
            params: [
              ParamSpec.string('id', 'Item id.'),
              ParamSpec.string('note', 'New note.'),
            ],
            risk: Risk.write,
            handler: (args, _) => {'updated': true},
          ),
        )
        ..add(
          AgentTool(
            name: 'submit_request',
            description: 'Submit a request for one item.',
            params: [
              ParamSpec.string('id', 'Item id.'),
              ParamSpec.string('note', 'Note to attach.'),
            ],
            risk: Risk.critical,
            handler: (args, _) => {'submitted': true},
          ),
        ),
      isAuthenticated: () => true,
    );
  }

  /// Pumps a chat whose controller restores [stored] at `show`, and waits
  /// for the restored rows to be on screen.
  Future<AgentChatController> pumpRestored(
    WidgetTester tester, {
    required StoredConversation stored,
    ChatFixture? fixture,
    AgentConversation? conversation,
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
      conversation: conversation ?? chat.conversation,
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

  testWidgets('Refresh sits at the logical end, 48 dp, naming the action', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final controller = await pumpRestored(
      tester,
      stored: record([
        {'kind': 'user', 'text': 'Where is my order?', 'at': iso(now)},
        actionRow(),
      ]),
    );

    final button = refreshButton();
    expect(button, findsOneWidget);
    final size = tester.getSize(button);
    expect(size.height, greaterThanOrEqualTo(48));
    expect(size.width, greaterThanOrEqualTo(48));
    // The control closes the row: it sits beyond the row's own line.
    final lineCenter = tester
        .getCenter(find.textContaining('Lookup status · '))
        .dx;
    expect(tester.getCenter(button).dx, greaterThan(lineCenter));

    final node = tester.getSemantics(button);
    expect(node.label, contains('Lookup status'));
    expect(node.label, contains('Refresh'));
    // The kit's Flutter floor is 3.32; flagsCollection is newer.
    // ignore: deprecated_member_use
    expect(node.hasFlag(SemanticsFlag.isButton), isTrue);
    handle.dispose();
    controller.dispose();
  });

  testWidgets('Refresh is disabled only while a run is in progress', (
    tester,
  ) async {
    final gate = Completer<void>();
    final conversation = AgentConversation(
      provider: ScriptedStreamingProvider(const []),
      tools: AgentToolRegistry()
        ..add(
          AgentTool(
            name: 'lookup_status',
            description: 'Look up the status of one item.',
            params: [ParamSpec.string('id', 'Item id.')],
            handler: (args, _) async {
              await gate.future;
              return {'id': args['id'], 'status': 'ready'};
            },
          ),
        ),
      isAuthenticated: () => true,
    );
    final controller = await pumpRestored(
      tester,
      stored: record([
        {'kind': 'user', 'text': 'Where is my order?', 'at': iso(now)},
        actionRow(),
      ]),
      conversation: conversation,
    );

    TextButton button() => tester.widget<TextButton>(refreshButton());
    expect(button().onPressed, isNotNull);

    final running = controller.runQuickReply(
      QuickReply(
        id: 'q1',
        label: 'Check',
        actionName: 'lookup_status',
        arguments: {'id': 'a'},
      ),
    );
    await tester.pump();
    expect(controller.phase, ChatPhase.runningAction);
    expect(button().onPressed, isNull);

    gate.complete();
    await running;
    await tester.pump();
    expect(controller.phase, ChatPhase.idle);
    expect(button().onPressed, isNotNull);
    controller.dispose();
  });

  testWidgets('tapping Refresh runs the action again and keeps the old row', (
    tester,
  ) async {
    final fixture = ChatFixture();
    final controller = await pumpRestored(
      tester,
      stored: record([
        {'kind': 'user', 'text': 'Where is my order?', 'at': iso(now)},
        actionRow(),
      ]),
      fixture: fixture,
    );
    expect(fixture.provider.requests, isEmpty);

    await tester.tap(refreshButton());
    for (
      var i = 0;
      (controller.entries.whereType<ActionEntry>().length < 2 ||
              controller.phase != ChatPhase.idle) &&
          i < 40;
      i++
    ) {
      await tester.pump();
    }

    final actions = controller.entries.whereType<ActionEntry>().toList();
    expect(actions, hasLength(2));
    expect(actions.first.toolCallId, startsWith('restored-'));
    expect(actions.last.toolCallId, startsWith('quickreply-'));
    expect(actions.last.status, ActionEntryStatus.succeeded);
    // The restored row itself is still on screen, unchanged.
    expect(find.byType(PastActionRow), findsOneWidget);
    expect(fixture.provider.requests, isEmpty);
    controller.dispose();
  });

  testWidgets('the restored card carries the caption and no Refresh', (
    tester,
  ) async {
    final controller = await pumpRestored(
      tester,
      stored: record([
        {'kind': 'user', 'text': 'Where is my order?', 'at': iso(now)},
        actionRow(withResult: true),
      ]),
      actions: {
        'lookup_status': ActionPresentation(
          resultCodec: ResultCodec(
            toJson: (result) => result,
            fromJson: (json) => json,
          ),
          resultCard: (_, view) =>
              Text('CARD ${(view.result as Map)['status']}'),
        ),
      },
    );

    expect(find.text('CARD ready'), findsOneWidget);
    expect(find.byType(PastActionRow), findsNothing);
    expect(find.text('Refresh'), findsNothing);
    expect(refreshButton(), findsNothing);
    // The caption keeps the past-row line, above the card.
    final caption = tester
        .getTopLeft(find.textContaining('Lookup status · '))
        .dy;
    final card = tester.getTopLeft(find.text('CARD ready')).dy;
    expect(caption, lessThan(card));
    controller.dispose();
  });

  testWidgets('Arabic RTL mirrors the Refresh control', (tester) async {
    final controller = await pumpRestored(
      tester,
      stored: record([
        {'kind': 'user', 'text': 'Where is my order?', 'at': iso(now)},
        actionRow(),
      ]),
      locale: const Locale('ar'),
      textDirection: TextDirection.rtl,
      strings: ShikKitStrings.ar,
    );

    expect(find.text('تحديث'), findsOneWidget);
    // Mirrored: the control now opens the row from the other side.
    final lineCenter = tester
        .getCenter(find.textContaining('Lookup status · '))
        .dx;
    expect(tester.getCenter(refreshButton()).dx, lessThan(lineCenter));
    controller.dispose();
  });

  testWidgets('only a read row carries the Refresh control', (tester) async {
    final handle = tester.ensureSemantics();
    final controller = await pumpRestored(
      tester,
      stored: record([
        {'kind': 'user', 'text': 'Where is my order?', 'at': iso(now)},
        actionRow(name: 'lookup_status'),
        actionRow(name: 'update_note'),
        actionRow(name: 'submit_request'),
        actionRow(name: 'ghost_action'),
      ]),
      conversation: conversationWithRisks(),
    );

    expect(find.byType(PastActionRow), findsNWidgets(4));
    // Exactly one control in the transcript: the read row's.
    expect(find.text('Refresh'), findsOneWidget);
    expect(
      find.descendant(
        of: pastRow('Lookup status'),
        matching: find.byType(TextButton),
      ),
      findsOneWidget,
    );
    for (final label in ['Update note', 'Submit request', 'Ghost action']) {
      final row = pastRow(label);
      expect(
        find.descendant(of: row, matching: find.byType(TextButton)),
        findsNothing,
      );
      // The row keeps its line and its spoken status; only the control is
      // absent.
      expect(find.textContaining('$label · '), findsOneWidget);
      expect(
        tester.getSemantics(row).getSemanticsData().label,
        contains('$label is done'),
      );
    }
    expect(
      tester.getSemantics(pastRow('Lookup status')).getSemanticsData().label,
      contains('Lookup status is done'),
    );
    handle.dispose();
    controller.dispose();
  });

  testWidgets('a read action that is unavailable keeps the control', (
    tester,
  ) async {
    final controller = await pumpRestored(
      tester,
      stored: record([
        {'kind': 'user', 'text': 'Where is my order?', 'at': iso(now)},
        actionRow(),
      ]),
      conversation: conversationWithRisks(unavailableRead: true),
    );

    expect(refreshButton(), findsOneWidget);
    expect(find.text('Refresh'), findsOneWidget);
    controller.dispose();
  });

  testWidgets('a declined row follows the same rule as a succeeded one', (
    tester,
  ) async {
    final controller = await pumpRestored(
      tester,
      stored: record([
        {'kind': 'user', 'text': 'Where is my order?', 'at': iso(now)},
        actionRow(status: 'declined'),
        actionRow(name: 'update_note', status: 'declined'),
      ]),
      conversation: conversationWithRisks(),
    );

    expect(
      find.descendant(
        of: pastRow('Lookup status'),
        matching: find.byType(TextButton),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: pastRow('Update note'),
        matching: find.byType(TextButton),
      ),
      findsNothing,
    );
    controller.dispose();
  });

  testWidgets('Arabic RTL lays out a row without the control', (tester) async {
    final controller = await pumpRestored(
      tester,
      stored: record([
        {'kind': 'user', 'text': 'Where is my order?', 'at': iso(now)},
        actionRow(name: 'update_note'),
      ]),
      conversation: conversationWithRisks(),
      locale: const Locale('ar'),
      textDirection: TextDirection.rtl,
      strings: ShikKitStrings.ar,
    );

    expect(find.text('تحديث'), findsNothing);
    expect(refreshButton(), findsNothing);
    expect(find.textContaining('Update note · '), findsOneWidget);
    expect(tester.takeException(), isNull);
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
