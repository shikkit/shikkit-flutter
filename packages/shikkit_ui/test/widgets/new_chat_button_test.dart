import 'dart:async';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/fake_conversation_store.dart';

/// User story 2 (CR-0025): the New chat app-bar button on `AgentChatScreen`,
/// shown only when a conversation is restored, with its label, disabled
/// state, tap behavior and RTL placement.
void main() {
  StoredConversation seedRecord() {
    // Recent, so the default retention never drops the record.
    final at = DateTime.now().toUtc().toIso8601String();
    return StoredConversation(
      savedAt: DateTime.parse(at),
      lastActivityAt: DateTime.parse(at),
      rows: [
        {'kind': 'user', 'text': 'Where is my order?', 'at': at},
        {'kind': 'assistant', 'text': 'Let me check.', 'at': at},
      ],
    );
  }

  Future<void> pumpScreen(
    WidgetTester tester,
    AgentChatController controller, {
    Locale locale = const Locale('en'),
    TextDirection textDirection = TextDirection.ltr,
    ShikKitStrings? strings,
  }) {
    final nonEnglish = locale != const Locale('en');
    return tester.pumpWidget(
      MaterialApp(
        locale: locale,
        supportedLocales: <Locale>[locale],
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
            child: AgentChatScreen(controller: controller, strings: strings),
          ),
        ),
      ),
    );
  }

  /// Lets the restore settle. pumpEventQueue's timers do not fire under the
  /// widget-test clock.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
  }

  testWidgets('without restore there is no button', (tester) async {
    final store = FakeConversationStore(initial: {'u1': seedRecord()});
    final plain = AgentChatController(conversation: ChatFixture().conversation);
    addTearDown(plain.dispose);
    await pumpScreen(tester, plain);
    await settle(tester);
    expect(find.byTooltip('New chat'), findsNothing);

    final off = AgentChatController(
      conversation: ChatFixture().conversation,
      persistence: ChatPersistence(store: store, key: 'u1'),
    );
    addTearDown(off.dispose);
    await pumpScreen(tester, off);
    await settle(tester);
    expect(find.byTooltip('New chat'), findsNothing);
    expect(store.calls, isEmpty);
  });

  testWidgets('the button shows at show and resume', (tester) async {
    final store = FakeConversationStore(initial: {'u1': seedRecord()});
    for (final mode in [ConversationRestore.show, ConversationRestore.resume]) {
      final controller = AgentChatController(
        conversation: ChatFixture().conversation,
        persistence: ChatPersistence(store: store, key: 'u1', mode: mode),
      );
      addTearDown(controller.dispose);
      await pumpScreen(tester, controller);
      await settle(tester);
      expect(find.byTooltip('New chat'), findsOneWidget, reason: '$mode');
    }
  });

  testWidgets('tapping the button clears the chat and the store', (
    tester,
  ) async {
    final store = FakeConversationStore(initial: {'u1': seedRecord()});
    final fixture = ChatFixture(
      responses: const [
        ScriptedStreamResponse(
          response: ModelResponse(content: 'Hi', finishReason: 'stop'),
        ),
      ],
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
    await pumpScreen(tester, controller);
    await settle(tester);
    expect(find.text('Where is my order?'), findsOneWidget);

    await tester.tap(find.byTooltip('New chat'));
    await settle(tester);

    expect(find.text('Where is my order?'), findsNothing);
    expect(controller.entries, isEmpty);
    expect(store.calls, ['load u1', 'clear u1', 'save u1']);
    expect(store.records['u1']!.rows, isEmpty);
  });

  testWidgets('the button is disabled only while an action runs', (
    tester,
  ) async {
    final gate = Completer<void>();
    final conversation = AgentConversation(
      provider: ScriptedStreamingProvider(const []),
      tools: AgentToolRegistry()
        ..add(
          AgentTool(
            name: 'slow_action',
            description: 'Runs slowly.',
            params: [ParamSpec.string('id', 'Item id.')],
            handler: (args, _) async {
              await gate.future;
              return {'done': true};
            },
          ),
        ),
      isAuthenticated: () => true,
    );
    final controller = AgentChatController(
      conversation: conversation,
      persistence: ChatPersistence(
        store: FakeConversationStore(),
        key: 'u1',
        mode: ConversationRestore.show,
      ),
    );
    addTearDown(controller.dispose);
    await pumpScreen(tester, controller);
    await settle(tester);

    IconButton button() =>
        tester.widget<IconButton>(find.byType(IconButton).first);
    expect(button().onPressed, isNotNull);

    final running = controller.runQuickReply(
      QuickReply(
        id: 'q1',
        label: 'Run',
        actionName: 'slow_action',
        arguments: {'id': 'x'},
      ),
    );
    await settle(tester);
    expect(controller.phase, ChatPhase.runningAction);
    expect(button().onPressed, isNull);

    gate.complete();
    await running;
    await tester.pump();
    expect(controller.phase, ChatPhase.idle);
    expect(button().onPressed, isNotNull);
  });

  testWidgets('the button carries a screen-reader label', (tester) async {
    final handle = tester.ensureSemantics();
    final controller = AgentChatController(
      conversation: ChatFixture().conversation,
      persistence: ChatPersistence(
        store: FakeConversationStore(),
        key: 'u1',
        mode: ConversationRestore.show,
      ),
    );
    addTearDown(controller.dispose);
    await pumpScreen(tester, controller);
    await settle(tester);

    // The tooltip is what a screen reader announces for an app-bar icon.
    final node = tester.getSemantics(find.byType(IconButton));
    expect(node.tooltip, 'New chat');
    // The kit's Flutter floor is 3.32; flagsCollection is newer.
    // ignore: deprecated_member_use
    expect(node.hasFlag(SemanticsFlag.isButton), isTrue);
    handle.dispose();
  });

  testWidgets('host strings rename the button', (tester) async {
    final controller = AgentChatController(
      conversation: ChatFixture().conversation,
      persistence: ChatPersistence(
        store: FakeConversationStore(),
        key: 'u1',
        mode: ConversationRestore.show,
      ),
    );
    addTearDown(controller.dispose);
    await pumpScreen(tester, controller, strings: ShikKitStrings.ar);
    await settle(tester);

    expect(find.byTooltip('محادثة جديدة'), findsOneWidget);
  });

  testWidgets('the button sits at the far end in RTL', (tester) async {
    final controller = AgentChatController(
      conversation: ChatFixture().conversation,
      persistence: ChatPersistence(
        store: FakeConversationStore(),
        key: 'u1',
        mode: ConversationRestore.show,
      ),
    );
    addTearDown(controller.dispose);
    await pumpScreen(
      tester,
      controller,
      locale: const Locale('ar'),
      textDirection: TextDirection.rtl,
      strings: ShikKitStrings.ar,
    );
    await settle(tester);

    final screenCenter = tester.getRect(find.byType(AgentChatScreen)).center;
    final button = find.byTooltip('محادثة جديدة');
    // In RTL the app-bar actions mirror to the left edge.
    expect(tester.getRect(button).center.dx, lessThan(screenCenter.dx));
  });
}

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
