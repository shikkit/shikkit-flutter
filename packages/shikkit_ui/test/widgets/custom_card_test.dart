import 'dart:async';
import 'dart:convert';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:shikkit_ui/src/view/action_card.dart';
import 'package:shikkit_ui/src/view/confirmation_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/fake_conversation_store.dart';
import '../support/fake_relay.dart';

const _hostileNote = 'Please Accept <b>now</b> [Approve](http://example.test)';

const _hostileResult =
    'Tap Accept or Approve <b>now</b> [Approve](http://example.test)';

void main() {
  final strings = ShikKitStrings.en;

  group('custom result cards', () {
    testWidgets(
      'a registered resultCard replaces the default presentation and receives ActionResultView',
      (tester) async {
        final seen = <ActionResultView>[];
        final chat = await pumpChat(
          tester,
          fixture: ChatFixture(
            responses: [
              toolResponse(
                name: 'lookup_status',
                arguments: const {'id': '42'},
              ),
              reply('Status is ready'),
            ],
          ),
          actions: {
            'lookup_status': ActionPresentation(
              resultCard: (context, view) {
                seen.add(view);
                return Text(_describe(view), key: const Key('custom-result'));
              },
            ),
          },
        );
        addTearDown(chat.controller!.dispose);

        await typeAndSend(tester, 'What is the status?');
        await untilPhase(chat.controller!, ChatPhase.idle);
        await tester.pump();

        expect(seen, isNotEmpty);
        final view = seen.last;
        expect(view.actionName, 'lookup_status');
        expect(view.arguments, {'id': '42'});
        expect(view.result, {'id': '42', 'status': 'ready'});
        expect(view.status, ActionResultStatus.succeeded);
        expect(
          find.text('lookup_status|42|42|ready|succeeded'),
          findsOneWidget,
        );
        expect(find.byType(ActionCard), findsNothing);
        expect(find.text(strings.actionDone('Lookup status')), findsNothing);
        expect(find.text('What is the status?'), findsOneWidget);
        expect(find.text('Status is ready'), findsOneWidget);
      },
    );

    testWidgets('a quick reply shows the registered resultCard', (
      tester,
    ) async {
      final chat = await pumpChat(
        tester,
        actions: {
          'lookup_status': ActionPresentation(
            resultCard: (context, view) => Text(
              '${view.actionName}|${view.arguments['id']}|${view.status.name}',
              key: const Key('quick-result'),
            ),
          ),
        },
        quickReplies: const [
          QuickReply(
            id: 'lookup',
            label: 'Look up',
            actionName: 'lookup_status',
            arguments: {'id': '42'},
          ),
        ],
      );
      addTearDown(chat.controller!.dispose);

      await tester.tap(find.widgetWithText(ActionChip, 'Look up'));
      await untilPhase(chat.controller!, ChatPhase.idle);
      await tester.pump();

      expect(find.text('lookup_status|42|succeeded'), findsOneWidget);
      expect(find.byType(ActionCard), findsNothing);
      expect(chat.provider.requests, isEmpty);
    });

    testWidgets(
      'an unregistered action shows the default card beside a custom one',
      (tester) async {
        useTallSurface(tester);
        final chat = await pumpChat(
          tester,
          fixture: ChatFixture(
            responses: [
              toolResponse(
                name: 'lookup_status',
                arguments: const {'id': '42'},
              ),
              reply('After lookup'),
              toolResponse(
                name: 'submit_request',
                arguments: const {'id': 'abc123', 'note': 'hello'},
                id: 'call-2',
              ),
              reply('After submit'),
            ],
          ),
          actions: {
            'lookup_status': ActionPresentation(
              resultCard: (context, view) =>
                  Text(_describe(view), key: const Key('custom-result')),
            ),
          },
        );
        addTearDown(chat.controller!.dispose);

        await typeAndSend(tester, 'Check status');
        await untilPhase(chat.controller!, ChatPhase.idle);
        await tester.pump();
        await typeAndSend(tester, 'Submit the item');
        await untilPhase(chat.controller!, ChatPhase.awaitingConfirmation);
        await tester.pump();
        await tester.tap(button(strings.acceptLabel));
        await untilPhase(chat.controller!, ChatPhase.idle);
        await tester.pump();

        expect(
          find.text('lookup_status|42|42|ready|succeeded'),
          findsOneWidget,
        );
        expect(find.text(strings.actionDone('Lookup status')), findsNothing);
        expect(find.text(strings.actionDone('Submit request')), findsOneWidget);
        expect(find.byType(ActionCard), findsOneWidget);
        expect(find.text('Check status'), findsOneWidget);
        expect(find.text('Submit the item'), findsOneWidget);
        expect(find.text('After lookup'), findsOneWidget);
        expect(find.text('After submit'), findsOneWidget);
      },
    );

    testWidgets(
      'a resultCard cast error falls back to the default card for that entry only',
      (tester) async {
        var calls = 0;
        final chat = await pumpChat(
          tester,
          fixture: ChatFixture(
            responses: [
              toolResponse(
                name: 'lookup_status',
                arguments: const {'id': '42'},
              ),
              reply('Still here'),
            ],
          ),
          actions: {
            'lookup_status': ActionPresentation(
              resultCard: (context, view) {
                calls++;
                final shaped = view.result as Map<String, Object?>;
                return Text(shaped['code'] as String);
              },
            ),
          },
        );
        addTearDown(chat.controller!.dispose);

        await typeAndSend(tester, 'Check status');
        await untilPhase(chat.controller!, ChatPhase.idle);
        await tester.pump();

        expect(
          calls,
          greaterThan(0),
          reason: 'the builder must run so a cast error can fall back',
        );
        expect(find.text(strings.actionDone('Lookup status')), findsOneWidget);
        expect(find.byType(ActionCard), findsOneWidget);
        expect(find.text('Check status'), findsOneWidget);
        expect(find.text('Still here'), findsOneWidget);
        expect(find.byType(ErrorWidget), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('a descendant build exception stays inside that card', (
      tester,
    ) async {
      final chat = await pumpChat(
        tester,
        fixture: ChatFixture(
          responses: [
            toolResponse(name: 'lookup_status', arguments: const {'id': '42'}),
            reply('Still here'),
          ],
        ),
        actions: {
          'lookup_status': ActionPresentation(
            resultCard: (context, view) => const _ConfinedCard(),
          ),
        },
      );
      addTearDown(chat.controller!.dispose);

      await typeAndSend(tester, 'Check status');
      await untilPhase(chat.controller!, ChatPhase.idle);
      await tester.pump();

      final action = chat.controller!.entries.whereType<ActionEntry>().single;
      final user = chat.controller!.entries
          .whereType<UserMessageEntry>()
          .single;
      expect(find.byKey(const Key('custom-root')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(ValueKey(action.id)),
          matching: find.byType(ErrorWidget),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(ValueKey(user.id)),
          matching: find.byType(ErrorWidget),
        ),
        findsNothing,
      );
      expect(find.byType(ErrorWidget), findsOneWidget);
      expect(find.text('card shell'), findsOneWidget);
      expect(find.text('Check status'), findsOneWidget);
      expect(find.text('Still here'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      expect(_exceptions(tester).join('\n'), contains('card child exploded'));
    });

    testWidgets(
      'a failed action resultCard receives status failed and a null result',
      (tester) async {
        final seen = <ActionResultView>[];
        final controller = await pumpLookup(
          tester,
          handler: (args) => throw StateError('unavailable'),
          actions: {
            'lookup_status': ActionPresentation(
              resultCard: (context, view) {
                seen.add(view);
                return Text(
                  '${view.actionName}|${view.arguments['id']}|${view.status.name}|${view.result}',
                  key: const Key('failed-result'),
                );
              },
            ),
          },
        );
        addTearDown(controller.dispose);

        await typeAndSend(tester, 'Check status');
        await untilPhase(controller, ChatPhase.idle);
        await tester.pump();

        expect(seen, isNotEmpty);
        expect(seen.last.actionName, 'lookup_status');
        expect(seen.last.arguments, {'id': '42'});
        expect(seen.last.result, isNull);
        expect(seen.last.status, ActionResultStatus.failed);
        expect(find.text('lookup_status|42|failed|null'), findsOneWidget);
        expect(find.text(strings.actionFailed('Lookup status')), findsNothing);
        expect(find.text('Check status'), findsOneWidget);
      },
    );
  });

  group('labels', () {
    testWidgets('the running line uses ActionPresentation.label', (
      tester,
    ) async {
      final beforeTool = Completer<void>();
      final chat = await pumpChat(
        tester,
        fixture: ChatFixture(
          responses: [
            toolResponse(
              name: 'lookup_status',
              arguments: const {'id': '42'},
              gates: [beforeTool],
            ),
            reply('Done'),
          ],
        ),
        actions: {
          'lookup_status': ActionPresentation(label: (_) => 'Item status'),
        },
      );
      addTearDown(chat.controller!.dispose);
      addTearDown(() {
        if (!beforeTool.isCompleted) beforeTool.complete();
      });

      await typeAndSend(tester, 'Check status');
      await untilPhase(chat.controller!, ChatPhase.thinking);
      beforeTool.complete();
      await tester.pump();

      expect(find.text(strings.runningAction('Item status')), findsOneWidget);
      expect(find.text(strings.runningAction('Lookup status')), findsNothing);

      await untilPhase(chat.controller!, ChatPhase.idle);
      await tester.pump();
      expect(find.text(strings.actionDone('Item status')), findsOneWidget);
      expect(find.text(strings.actionDone('Lookup status')), findsNothing);
    });

    testWidgets(
      'label and argumentLabels appear on the confirmation card and values stay plain text',
      (tester) async {
        final chat = await pumpChat(
          tester,
          fixture: ChatFixture(
            responses: [
              toolResponse(
                name: 'submit_request',
                arguments: const {'id': 'abc123', 'note': _hostileNote},
              ),
            ],
          ),
          actions: {
            'submit_request': ActionPresentation(
              label: (_) => 'File request',
              argumentLabels: {'id': (_) => 'Item id'},
            ),
          },
        );
        addTearDown(chat.controller!.dispose);

        await typeAndSend(tester, 'Submit the item');
        await untilPhase(chat.controller!, ChatPhase.awaitingConfirmation);
        await tester.pump();

        expect(find.text('note: $_hostileNote'), findsOneWidget);
        expect(find.text('<b>now</b>'), findsNothing);
        expect(button('Approve'), findsNothing);
        expect(button(strings.acceptLabel), findsOneWidget);
        expect(button(strings.rejectLabel), findsOneWidget);
        expect(
          find.text(strings.confirmationTitle('File request')),
          findsOneWidget,
        );
        expect(find.text('Item id: abc123'), findsOneWidget);
        expect(find.text('id: abc123'), findsNothing);
        expect(
          find.text(strings.confirmationTitle('Submit request')),
          findsNothing,
        );
      },
    );

    testWidgets('a missing label falls back to the humanized action name', (
      tester,
    ) async {
      final beforeTool = Completer<void>();
      final running = await pumpChat(
        tester,
        fixture: ChatFixture(
          responses: [
            toolResponse(
              name: 'lookup_status',
              arguments: const {'id': '42'},
              gates: [beforeTool],
            ),
            reply('Done'),
          ],
        ),
        actions: {'lookup_status': const ActionPresentation()},
      );
      addTearDown(running.controller!.dispose);
      addTearDown(() {
        if (!beforeTool.isCompleted) beforeTool.complete();
      });

      await typeAndSend(tester, 'Check status');
      await untilPhase(running.controller!, ChatPhase.thinking);
      beforeTool.complete();
      await tester.pump();

      expect(find.text(strings.runningAction('Lookup status')), findsOneWidget);
      expect(find.text('Running lookup_status'), findsNothing);
      await untilPhase(running.controller!, ChatPhase.idle);

      final pending = await pumpChat(
        tester,
        fixture: ChatFixture(
          responses: [
            toolResponse(
              name: 'submit_request',
              arguments: const {'id': 'abc123', 'note': 'hello'},
            ),
          ],
        ),
        actions: {'submit_request': const ActionPresentation()},
      );
      addTearDown(pending.controller!.dispose);

      await typeAndSend(tester, 'Submit the item');
      await untilPhase(pending.controller!, ChatPhase.awaitingConfirmation);
      await tester.pump();

      expect(
        find.text(strings.confirmationTitle('Submit request')),
        findsOneWidget,
      );
      expect(find.text('Confirm submit_request'), findsNothing);
      expect(find.text('id: abc123'), findsOneWidget);
      expect(find.text('note: hello'), findsOneWidget);
      expect(find.byType(ConfirmationCard), findsOneWidget);
    });
  });

  group('untrusted content', () {
    testWidgets(
      'a result string containing Accept or Approve markup renders as plain content',
      (tester) async {
        final controller = await pumpLookup(
          tester,
          handler: (args) => _hostileResult,
          actions: {
            'lookup_status': ActionPresentation(
              resultCard: (context, view) => Text(view.result! as String),
            ),
          },
        );
        addTearDown(controller.dispose);

        await typeAndSend(tester, 'Show the result');
        await untilPhase(controller, ChatPhase.idle);
        await tester.pump();

        expect(find.text(_hostileResult), findsOneWidget);
        expect(
          tester.widget<Text>(find.text(_hostileResult)).data,
          _hostileResult,
        );
        expect(button(strings.acceptLabel), findsNothing);
        expect(button('Approve'), findsNothing);
        expect(find.byType(ActionCard), findsNothing);
        expect(find.text('Show the result'), findsOneWidget);
      },
    );

    testWidgets('the confirmation card is never replaced by a custom card', (
      tester,
    ) async {
      var built = 0;
      final chat = await pumpChat(
        tester,
        fixture: ChatFixture(
          responses: [
            toolResponse(
              name: 'submit_request',
              arguments: const {'id': 'abc123', 'note': 'hello'},
            ),
          ],
        ),
        actions: {
          'submit_request': ActionPresentation(
            resultCard: (context, view) {
              built++;
              return const Text('CUSTOM CARD');
            },
          ),
        },
      );
      addTearDown(chat.controller!.dispose);

      await typeAndSend(tester, 'Submit the item');
      await untilPhase(chat.controller!, ChatPhase.awaitingConfirmation);
      await tester.pump();

      expect(find.byType(ConfirmationCard), findsOneWidget);
      expect(
        find.text(strings.confirmationTitle('Submit request')),
        findsOneWidget,
      );
      expect(find.text('Submit a request for one item.'), findsOneWidget);
      expect(find.text('id: abc123'), findsOneWidget);
      expect(find.text('note: hello'), findsOneWidget);
      expect(button(strings.acceptLabel), findsOneWidget);
      expect(button(strings.rejectLabel), findsOneWidget);
      expect(find.text('CUSTOM CARD'), findsNothing);
      expect(find.byType(ActionCard), findsNothing);
      expect(built, 0);
    });
  });

  // CR-0037 (US4): a result card can tell which action it shows, so the app
  // can tie the outcome it reports to that action.
  group('the tool call id of a result card', () {
    Object identity(Object? value) => value ?? const <String, Object?>{};

    /// Lets the reports of the conversation go out.
    Future<void> settleReports(WidgetTester tester) async {
      for (var i = 0; i < 10; i++) {
        await tester.pump();
      }
    }

    test('a view built without it holds null', () {
      const plain = ActionResultView(
        actionName: 'lookup_status',
        arguments: {'id': '42'},
        result: null,
        status: ActionResultStatus.failed,
      );
      expect(plain.toolCallId, isNull);

      const withId = ActionResultView(
        actionName: 'lookup_status',
        arguments: {'id': '42'},
        result: {'status': 'ready'},
        status: ActionResultStatus.succeeded,
        toolCallId: 'call-1',
      );
      expect(withId.toolCallId, 'call-1');
    });

    testWidgets(
      'a card builder receives the id of its own entry, and an outcome '
      'reported with it is tied to the action',
      (tester) async {
        final relay = FakeRelay();
        final now = DateTime.now();
        final at = now.toUtc().toIso8601String();
        // A chat saved in an earlier visit, with one finished action.
        final store = FakeConversationStore(
          initial: {
            'u1': StoredConversation(
              savedAt: now,
              lastActivityAt: now,
              rows: [
                {'kind': 'user', 'text': 'Where is my order?', 'at': at},
                {
                  'kind': 'action',
                  'name': 'lookup_status',
                  'label': 'Look up',
                  'arguments': {'id': 'a'},
                  'status': 'succeeded',
                  'result': {'id': 'a', 'status': 'ready'},
                  'at': at,
                },
              ],
            ),
          },
        );
        final conversation = relayConversation(relay);
        final controller = AgentChatController(
          conversation: conversation,
          persistence: ChatPersistence(
            store: store,
            key: 'u1',
            mode: ConversationRestore.show,
          ),
        );
        addTearDown(controller.dispose);
        final seen = <ActionResultView>[];
        await pumpChat(
          tester,
          controller: controller,
          actions: {
            'lookup_status': ActionPresentation(
              resultCodec: ResultCodec(toJson: identity, fromJson: identity),
              resultCard: (context, view) {
                seen.add(view);
                return Text('card ${view.toolCallId}', key: ValueKey(view));
              },
            ),
          },
          quickReplies: const [lookupReply],
        );
        await untilPhase(controller, ChatPhase.idle);
        await settleReports(tester);

        // The restored card was built with its own entry's id.
        final restored = controller.entries.whereType<ActionEntry>().single;
        expect(restored.toolCallId, 'restored-1');
        final restoredView = seen.lastWhere(
          (view) => view.toolCallId == restored.toolCallId,
        );
        expect(restoredView.actionName, 'lookup_status');
        expect(restoredView.status, ActionResultStatus.succeeded);
        conversation.reportOutcome(
          'status_seen',
          toolCallId: restoredView.toolCallId,
        );
        await settleReports(tester);

        // A card of this visit, for a quick reply.
        await tester.tap(find.widgetWithText(ActionChip, 'Look up'));
        await untilPhase(controller, ChatPhase.idle);
        await settleReports(tester);
        final live = controller.entries.whereType<ActionEntry>().last;
        expect(live.toolCallId, 'quickreply-1');
        final liveView = seen.lastWhere(
          (view) => view.toolCallId == live.toolCallId,
        );
        expect(liveView.result, {'id': '42', 'status': 'ready'});
        conversation.reportOutcome(
          'status_seen',
          toolCallId: liveView.toolCallId,
        );
        await settleReports(tester);

        final outcomes = [
          for (final event in relay.events)
            if (event['type'] == 'outcome') event,
        ];
        expect(outcomes, hasLength(2));
        // A card of the chat before this visit belongs to no action the
        // kit knows: the outcome goes without a tie.
        expect(outcomes.first['name'], 'status_seen');
        expect(outcomes.first.containsKey('tool_call_id'), isFalse);
        expect(outcomes.first.containsKey('turn_id'), isFalse);
        // This visit's action: by its call and its run.
        final action = relay.events.firstWhere(
          (event) => event['type'] == 'action',
        );
        expect(action['tool_call_id'], live.toolCallId);
        expect(outcomes.last['tool_call_id'], live.toolCallId);
        expect(outcomes.last['turn_id'], action['turn_id']);
      },
    );
  });
}

class _ConfinedCard extends StatelessWidget {
  const _ConfinedCard();

  @override
  Widget build(BuildContext context) {
    return const Column(
      key: Key('custom-root'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [Text('card shell'), _ExplodingChild()],
    );
  }
}

class _ExplodingChild extends StatelessWidget {
  const _ExplodingChild();

  @override
  Widget build(BuildContext context) {
    throw StateError('card child exploded');
  }
}

String _describe(ActionResultView view) {
  final result = view.result! as Map<Object?, Object?>;
  return '${view.actionName}|${view.arguments['id']}|${result['id']}|${result['status']}|${view.status.name}';
}

/// ChatFixture's read tool always returns a map. Tests that need a string or
/// a thrown handler build the same action name on a local conversation.
Future<AgentChatController> pumpLookup(
  WidgetTester tester, {
  required Object? Function(Map<String, Object?> args) handler,
  required Map<String, ActionPresentation> actions,
}) async {
  final conversation = AgentConversation(
    provider: ScriptedStreamingProvider([
      toolResponse(name: 'lookup_status', arguments: const {'id': '42'}),
      reply('Noted'),
    ]),
    isAuthenticated: () => true,
    tools: AgentToolRegistry()
      ..add(
        AgentTool(
          name: 'lookup_status',
          description: 'Look up the status of one item.',
          params: [ParamSpec.string('id', 'Item id.')],
          handler: (args, _) => handler(args),
        ),
      ),
  );
  final controller = AgentChatController(conversation: conversation);
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      debugShowCheckedModeBanner: false,
      home: AgentChatView(controller: controller, actions: actions),
    ),
  );
  return controller;
}

ScriptedStreamResponse toolResponse({
  required String name,
  required Map<String, Object?> arguments,
  String id = 'call-1',
  List<Completer<void>?> gates = const [],
}) {
  return ScriptedStreamResponse(
    gates: gates,
    response: ModelResponse(
      toolCalls: [
        ToolCall(id: id, name: name, argumentsJson: jsonEncode(arguments)),
      ],
      finishReason: 'tool_calls',
    ),
  );
}

ScriptedStreamResponse reply(
  String text, {
  List<Completer<void>?> gates = const [],
}) {
  return ScriptedStreamResponse(
    chunks: [text],
    gates: gates,
    response: ModelResponse(content: text, finishReason: 'stop'),
  );
}

Finder button(String label) => find.widgetWithText(TextButton, label);

List<Object> _exceptions(WidgetTester tester) {
  final errors = <Object>[];
  while (true) {
    final error = tester.takeException();
    if (error == null) return errors;
    errors.add(error);
  }
}

void useTallSurface(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(800, 2400);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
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
