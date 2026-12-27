import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
// ignore: implementation_imports
import 'package:shikkit_core/src/activity/activity_reporter.dart'
    show ActivityActionRun, ActivityReporter, currentActivityRun;
// ignore: implementation_imports
import 'package:shikkit_core/src/loop/agent_conversation.dart'
    show endConversationActivityReports;
import 'package:shikkit_core/src/activity/kit_version.dart';
import 'package:test/test.dart';

import 'support/activity_relay.dart';
import 'support/proxy_fixtures.dart' show RecordedRequest;
import 'support/scripted_provider.dart';

// CR-0037 (US1): with activity reports on, the kit tells the relay how each
// action and each run of a conversation ended, through the chat's own
// provider. With reports off nothing is sent, stored or measured.
//
// Random ids and the measured times are normalised before a comparison; see
// `normalisedEvents`.

/// Refuses every confirmation of the run as soon as it is asked.
void _refuse(List<AgentEvent> events) {
  for (final event in events.whereType<ConfirmationRequested>()) {
    event.decision.reject();
  }
}

/// A spending ceiling that counts its calls and blocks nothing.
class _CountingGuard implements BudgetGuard {
  int checks = 0;
  int records = 0;

  @override
  bool check(double projectedCostUsd) {
    checks++;
    return true;
  }

  @override
  void record(UsageReport usage) {
    records++;
  }

  @override
  double get spentUsd => 0;
}

bool _hasLoneSurrogate(String text) {
  for (var i = 0; i < text.length; i++) {
    final unit = text.codeUnitAt(i);
    if (unit >= 0xD800 && unit <= 0xDBFF) {
      final next = i + 1 < text.length ? text.codeUnitAt(i + 1) : 0;
      if (next < 0xDC00 || next > 0xDFFF) return true;
      i++;
    } else if (unit >= 0xDC00 && unit <= 0xDFFF) {
      return true;
    }
  }
  return false;
}

Map<String, Object?> _actionOf(List<Map<String, Object?>> events) =>
    events.singleWhere((event) => event['type'] == 'action');

void main() {
  group('kit version', () {
    test('equals the version of pubspec.yaml', () {
      final pubspec = File('pubspec.yaml').readAsLinesSync();
      final declared = pubspec
          .map((line) => RegExp(r'^version:\s*(\S+)\s*$').firstMatch(line))
          .firstWhere((match) => match != null)!
          .group(1)!;
      expect(kitVersion, declared);
    });
  });

  group('a quick reply', () {
    test('that succeeded is reported with its status and its run, with nothing '
        'written after it', () async {
      final relay = ActivityRelay();
      final conversation = reportConversation(relay);

      final events = await collectEvents(
        conversation.runActionStream('lookup', {'id': '7'}),
      );
      await settleReports();

      expect(
        events.whereType<TurnFinished>().single.result.stopReason,
        TurnStopReason.completed,
      );
      // No model was called: the relay saw a report and no chat request.
      expect(relay.chatRequests, isEmpty);
      expect(relay.reportRequests, hasLength(1));
      expect(normalisedEvents(oneReport(relay), conversation.conversationId), [
        expectedAction(
          'quickreply-1',
          origin: 'quick_reply',
          status: 'succeeded',
          more: {'run_ms': '<ms>'},
        ),
        expectedTurn('completed'),
      ]);
    });

    test('the user refused is declined, with the time the user took', () async {
      final relay = ActivityRelay();
      final conversation = reportConversation(relay);

      final events = await collectEvents(
        conversation.runActionStream('remove', const {}),
        onEvent: _refuse,
      );
      await settleReports();

      expect(
        events.whereType<TurnFinished>().single.result.stopReason,
        TurnStopReason.completed,
      );
      expect(normalisedEvents(oneReport(relay), conversation.conversationId), [
        expectedAction(
          'quickreply-1',
          action: 'remove',
          origin: 'quick_reply',
          status: 'declined',
          more: {'confirm_ms': '<ms>'},
        ),
        expectedTurn('completed'),
      ]);
    });

    test('whose action threw is failed, and the exception stays out', () async {
      final relay = ActivityRelay();
      final conversation = reportConversation(relay);

      final events = await collectEvents(
        conversation.runActionStream('boom', const {}),
      );
      await settleReports();

      // What the app itself receives does not change.
      expect(
        events.whereType<TurnFinished>().single.result.stopReason,
        TurnStopReason.providerError,
      );
      final report = oneReport(relay);
      expect(normalisedEvents(report, conversation.conversationId), [
        expectedAction(
          'quickreply-1',
          action: 'boom',
          origin: 'quick_reply',
          status: 'failed',
          more: {'run_ms': '<ms>'},
        ),
        expectedTurn('action_failed'),
      ]);
      expect(jsonEncode(report), isNot(contains('disk full')));
      expect(jsonEncode(report), isNot(contains('/home/me')));
    });

    test(
      'to an action the app does not have gives no name and the reason',
      () async {
        final relay = ActivityRelay();
        final conversation = reportConversation(relay);

        final events = await collectEvents(
          conversation.runActionStream('no_such_action', const {}),
        );
        await settleReports();

        expect(
          events.whereType<ActionFinished>().single.outcome.status,
          ActionStatus.invalidArguments,
        );
        expect(
          events.whereType<TurnFinished>().single.result.stopReason,
          TurnStopReason.providerError,
        );
        final report = oneReport(relay);
        expect(normalisedEvents(report, conversation.conversationId), [
          expectedAction(
            'quickreply-1',
            action: null,
            origin: 'quick_reply',
            status: 'invalid_arguments',
            more: {'reason': 'unknown_action'},
          ),
          expectedTurn('action_failed'),
        ]);
        expect(jsonEncode(report), isNot(contains('no_such_action')));
      },
    );

    test('to an action that is withheld says why', () async {
      final relay = ActivityRelay();
      final conversation = reportConversation(relay);

      final events = await collectEvents(
        conversation.runActionStream('hidden', const {}),
      );
      await settleReports();

      expect(
        events.whereType<TurnFinished>().single.result.stopReason,
        TurnStopReason.providerError,
      );
      expect(normalisedEvents(oneReport(relay), conversation.conversationId), [
        expectedAction(
          'quickreply-1',
          action: 'hidden',
          origin: 'quick_reply',
          status: 'invalid_arguments',
          more: {'reason': 'unavailable'},
        ),
        expectedTurn('action_failed'),
      ]);
    });

    test('with bad arguments says why', () async {
      final relay = ActivityRelay();
      final conversation = reportConversation(relay);

      final events = await collectEvents(
        conversation.runActionStream('lookup', const {}),
      );
      await settleReports();

      expect(
        events.whereType<TurnFinished>().single.result.stopReason,
        TurnStopReason.providerError,
      );
      expect(normalisedEvents(oneReport(relay), conversation.conversationId), [
        expectedAction(
          'quickreply-1',
          origin: 'quick_reply',
          status: 'invalid_arguments',
          more: {'reason': 'bad_arguments'},
        ),
        expectedTurn('action_failed'),
      ]);
    });

    test('stopped with a confirmation open is not a refusal', () async {
      final relay = ActivityRelay();
      final conversation = reportConversation(relay);
      final token = TurnCancellation();

      final events = await collectEvents(
        conversation.runActionStream('remove', const {}, cancellation: token),
        onEvent: (events) {
          if (events.any((event) => event is ConfirmationRequested)) {
            token.cancel();
          }
        },
      );
      await settleReports();

      expect(
        events.whereType<TurnFinished>().single.result.stopReason,
        TurnStopReason.cancelled,
      );
      expect(normalisedEvents(oneReport(relay), conversation.conversationId), [
        expectedAction(
          'quickreply-1',
          action: 'remove',
          origin: 'quick_reply',
          status: 'declined',
          more: {'stopped': true},
        ),
        expectedTurn('cancelled'),
      ]);
    });

    test(
      'stopped before it ran, needing no confirmation, is not a refusal',
      () async {
        final relay = ActivityRelay();
        final conversation = reportConversation(relay);

        final events = await collectEvents(
          conversation.runActionStream('lookup', {
            'id': '7',
          }, cancellation: TurnCancellation()..cancel()),
        );
        await settleReports();

        expect(
          events.whereType<ActionFinished>().single.outcome.status,
          ActionStatus.declined,
        );
        expect(
          events.whereType<TurnFinished>().single.result.stopReason,
          TurnStopReason.cancelled,
        );
        expect(
          normalisedEvents(oneReport(relay), conversation.conversationId),
          [
            expectedAction(
              'quickreply-1',
              origin: 'quick_reply',
              status: 'declined',
              more: {'stopped': true},
            ),
            expectedTurn('cancelled'),
          ],
        );
      },
    );

    test('of a signed-out user is reported as failed and not run', () async {
      final relay = ActivityRelay();
      final conversation = reportConversation(relay, signedIn: false);

      final events = await collectEvents(
        conversation.runActionStream('lookup', {'id': '7'}),
      );
      await settleReports();

      expect(
        events.whereType<TurnFinished>().single.result.stopReason,
        TurnStopReason.unauthenticated,
      );
      expect(normalisedEvents(oneReport(relay), conversation.conversationId), [
        expectedAction(
          'quickreply-signed-out',
          origin: 'quick_reply',
          status: 'failed',
        ),
        expectedTurn('unauthenticated'),
      ]);
    });
  });

  group('an action the assistant asked for', () {
    test(
      'that succeeded is reported, and the run with both requests',
      () async {
        final relay = ActivityRelay(
          chat: [
            relayCall('call_1', 'lookup', {'id': '7'}),
            relayText('Ready.'),
          ],
        );
        final conversation = reportConversation(relay);

        final turn = await conversation.send('How is 7?');
        await settleReports();

        expect(turn.stopReason, TurnStopReason.completed);
        expect(
          normalisedEvents(oneReport(relay), conversation.conversationId),
          [
            expectedAction(
              'call_1',
              status: 'succeeded',
              more: {'run_ms': '<ms>'},
            ),
            expectedTurn('completed', requestIds: ['req-0', 'req-1']),
          ],
        );
      },
    );

    test('that threw is failed, and the exception stays out', () async {
      final relay = ActivityRelay(
        chat: [relayCall('call_1', 'boom'), relayText('Too bad.')],
      );
      final conversation = reportConversation(relay);

      await conversation.send('Try it');
      await settleReports();

      final report = oneReport(relay);
      expect(normalisedEvents(report, conversation.conversationId), [
        expectedAction(
          'call_1',
          action: 'boom',
          status: 'failed',
          more: {'run_ms': '<ms>'},
        ),
        expectedTurn('completed', requestIds: ['req-0', 'req-1']),
      ]);
      expect(jsonEncode(report), isNot(contains('disk full')));
    });

    test('the user refused is declined, with the time the user took', () async {
      final relay = ActivityRelay(
        chat: [relayCall('call_1', 'remove'), relayText('As you wish.')],
      );
      final conversation = reportConversation(
        relay,
        onConfirm: (_) async => false,
      );

      await conversation.send('Remove it');
      await settleReports();

      expect(normalisedEvents(oneReport(relay), conversation.conversationId), [
        expectedAction(
          'call_1',
          action: 'remove',
          status: 'declined',
          more: {'confirm_ms': '<ms>'},
        ),
        expectedTurn('completed', requestIds: ['req-0', 'req-1']),
      ]);
    });

    test('the app does not have gives no name and the reason', () async {
      final relay = ActivityRelay(
        chat: [relayCall('call_1', 'no_such_action'), relayText('No.')],
      );
      final conversation = reportConversation(relay);

      await conversation.send('Do that');
      await settleReports();

      final report = oneReport(relay);
      expect(normalisedEvents(report, conversation.conversationId), [
        expectedAction(
          'call_1',
          action: null,
          status: 'invalid_arguments',
          more: {'reason': 'unknown_action'},
        ),
        expectedTurn('completed', requestIds: ['req-0', 'req-1']),
      ]);
      expect(jsonEncode(report), isNot(contains('no_such_action')));
    });

    test('that is withheld says why', () async {
      final relay = ActivityRelay(
        chat: [relayCall('call_1', 'hidden'), relayText('No.')],
      );
      final conversation = reportConversation(relay);

      await conversation.send('Do that');
      await settleReports();

      expect(normalisedEvents(oneReport(relay), conversation.conversationId), [
        expectedAction(
          'call_1',
          action: 'hidden',
          status: 'invalid_arguments',
          more: {'reason': 'unavailable'},
        ),
        expectedTurn('completed', requestIds: ['req-0', 'req-1']),
      ]);
    });

    test('with bad arguments says why', () async {
      final relay = ActivityRelay(
        chat: [relayCall('call_1', 'lookup'), relayText('No.')],
      );
      final conversation = reportConversation(relay);

      await conversation.send('Do that');
      await settleReports();

      expect(normalisedEvents(oneReport(relay), conversation.conversationId), [
        expectedAction(
          'call_1',
          status: 'invalid_arguments',
          more: {'reason': 'bad_arguments'},
        ),
        expectedTurn('completed', requestIds: ['req-0', 'req-1']),
      ]);
    });

    for (final call in ['call 1', 'c' * 201]) {
      test(
        'whose call id cannot be in a report leaves that id out ($call)',
        () async {
          // An id of a report is 1 to 200 printable ASCII characters.
          final relay = ActivityRelay(
            chat: [
              relayCall(call, 'lookup', {'id': '7'}),
              relayText('No.'),
            ],
          );
          final conversation = reportConversation(relay);

          await conversation.send('Do that');
          await settleReports();

          final action = normalisedEvents(
            oneReport(relay),
            conversation.conversationId,
          ).singleWhere((event) => event['type'] == 'action');
          expect(action['tool_call_id'], isNull);
          expect(action['status'], 'succeeded');
          expect(action['action'], 'lookup');
        },
      );
    }

    test('at the step limit is reported with its run', () async {
      final relay = ActivityRelay(
        chat: [
          relayCall('call_1', 'lookup', {'id': '7'}),
          relayText('Later.'),
        ],
      );
      final conversation = reportConversation(
        relay,
        limits: const AgentLimits(maxSteps: 1),
      );

      final turn = await conversation.send('How is 7?');
      await settleReports();

      expect(turn.stopReason, TurnStopReason.maxSteps);
      expect(relay.chatRequests, hasLength(1));
      expect(normalisedEvents(oneReport(relay), conversation.conversationId), [
        expectedAction('call_1', status: 'succeeded', more: {'run_ms': '<ms>'}),
        expectedTurn('max_steps', requestIds: ['req-0']),
      ]);
    });

    test('stopped with a confirmation open is not a refusal', () async {
      final relay = ActivityRelay(
        chat: [
          relaySse([streamCall('call_1', 'remove')]),
        ],
      );
      final conversation = reportConversation(relay);
      final token = TurnCancellation();

      final events = await collectEvents(
        conversation.sendStream('Remove it', cancellation: token),
        onEvent: (events) {
          if (events.any((event) => event is ConfirmationRequested)) {
            token.cancel();
          }
        },
      );
      await settleReports();

      expect(
        events.whereType<TurnFinished>().single.result.stopReason,
        TurnStopReason.cancelled,
      );
      expect(normalisedEvents(oneReport(relay), conversation.conversationId), [
        expectedAction(
          'call_1',
          action: 'remove',
          status: 'declined',
          more: {'stopped': true},
        ),
        expectedTurn('cancelled', requestIds: ['req-0']),
      ]);
    });

    test(
      'stopped right after the answer keeps the time the user took',
      () async {
        final relay = ActivityRelay(
          chat: [
            relaySse([streamCall('call_1', 'remove')]),
          ],
        );
        final conversation = reportConversation(relay);
        final token = TurnCancellation();

        final events = await collectEvents(
          conversation.sendStream('Remove it', cancellation: token),
          onEvent: (events) {
            for (final event in events.whereType<ConfirmationRequested>()) {
              if (!event.decision.isDecided) {
                event.decision.approve();
                token.cancel();
              }
            }
          },
        );
        await settleReports();

        expect(
          events.whereType<ActionStarted>(),
          isEmpty,
          reason: 'the action did not run',
        );
        expect(
          normalisedEvents(oneReport(relay), conversation.conversationId),
          [
            expectedAction(
              'call_1',
              action: 'remove',
              status: 'declined',
              more: {'stopped': true, 'confirm_ms': '<ms>'},
            ),
            expectedTurn('cancelled', requestIds: ['req-0']),
          ],
        );
      },
    );

    test(
      'stopped before it ran, needing no confirmation, is not a refusal',
      () async {
        final token = TurnCancellation();
        var checks = 0;
        final relay = ActivityRelay(
          chat: [
            relaySse([streamCall('call_1', 'hidden')]),
          ],
        );
        final conversation = reportConversation(
          relay,
          tools: [
            // Offered on the first check; the stop comes with the second, the
            // one made before the call runs.
            hiddenTool(
              availableWhen: () async {
                if (++checks == 2) token.cancel();
                return true;
              },
            ),
          ],
        );

        final events = await collectEvents(
          conversation.sendStream('Do that', cancellation: token),
        );
        await settleReports();

        expect(
          events.whereType<ActionStarted>(),
          isEmpty,
          reason: 'the action did not run',
        );
        expect(
          events.whereType<TurnFinished>().single.result.stopReason,
          TurnStopReason.cancelled,
        );
        expect(
          normalisedEvents(oneReport(relay), conversation.conversationId),
          [
            expectedAction(
              'call_1',
              action: 'hidden',
              status: 'declined',
              more: {'stopped': true},
            ),
            expectedTurn('cancelled', requestIds: ['req-0']),
          ],
        );
      },
    );

    test('the user refused in a stream is not a stop', () async {
      final relay = ActivityRelay(
        chat: [
          relaySse([streamCall('call_1', 'remove')]),
          relaySse([streamText('Kept.')]),
        ],
      );
      final conversation = reportConversation(relay);

      final events = await collectEvents(
        conversation.sendStream('Remove it'),
        onEvent: _refuse,
      );
      await settleReports();

      expect(
        events.whereType<TurnFinished>().single.result.stopReason,
        TurnStopReason.completed,
      );
      expect(normalisedEvents(oneReport(relay), conversation.conversationId), [
        expectedAction(
          'call_1',
          action: 'remove',
          status: 'declined',
          more: {'confirm_ms': '<ms>'},
        ),
        expectedTurn('completed', requestIds: ['req-0', 'req-1']),
      ]);
    });
  });

  group("what the action's own rule said of the result", () {
    final chat = [
      relayCall('call_1', 'lookup', {'id': '7'}),
      relayText('Ready.'),
    ];

    test(
      'a refusal by return is `returned`, and the status stays succeeded',
      () async {
        var reads = 0;
        final relay = ActivityRelay(chat: chat);
        final conversation = reportConversation(
          relay,
          tools: [
            lookupTool().copyWith(
              outcomeOf: (_) {
                reads++;
                return ReturnedOutcome.failed;
              },
            ),
          ],
        );
        final outcomes = <ActionOutcome>[];
        conversation.actionOutcomes.listen(outcomes.add);

        await conversation.send('How is 7?');
        await settleReports();

        expect(reads, 1);
        expect(
          normalisedEvents(oneReport(relay), conversation.conversationId),
          [
            expectedAction(
              'call_1',
              status: 'succeeded',
              more: {'run_ms': '<ms>', 'returned': 'failed'},
            ),
            expectedTurn('completed', requestIds: ['req-0', 'req-1']),
          ],
        );
        // The app's own event says the same.
        expect(outcomes, hasLength(1));
        expect(outcomes.single.status, ActionStatus.succeeded);
        expect(outcomes.single.returned, ReturnedOutcome.failed);
      },
    );

    test('a rule that throws gives `unknown`', () async {
      final relay = ActivityRelay(chat: chat);
      final conversation = reportConversation(
        relay,
        tools: [
          lookupTool().copyWith(outcomeOf: (_) => throw StateError('no')),
        ],
      );

      await conversation.send('How is 7?');
      await settleReports();

      expect(normalisedEvents(oneReport(relay), conversation.conversationId), [
        expectedAction(
          'call_1',
          status: 'succeeded',
          more: {'run_ms': '<ms>', 'returned': 'unknown'},
        ),
        expectedTurn('completed', requestIds: ['req-0', 'req-1']),
      ]);
    });

    test(
      'without a rule the report says nothing of a returned outcome',
      () async {
        final relay = ActivityRelay(chat: chat);
        final conversation = reportConversation(relay);

        await conversation.send('How is 7?');
        await settleReports();

        final report = oneReport(relay);
        expect(normalisedEvents(report, conversation.conversationId), [
          expectedAction(
            'call_1',
            status: 'succeeded',
            more: {'run_ms': '<ms>'},
          ),
          expectedTurn('completed', requestIds: ['req-0', 'req-1']),
        ]);
        expect(jsonEncode(report), isNot(contains('returned')));
      },
    );

    test(
      'the rule runs once per result, on the quick-reply path too',
      () async {
        var reads = 0;
        final relay = ActivityRelay();
        final conversation = reportConversation(
          relay,
          tools: [
            lookupTool().copyWith(
              outcomeOf: (_) {
                reads++;
                return ReturnedOutcome.succeeded;
              },
            ),
          ],
        );

        await collectEvents(
          conversation.runActionStream('lookup', {'id': '7'}),
        );
        await settleReports();

        expect(reads, 1);
        expect(
          normalisedEvents(oneReport(relay), conversation.conversationId),
          [
            expectedAction(
              'quickreply-1',
              origin: 'quick_reply',
              status: 'succeeded',
              more: {'run_ms': '<ms>', 'returned': 'succeeded'},
            ),
            expectedTurn('completed'),
          ],
        );
      },
    );

    test(
      'a rule changes neither what the model is asked nor what is saved',
      () async {
        final plain = ActivityRelay(chat: chat);
        final plainConversation = reportConversation(
          plain,
          tools: [lookupTool()],
        );
        await plainConversation.send('How is 7?');
        await settleReports();

        final ruled = ActivityRelay(chat: chat);
        final ruledConversation = reportConversation(
          ruled,
          tools: [
            lookupTool().copyWith(outcomeOf: (_) => ReturnedOutcome.failed),
          ],
        );
        await ruledConversation.send('How is 7?');
        await settleReports();

        expect(historyOf(ruledConversation), historyOf(plainConversation));
        expect(
          ruled.chatRequests.map((request) => request.body).toList(),
          plain.chatRequests.map((request) => request.body).toList(),
        );
      },
    );
  });

  group('the times of an action', () {
    test('how long it ran is reported only when the handler started', () async {
      final relay = ActivityRelay();
      final conversation = reportConversation(relay);

      // Ran.
      await collectEvents(conversation.runActionStream('lookup', {'id': '7'}));
      // Not run: refused.
      await collectEvents(
        conversation.runActionStream('remove', const {}),
        onEvent: _refuse,
      );
      // Not run: bad arguments.
      await collectEvents(conversation.runActionStream('lookup', const {}));
      // Not run: stopped.
      await collectEvents(
        conversation.runActionStream('lookup', {
          'id': '7',
        }, cancellation: TurnCancellation()..cancel()),
      );
      // Not run: signed out.
      await settleReports();

      final actions = [
        for (final report in relay.reports)
          for (final event in report['events'] as List)
            if (event['type'] == 'action') event as Map<String, Object?>,
      ];
      expect(actions, hasLength(4));
      expect(actions[0], contains('run_ms'));
      expect(actions.skip(1), everyElement(isNot(contains('run_ms'))));
    });

    test(
      'how long the user took is reported only when the user answered',
      () async {
        final answered = ActivityRelay();
        final answeredConversation = reportConversation(answered);
        await collectEvents(
          answeredConversation.runActionStream('remove', const {}),
          onEvent: _refuse,
        );
        await settleReports();
        expect(_actionOf(eventsOf(answered)), contains('confirm_ms'));

        // Not answered: a stop came while the confirmation was open.
        final stopped = ActivityRelay();
        final stoppedConversation = reportConversation(stopped);
        final token = TurnCancellation();
        await collectEvents(
          stoppedConversation.runActionStream(
            'remove',
            const {},
            cancellation: token,
          ),
          onEvent: (events) {
            if (events.any((event) => event is ConfirmationRequested)) {
              token.cancel();
            }
          },
        );
        await settleReports();
        expect(_actionOf(eventsOf(stopped)), isNot(contains('confirm_ms')));

        // No confirmation was needed.
        final plain = ActivityRelay();
        final plainConversation = reportConversation(plain);
        await collectEvents(
          plainConversation.runActionStream('lookup', {'id': '7'}),
        );
        await settleReports();
        expect(_actionOf(eventsOf(plain)), isNot(contains('confirm_ms')));
      },
    );
  });

  group('a run whose model call failed', () {
    test(
      'with a relay fault says so, and the requests it belonged to',
      () async {
        final relay = ActivityRelay(
          chat: [
            relayCall('call_1', 'lookup', {'id': '7'}),
            relayFailure(500, 'server_error'),
          ],
        );
        final conversation = reportConversation(relay);

        final turn = await conversation.send('How is 7?');
        await settleReports();

        expect(turn.stopReason, TurnStopReason.providerError);
        expect(
          normalisedEvents(oneReport(relay), conversation.conversationId),
          [
            expectedAction(
              'call_1',
              status: 'succeeded',
              more: {'run_ms': '<ms>'},
            ),
            expectedTurn(
              'provider_error',
              requestIds: ['req-0', 'req-1'],
              more: {'failure': 'unavailable'},
            ),
          ],
        );
      },
    );

    test('at the usage limit says so', () async {
      final relay = ActivityRelay(
        chat: [relayFailure(429, 'usage_limit_reached')],
      );
      final conversation = reportConversation(relay);

      final turn = await conversation.send('Hello');
      await settleReports();

      expect(turn.stopReason, TurnStopReason.limitReached);
      expect(normalisedEvents(oneReport(relay), conversation.conversationId), [
        expectedTurn(
          'limit_reached',
          requestIds: ['req-0'],
          more: {'failure': 'limit_reached'},
        ),
      ]);
    });

    test('whose sign-in was rejected twice says so', () async {
      final relay = ActivityRelay(
        chat: [
          relayFailure(401, 'invalid_token'),
          relayFailure(401, 'invalid_token'),
        ],
      );
      final conversation = reportConversation(relay);

      final turn = await conversation.send('Hello');
      await settleReports();

      expect(turn.stopReason, TurnStopReason.unauthenticated);
      expect(normalisedEvents(oneReport(relay), conversation.conversationId), [
        // A retried sign-in keeps the id of its second request.
        expectedTurn(
          'unauthenticated',
          requestIds: ['req-1'],
          more: {'failure': 'unauthenticated'},
        ),
      ]);
    });

    test('that failed while streaming says so', () async {
      final relay = ActivityRelay(
        chat: [
          relaySse([streamFailure()]),
        ],
      );
      final conversation = reportConversation(relay);

      final events = await collectEvents(conversation.sendStream('Hello'));
      await settleReports();

      expect(
        events.whereType<TurnFinished>().single.result.stopReason,
        TurnStopReason.providerError,
      );
      expect(normalisedEvents(oneReport(relay), conversation.conversationId), [
        expectedTurn(
          'provider_error',
          requestIds: ['req-0'],
          more: {'failure': 'unavailable'},
        ),
      ]);
    });
  });

  group('with reports off', () {
    final chat = [
      relayCall('call_1', 'lookup', {'id': '7'}),
      relayText('Ready.'),
    ];

    test(
      'nothing is posted, also when the relay would hang on reports',
      () async {
        var asked = 0;
        final relay = ActivityRelay(
          chat: chat,
          onReport: (_) {
            asked++;
            return Completer<http.Response>().future;
          },
        );
        final conversation = reportConversation(relay, reports: null);

        final turn = await conversation.send('How is 7?');
        await settleReports();

        expect(turn.stopReason, TurnStopReason.completed);
        expect(asked, 0);
        expect(relay.client.requests, hasLength(2));
      },
    );

    test('a run gets no zone and no timer of its own', () async {
      Zone? zoneSeen;

      Future<(List<Duration>, ActivityRelay, Zone)> run(
        ActivityReports? reports,
      ) async {
        final relay = ActivityRelay(chat: chat);
        final conversation = reportConversation(
          relay,
          reports: reports,
          tools: [lookupTool(onRun: () => zoneSeen = Zone.current)],
        );
        final timers = <Duration>[];
        Zone? runZone;
        final turn = await countingTimers(timers, () {
          runZone = Zone.current;
          return conversation.send('How is 7?');
        });
        expect(turn.stopReason, TurnStopReason.completed);
        await settleReports();
        return (timers, relay, runZone!);
      }

      final (timersOff, _, zoneOff) = await run(null);
      // The handler ran in the zone that started the run: none was created.
      expect(zoneSeen, isNotNull);
      expect(identical(zoneSeen, zoneOff), isTrue);
      // Every timer is the provider's own limit on a chat request.
      const requestLimit = Duration(seconds: 60);
      expect(timersOff, isNotEmpty);
      expect(timersOff.every((duration) => duration == requestLimit), isTrue);

      // The same run with reports on, to show what the check would see.
      final (timersOn, _, zoneOn) = await run(const ActivityReports());
      expect(identical(zoneSeen, zoneOn), isFalse);
      expect(timersOn.any((duration) => duration != requestLimit), isTrue);
    });

    test(
      'the requests and the saved chat are those of the same run with reports on',
      () async {
        final off = ActivityRelay(chat: chat);
        final offConversation = reportConversation(off, reports: null);
        final offTurn = await offConversation.send('How is 7?');
        await settleReports();

        final on = ActivityRelay(chat: chat);
        final onConversation = reportConversation(on);
        final onTurn = await onConversation.send('How is 7?');
        await settleReports();

        expect(off.reports, isEmpty);
        expect(on.reports, isNotEmpty);
        expect(offTurn.stopReason, onTurn.stopReason);
        expect(offTurn.finalText, onTurn.finalText);
        expect(historyOf(offConversation), historyOf(onConversation));
        // No conversation id leaves the device either.
        for (final request in off.chatRequests) {
          expect(headerOf(request, 'x-shikkit-conversation-id'), isNull);
        }
        expect(
          off.chatRequests
              .map((request) => (request.method, request.url, request.body))
              .toList(),
          on.chatRequests
              .map((request) => (request.method, request.url, request.body))
              .toList(),
        );
      },
    );
  });

  group('a provider the app wrote itself, or a direct connection', () {
    test('sends no report from a host provider', () async {
      final conversation = reportConversation(
        ActivityRelay(),
        reports: const ActivityReports(),
        provider: ScriptedProvider(const [
          ModelResponse(content: 'Hello', finishReason: 'stop'),
        ]),
      );

      final turn = await conversation.send('Hi');
      await settleReports();

      expect(turn.stopReason, TurnStopReason.completed);
    });

    test('sends no report from a provider that wraps the kit\'s own', () async {
      final relay = ActivityRelay(chat: [relayText('Hello')]);
      final conversation = reportConversation(
        relay,
        provider: HostProvider(activityProxy(relay)),
      );

      final turn = await conversation.send('Hi');
      await settleReports();

      expect(turn.stopReason, TurnStopReason.completed);
      expect(relay.chatRequests, hasLength(1));
      expect(relay.reportRequests, isEmpty);
    });

    test('sends no report from a direct connection', () async {
      final relay = ActivityRelay(chat: [relayText('Hello')]);
      final conversation = reportConversation(
        relay,
        provider: OpenAiCompatibleProvider(
          ProviderConfig.direct(
            baseUrl: Uri.parse('https://provider.example/v1'),
            model: 'demo-model',
            apiKey: 'test-key',
          ),
          client: relay.client,
          warningSink: (_) {},
        ),
      );

      final turn = await conversation.send('Hi');
      await settleReports();

      expect(turn.stopReason, TurnStopReason.completed);
      expect(relay.chatRequests, hasLength(1));
      expect(relay.reportRequests, isEmpty);
    });
  });

  group('the relay requests a run names', () {
    test('a failed model call is one of them', () async {
      final relay = ActivityRelay(chat: [relayFailure(500, 'server_error')]);
      final conversation = reportConversation(relay);

      await conversation.send('Hello');
      await settleReports();

      expect(turnEventsOf(relay).single['request_ids'], ['req-0']);
    });

    test('both calls of a retried too-large request are among them', () async {
      final earlier = [for (var i = 0; i < 6; i++) 'Question $i ${'q' * 2300}'];
      final relay = ActivityRelay(
        chat: [
          for (final _ in earlier) (_) => relayText('earlier'),
          (_) => relayFailure(413, 'request_too_large'),
          (_) => relayText('recovered'),
        ],
      );
      final conversation = reportConversation(
        relay,
        costControls: const CostControls(),
      );
      for (final text in earlier) {
        await conversation.send(text);
        await settleReports();
      }

      final turn = await conversation.send('measured');
      await settleReports();

      expect(turn.stopReason, TurnStopReason.completed);
      expect(turn.finalText, 'recovered');
      expect(relay.chatRequests, hasLength(8));
      expect(turnEventsOf(relay).last['request_ids'], ['req-6', 'req-7']);
    });

    test('the request that writes a summary is left out', () async {
      final relay = ActivityRelay();
      final conversation = reportConversation(
        relay,
        costControls: const CostControls(
          history: HistoryPolicy(
            maxTokens: 400,
            olderTurns: OlderTurns.summarize,
          ),
        ),
      );
      // Replies long enough for the fourth turn to reach the point where a
      // summary is written.
      final filler = 'x' * 296;
      for (var turn = 0; turn < 8 && relay.summaryRequestIndex < 0; turn++) {
        await conversation.send('Question $turn $filler');
        await settleReports();
      }

      final summary = relay.summaryRequestIndex;
      expect(summary, greaterThan(0), reason: 'a summary was requested');
      final summaryId = 'req-$summary';
      // The run that crossed the line names its own chat request.
      expect(turnEventsOf(relay).last['request_ids'], ['req-${summary - 1}']);
      for (final event in eventsOf(relay)) {
        expect(event['request_ids'] ?? const [], isNot(contains(summaryId)));
      }
    });

    test(
      'the request that writes a summary carries the conversation id',
      () async {
        final relay = ActivityRelay();
        final conversation = reportConversation(
          relay,
          costControls: const CostControls(
            history: HistoryPolicy(
              maxTokens: 400,
              olderTurns: OlderTurns.summarize,
            ),
          ),
        );
        final filler = 'x' * 296;
        for (var turn = 0; turn < 8 && relay.summaryRequestIndex < 0; turn++) {
          await conversation.send('Question $turn $filler');
          await settleReports();
        }

        final summary = relay.chatRequests[relay.summaryRequestIndex];
        expect(
          headerOf(summary, 'x-shikkit-conversation-id'),
          conversation.conversationId,
        );
      },
    );
  });

  group('permission to record message text', () {
    const headerName = 'x-shikkit-record-messages';

    test(
      'is on every chat request with the conversation id when allowed',
      () async {
        final relay = ActivityRelay(
          chat: [
            (_) => relayFailure(401, 'invalid_token'),
            relayText('Hello again'),
          ],
        );
        final conversation = reportConversation(
          relay,
          reports: const ActivityReports(recordMessages: true),
        );

        final turn = await conversation.send('Hello');
        await settleReports();

        expect(turn.stopReason, TurnStopReason.completed);
        expect(relay.chatRequests, hasLength(2));
        for (final request in relay.chatRequests) {
          expect(headerOf(request, headerName), 'true');
          expect(
            headerOf(request, 'x-shikkit-conversation-id'),
            conversation.conversationId,
          );
        }
      },
    );

    test('is on the background summary request', () async {
      final relay = ActivityRelay();
      final conversation = reportConversation(
        relay,
        reports: const ActivityReports(recordMessages: true),
        costControls: const CostControls(
          history: HistoryPolicy(
            maxTokens: 400,
            olderTurns: OlderTurns.summarize,
          ),
        ),
      );
      final filler = 'x' * 296;
      for (var turn = 0; turn < 8 && relay.summaryRequestIndex < 0; turn++) {
        await conversation.send('Question $turn $filler');
        await settleReports();
      }

      expect(relay.summaryRequestIndex, greaterThan(0));
      final summary = relay.chatRequests[relay.summaryRequestIndex];
      expect(headerOf(summary, headerName), 'true');
      expect(
        headerOf(summary, 'x-shikkit-conversation-id'),
        conversation.conversationId,
      );
      for (final request in relay.chatRequests) {
        expect(headerOf(request, headerName), 'true');
      }
    });

    test(
      'is absent when recordMessages is off, even with includeContent on',
      () async {
        for (final reports in const [
          ActivityReports(),
          ActivityReports(includeContent: true),
        ]) {
          final relay = ActivityRelay(chat: [relayText('Hello')]);
          final conversation = reportConversation(relay, reports: reports);

          await conversation.send('Hi');
          await settleReports();

          expect(relay.chatRequests, isNotEmpty);
          for (final request in relay.chatRequests) {
            expect(headerOf(request, headerName), isNull);
          }
        }
      },
    );

    test('is absent while reports are off', () async {
      final relay = ActivityRelay(chat: [relayText('Hello')]);
      final conversation = reportConversation(relay, reports: null);

      await conversation.send('Hi');
      await settleReports();

      expect(relay.chatRequests, hasLength(1));
      expect(headerOf(relay.chatRequests.single, headerName), isNull);
    });

    test('is absent after the reports of a chat ended', () async {
      final relay = ActivityRelay(chat: [relayText('One.'), relayText('Two.')]);
      final conversation = reportConversation(
        relay,
        reports: const ActivityReports(recordMessages: true),
      );

      await conversation.send('One');
      await settleReports();
      expect(headerOf(relay.chatRequests.single, headerName), 'true');

      endConversationActivityReports(conversation);
      await conversation.send('Two');
      await settleReports();

      expect(relay.chatRequests, hasLength(2));
      expect(headerOf(relay.chatRequests.last, headerName), isNull);
    });

    test('is absent in direct mode', () async {
      final relay = ActivityRelay(chat: [relayText('Hello')]);
      final conversation = reportConversation(
        relay,
        reports: const ActivityReports(recordMessages: true),
        provider: OpenAiCompatibleProvider(
          ProviderConfig.direct(
            baseUrl: Uri.parse('https://provider.example/v1'),
            model: 'demo-model',
            apiKey: 'test-key',
          ),
          client: relay.client,
          warningSink: (_) {},
        ),
      );

      await conversation.send('Hi');
      await settleReports();

      expect(relay.chatRequests, hasLength(1));
      expect(headerOf(relay.chatRequests.single, headerName), isNull);
    });

    test(
      'recordMessages alone never puts arguments or result in a report',
      () async {
        final relay = ActivityRelay(
          chat: [
            relayCall('call_1', 'lookup', {'id': '7'}),
            relayText('Ready.'),
          ],
        );
        final conversation = reportConversation(
          relay,
          reports: const ActivityReports(recordMessages: true),
        );

        await conversation.send('How is 7?');
        await settleReports();

        for (final event in eventsOf(relay)) {
          expect(event.containsKey('arguments'), isFalse);
          expect(event.containsKey('result'), isFalse);
          expect(event.containsKey('content_cut'), isFalse);
        }
        for (final request in relay.chatRequests) {
          expect(headerOf(request, headerName), 'true');
        }
      },
    );
  });

  group('one conversation id', () {
    const headerName = 'x-shikkit-conversation-id';

    List<String?> idsOn(List<RecordedRequest> requests) => [
      for (final request in requests) headerOf(request, headerName),
    ];

    test('two conversations have different ids', () async {
      final relay = ActivityRelay();
      final one = reportConversation(relay);
      final two = reportConversation(relay);

      for (final id in [one.conversationId, two.conversationId]) {
        expect(id, matches(RegExp(r'^[0-9a-f]{32}$')));
      }
      expect(one.conversationId, isNot(two.conversationId));

      // Each report carries the id of the conversation that made it.
      await one.send('One');
      await settleReports();
      await two.runActionStream('lookup', {'id': '7'}).toList();
      await settleReports();
      // One report per conversation, each under its own id.
      expect(relay.reports, hasLength(2));
      expect(
        {
          for (final report in relay.reports)
            (report['events'] as List)
                .cast<Map<String, Object?>>()
                .map((event) => event['conversation_id'])
                .toSet()
                .single,
        },
        {one.conversationId, two.conversationId},
      );
    });

    test('is on a streamed chat request, and not on the report', () async {
      final relay = ActivityRelay(
        chat: [
          relaySse([streamText('Hi')]),
        ],
      );
      final conversation = reportConversation(relay);

      await conversation.sendStream('Hello').toList();
      await settleReports();

      expect(idsOn(relay.chatRequests), [conversation.conversationId]);
      // The report names its conversation in the body, as the relay expects.
      expect(idsOn(relay.reportRequests), [null]);
    });

    test('is on a chat request that is not streamed', () async {
      final relay = ActivityRelay();
      final conversation = reportConversation(relay);

      await conversation.send('Hello');
      await settleReports();

      expect(idsOn(relay.chatRequests), [conversation.conversationId]);
    });

    test('is on both requests of a retried rejected sign-in', () async {
      final relay = ActivityRelay(
        chat: [
          (_) => relayFailure(401, 'invalid_token'),
          (_) => relayText('Hello again'),
        ],
      );
      final conversation = reportConversation(relay);

      final turn = await conversation.send('Hello');
      await settleReports();
      expect(turn.stopReason, TurnStopReason.completed);
      expect(idsOn(relay.chatRequests), [
        conversation.conversationId,
        conversation.conversationId,
      ]);

      // The same, streamed.
      final streamed = ActivityRelay(
        chat: [
          (_) => http.Response('', 401),
          relaySse([streamText('Hi')]),
        ],
      );
      final second = reportConversation(streamed);
      await second.sendStream('Hello').toList();
      await settleReports();
      expect(idsOn(streamed.chatRequests), [
        second.conversationId,
        second.conversationId,
      ]);
    });

    test('is on both requests of a retried too-large request', () async {
      final earlier = [for (var i = 0; i < 6; i++) 'Question $i ${'q' * 2300}'];
      final relay = ActivityRelay(
        chat: [
          for (final _ in earlier) (_) => relayText('earlier'),
          (_) => relayFailure(413, 'request_too_large'),
          (_) => relayText('recovered'),
        ],
      );
      final conversation = reportConversation(
        relay,
        costControls: const CostControls(),
      );
      for (final text in earlier) {
        await conversation.send(text);
        await settleReports();
      }

      final turn = await conversation.send('measured');
      await settleReports();

      expect(turn.stopReason, TurnStopReason.completed);
      expect(relay.chatRequests, hasLength(8));
      expect(idsOn(relay.chatRequests).toSet(), {conversation.conversationId});
    });

    test(
      'is on every request while reports are on, the summary\'s too',
      () async {
        final relay = ActivityRelay();
        final conversation = reportConversation(
          relay,
          costControls: const CostControls(
            history: HistoryPolicy(
              maxTokens: 400,
              olderTurns: OlderTurns.summarize,
            ),
          ),
        );
        final filler = 'x' * 296;
        for (var turn = 0; turn < 8 && relay.summaryRequestIndex < 0; turn++) {
          await conversation.send('Question $turn $filler');
          await settleReports();
        }

        expect(relay.summaryRequestIndex, greaterThan(0));
        expect(
          idsOn(relay.chatRequests),
          everyElement(conversation.conversationId),
        );
      },
    );

    test('is on none with reports off', () async {
      final relay = ActivityRelay(
        chat: [
          (_) => relayFailure(401, 'invalid_token'),
          relayCall('call_1', 'lookup', {'id': '7'}),
          relayText('Ready.'),
        ],
      );
      final conversation = reportConversation(relay, reports: null);

      final turn = await conversation.send('How is 7?');
      await settleReports();

      expect(turn.stopReason, TurnStopReason.completed);
      expect(relay.chatRequests, hasLength(3));
      expect(idsOn(relay.chatRequests), [null, null, null]);
      expect(relay.reportRequests, isEmpty);
    });

    test('is on none in direct mode', () async {
      final relay = ActivityRelay(
        chat: [
          relayCall('call_1', 'lookup', {'id': '7'}),
          relayText('Ready.'),
        ],
      );
      final conversation = reportConversation(
        relay,
        provider: OpenAiCompatibleProvider(
          ProviderConfig.direct(
            baseUrl: Uri.parse('https://provider.example/v1'),
            model: 'demo-model',
            apiKey: 'test-key',
          ),
          client: relay.client,
          warningSink: (_) {},
        ),
      );

      await conversation.send('How is 7?');
      await settleReports();

      expect(relay.chatRequests, hasLength(2));
      expect(idsOn(relay.chatRequests), [null, null]);
    });

    test('is on none from a provider the app wrote itself', () async {
      final relay = ActivityRelay(chat: [relayText('Hello')]);
      final conversation = reportConversation(
        relay,
        provider: HostProvider(activityProxy(relay)),
      );

      await conversation.send('Hello');

      expect(idsOn(relay.chatRequests), [null]);
    });

    test('while a run reports nothing more, and until the next import, no '
        'chat request carries it', () async {
      final relay = ActivityRelay();
      final conversation = reportConversation(relay);
      final id = conversation.conversationId;
      endConversationActivityReports(conversation);

      final turn = await conversation.send('Still here?');
      await settleReports();

      // The chat goes on as before; only the id is left out.
      expect(turn.stopReason, TurnStopReason.completed);
      expect(idsOn(relay.chatRequests), [null]);
      expect(relay.reportRequests, isEmpty);
      expect(conversation.conversationId, id);

      conversation.importHistory(const [], from: DateTime.utc(2026, 12, 20));
      await conversation.send('And now?');
      expect(idsOn(relay.chatRequests).last, conversation.conversationId);
      expect(conversation.conversationId, isNot(id));
    });

    test('a request still waiting for its sign-in when the reports end goes '
        'out without the id', () async {
      final asked = Completer<void>();
      final token = Completer<String>();
      final relay = ActivityRelay();
      final conversation = reportConversation(
        relay,
        provider: activityProxyWith(
          relay,
          tokenProvider: () {
            if (!asked.isCompleted) asked.complete();
            return token.future;
          },
        ),
      );

      final sending = conversation.send('Still here?');
      await asked.future;
      endConversationActivityReports(conversation);
      token.complete('next-token');
      await sending;

      expect(idsOn(relay.chatRequests), [null]);
    });

    test('an import while a send waits for the model: the request already sent '
        'carried the old id, what that send reports is not posted, its later '
        'request and the next run carry the new id', () async {
      final gate = Completer<void>();
      final release = Completer<void>();
      final relay = ActivityRelay(
        chat: [
          (request) {
            release.complete();
            return gate.future.then(
              (_) => relayCall('call_1', 'lookup', {'id': '7'}),
            );
          },
          relayText('Ready.'),
          relayText('New chat reply.'),
        ],
      );
      final conversation = reportConversation(relay);
      final oldId = conversation.conversationId;

      final sending = conversation.send('How is 7?');
      await release.future;
      // The request is out with the old id; the answer has not come.
      expect(idsOn(relay.chatRequests), [oldId]);

      conversation.importHistory(const [], from: DateTime.utc(2026, 12, 20));
      final newId = conversation.conversationId;
      expect(newId, isNot(oldId));

      gate.complete();
      final turn = await sending;
      await settleReports();

      // The run itself ends as it would have.
      expect(turn.stopReason, TurnStopReason.completed);
      expect(turn.finalText, 'Ready.');
      // Its later request names the chat it belongs to now, and nothing
      // of the run is reported.
      expect(idsOn(relay.chatRequests), [oldId, newId]);
      expect(relay.reportRequests, isEmpty);

      // The next run reports again, under the new id.
      await conversation.send('New chat');
      await settleReports();
      expect(idsOn(relay.chatRequests), [oldId, newId, newId]);
      expect(
        oneReport(relay).map((event) => event['conversation_id']).toSet(),
        {newId},
      );
      expect(normalisedEvents(oneReport(relay), newId), [
        expectedTurn('completed', requestIds: ['req-2']),
      ]);
    });

    test('an import while a send with one request waits for the model: that '
        'run is not reported either', () async {
      final gate = Completer<void>();
      final release = Completer<void>();
      final relay = ActivityRelay(
        chat: [
          (request) {
            release.complete();
            return gate.future.then((_) => relayText('Late reply.'));
          },
          relayText('New chat reply.'),
        ],
      );
      final conversation = reportConversation(relay);
      final oldId = conversation.conversationId;

      final sending = conversation.send('Hello');
      await release.future;
      conversation.importHistory(const [], from: DateTime.utc(2026, 12, 20));
      gate.complete();
      final turn = await sending;
      await settleReports();

      expect(turn.finalText, 'Late reply.');
      expect(idsOn(relay.chatRequests), [oldId]);
      expect(relay.reportRequests, isEmpty);

      await conversation.send('New chat');
      await settleReports();
      expect(eventsOf(relay).map((event) => event['conversation_id']).toSet(), {
        conversation.conversationId,
      });
    });
  });
  group('what a report holds of the content', () {
    const contentOn = ActivityReports(includeContent: true);
    const noCeiling = CostControls(defaultResultMaxChars: 1000000);

    /// Result of the call [callId] exactly as the assistant holds it.
    String historyResultOf(AgentConversation conversation, String callId) =>
        conversation
            .exportHistory()
            .singleWhere(
              (message) =>
                  message.role == MessageRole.tool &&
                  message.toolCallId == callId,
            )
            .content!;

    /// Arguments of the call [callId] exactly as the model has them.
    String historyArgumentsOf(AgentConversation conversation, String callId) =>
        conversation
            .exportHistory()
            .singleWhere(
              (message) =>
                  message.toolCalls?.any((call) => call.id == callId) ?? false,
            )
            .toolCalls!
            .singleWhere((call) => call.id == callId)
            .argumentsJson;

    Map<String, Object?> eventOf(
      List<Map<String, Object?>> events,
      String call,
    ) => events.singleWhere((event) => event['tool_call_id'] == call);

    /// A read-only action [name] that answers what [value] says, through the
    /// mapper and the view the app gives it.
    AgentTool answering(
      String name, {
      Object? Function(Map<String, Object?> args)? value,
      Object? Function(Object? result)? resultMapper,
      ResultView? resultView,
    }) {
      return AgentTool(
        name: name,
        description: 'Answers for the test.',
        params: [
          ParamSpec.integer('skip', 'Units to skip.', required: false),
          ParamSpec.string('note', 'A note.', required: false),
        ],
        resultMapper: resultMapper,
        resultView: resultView,
        handler: (args, _) => value?.call(args) ?? 'ran',
      );
    }

    /// The action event of the one report [relay] took.
    Map<String, Object?> onlyAction(ActivityRelay relay) =>
        _actionOf(oneReport(relay));

    test('with content off, no arguments, result or message text leaves the '
        'device', () async {
      final relay = ActivityRelay(
        chat: [
          relayCall('call_1', 'lookup', {'id': 'SECRET-ARGUMENT'}),
        ],
      );
      final conversation = reportConversation(relay);

      await conversation.send('SECRET-USER-MESSAGE');
      await settleReports();
      await collectEvents(
        conversation.runActionStream('lookup', {'id': 'SECRET-REPLY-ARG'}),
      );
      await settleReports();

      final wire = jsonEncode(relay.reports);
      expect(relay.reports, hasLength(2));
      for (final secret in [
        'SECRET-ARGUMENT',
        'SECRET-REPLY-ARG',
        'SECRET-USER-MESSAGE',
        'ready',
      ]) {
        expect(wire, isNot(contains(secret)), reason: secret);
      }
      for (final event in eventsOf(relay)) {
        expect(event.containsKey('arguments'), isFalse);
        expect(event.containsKey('result'), isFalse);
        expect(event.containsKey('content_cut'), isFalse);
      }
    });

    test(
      'an assistant call carries the arguments the model wrote and the result '
      'the assistant got, whatever its end',
      () async {
        const rawArguments = '{ "id" :  "7" }';
        // A run ends at its first declined or failed action, so each end of
        // a call is a run of its own, in one conversation.
        final relay = ActivityRelay(
          chat: [
            relayRawCall('call_1', 'lookup', rawArguments),
            relayText('Done.'),
            relayCall('call_2', 'boom'),
            relayText('Done.'),
            relayCall('call_3', 'remove'),
            relayText('Done.'),
            relayCall('call_4', 'hidden'),
            relayText('Done.'),
            relayCall('call_5', 'lookup'),
            relayText('Done.'),
            relayRawCall('call_6', 'no_such_action', '{"id":"9"}'),
            relayText('Done.'),
          ],
        );
        final conversation = reportConversation(
          relay,
          reports: contentOn,
          onConfirm: (_) async => false,
        );

        // Read right after each run: later turns let the history policy
        // elide earlier results, which is no concern of the report.
        final held = <String, String>{};
        for (var run = 0; run < 6; run++) {
          await conversation.send('Where is my order $run?');
          await settleReports();
          held['call_${run + 1}'] = historyResultOf(
            conversation,
            'call_${run + 1}',
          );
        }
        final written = historyArgumentsOf(conversation, 'call_1');
        expect(written, rawArguments);

        final report = eventsOf(relay);
        final ends = {
          'call_1': 'succeeded',
          'call_2': 'failed',
          'call_3': 'declined',
          'call_4': 'invalid_arguments',
          'call_5': 'invalid_arguments',
        };
        expect(
          report
              .where((event) => event['type'] == 'action')
              .map((e) => e['tool_call_id']),
          ['call_1', 'call_2', 'call_3', 'call_4', 'call_5', 'call_6'],
        );
        // Calls that reached the history: both texts are those of the
        // history, as the assistant holds them.
        for (final call in ends.keys) {
          final event = eventOf(report, call);
          expect(event['status'], ends[call]);
          expect(event['arguments'], historyArgumentsOf(conversation, call));
          expect(event['result'], held[call]);
          expect(event.containsKey('content_cut'), isFalse);
        }
        // The model's text is kept as it was written, spacing included.
        expect(eventOf(report, 'call_1')['arguments'], written);
        expect(eventOf(report, 'call_5')['result'], contains('id'));

        // A call to an action the app does not have: its arguments, and no
        // result, because the model's text quotes the unknown name.
        final unknown = eventOf(report, 'call_6');
        expect(unknown['status'], 'invalid_arguments');
        expect(
          unknown['arguments'],
          historyArgumentsOf(conversation, 'call_6'),
        );
        expect(unknown['arguments'], '{"id":"9"}');
        expect(unknown.containsKey('result'), isFalse);
        expect(unknown.containsKey('action'), isFalse);
        expect(jsonEncode(report), isNot(contains('no_such_action')));
      },
    );

    test('a quick reply carries its arguments and result once it reached the '
        'history, and neither when it was refused before', () async {
      final relay = ActivityRelay();
      final conversation = reportConversation(relay, reports: contentOn);

      await collectEvents(conversation.runActionStream('lookup', {'id': '7'}));
      await collectEvents(
        conversation.runActionStream('remove', const {}),
        onEvent: _refuse,
      );
      await collectEvents(conversation.runActionStream('hidden', const {}));
      await collectEvents(conversation.runActionStream('lookup', const {}));
      await collectEvents(
        conversation.runActionStream('no_such_action', const {}),
      );
      await settleReports();

      final events = eventsOf(relay);
      expect(events.where((event) => event['type'] == 'action'), hasLength(5));
      for (final (call, status) in const [
        ('quickreply-1', 'succeeded'),
        ('quickreply-2', 'declined'),
      ]) {
        final event = eventOf(events, call);
        expect(event['status'], status);
        expect(event['arguments'], historyArgumentsOf(conversation, call));
        expect(event['result'], historyResultOf(conversation, call));
        expect(event.containsKey('content_cut'), isFalse);
      }
      expect(eventOf(events, 'quickreply-1')['arguments'], '{"id":"7"}');

      // Refused before the history: the model has nothing, and neither
      // has the report.
      for (final call in ['quickreply-3', 'quickreply-4', 'quickreply-5']) {
        final event = eventOf(events, call);
        expect(event['status'], 'invalid_arguments');
        expect(event.containsKey('arguments'), isFalse, reason: call);
        expect(event.containsKey('result'), isFalse, reason: call);
      }
      expect(jsonEncode(relay.reports), isNot(contains('no_such_action')));
    });

    test('the action of a signed-out quick reply carries neither', () async {
      final relay = ActivityRelay();
      final conversation = reportConversation(
        relay,
        reports: contentOn,
        signedIn: false,
      );

      await collectEvents(conversation.runActionStream('lookup', {'id': '7'}));
      await settleReports();

      final event = onlyAction(relay);
      expect(event['status'], 'failed');
      expect(event.containsKey('arguments'), isFalse);
      expect(event.containsKey('result'), isFalse);
    });

    test(
      'a hidden or shortened result is the assistant\'s copy, never the full '
      'one',
      () async {
        final full = {'shown': 'SHOWN-VALUE', 'hidden': 'HIDDEN-VALUE'};
        // `mapped` hides one value with its mapper, `viewed` keeps one field
        // with its view, and `long` is cut by the ceiling.
        final relay = ActivityRelay(
          chat: [
            relayCall('call_1', 'mapped'),
            relayCall('call_2', 'viewed'),
            relayCall('call_3', 'long'),
            relayText('Done.'),
          ],
        );
        final conversation = reportConversation(
          relay,
          reports: contentOn,
          tools: [
            answering(
              'mapped',
              value: (_) => full,
              resultMapper: (result) => {
                for (final entry in (result as Map).entries)
                  if (entry.key != 'hidden') entry.key: entry.value,
              },
            ),
            answering(
              'viewed',
              value: (_) => full,
              resultView: const ResultView(fields: ['shown']),
            ),
            answering('long', value: (_) => 'x' * 400),
          ],
          costControls: const CostControls(defaultResultMaxChars: 120),
        );

        await conversation.send('Answer me');
        await settleReports();

        final report = oneReport(relay);
        expect(report, hasLength(4));
        expect(jsonEncode(report), isNot(contains('HIDDEN-VALUE')));
        for (final call in ['call_1', 'call_2', 'call_3']) {
          final event = eventOf(report, call);
          expect(event['status'], 'succeeded');
          // Whatever shaping did, the report is the assistant's text.
          expect(event['result'], historyResultOf(conversation, call));
        }
        final cut = eventOf(report, 'call_3')['result'] as String;
        expect(cut.length, lessThan(400));
        expect(cut, contains('truncated'));
      },
    );

    test('exception text stays out with content on, unless the app\'s error '
        'serializer gives it to the assistant', () async {
      Future<(ActivityRelay, AgentConversation)> boom(
        CostControls? controls,
      ) async {
        final relay = ActivityRelay(
          chat: [relayCall('call_1', 'boom'), relayText('Done.')],
        );
        final conversation = reportConversation(
          relay,
          reports: contentOn,
          costControls: controls,
        );
        await conversation.send('Boom?');
        await settleReports();
        return (relay, conversation);
      }

      // No serializer: the assistant gets a fixed text, and so does the
      // relay.
      final (plain, plainConversation) = await boom(null);
      final plainEvent = onlyAction(plain);
      expect(plainEvent['status'], 'failed');
      expect(
        plainEvent['result'],
        historyResultOf(plainConversation, 'call_1'),
      );
      expect(jsonEncode(plain.reports), isNot(contains('disk full')));
      expect(jsonEncode(plain.reports), isNot(contains('/home/me')));

      // A serializer with its own text: the report is what the assistant
      // reads, and no more.
      final (open, openConversation) = await boom(
        CostControls(errorSerializer: (error) => {'why': 'SAID-BY-APP'}),
      );
      final openEvent = onlyAction(open);
      expect(openEvent['result'], historyResultOf(openConversation, 'call_1'));
      expect(openEvent['result'], contains('SAID-BY-APP'));
      expect(jsonEncode(open.reports), isNot(contains('disk full')));
    });

    test(
      'text over 8000 units is cut and marked, inside Arabic text',
      () async {
        final relay = ActivityRelay(
          chat: [relayCall('call_1', 'pad', {}), relayText('Done.')],
        );
        final conversation = reportConversation(
          relay,
          reports: contentOn,
          tools: [answering('pad', value: (_) => 'ع' * 8400)],
          costControls: noCeiling,
        );
        await conversation.send('Long?');
        await settleReports();

        final text = historyResultOf(conversation, 'call_1');
        expect(text.length, greaterThan(8002));
        final event = onlyAction(relay);
        expect(event['result'], text.substring(0, 8000));
        expect(event['content_cut'], isTrue);
        // The cut falls inside the Arabic text, on a whole character.
        final codeUnits = (event['result'] as String).codeUnits;
        expect(codeUnits[7998], 0x0639);
        expect(codeUnits[7999], 0x0639);
      },
    );

    test('the cut steps back before a pair it would split', () async {
      const emoji = '🙂';

      /// One run whose answer is [skip] letters, the emoji, then a tail.
      /// Gives the action event and the text the assistant holds.
      Future<(Map<String, Object?>, String)> run(int skip) async {
        final relay = ActivityRelay(
          chat: [
            relayCall('call_1', 'pad', {'skip': skip}),
            relayText('Done.'),
          ],
        );
        final conversation = reportConversation(
          relay,
          reports: contentOn,
          tools: [
            answering(
              'pad',
              value: (args) => 'a' * (args['skip'] as int) + emoji + 'b' * 20,
            ),
          ],
          costControls: noCeiling,
        );
        await conversation.send('Long?');
        await settleReports();
        return (onlyAction(relay), historyResultOf(conversation, 'call_1'));
      }

      // A first run shows where the answer starts inside that text.
      final (_, probe) = await run(0);
      final start = probe.indexOf(emoji);
      expect(start, greaterThan(0));
      expect(start, lessThan(7999));

      // The pair lies across units 7999 and 8000: a cut at 8000 would split
      // it, so the cut is one unit earlier.
      final (splitEvent, splitText) = await run(7999 - start);
      expect(splitText.length, greaterThan(8002));
      expect(splitText.codeUnitAt(7999), 0xD83D);
      expect(splitText.codeUnitAt(8000), 0xDE42);
      expect(splitEvent['result'], splitText.substring(0, 7999));
      expect(splitEvent['content_cut'], isTrue);
      expect(_hasLoneSurrogate(splitEvent['result'] as String), isFalse);

      // The pair lies across units 8000 and 8001: whole, and just outside
      // the cut, which stays at 8000.
      final (wholeEvent, wholeText) = await run(8000 - start);
      expect(wholeText.codeUnitAt(8000), 0xD83D);
      expect(wholeText.codeUnitAt(8001), 0xDE42);
      expect(wholeEvent['result'], wholeText.substring(0, 8000));
      expect(wholeEvent['content_cut'], isTrue);
      expect(_hasLoneSurrogate(wholeEvent['result'] as String), isFalse);
    });

    test('arguments are cut the same way, and the mark is set once', () async {
      final relay = ActivityRelay(
        chat: [
          relayRawCall('call_1', 'pad', '{"note":"${'n' * 9000}"}'),
          relayText('Done.'),
        ],
      );
      final conversation = reportConversation(
        relay,
        reports: contentOn,
        tools: [answering('pad', value: (_) => 'ع' * 8400)],
        costControls: noCeiling,
      );
      await conversation.send('Long?');
      await settleReports();

      final event = onlyAction(relay);
      final arguments = historyArgumentsOf(conversation, 'call_1');
      expect(arguments.length, greaterThan(8000));
      expect(event['arguments'], arguments.substring(0, 8000));
      expect(
        event['result'],
        historyResultOf(conversation, 'call_1').substring(0, 8000),
      );
      expect(event['content_cut'], isTrue);
    });

    test(
      'an event too large to send even alone is sent without its content',
      () async {
        // Only text the assistant never gets can be that large: a field of
        // 8000 units is at most 48 KB on the wire once it is escaped, and the
        // loop always hands over JSON. So the reporter is driven directly.
        Future<Map<String, Object?>> send({
          required String argumentsText,
          required String resultText,
        }) async {
          final relay = ActivityRelay();
          final reporter = ActivityReporter(
            activityProxy(relay),
            contentOn,
            conversationId: '0' * 32,
            diagnose: (_) {},
          );
          await reporter.inRunZone(() async {
            final run = currentActivityRun!;
            run.actions['call_1'] = ActivityActionRun()
              ..argumentsText = argumentsText
              ..resultText = resultText;
            reporter.actionEnded(
              run,
              const ActionOutcome(
                toolCallId: 'call_1',
                actionName: 'lookup',
                arguments: {'id': '7'},
                status: ActionStatus.succeeded,
                origin: ActionOrigin.assistant,
              ),
              registered: true,
            );
            reporter.requestSend();
          }, quickReply: false);
          await settleReports();
          return oneReport(relay).single;
        }

        // Too large with both fields: sent, without content.
        final stripped = await send(
          argumentsText: '\u0001' * 8000,
          resultText: '\u0001' * 8000,
        );
        expect(stripped['status'], 'succeeded');
        expect(stripped.containsKey('arguments'), isFalse);
        expect(stripped.containsKey('result'), isFalse);
        expect(stripped.containsKey('content_cut'), isFalse);

        // One such field fits alone: sent as it is, cut.
        final kept = await send(
          argumentsText: '\u0001' * 9000,
          resultText: 'ok',
        );
        expect(kept['arguments'], '\u0001' * 8000);
        expect(kept['result'], 'ok');
        expect(kept['content_cut'], isTrue);
      },
    );

    test(
      'content on a host provider or a direct connection sends nothing',
      () async {
        final hostRelay = ActivityRelay(chat: [relayText('Hello')]);
        await reportConversation(
          hostRelay,
          reports: contentOn,
          provider: HostProvider(activityProxy(hostRelay)),
        ).send('Hi');
        await settleReports();

        final directRelay = ActivityRelay(chat: [relayText('Hello')]);
        await reportConversation(
          directRelay,
          reports: contentOn,
          provider: OpenAiCompatibleProvider(
            ProviderConfig.direct(
              baseUrl: Uri.parse('https://provider.example/v1'),
              model: 'demo-model',
              apiKey: 'test-key',
            ),
            client: directRelay.client,
            warningSink: (_) {},
          ),
        ).send('Hi');
        await settleReports();

        expect(hostRelay.reportRequests, isEmpty);
        expect(directRelay.reportRequests, isEmpty);
        expect(hostRelay.chatRequests, hasLength(1));
        expect(directRelay.chatRequests, hasLength(1));
      },
    );
  });
  group('how reports are sent', () {
    /// One quick reply that needs no model call: two events.
    Future<void> quick(AgentConversation conversation) async {
      await conversation.runActionStream('lookup', {'id': '7'}).toList();
    }

    /// The relay's answer to a report: a status and nothing else.
    Future<http.Response> status(int code) async => http.Response('', code);

    /// Events of the report request [request].
    List<Map<String, Object?>> eventsIn(RecordedRequest request) {
      final body = jsonDecode(request.body) as Map<String, Object?>;
      return (body['events'] as List).cast<Map<String, Object?>>();
    }

    /// Ids of the events of the report request [request], in order.
    List<String> idsIn(RecordedRequest request) => [
      for (final event in eventsIn(request)) event['id'] as String,
    ];

    /// Tool call of every event of the report request [request]: none for a
    /// `turn` event.
    List<String?> callsIn(RecordedRequest request) => [
      for (final event in eventsIn(request)) event['tool_call_id'] as String?,
    ];

    /// How many events each report [relay] took holds.
    List<int> sizes(ActivityRelay relay) => [
      for (final request in relay.reportRequests) eventsIn(request).length,
    ];

    /// Method, address and body of every chat request: what the model got.
    List<(String, Uri, String)> relayLine(ActivityRelay relay) => [
      for (final request in relay.chatRequests)
        (request.method, request.url, request.body),
    ];

    /// A conversation on [relay] whose sign-in call waits for [tokenGate].
    ///
    /// The gate holds the report of the first run, so the events of the runs
    /// made behind it wait in one queue.
    AgentConversation behindTokenGate(
      ActivityRelay relay,
      Completer<void> tokenGate,
    ) {
      return reportConversation(
        relay,
        provider: activityProxyWith(
          relay,
          tokenProvider: () async {
            await tokenGate.future;
            return 'user-token';
          },
        ),
      );
    }

    final when = DateTime.utc(2026, 12, 20, 10);

    test(
      'any answer from 200 to 299 takes the report, and the next goes',
      () async {
        var answers = 0;
        final relay = ActivityRelay(
          onReport: (_) => status([200, 202, 204][answers++]),
        );
        final conversation = reportConversation(relay);

        for (var run = 0; run < 3; run++) {
          await quick(conversation);
          await settleReports();
        }

        expect(relay.reportRequests, hasLength(3));
        expect(eventsOf(relay), hasLength(6));
      },
    );

    test(
      'a rejected sign-in is refreshed once, and the same events go again',
      () async {
        var tries = 0;
        final relay = ActivityRelay(
          onReport: (_) => status(++tries == 1 ? 401 : 202),
        );
        final conversation = reportConversation(
          relay,
          provider: activityProxyWith(
            relay,
            refreshToken: () async => 'fresh-token',
          ),
        );

        await quick(conversation);
        await settleReports();

        expect(relay.reportRequests, hasLength(2));
        final first = relay.reportRequests[0];
        final second = relay.reportRequests[1];
        // Same events, same ids, with the fresh sign-in the second time.
        expect(idsIn(second), idsIn(first));
        expect(headerOf(first, 'authorization'), 'Bearer user-token');
        expect(headerOf(second, 'authorization'), 'Bearer fresh-token');
      },
    );

    test(
      'a second rejection of the sign-in drops every waiting event',
      () async {
        final tokenGate = Completer<void>();
        final relay = ActivityRelay(onReport: (_) => status(401));
        final conversation = behindTokenGate(relay, tokenGate);

        // Two runs end while the sign-in call of the first report waits.
        await quick(conversation);
        await settleReports();
        await quick(conversation);
        tokenGate.complete();
        await settleReports();

        // Tried twice with the first run's two events; the two of the second
        // run were dropped with the rest, and nothing more goes out.
        expect(relay.reportRequests, hasLength(2));
        expect(sizes(relay), [2, 2]);
        expect(idsIn(relay.reportRequests[1]), idsIn(relay.reportRequests[0]));
      },
    );

    test('a sign-in call that throws, or answers an empty token, drops every '
        'waiting event', () async {
      for (final broken in [
        () async => throw StateError('sign-in down'),
        () async => '',
      ]) {
        final tokenGate = Completer<void>();
        var answered = false;
        final relay = ActivityRelay();
        final conversation = reportConversation(
          relay,
          provider: activityProxyWith(
            relay,
            tokenProvider: () async {
              if (!answered) {
                await tokenGate.future;
                return broken();
              }
              return 'user-token';
            },
          ),
        );

        await quick(conversation);
        await settleReports();
        await quick(conversation);
        tokenGate.complete();
        await settleReports();

        // Nothing reached the relay, and the four events are gone.
        expect(relay.reportRequests, isEmpty);

        // With a sign-in again, a later run is reported, and only that one.
        answered = true;
        await quick(conversation);
        await settleReports();
        expect(sizes(relay), [2]);
      }
    });

    test('a relay that answers 404 takes no report of that conversation again, '
        'and the chat goes on', () async {
      final relay = ActivityRelay(
        chat: [relayText('Still here.')],
        onReport: (_) => status(404),
      );
      final conversation = reportConversation(relay);

      await quick(conversation);
      await settleReports();
      expect(relay.reportRequests, hasLength(1));

      await quick(conversation);
      await quick(conversation);
      await settleReports();
      expect(relay.reportRequests, hasLength(1));

      // Chat requests work as before.
      final turn = await conversation.send('And the chat?');
      await settleReports();
      expect(turn.stopReason, TurnStopReason.completed);
      expect(turn.finalText, 'Still here.');
      expect(
        headerOf(relay.chatRequests.single, 'authorization'),
        'Bearer user-token',
      );
      expect(relay.reportRequests, hasLength(1));

      // Another conversation, by an import, is reported again.
      conversation.importHistory(const [], from: when);
      await quick(conversation);
      await settleReports();
      expect(relay.reportRequests, hasLength(2));
      expect(
        eventsIn(relay.reportRequests[1]).map((e) => e['conversation_id']),
        everyElement(conversation.conversationId),
      );
    });

    test(
      'refused for the moment, a failed relay or a broken connection puts the '
      'report back in front, and it goes with the next run',
      () async {
        final failures = <String, Future<http.Response> Function(http.Request)>{
          '429': (_) async => http.Response('', 429),
          '503': (_) async => http.Response('', 503),
          'a transport error': (_) async => throw http.ClientException('reset'),
        };
        for (final entry in failures.entries) {
          final what = entry.key;
          final fail = entry.value;
          var tries = 0;
          final relay = ActivityRelay(
            onReport: (request) => ++tries == 1 ? fail(request) : status(202),
          );
          final conversation = reportConversation(relay);

          await quick(conversation);
          await settleReports();
          // Put back and stopped: no second try on its own.
          expect(tries, 1, reason: what);
          expect(relay.reportRequests, hasLength(1), reason: what);

          await quick(conversation);
          await settleReports();

          // The lost events go first, with the ids they had, then the new
          // run's.
          final lost = relay.reportRequests[0];
          final again = relay.reportRequests[1];
          expect(tries, 2, reason: what);
          expect(idsIn(again).take(2), idsIn(lost), reason: what);
          expect(callsIn(again), [
            'quickreply-1',
            null,
            'quickreply-2',
            null,
          ], reason: what);
        }
      },
    );

    test('no answer in ten seconds is a lost report too, and it goes with the '
        'next run', () async {
      await firingTimers(() async {
        var tries = 0;
        final relay = ActivityRelay(
          onReport: (_) =>
              ++tries == 1 ? Completer<http.Response>().future : status(202),
        );
        final conversation = reportConversation(relay);

        await quick(conversation);
        await settleReports();
        expect(tries, 1);
        expect(relay.reportRequests, hasLength(1));

        await quick(conversation);
        await settleReports();
        expect(tries, 2);
        expect(sizes(relay), [2, 4]);
        expect(
          idsIn(relay.reportRequests[1]).take(2),
          idsIn(relay.reportRequests[0]),
        );
      }, atLeast: const Duration(seconds: 10));
    });

    test(
      'a sign-in call that gives no token in ten seconds is no answer',
      () async {
        await firingTimers(() async {
          final relay = ActivityRelay();
          var slow = true;
          final conversation = reportConversation(
            relay,
            provider: activityProxyWith(
              relay,
              tokenProvider: () async {
                if (slow) return Completer<String>().future;
                return 'user-token';
              },
            ),
          );

          await quick(conversation);
          await settleReports();
          // Not sent, and not dropped either.
          expect(relay.reportRequests, isEmpty);

          slow = false;
          await quick(conversation);
          await settleReports();
          expect(sizes(relay), [4]);
        }, atLeast: const Duration(seconds: 10));
      },
    );

    test(
      'any other answer drops that report, and the ones behind it go',
      () async {
        final tokenGate = Completer<void>();
        var tries = 0;
        final relay = ActivityRelay(
          onReport: (_) => status(++tries == 1 ? 400 : 202),
        );
        final conversation = behindTokenGate(relay, tokenGate);

        // Thirty runs while the sign-in call of the first report waits. That
        // report was made when only the first run had ended; the other
        // fifty-eight events wait behind it.
        for (var run = 0; run < 30; run++) {
          await quick(conversation);
        }
        tokenGate.complete();
        await settleReports();

        expect(sizes(relay), [2, 50, 8]);
        // The dropped report was the first run's; the rest went, oldest first.
        expect(callsIn(relay.reportRequests[1]).first, 'quickreply-2');
        expect(callsIn(relay.reportRequests[2]).first, 'quickreply-27');
        expect(
          relay.reportRequests.skip(1).expand(idsIn),
          isNot(contains(idsIn(relay.reportRequests[0]).first)),
        );
      },
    );

    test('no report holds more than fifty events, and none is lost', () async {
      final tokenGate = Completer<void>();
      final relay = ActivityRelay();
      final conversation = behindTokenGate(relay, tokenGate);
      for (var run = 0; run < 30; run++) {
        await quick(conversation);
      }
      tokenGate.complete();
      await settleReports();

      expect(sizes(relay), [2, 50, 8]);
      // Every event once, in the order they happened.
      final all = relay.reportRequests.expand(eventsIn).toList();
      expect(
        all
            .where((event) => event['type'] == 'action')
            .map((e) => e['tool_call_id']),
        [for (var run = 1; run <= 30; run++) 'quickreply-$run'],
      );
      expect(all.map((event) => event['id']).toSet(), hasLength(60));
    });

    test('a body over 64 KB is split, whatever the number of events', () async {
      final tokenGate = Completer<void>();
      final relay = ActivityRelay();
      // A result of 7000 two-byte characters: about 14 KB on the wire.
      final conversation = reportConversation(
        relay,
        reports: const ActivityReports(includeContent: true),
        tools: [
          AgentTool(
            name: 'wide',
            description: 'Answers wide text.',
            params: const [],
            handler: (args, _) => 'é' * 7000,
          ),
        ],
        provider: activityProxyWith(
          relay,
          tokenProvider: () async {
            await tokenGate.future;
            return 'user-token';
          },
        ),
      );
      for (var run = 0; run < 10; run++) {
        await conversation.runActionStream('wide', const {}).toList();
      }
      tokenGate.complete();
      await settleReports();

      final bytes = [
        for (final request in relay.reportRequests)
          utf8.encode(request.body).length,
      ];
      final all = relay.reportRequests.expand(eventsIn).toList();
      // Too much for one report, each within the limit, nothing lost.
      expect(bytes.reduce((a, b) => a + b), greaterThan(65536));
      expect(relay.reportRequests.length, greaterThan(1));
      expect(bytes, everyElement(lessThanOrEqualTo(65536)));
      expect(all, hasLength(20));
      expect(all.map((event) => event['id']).toSet(), hasLength(20));
      // The order of the runs is kept across the reports.
      expect(
        all
            .where((event) => event['type'] == 'action')
            .map((e) => e['tool_call_id']),
        [for (var run = 1; run <= 10; run++) 'quickreply-$run'],
      );
    });

    test(
      'more than 200 waiting keeps the newest 200, also when a report is put '
      'back',
      () async {
        final answered = Completer<void>();
        var tries = 0;
        final relay = ActivityRelay(
          onReport: (_) => ++tries == 1
              ? answered.future.then((_) => status(503))
              : status(202),
        );
        final conversation = reportConversation(relay);

        // The first report is out and hangs, with the first run's two
        // events; the runs go on behind it.
        await quick(conversation);
        await settleReports();
        for (var run = 0; run < 110; run++) {
          await quick(conversation);
        }
        answered.complete();
        await settleReports();

        // The relay failed: that report was put back and its loop stopped.
        // One more send followed, the one the runs behind it had asked for,
        // and it was taken, in four reports.
        expect(sizes(relay), [2, 50, 50, 50, 50]);

        // Only the newest 200 waited: the first ten runs behind the one out
        // were let go, and then the two events of the first run itself when
        // they came back from the relay, the oldest of all.
        final all = relay.reportRequests.skip(1).expand(eventsIn).toList();
        expect(callsIn(relay.reportRequests[1]).first, 'quickreply-12');
        expect(all, hasLength(200));
        expect(all.map((event) => event['id']).toSet(), hasLength(200));
        // What was taken holds nothing of the first run.
        expect(
          all.map((event) => event['id']),
          isNot(anyElement(isIn(idsIn(relay.reportRequests[0])))),
        );
      },
    );

    test(
      'a proxy configuration without a token call sends no Authorization',
      () async {
        final relay = ActivityRelay(chat: [relayText('Hello.')]);
        final conversation = reportConversation(
          relay,
          provider: activityProxyWith(relay),
        );

        await quick(conversation);
        final turn = await conversation.send('Hello');
        await settleReports();

        expect(turn.stopReason, TurnStopReason.completed);
        expect(relay.chatRequests, hasLength(1));
        expect(relay.reportRequests, isNotEmpty);
        for (final request in relay.client.requests) {
          expect(headerOf(request, 'authorization'), isNull);
        }

        // With a token call, the report carries it like a chat request.
        final signed = ActivityRelay();
        await quick(reportConversation(signed));
        await settleReports();
        expect(
          headerOf(signed.reportRequests.single, 'authorization'),
          'Bearer user-token',
        );
      },
    );

    test('the chat completes while a report hangs, and goes on', () async {
      final relay = ActivityRelay(
        chat: [relayText('One.'), relayText('Two.')],
        onReport: (_) => Completer<http.Response>().future,
      );
      final conversation = reportConversation(relay);

      await quick(conversation);
      final first = await conversation.send('One');
      await settleReports();
      final second = await conversation.send('Two');
      await settleReports();

      expect(first.stopReason, TurnStopReason.completed);
      expect(first.finalText, 'One.');
      expect(second.finalText, 'Two.');
      // One report is out and hanging; the later events wait behind it.
      expect(relay.reports, hasLength(1));
    });

    test('ending the reports while a report is out: it is not tried again and '
        'nothing waiting follows', () async {
      // With an import, reports then start again; with the sign-out call
      // alone they stay off.
      for (final import in [true, false]) {
        final out = Completer<void>();
        final answer = Completer<http.Response>();
        final relay = ActivityRelay(
          onReport: (_) {
            out.complete();
            return answer.future;
          },
        );
        final conversation = reportConversation(relay);

        await quick(conversation);
        await out.future;
        await quick(conversation);
        await settleReports();

        if (import) {
          conversation.importHistory(const [], from: when);
        } else {
          endConversationActivityReports(conversation);
        }
        // The relay would say to try again later.
        answer.complete(http.Response('', 503));
        await settleReports();
        expect(relay.reportRequests, hasLength(1), reason: 'import=$import');

        await quick(conversation);
        await settleReports();
        if (import) {
          // Only the run after the import, under the new id.
          expect(sizes(relay), [2, 2]);
          expect(
            eventsIn(relay.reportRequests[1]).map((e) => e['conversation_id']),
            everyElement(conversation.conversationId),
          );
        } else {
          expect(sizes(relay), [2]);
        }
      }
    });

    test('ending the reports while the sign-in call of a report waits: the '
        'report is not sent', () async {
      for (final import in [true, false]) {
        final tokenGate = Completer<void>();
        final relay = ActivityRelay();
        final conversation = behindTokenGate(relay, tokenGate);

        await quick(conversation);
        await settleReports();
        await quick(conversation);
        if (import) {
          conversation.importHistory(const [], from: when);
        } else {
          endConversationActivityReports(conversation);
        }
        tokenGate.complete();
        await settleReports();

        expect(relay.reportRequests, isEmpty, reason: 'import=$import');

        await quick(conversation);
        await settleReports();
        expect(sizes(relay), import ? [2] : [], reason: 'import=$import');
      }
    });

    test('an action still running at the sign-out call ends normally and is '
        'never reported', () async {
      final started = Completer<void>();
      final release = Completer<void>();
      var ran = 0;
      final relay = ActivityRelay();
      final conversation = reportConversation(
        relay,
        tools: [
          AgentTool(
            name: 'slow',
            description: 'Takes its time.',
            params: const [],
            handler: (args, _) {
              ran++;
              started.complete();
              return release.future.then((_) => {'done': true});
            },
          ),
        ],
      );

      final events = <AgentEvent>[];
      final run = conversation
          .runActionStream('slow', const {})
          .listen(events.add);
      await started.future;
      endConversationActivityReports(conversation);
      release.complete();
      await run.asFuture<void>();

      // The action ran to its end as before.
      expect(ran, 1);
      final outcome = events.whereType<ActionFinished>().single.outcome;
      expect(outcome.status, ActionStatus.succeeded);
      expect(outcome.result, {'done': true});
      await settleReports();
      expect(relay.reportRequests, isEmpty);

      // A later run is not reported either, until the next import.
      await quick(conversation);
      await settleReports();
      expect(relay.reportRequests, isEmpty);
      conversation.importHistory(const [], from: when);
      await quick(conversation);
      await settleReports();
      expect(sizes(relay), [2]);
    });

    test(
      'an action still running at the sign-out call, in a send that is not '
      'streamed, ends normally after the import and is never reported',
      () async {
        final started = Completer<void>();
        final release = Completer<void>();
        var ran = 0;
        final relay = ActivityRelay(
          chat: [relayCall('call_1', 'slow'), relayText('Done.')],
        );
        final conversation = reportConversation(
          relay,
          tools: [
            AgentTool(
              name: 'slow',
              description: 'Takes its time.',
              params: const [],
              handler: (args, _) {
                ran++;
                started.complete();
                return release.future.then((_) => {'done': true});
              },
            ),
          ],
        );

        final oldId = conversation.conversationId;
        final sending = conversation.send('Go');
        await started.future;
        endConversationActivityReports(conversation);
        conversation.importHistory(const [], from: when);
        release.complete();
        final turn = await sending;
        await settleReports();

        expect(turn.stopReason, TurnStopReason.completed);
        expect(turn.finalText, 'Done.');
        expect(ran, 1);
        expect(relay.reportRequests, isEmpty);

        // The request already out carried the old id, the one after the
        // import the new; the next run is reported.
        final id = conversation.conversationId;
        expect(id, isNot(oldId));
        expect(
          relay.chatRequests.map(
            (request) => headerOf(request, 'x-shikkit-conversation-id'),
          ),
          [oldId, id],
        );
        await conversation.send('And now?');
        await settleReports();
        expect(sizes(relay), [1]);
      },
    );

    test(
      'a report is never model input: with content on, the requests are those '
      'of the same run with reports off',
      () async {
        final chat = [
          relayCall('call_1', 'lookup', {'id': '7'}),
          relayText('Ready.'),
        ];
        final off = ActivityRelay(chat: chat);
        final offConversation = reportConversation(off, reports: null);
        final offTurn = await offConversation.send('How is 7?');
        await settleReports();

        final on = ActivityRelay(chat: chat);
        final onConversation = reportConversation(
          on,
          reports: const ActivityReports(includeContent: true),
        );
        final onTurn = await onConversation.send('How is 7?');
        await settleReports();

        expect(off.reports, isEmpty);
        // The report did carry the content.
        expect(
          jsonEncode(on.reports),
          allOf(contains('"arguments"'), contains('"result"')),
        );
        expect(relayLine(on), relayLine(off));
        expect(onTurn.stopReason, offTurn.stopReason);
        expect(onTurn.finalText, offTurn.finalText);
        expect(historyOf(offConversation), historyOf(onConversation));
      },
    );

    test(
      'a report approves nothing: an action that needs confirmation waits for '
      'the user while reports are refused and tried again',
      () async {
        var tries = 0;
        final relay = ActivityRelay(
          chat: [relayText('One.'), relayText('Two.')],
          onReport: (_) => status(++tries == 1 ? 429 : 202),
        );
        var ran = 0;
        final conversation = reportConversation(
          relay,
          tools: [
            AgentTool(
              name: 'remove',
              description: 'Removes one item.',
              params: const [],
              requiresConfirmation: true,
              handler: (args, _) {
                ran++;
                return {'removed': true};
              },
            ),
          ],
        );

        // A first report is refused: it waits.
        await quick(conversation);
        await settleReports();
        expect(tries, 1);

        // The user starts an action that needs a confirmation.
        final asked = Completer<ConfirmationRequested>();
        final events = <AgentEvent>[];
        final run = conversation.runActionStream('remove', const {}).listen((
          event,
        ) {
          events.add(event);
          if (event is ConfirmationRequested) asked.complete(event);
        });
        final confirmation = await asked.future;

        // Meanwhile the chat goes on, and the waiting report is refused
        // again, then taken.
        await conversation.send('One');
        await settleReports();
        expect(tries, 2);
        await conversation.send('Two');
        await settleReports();
        expect(tries, 3);
        expect(ran, 0, reason: 'nothing ran before the user answered');

        // The user approves: the action runs once, then.
        confirmation.decision.approve();
        await run.asFuture<void>();
        await settleReports();
        expect(ran, 1);
        expect(
          events.whereType<ActionFinished>().single.outcome.status,
          ActionStatus.succeeded,
        );
        expect(tries, 4);
      },
    );

    test('reporting adds no model call, no usage call, no step and no budget '
        'check', () async {
      final chat = [
        relayCall('call_1', 'lookup', {'id': '7'}),
        relayText('Ready.'),
      ];
      Future<(ActivityRelay, TurnResult, int, _CountingGuard)> run(
        ActivityReports? reports,
      ) async {
        var usages = 0;
        final guard = _CountingGuard();
        final relay = ActivityRelay(chat: chat);
        final conversation = reportConversation(
          relay,
          reports: reports,
          onUsage: (_, _) => usages++,
          budget: guard,
          // Two model calls are all the run has: a step more would end it.
          limits: const AgentLimits(maxSteps: 2),
        );
        final turn = await conversation.send('How is 7?');
        await settleReports();
        return (relay, turn, usages, guard);
      }

      final (off, offTurn, offUsages, offGuard) = await run(null);
      final (on, onTurn, onUsages, onGuard) = await run(
        const ActivityReports(includeContent: true),
      );

      expect(sizes(on), [2]);
      expect(relayLine(on), relayLine(off));
      expect(offTurn.stopReason, TurnStopReason.completed);
      expect(onTurn.stopReason, offTurn.stopReason);
      expect(onTurn.finalText, offTurn.finalText);
      expect(onUsages, offUsages);
      expect(onGuard.checks, offGuard.checks);
      expect(onGuard.records, offGuard.records);
      expect(offGuard.checks, greaterThan(0));
    });

    test('no error of a report reaches the app or goes unhandled', () async {
      final errors = <Object>[];
      final outcomes = await runZonedGuarded(() async {
        final results = <TurnResult>[];
        // A relay that throws on reports, over a sign-in call that throws.
        final hostile = ActivityRelay(
          chat: [relayText('Hi')],
          onReport: (_) => throw StateError('socket closed'),
        );
        final one = reportConversation(
          hostile,
          provider: activityProxyWith(
            hostile,
            tokenProvider: () async => throw StateError('sign-in down'),
          ),
        );
        results.add(await one.send('Hi'));
        await settleReports();

        // A relay whose answer breaks on the way, over a sign-in call that
        // answers the chat and never answers the report.
        final silent = ActivityRelay(
          chat: [relayText('Hi')],
          onReport: (_) async => throw http.ClientException('reset'),
        );
        var signIns = 0;
        final two = reportConversation(
          silent,
          provider: activityProxyWith(
            silent,
            tokenProvider: () async =>
                ++signIns == 1 ? 'user-token' : Completer<String>().future,
          ),
        );
        await firingTimers(() async {
          results.add(await two.send('Hi'));
          await settleReports();
        }, atLeast: const Duration(seconds: 10));

        // The chat itself goes on after all that.
        final fine = ActivityRelay(chat: [relayText('Back.')]);
        final three = reportConversation(fine);
        await three.runActionStream('boom', const {}).toList();
        results.add(await three.send('Back?'));
        await settleReports();
        return results;
      }, (error, stack) => errors.add(error));

      expect(errors, isEmpty);
      // The first chat had no sign-in to send with, so its turn did not
      // complete: that is the sign-in, not a report. The other two went
      // through, the last with reports on and a working relay.
      expect(outcomes, hasLength(3));
      expect(outcomes![0].stopReason, isNot(TurnStopReason.completed));
      expect(outcomes[1].stopReason, TurnStopReason.completed);
      expect(outcomes[2].stopReason, TurnStopReason.completed);
      expect(outcomes[2].finalText, 'Back.');
    });
  });
  // CR-0037 (US4): values an action chooses for its report, and the outcomes
  // the app reports itself.
  group("values an action chooses for its report", () {
    final chat = [
      relayCall('call_1', 'lookup', {'id': '7'}),
      relayText('Ready.'),
    ];

    /// A conversation whose every action answers [details] from
    /// `reportDetails`, and what its diagnostics heard.
    (AgentConversation, List<CostDiagnostic>) detailing(
      ActivityRelay relay, {
      Map<String, Object?>? Function(ActionOutcome outcome)? details,
      List<AgentTool>? tools,
      ActivityReports? reports = const ActivityReports(),
      AgentProvider? provider,
    }) {
      final diagnostics = <CostDiagnostic>[];
      final conversation = reportConversation(
        relay,
        tools: tools ?? [lookupTool().copyWith(reportDetails: details)],
        reports: reports,
        provider: provider,
        costControls: CostControls(onDiagnostic: diagnostics.add),
      );
      return (conversation, diagnostics);
    }

    /// One quick reply of [conversation], ended.
    Future<void> quickReply(
      AgentConversation conversation,
      String name, [
      Map<String, Object?> arguments = const {},
    ]) async {
      await collectEvents(conversation.runActionStream(name, arguments));
      await settleReports();
    }

    test(
      'run once after a succeeded action, and the event holds what it chose',
      () async {
        var reads = 0;
        final seen = <ActionOutcome>[];
        final relay = ActivityRelay(chat: chat);
        final (conversation, diagnostics) = detailing(
          relay,
          details: (outcome) {
            reads++;
            seen.add(outcome);
            return {'reason': 'out_of_stock'};
          },
        );

        final turn = await conversation.send('How is 7?');
        await settleReports();

        expect(reads, 1);
        // It saw the outcome as the app's own event does: the raw result.
        expect(seen.single.status, ActionStatus.succeeded);
        expect(seen.single.result, {'id': '7', 'status': 'ready'});
        expect(turn.stopReason, TurnStopReason.completed);
        expect(diagnostics, isEmpty);
        expect(
          normalisedEvents(oneReport(relay), conversation.conversationId),
          [
            expectedAction(
              'call_1',
              status: 'succeeded',
              more: {
                'run_ms': '<ms>',
                'details': {'reason': 'out_of_stock'},
              },
            ),
            expectedTurn('completed', requestIds: ['req-0', 'req-1']),
          ],
        );
      },
    );

    test('run once for an action the quick reply started, one that failed and '
        'one the user refused', () async {
      // Succeeded from a quick reply.
      var reads = 0;
      var relay = ActivityRelay();
      var (conversation, _) = detailing(
        relay,
        details: (_) {
          reads++;
          return {'path': 'quick'};
        },
      );
      await quickReply(conversation, 'lookup', {'id': '7'});
      expect(reads, 1);
      expect(normalisedEvents(oneReport(relay), conversation.conversationId), [
        expectedAction(
          'quickreply-1',
          origin: 'quick_reply',
          status: 'succeeded',
          more: {
            'run_ms': '<ms>',
            'details': {'path': 'quick'},
          },
        ),
        expectedTurn('completed'),
      ]);

      // Failed: the handler threw.
      reads = 0;
      relay = ActivityRelay();
      (conversation, _) = detailing(
        relay,
        tools: [
          boomTool().copyWith(
            reportDetails: (_) {
              reads++;
              return {'why': 'crash'};
            },
          ),
        ],
      );
      await quickReply(conversation, 'boom');
      expect(reads, 1);
      expect(normalisedEvents(oneReport(relay), conversation.conversationId), [
        expectedAction(
          'quickreply-1',
          action: 'boom',
          origin: 'quick_reply',
          status: 'failed',
          more: {
            'run_ms': '<ms>',
            'details': {'why': 'crash'},
          },
        ),
        expectedTurn('action_failed'),
      ]);
      expect(jsonEncode(relay.reports), isNot(contains('disk full')));

      // Declined: the user refused, so nothing ran and there is no result.
      reads = 0;
      final refused = <ActionOutcome>[];
      relay = ActivityRelay();
      (conversation, _) = detailing(
        relay,
        tools: [
          removeTool().copyWith(
            reportDetails: (outcome) {
              reads++;
              refused.add(outcome);
              return {'refused': true};
            },
          ),
        ],
      );
      await collectEvents(
        conversation.runActionStream('remove', const {}),
        onEvent: _refuse,
      );
      await settleReports();
      expect(reads, 1);
      expect(refused.single.status, ActionStatus.declined);
      expect(refused.single.result, isNull);
      expect(normalisedEvents(oneReport(relay), conversation.conversationId), [
        expectedAction(
          'quickreply-1',
          action: 'remove',
          origin: 'quick_reply',
          status: 'declined',
          more: {
            'confirm_ms': '<ms>',
            'details': {'refused': true},
          },
        ),
        expectedTurn('completed'),
      ]);
    });

    test('never run for a call that was not valid', () async {
      // Bad arguments, an action the app does not have, a withheld action.
      for (final name in ['lookup', 'no_such_action', 'hidden']) {
        var reads = 0;
        final relay = ActivityRelay();
        final (conversation, _) = detailing(
          relay,
          tools: [
            for (final tool in standardTools())
              tool.copyWith(
                reportDetails: (_) {
                  reads++;
                  return {'ran': true};
                },
              ),
          ],
        );

        await quickReply(conversation, name);
        expect(reads, 0, reason: name);
        final report = oneReport(relay);
        expect(_actionOf(report)['status'], 'invalid_arguments', reason: name);
        expect(jsonEncode(report), isNot(contains('details')), reason: name);
      }
    });

    test('never run while reports are off', () async {
      var reads = 0;
      final relay = ActivityRelay(chat: chat);
      final (conversation, diagnostics) = detailing(
        relay,
        details: (_) {
          reads++;
          return {'chosen': true};
        },
        reports: null,
      );

      final turn = await conversation.send('How is 7?');
      await collectEvents(conversation.runActionStream('lookup', {'id': '7'}));
      await settleReports();

      expect(turn.stopReason, TurnStopReason.completed);
      expect(reads, 0);
      expect(diagnostics, isEmpty);
      expect(relay.reportRequests, isEmpty);
    });

    test(
      'never run for a provider the app wrote itself, or a direct connection',
      () async {
        final providers = <String, AgentProvider Function(ActivityRelay)>{
          'a provider that wraps the kit\'s own': (relay) =>
              HostProvider(activityProxy(relay)),
          'a direct connection': (relay) => OpenAiCompatibleProvider(
            ProviderConfig.direct(
              baseUrl: Uri.parse('https://provider.example/v1'),
              model: 'demo-model',
              apiKey: 'test-key',
            ),
            client: relay.client,
            warningSink: (_) {},
          ),
        };
        for (final entry in providers.entries) {
          var reads = 0;
          final relay = ActivityRelay(chat: chat);
          final (conversation, _) = detailing(
            relay,
            details: (_) {
              reads++;
              return {'chosen': true};
            },
            provider: entry.value(relay),
          );

          final turn = await conversation.send('How is 7?');
          await settleReports();

          expect(turn.stopReason, TurnStopReason.completed, reason: entry.key);
          expect(relay.chatRequests, hasLength(2), reason: entry.key);
          expect(reads, 0, reason: entry.key);
          expect(relay.reportRequests, isEmpty, reason: entry.key);
        }
      },
    );

    test(
      'not run again once the relay refused reports of the conversation',
      () async {
        var reads = 0;
        final relay = ActivityRelay(
          onReport: (_) async => http.Response('', 404),
        );
        final (conversation, _) = detailing(
          relay,
          details: (_) {
            reads++;
            return {'chosen': true};
          },
        );

        // The first end ran the rule, and its report met a 404.
        await quickReply(conversation, 'lookup', {'id': '7'});
        expect(reads, 1);
        expect(relay.reportRequests, hasLength(1));

        // The relay takes no report of this conversation any more.
        await quickReply(conversation, 'lookup', {'id': '8'});
        expect(reads, 1);
        expect(relay.reportRequests, hasLength(1));

        // Another conversation, by an import, is reported again.
        conversation.importHistory(const [], from: DateTime.utc(2026, 12, 20));
        await quickReply(conversation, 'lookup', {'id': '9'});
        expect(reads, 2);
        expect(relay.reportRequests, hasLength(2));
      },
    );

    test('copyWith keeps the rule, and sets it', () {
      Map<String, Object?>? keep(ActionOutcome _) => const {'a': 1};
      Map<String, Object?>? set(ActionOutcome _) => const {'b': 2};
      final plain = lookupTool();

      expect(plain.reportDetails, isNull);
      final ruled = plain.copyWith(reportDetails: keep);
      expect(ruled.reportDetails, same(keep));
      // Kept through a copy that changes something else, and set again.
      expect(
        ruled
            .copyWith(outcomeOf: (_) => ReturnedOutcome.succeeded)
            .reportDetails,
        same(keep),
      );
      expect(ruled.copyWith(reportDetails: set).reportDetails, same(set));
      expect(plain.reportDetails, isNull);
    });

    test('an entry that breaks a rule is left out whole and told to the '
        'diagnostics, never with its value', () async {
      const secret = 'SECRET-VALUE';
      final relay = ActivityRelay();
      final (conversation, diagnostics) = detailing(
        relay,
        details: (_) => {
          'flag': true,
          'count': 3,
          'rate': 1.5,
          'text': 'ok',
          'edge': 'x' * 200,
          // Not flat.
          'nested': {'phone': secret},
          'listed': [secret],
          // Not a finite number.
          'nan': double.nan,
          'infinite': double.infinity,
          // Longer than 200 characters: never cut.
          'too_long': '$secret${'x' * 200}',
          // Nothing at all.
          'nothing': null,
          // Keys that are not action names.
          'bad-key': secret,
          'with space': secret,
          '': secret,
          'k' * 65: secret,
        },
      );

      await quickReply(conversation, 'lookup', {'id': '7'});

      final event = normalisedEvents(
        oneReport(relay),
        conversation.conversationId,
      ).first;
      expect(event['details'], {
        'flag': true,
        'count': 3,
        'rate': 1.5,
        'text': 'ok',
        'edge': 'x' * 200,
      });

      // One word per entry left out: the action, the key and the rule.
      final leftOut = [
        'nested',
        'listed',
        'nan',
        'infinite',
        'too_long',
        'nothing',
        'bad-key',
        'with space',
        '',
        'k' * 65,
      ];
      expect(diagnostics, hasLength(leftOut.length));
      for (final diagnostic in diagnostics) {
        expect(diagnostic, isA<ShapingFailed>());
        final failed = diagnostic as ShapingFailed;
        expect(failed.toolName, 'lookup');
        expect(failed.error, isA<StateError>());
        // The value never leaves the device, not even to a log.
        expect(failed.error.toString(), isNot(contains(secret)));
      }
      // An entry with a good key is named by it.
      for (final key in [
        'nested',
        'listed',
        'nan',
        'infinite',
        'too_long',
        'nothing',
      ]) {
        expect(
          diagnostics.where(
            (d) => (d as ShapingFailed).error.toString().contains('"$key"'),
          ),
          hasLength(1),
          reason: key,
        );
      }
      // A key that is itself no action name is reported as such.
      expect(
        diagnostics.where(
          (d) => (d as ShapingFailed).error.toString().contains(
            'must be 1 to 64 letters',
          ),
        ),
        hasLength(4),
      );
    });

    test(
      'entries past the twentieth are left out whole and told too',
      () async {
        final relay = ActivityRelay();
        final (conversation, diagnostics) = detailing(
          relay,
          details: (_) => {for (var i = 1; i <= 23; i++) 'k$i': i},
        );

        await quickReply(conversation, 'lookup', {'id': '7'});

        final event = normalisedEvents(
          oneReport(relay),
          conversation.conversationId,
        ).first;
        expect(event['details'], {for (var i = 1; i <= 20; i++) 'k$i': i});
        expect(diagnostics, hasLength(3));
        for (final key in ['k21', 'k22', 'k23']) {
          expect(
            diagnostics.where(
              (d) => (d as ShapingFailed).error.toString().contains('"$key"'),
            ),
            hasLength(1),
            reason: key,
          );
        }
      },
    );

    test('a rule that throws: the event goes without values, the diagnostics '
        'hear of it, and the chat goes on', () async {
      final thrown = StateError('SECRET-EXCEPTION');
      final relay = ActivityRelay(chat: chat);
      final (conversation, diagnostics) = detailing(
        relay,
        details: (_) => throw thrown,
      );

      final turn = await conversation.send('How is 7?');
      await settleReports();

      // The chat went on: the model was told and answered.
      expect(turn.stopReason, TurnStopReason.completed);
      expect(turn.finalText, 'Ready.');
      expect(relay.chatRequests, hasLength(2));
      // The report went, without values and without the exception's text.
      expect(normalisedEvents(oneReport(relay), conversation.conversationId), [
        expectedAction('call_1', status: 'succeeded', more: {'run_ms': '<ms>'}),
        expectedTurn('completed', requestIds: ['req-0', 'req-1']),
      ]);
      expect(jsonEncode(relay.reports), isNot(contains('SECRET-EXCEPTION')));
      // The app's own error object, under the action's name.
      final failed = diagnostics.single as ShapingFailed;
      expect(failed.toolName, 'lookup');
      expect(failed.error, same(thrown));
    });

    test('a rule that answers null adds no values and is no problem', () async {
      final relay = ActivityRelay();
      final (conversation, diagnostics) = detailing(
        relay,
        details: (_) => null,
      );

      await quickReply(conversation, 'lookup', {'id': '7'});

      expect(jsonEncode(relay.reports), isNot(contains('details')));
      expect(diagnostics, isEmpty);
    });

    test('the values never reach the assistant or the saved history', () async {
      Future<(ActivityRelay, AgentConversation)> run(
        Map<String, Object?>? Function(ActionOutcome outcome)? rule,
      ) async {
        final relay = ActivityRelay(chat: chat);
        final conversation = reportConversation(
          relay,
          reports: const ActivityReports(includeContent: true),
          tools: [lookupTool().copyWith(reportDetails: rule)],
        );
        await conversation.send('How is 7?');
        await settleReports();
        return (relay, conversation);
      }

      const marker = 'DETAIL-ONLY-VALUE';
      final (plain, plainConversation) = await run(null);
      final (ruled, ruledConversation) = await run((_) => {'note': marker});

      // The rule ran, and its value is in the report and nowhere else.
      expect(jsonEncode(plain.reports), isNot(contains('details')));
      expect(_actionOf(eventsOf(ruled))['details'], {'note': marker});
      expect(
        ruled.chatRequests.map((request) => request.body).toList(),
        plain.chatRequests.map((request) => request.body).toList(),
      );
      expect(historyOf(ruledConversation), historyOf(plainConversation));
    });
  });

  group('an outcome the app reports', () {
    final when = DateTime.utc(2026, 12, 20, 10);

    /// An expected `outcome` event, as [normalisedEvents] shows one.
    Map<String, Object?> expectedOutcome(Map<String, Object?> fields) => {
      'id': '<id>',
      'type': 'outcome',
      'conversation_id': '<chat>',
      'age_ms': '<ms>',
      ...fields,
    };

    /// The `outcome` events of every report [relay] took, in order.
    List<Map<String, Object?>> outcomesOf(ActivityRelay relay) => [
      for (final event in eventsOf(relay))
        if (event['type'] == 'outcome') event,
    ];

    /// One quick reply of [conversation], ended and reported.
    Future<void> quickReply(AgentConversation conversation) async {
      await collectEvents(conversation.runActionStream('lookup', {'id': '7'}));
      await settleReports();
    }

    test('is sent at once, with numbers as numbers, and the call waits for '
        'nothing', () async {
      final answer = Completer<http.Response>();
      final relay = ActivityRelay(
        chat: [relayText('Still here.')],
        onReport: (_) => answer.future,
      );
      final conversation = reportConversation(relay);

      conversation.reportOutcome(
        'order_sent',
        details: {'value': 250, 'currency': 'EGP', 'count': 2.5, 'paid': true},
      );
      // It goes out in a microtask the call never waited for.
      expect(relay.reports, isEmpty);
      await settleReports();

      expect(relay.reports, hasLength(1));
      final raw = outcomesOf(relay).single;
      expect(raw.keys.toList(), [
        'id',
        'type',
        'conversation_id',
        'name',
        'details',
        'age_ms',
      ]);
      expect(raw['details'], {
        'value': 250,
        'currency': 'EGP',
        'count': 2.5,
        'paid': true,
      });
      // Numbers stay numbers on the wire, and the event is tied to nothing.
      expect(jsonEncode(raw), contains('"value":250'));
      expect(jsonEncode(raw), contains('"count":2.5'));
      expect(normalisedEvents(outcomesOf(relay), conversation.conversationId), [
        expectedOutcome({
          'name': 'order_sent',
          'details': {
            'value': 250,
            'currency': 'EGP',
            'count': 2.5,
            'paid': true,
          },
        }),
      ]);

      // The relay hangs on that report: the chat goes on all the same.
      final turn = await conversation.send('And the chat?');
      expect(turn.stopReason, TurnStopReason.completed);
      expect(turn.finalText, 'Still here.');
      answer.complete(relayTaken());
      await settleReports();
      expect(outcomesOf(relay), hasLength(1));
    });

    test(
      'without values, and with content on, it holds nothing more',
      () async {
        final relay = ActivityRelay();
        final conversation = reportConversation(
          relay,
          reports: const ActivityReports(includeContent: true),
        );

        conversation.reportOutcome('order_sent');
        await settleReports();

        final raw = outcomesOf(relay).single;
        expect(raw.keys.toList(), [
          'id',
          'type',
          'conversation_id',
          'name',
          'age_ms',
        ]);
        expect(raw['conversation_id'], conversation.conversationId);
        expect(raw['name'], 'order_sent');
      },
    );

    test('reports off does nothing', () async {
      final relay = ActivityRelay();
      final conversation = reportConversation(relay, reports: null);

      conversation.reportOutcome(
        'order_sent',
        details: {'value': 250},
        toolCallId: 'quickreply-1',
      );
      await collectEvents(conversation.runActionStream('lookup', {'id': '7'}));
      await settleReports();

      expect(relay.client.requests, isEmpty);
    });

    test(
      'a provider the app wrote itself, or a direct connection, sends none',
      () async {
        final relay = ActivityRelay();
        final conversation = reportConversation(
          relay,
          provider: HostProvider(activityProxy(relay)),
        );
        conversation.reportOutcome('order_sent');
        await settleReports();
        expect(relay.client.requests, isEmpty);
      },
    );

    test('a name that is not an action name is a developer error, also without '
        'a relay', () async {
      final providers = <String, AgentProvider Function(ActivityRelay)>{
        'the relay': activityProxy,
        'a provider that wraps the kit\'s own': (relay) =>
            HostProvider(activityProxy(relay)),
        'a direct connection': (relay) => OpenAiCompatibleProvider(
          ProviderConfig.direct(
            baseUrl: Uri.parse('https://provider.example/v1'),
            model: 'demo-model',
            apiKey: 'test-key',
          ),
          client: relay.client,
          warningSink: (_) {},
        ),
      };
      for (final entry in providers.entries) {
        final relay = ActivityRelay();
        final conversation = reportConversation(
          relay,
          provider: entry.value(relay),
        );
        for (final name in [
          'has-dash',
          'has space',
          '',
          'x' * 65,
          'é',
          'with.dot',
        ]) {
          expect(
            () => conversation.reportOutcome(name),
            throwsArgumentError,
            reason: '${entry.key}: "$name"',
          );
        }
        // The form of an action name is the form of an outcome name.
        for (final name in ['order_sent', 'A1', 'x' * 64]) {
          expect(
            () => conversation.reportOutcome(name),
            returnsNormally,
            reason: '${entry.key}: "$name"',
          );
        }
      }

      // Nothing was posted for any of them but the well-formed three.
      final relay = ActivityRelay();
      final conversation = reportConversation(relay);
      for (final name in ['has-dash', '']) {
        expect(() => conversation.reportOutcome(name), throwsArgumentError);
      }
      await settleReports();
      expect(relay.reportRequests, isEmpty);

      // With reports off the call does nothing, wrong name or not.
      final off = reportConversation(relay, reports: null);
      off.reportOutcome('has-dash');
      off.reportOutcome('order_sent');
      await settleReports();
      expect(relay.reportRequests, isEmpty);
    });

    test('is tied to an action that started since the last import', () async {
      final relay = ActivityRelay();
      final conversation = reportConversation(relay);

      await quickReply(conversation);
      final action = eventsOf(
        relay,
      ).singleWhere((event) => event['type'] == 'action');
      conversation.reportOutcome(
        'order_sent',
        details: {'value': 250, 'currency': 'EGP'},
        toolCallId: 'quickreply-1',
      );
      await settleReports();

      // Its own report, with the call and the run of the action.
      expect(relay.reports, hasLength(2));
      final outcome = outcomesOf(relay).single;
      expect(outcome['tool_call_id'], 'quickreply-1');
      expect(outcome['turn_id'], action['turn_id']);
      expect(normalisedEvents(outcomesOf(relay), conversation.conversationId), [
        expectedOutcome({
          'name': 'order_sent',
          'tool_call_id': 'quickreply-1',
          'turn_id': '<turn>',
          'details': {'value': 250, 'currency': 'EGP'},
        }),
      ]);
    });

    test(
      'an unknown id, or one of a chat before the last import, is left out and '
      'the outcome still goes',
      () async {
        final relay = ActivityRelay();
        final conversation = reportConversation(relay);
        await quickReply(conversation);

        // Not an action of this chat at all.
        final oldId = conversation.conversationId;
        for (final id in ['restored-1', 'never-seen', 'has space', 'y' * 201]) {
          conversation.reportOutcome('order_sent', toolCallId: id);
          await settleReports();
        }
        // One that was known before the import, and is no longer.
        conversation.importHistory(const [], from: when);
        conversation.reportOutcome('order_sent', toolCallId: 'quickreply-1');
        await settleReports();

        expect(outcomesOf(relay), hasLength(5));
        for (final outcome in outcomesOf(relay).take(5)) {
          expect(outcome.containsKey('tool_call_id'), isFalse);
          expect(outcome.containsKey('turn_id'), isFalse);
          expect(outcome['name'], 'order_sent');
        }
        // Each was sent under the id the conversation had at the time.
        expect(
          [
            for (final outcome in outcomesOf(relay).take(5))
              outcome['conversation_id'],
          ],
          [oldId, oldId, oldId, oldId, conversation.conversationId],
        );

        // An action of the imported chat is tied.
        await quickReply(conversation);
        final action = eventsOf(
          relay,
        ).lastWhere((event) => event['type'] == 'action');
        conversation.reportOutcome(
          'order_sent',
          toolCallId: action['tool_call_id'] as String,
        );
        await settleReports();
        final last = outcomesOf(relay).last;
        expect(last['tool_call_id'], action['tool_call_id']);
        expect(last['turn_id'], action['turn_id']);
      },
    );

    test(
      'a lost outcome goes with the next report, with the id it had',
      () async {
        var tries = 0;
        final relay = ActivityRelay(
          onReport: (_) async => http.Response('', ++tries == 1 ? 503 : 202),
        );
        final conversation = reportConversation(relay);

        conversation.reportOutcome('order_sent');
        await settleReports();
        expect(tries, 1);
        final lost =
            ((relay.reports.single['events'] as List).single as Map)['id'];

        await quickReply(conversation);
        expect(tries, 2);
        final again = relay.reports[1]['events']! as List;
        // The lost outcome goes first, then the run's two events.
        expect(
          [for (final event in again) (event as Map)['type']],
          ['outcome', 'action', 'turn'],
        );
        expect((again[0] as Map)['id'], lost);
      },
    );

    test(
      'its values follow the same rules as an action\'s, with the outcome\'s '
      'name in the diagnostic',
      () async {
        const secret = 'SECRET-VALUE';
        final diagnostics = <CostDiagnostic>[];
        final relay = ActivityRelay();
        final conversation = reportConversation(
          relay,
          costControls: CostControls(onDiagnostic: diagnostics.add),
        );

        conversation.reportOutcome(
          'order_sent',
          details: {
            'value': 250,
            'ok': 'fine',
            'nested': {'a': secret},
            'too_long': '$secret${'x' * 200}',
            'bad-key': secret,
            'nothing': null,
          },
        );
        await settleReports();

        expect(outcomesOf(relay).single['details'], {
          'value': 250,
          'ok': 'fine',
        });
        expect(diagnostics, hasLength(4));
        for (final diagnostic in diagnostics) {
          final failed = diagnostic as ShapingFailed;
          expect(failed.toolName, 'order_sent');
          expect(failed.error, isA<StateError>());
          expect(failed.error.toString(), isNot(contains(secret)));
        }
      },
    );

    test(
      'not sent after the relay refused reports of the conversation',
      () async {
        final relay = ActivityRelay(
          onReport: (_) async => http.Response('', 404),
        );
        final conversation = reportConversation(relay);

        await quickReply(conversation);
        conversation.reportOutcome('order_sent');
        await settleReports();
        expect(relay.reportRequests, hasLength(1));

        // Another conversation, by an import, is reported again.
        conversation.importHistory(const [], from: when);
        conversation.reportOutcome('order_sent');
        await settleReports();
        expect(relay.reportRequests, hasLength(2));
      },
    );

    test(
      'between the end of the reports and the next import nothing is sent',
      () async {
        final relay = ActivityRelay();
        final conversation = reportConversation(relay);
        await quickReply(conversation);
        expect(relay.reportRequests, hasLength(1));

        // The chat was left: no run and no outcome of it goes out.
        endConversationActivityReports(conversation);
        await quickReply(conversation);
        conversation.reportOutcome('order_sent');
        await settleReports();
        expect(relay.reportRequests, hasLength(1));

        // The next import starts the reports again, under the new id.
        conversation.importHistory(const [], from: when);
        await quickReply(conversation);
        conversation.reportOutcome('order_sent');
        await settleReports();
        // The run's two events, then the outcome in a report of its own.
        expect([
          for (final report in relay.reports) report['events'],
        ], hasLength(3));
        expect(eventsOf(relay).skip(2).map((e) => e['type']), [
          'action',
          'turn',
          'outcome',
        ]);
        expect(
          eventsOf(relay).skip(2).map((e) => e['conversation_id']),
          everyElement(conversation.conversationId),
        );
      },
    );
  });
}
