import 'dart:async';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';

/// English values that may stay unchanged in Arabic.
///
/// Only brand-neutral tokens belong here. None of the shipped inventory is a
/// brand, so the set is empty until one is added on purpose.
const _brandNeutralTokens = <String>{
  // The past-row pattern is the same label-and-time composition in both
  // languages; only the label and time it is filled with differ.
  'Lookup status · 10:30',
};

void main() {
  testWidgets('explicit strings win over the delegate and the built-in table', (
    tester,
  ) async {
    final explicit = ShikKitStrings.en.copyWith(
      inputHint: 'Explicit hint',
      sendLabel: 'Explicit send',
      emptyStateTitle: 'Explicit title',
    );
    final overridden = ShikKitStrings.en.copyWith(
      inputHint: 'Delegate hint',
      sendLabel: 'Delegate send',
      emptyStateTitle: 'Delegate title',
    );
    final fixture = ChatFixture();
    final controller = AgentChatController(conversation: fixture.conversation);
    addTearDown(controller.dispose);

    await _pump(
      tester,
      controller: controller,
      locale: const Locale('ar'),
      strings: explicit,
      stringsDelegate: ShikKitLocalizations.withOverrides({
        'ar': overridden,
        'en': overridden,
      }),
    );

    expect(find.text('Explicit title'), findsOneWidget);
    expect(find.text('Explicit send'), findsOneWidget);
    expect(_hint(tester), 'Explicit hint');
    expect(find.text('Delegate title'), findsNothing);
    expect(find.text('Delegate hint'), findsNothing);
    expect(find.text(ShikKitStrings.ar.emptyStateTitle), findsNothing);
    expect(find.text(ShikKitStrings.en.emptyStateTitle), findsNothing);
  });

  testWidgets('withOverrides wins over the built-in table', (tester) async {
    final french = ShikKitStrings.en.copyWith(
      inputHint: 'Ecrire un message',
      sendLabel: 'Envoyer',
      emptyStateTitle: 'Pas encore de messages',
    );
    final arabic = ShikKitStrings.en.copyWith(
      inputHint: 'Override Arabic hint',
      sendLabel: 'Override Arabic send',
      emptyStateTitle: 'Override Arabic title',
    );
    final fixture = ChatFixture();
    final controller = AgentChatController(conversation: fixture.conversation);
    addTearDown(controller.dispose);

    await _pump(
      tester,
      controller: controller,
      locale: const Locale('fr'),
      stringsDelegate: ShikKitLocalizations.withOverrides({
        'fr': french,
        'ar': arabic,
      }),
    );

    expect(find.text('Pas encore de messages'), findsOneWidget);
    expect(find.text('Envoyer'), findsOneWidget);
    expect(_hint(tester), 'Ecrire un message');
    expect(find.text(ShikKitStrings.en.emptyStateTitle), findsNothing);
    expect(find.text(ShikKitStrings.en.inputHint), findsNothing);

    await _pump(
      tester,
      controller: controller,
      locale: const Locale('ar'),
      stringsDelegate: ShikKitLocalizations.withOverrides({'ar': arabic}),
    );

    expect(find.text('Override Arabic title'), findsOneWidget);
    expect(find.text('Override Arabic send'), findsOneWidget);
    expect(_hint(tester), 'Override Arabic hint');
    expect(find.text(ShikKitStrings.ar.emptyStateTitle), findsNothing);
    expect(find.text(ShikKitStrings.en.emptyStateTitle), findsNothing);
  });

  testWidgets('the built-in table matches the language code', (tester) async {
    final fixture = ChatFixture();
    final controller = AgentChatController(conversation: fixture.conversation);
    addTearDown(controller.dispose);

    await _pump(
      tester,
      controller: controller,
      locale: const Locale('ar'),
      stringsDelegate: ShikKitLocalizations.delegate,
    );

    expect(find.text(ShikKitStrings.ar.emptyStateTitle), findsOneWidget);
    expect(find.text(ShikKitStrings.ar.emptyStateBody), findsOneWidget);
    expect(find.text(ShikKitStrings.ar.sendLabel), findsOneWidget);
    expect(_hint(tester), ShikKitStrings.ar.inputHint);
    expect(find.text(ShikKitStrings.en.emptyStateTitle), findsNothing);
    expect(find.text(ShikKitStrings.en.sendLabel), findsNothing);
  });

  testWidgets('an unsupported locale shows English with no blank labels', (
    tester,
  ) async {
    final fixture = ChatFixture();
    final controller = AgentChatController(conversation: fixture.conversation);
    addTearDown(controller.dispose);

    await _pump(
      tester,
      controller: controller,
      locale: const Locale('fr'),
      stringsDelegate: ShikKitLocalizations.delegate,
    );

    final english = ShikKitStrings.en;
    expect(find.text(english.emptyStateTitle), findsOneWidget);
    expect(find.text(english.emptyStateBody), findsOneWidget);
    expect(find.text(english.sendLabel), findsOneWidget);
    expect(_hint(tester), english.inputHint);
    expect(_hint(tester).trim(), isNotEmpty);

    final texts = tester.widgetList<Text>(find.byType(Text));
    expect(texts, isNotEmpty);
    for (final text in texts) {
      final data = text.data ?? text.textSpan?.toPlainText() ?? '';
      expect(data.trim(), isNotEmpty);
    }
  });

  test('every English and Arabic member is non-empty', () {
    expect(_resolved(ShikKitStrings.en), hasLength(54));
    expect(_resolved(ShikKitStrings.ar), hasLength(54));

    for (final strings in [ShikKitStrings.en, ShikKitStrings.ar]) {
      for (final member in _resolved(strings)) {
        expect(member.value.trim(), isNotEmpty, reason: member.name);
      }
      expect(strings.runningAction('Lookup status'), contains('Lookup status'));
      expect(
        strings.runningAction('Lookup status'),
        isNot(contains('{label}')),
      );
      expect(
        strings.confirmationTitle('Submit request'),
        contains('Submit request'),
      );
      expect(
        strings.confirmationTitle('Submit request'),
        isNot(contains('{label}')),
      );
      expect(strings.actionRunning('Lookup status'), contains('Lookup status'));
      expect(strings.actionDone('Lookup status'), contains('Lookup status'));
      expect(strings.actionFailed('Lookup status'), contains('Lookup status'));
      expect(
        strings.actionDeclined('Lookup status'),
        contains('Lookup status'),
      );
      for (final line in [
        strings.actionRunning('Lookup status'),
        strings.actionDone('Lookup status'),
        strings.actionFailed('Lookup status'),
        strings.actionDeclined('Lookup status'),
      ]) {
        expect(line, isNot(contains('{label}')));
      }
      expect(strings.semanticsStatusChanged('Thinking'), contains('Thinking'));
      expect(
        strings.semanticsStatusChanged('Thinking'),
        isNot(contains('{status}')),
      );
    }
  });

  test('Arabic differs from English except brand-neutral tokens', () {
    final english = _resolved(ShikKitStrings.en);
    final arabic = _resolved(ShikKitStrings.ar);
    expect(arabic, hasLength(english.length));

    for (var i = 0; i < english.length; i++) {
      expect(arabic[i].name, english[i].name);
      if (_brandNeutralTokens.contains(english[i].value)) continue;
      expect(arabic[i].value, isNot(english[i].value), reason: english[i].name);
    }
  });

  testWidgets(
    'changing the locale updates text and direction without losing entries',
    (tester) async {
      final hold = Completer<void>();
      final fixture = ChatFixture(
        responses: [
          ScriptedStreamResponse(
            chunks: ['Later'],
            gates: [hold],
            response: const ModelResponse(
              content: 'Later',
              finishReason: 'stop',
            ),
          ),
        ],
      );
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      addTearDown(controller.dispose);
      final host = GlobalKey<_HostState>();

      await tester.pumpWidget(_Host(key: host, controller: controller));
      await typeAndSend(tester, 'Keep this message');
      await untilPhase(controller, ChatPhase.thinking);
      await tester.pump();

      final ids = controller.entries.map((entry) => entry.id).toList();
      expect(find.text('Keep this message'), findsOneWidget);
      expect(find.text(ShikKitStrings.en.thinking), findsOneWidget);
      expect(find.text(ShikKitStrings.en.stopLabel), findsOneWidget);
      expect(
        Directionality.of(tester.element(find.byType(AgentChatView))),
        TextDirection.ltr,
      );

      host.currentState!.show(const Locale('ar'));
      await tester.pump();

      expect(controller.entries.map((entry) => entry.id).toList(), ids);
      expect(find.text('Keep this message'), findsOneWidget);
      expect(find.text(ShikKitStrings.ar.thinking), findsOneWidget);
      expect(find.text(ShikKitStrings.ar.stopLabel), findsOneWidget);
      expect(_hint(tester), ShikKitStrings.ar.inputHint);
      expect(find.text(ShikKitStrings.en.thinking), findsNothing);
      expect(find.text(ShikKitStrings.en.stopLabel), findsNothing);
      expect(
        Directionality.of(tester.element(find.byType(AgentChatView))),
        TextDirection.rtl,
      );
      expect(
        tester.getCenter(find.text('Keep this message')).dx,
        lessThan(tester.getSize(find.byType(AgentChatView)).width / 2),
      );

      hold.complete();
    },
  );
}

List<({String name, String value})> _resolved(ShikKitStrings strings) {
  return [
    (name: 'inputHint', value: strings.inputHint),
    (name: 'sendLabel', value: strings.sendLabel),
    (name: 'stopLabel', value: strings.stopLabel),
    (name: 'jumpToLatestLabel', value: strings.jumpToLatestLabel),
    (name: 'emptyStateTitle', value: strings.emptyStateTitle),
    (name: 'emptyStateBody', value: strings.emptyStateBody),
    (name: 'thinking', value: strings.thinking),
    (name: 'responding', value: strings.responding),
    (name: 'runningAction', value: strings.runningAction('Lookup status')),
    (name: 'waitingForConfirmation', value: strings.waitingForConfirmation),
    (name: 'stopped', value: strings.stopped),
    (name: 'incomplete', value: strings.incomplete),
    (name: 'truncatedNote', value: strings.truncatedNote),
    (name: 'errorGeneric', value: strings.errorGeneric),
    (name: 'connectionFailed', value: strings.connectionFailed),
    (name: 'noReply', value: strings.noReply),
    (name: 'replyUnfinished', value: strings.replyUnfinished),
    (name: 'replyFiltered', value: strings.replyFiltered),
    (name: 'errorRetryLabel', value: strings.errorRetryLabel),
    (name: 'stepLimitReached', value: strings.stepLimitReached),
    (name: 'signInRequired', value: strings.signInRequired),
    (name: 'budgetExceeded', value: strings.budgetExceeded),
    (name: 'limitReached', value: strings.limitReached),
    (name: 'limitReachedUntil', value: strings.limitReachedUntil('3:05 PM')),
    (name: 'usageLeftIn', value: strings.usageLeftIn(62, '1h 20m')),
    (
      name: 'usageLeftUntil',
      value: strings.usageLeftUntil(62, 'Jan 2, 3:00 PM'),
    ),
    (name: 'durationHoursMinutes', value: strings.durationHoursMinutes(1, 20)),
    (name: 'durationMinutes', value: strings.durationMinutes(45)),
    (
      name: 'actionDoneNoReply',
      value: strings.actionDoneNoReply('Lookup status'),
    ),
    (
      name: 'confirmationTitle',
      value: strings.confirmationTitle('Submit request'),
    ),
    (name: 'confirmationBody', value: strings.confirmationBody),
    (name: 'argumentsHeading', value: strings.argumentsHeading),
    (name: 'acceptLabel', value: strings.acceptLabel),
    (name: 'rejectLabel', value: strings.rejectLabel),
    (name: 'statusApproved', value: strings.statusApproved),
    (name: 'statusRejected', value: strings.statusRejected),
    (name: 'statusNotApproved', value: strings.statusNotApproved),
    (name: 'statusFailed', value: strings.statusFailed),
    (name: 'showMore', value: strings.showMore),
    (name: 'showLess', value: strings.showLess),
    (name: 'actionRunning', value: strings.actionRunning('Lookup status')),
    (name: 'actionDone', value: strings.actionDone('Lookup status')),
    (name: 'actionFailed', value: strings.actionFailed('Lookup status')),
    (name: 'actionDeclined', value: strings.actionDeclined('Lookup status')),
    (name: 'quickRepliesHeading', value: strings.quickRepliesHeading),
    (name: 'semanticsUserMessage', value: strings.semanticsUserMessage),
    (
      name: 'semanticsAssistantMessage',
      value: strings.semanticsAssistantMessage,
    ),
    (name: 'semanticsReplyComplete', value: strings.semanticsReplyComplete),
    (
      name: 'semanticsStatusChanged',
      value: strings.semanticsStatusChanged('Thinking'),
    ),
    (name: 'newChatLabel', value: strings.newChatLabel),
    (name: 'earlierConversation', value: strings.earlierConversation),
    (
      name: 'pastActionRow',
      value: strings.pastActionRow('Lookup status', '10:30'),
    ),
    (name: 'refreshLabel', value: strings.refreshLabel),
    (name: 'actionUnavailable', value: strings.actionUnavailable),
  ];
}

Future<void> _pump(
  WidgetTester tester, {
  required AgentChatController controller,
  required Locale locale,
  ShikKitStrings? strings,
  LocalizationsDelegate<ShikKitStrings>? stringsDelegate,
}) {
  return tester.pumpWidget(
    _scaffold(
      locale: locale,
      stringsDelegate: stringsDelegate,
      child: AgentChatView(controller: controller, strings: strings),
    ),
  );
}

class _Host extends StatefulWidget {
  const _Host({super.key, required this.controller});

  final AgentChatController controller;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  Locale locale = const Locale('en');

  void show(Locale value) {
    setState(() => locale = value);
  }

  @override
  Widget build(BuildContext context) {
    return _scaffold(
      locale: locale,
      stringsDelegate: ShikKitLocalizations.delegate,
      child: AgentChatView(controller: widget.controller),
    );
  }
}

Widget _scaffold({
  required Locale locale,
  required Widget child,
  LocalizationsDelegate<ShikKitStrings>? stringsDelegate,
}) {
  final direction = locale.languageCode == 'ar'
      ? TextDirection.rtl
      : TextDirection.ltr;
  return MaterialApp(
    locale: locale,
    supportedLocales: const [Locale('en'), Locale('ar'), Locale('fr')],
    localizationsDelegates: [
      ?stringsDelegate,
      const _PermissiveWidgetsDelegate(),
      const _PermissiveMaterialDelegate(),
      const _PermissiveCupertinoDelegate(),
    ],
    debugShowCheckedModeBanner: false,
    home: Directionality(textDirection: direction, child: child),
  );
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
  bool shouldReload(_PermissiveWidgetsDelegate old) => false;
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
  bool shouldReload(_PermissiveMaterialDelegate old) => false;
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
  bool shouldReload(_PermissiveCupertinoDelegate old) => false;
}

String _hint(WidgetTester tester) {
  return tester.widget<TextField>(find.byType(TextField)).decoration!.hintText!;
}

Future<void> typeAndSend(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
  await tester.tap(find.bySemanticsLabel(ShikKitStrings.en.sendLabel));
  await tester.pump();
}

Future<void> untilPhase(AgentChatController controller, ChatPhase phase) async {
  for (var i = 0; i < 30 && controller.phase != phase; i++) {
    await (WidgetsBinding.instance as TestWidgetsFlutterBinding).pump(
      Duration.zero,
    );
  }
  expect(controller.phase, phase);
}
