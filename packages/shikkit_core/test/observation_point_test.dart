import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

import 'support/scripted_streaming_provider.dart';

void main() {
  test('observedEvents is a broadcast stream', () {
    final conversation = _conversation(
      provider: ScriptedStreamingProvider(const []),
      tools: AgentToolRegistry(),
    );

    expect(conversation.observedEvents.isBroadcast, isTrue);
    final first = conversation.observedEvents.listen((_) {});
    final second = conversation.observedEvents.listen((_) {});
    return Future.wait([first.cancel(), second.cancel()]);
  });

  for (final kind in _RunKind.values) {
    test(
      'SC-001: ${kind.label} reports exactly one ActionFinished per status',
      () async {
        // Succeeded: the handler returns.
        var events = await _runTurn(
          kind,
          callList: [_toolCall('call_1')],
          tools: AgentToolRegistry()..add(_lookup(result: {'saved': true})),
        );
        _expectFinishes(events, status: ActionStatus.succeeded, id: 'call_1');

        // Failed: the handler throws.
        events = await _runTurn(
          kind,
          callList: [_toolCall('call_1')],
          tools: AgentToolRegistry()
            ..add(_lookup(error: StateError('disk full'))),
        );
        _expectFinishes(events, status: ActionStatus.failed, id: 'call_1');

        // Declined, user declines: a non-streaming host answers the
        // confirmation with false; a streaming host rejects the live decision.
        events = await _runTurn(
          kind,
          callList: [_toolCall('call_1', name: 'save_note')],
          tools: AgentToolRegistry()..add(_saveNote()),
          onConfirm: kind == _RunKind.send ? (_) async => false : null,
          onLiveConfirmation: kind == _RunKind.sendStream
              ? (confirmation) => confirmation.decision.reject()
              : null,
        );
        _expectFinishes(events, status: ActionStatus.declined, id: 'call_1');

        if (kind == _RunKind.send) {
          // Declined, confirmation unavailable: no host handler at all.
          events = await _runTurn(
            kind,
            callList: [_toolCall('call_1', name: 'save_note')],
            tools: AgentToolRegistry()..add(_saveNote()),
          );
        } else {
          // Declined, cancelled before the action starts: only a streamed run
          // can be cancelled. The availability condition runs once when tools
          // are offered and once at execution time; the second run cancels
          // the token after the loop's per-call cancellation check, so the
          // action itself reports declined.
          final cancellation = TurnCancellation();
          var conditionRuns = 0;
          events = await _runTurn(
            kind,
            callList: [_toolCall('call_1')],
            tools: AgentToolRegistry()
              ..add(
                _lookup(handler: (args, _) => {'id': args['id']}).copyWith(
                  availableWhen: () async {
                    if (++conditionRuns > 1) cancellation.cancel();
                    return true;
                  },
                ),
              ),
            cancellation: cancellation,
          );
        }
        _expectFinishes(events, status: ActionStatus.declined, id: 'call_1');

        // Invalid: malformed JSON.
        events = await _runTurn(
          kind,
          callList: [_toolCall('call_1', argumentsJson: '{"id": "a"')],
          tools: AgentToolRegistry()..add(_lookup()),
        );
        _expectFinishes(
          events,
          status: ActionStatus.invalidArguments,
          id: 'call_1',
        );

        // Invalid: arguments are not a JSON object.
        events = await _runTurn(
          kind,
          callList: [_toolCall('call_1', argumentsJson: '[1, 2]')],
          tools: AgentToolRegistry()..add(_lookup()),
        );
        _expectFinishes(
          events,
          status: ActionStatus.invalidArguments,
          id: 'call_1',
        );

        // Invalid: schema violation.
        events = await _runTurn(
          kind,
          callList: [_toolCall('call_1', argumentsJson: '{"id": 7}')],
          tools: AgentToolRegistry()..add(_lookup()),
        );
        _expectFinishes(
          events,
          status: ActionStatus.invalidArguments,
          id: 'call_1',
        );

        // Invalid: unknown tool.
        events = await _runTurn(
          kind,
          callList: [_toolCall('call_1', name: 'missing_tool')],
          tools: AgentToolRegistry()..add(_lookup()),
        );
        _expectFinishes(
          events,
          status: ActionStatus.invalidArguments,
          id: 'call_1',
        );
      },
    );
  }

  test(
    'US1: a declined and a failed action in one turn each report once',
    () async {
      for (final kind in _RunKind.values) {
        final events = await _runTurn(
          kind,
          callList: [
            _toolCall('call_1', name: 'save_note'),
            _toolCall('call_2'),
          ],
          tools: AgentToolRegistry()
            ..add(_saveNote())
            ..add(_lookup(error: StateError('disk full'))),
          onConfirm: kind == _RunKind.send ? (_) async => false : null,
          onLiveConfirmation: kind == _RunKind.sendStream
              ? (confirmation) => confirmation.decision.reject()
              : null,
        );

        final finishes = events.whereType<ActionFinished>().toList();
        expect(finishes, hasLength(2));
        expect(finishes.map((finish) => finish.outcome.status).toList(), [
          ActionStatus.declined,
          ActionStatus.failed,
        ]);
        for (final finish in finishes) {
          expect(finish.outcome.origin, ActionOrigin.assistant);
        }
      }
    },
  );

  test('US2: send and sendStream observe the same event kinds', () async {
    final callList = [
      _toolCall('call_1', name: 'save_note'),
      _toolCall('call_2'),
    ];
    final tools = AgentToolRegistry()
      ..add(_saveNote())
      ..add(_lookup());

    final sent = await _sendTurn(
      callList: callList,
      tools: tools,
      onConfirm: (_) async => true,
    );
    final streamed = await _sendStreamTurn(
      callList: callList,
      tools: tools,
      onLiveConfirmation: (confirmation) => confirmation.decision.approve(),
    );

    expect(sent.map(_kindOf), _mixedTurnKinds);
    expect(streamed.map(_kindOf), _mixedTurnKinds);
    // The non-streaming run's observer receives the trailing TurnFinished.
    final finished = sent.whereType<TurnFinished>().single;
    expect(finished.result.stopReason, TurnStopReason.completed);
  });

  test('SC-003: runs nobody listens to still reach the observer', () async {
    // send: no run stream exists at all.
    final sent = _conversation(
      provider: ScriptedProvider([
        () async => ModelResponse(
          toolCalls: [
            _toolCall('call_1', name: 'save_note'),
            _toolCall('call_2'),
          ],
          finishReason: 'tool_calls',
        ),
        () async => const ModelResponse(content: 'Done', finishReason: 'stop'),
      ]),
      tools: AgentToolRegistry()
        ..add(_saveNote())
        ..add(_lookup()),
      onConfirm: (_) async => true,
    );
    final sentRecording = collect(sent);
    await sent.send('Go');
    await sentRecording.stop();
    expect(sentRecording.events.map(_kindOf), _mixedTurnKinds);
    expect(sentRecording.events.whereType<ActionFinished>(), hasLength(2));

    // sendStream: the run's own subscription is cancelled immediately, so
    // the run ends cancelled; its trailing event still reaches the observer.
    final streamedConversation = _conversation(
      provider: ScriptedStreamingProvider([
        _callResponse([
          _toolCall('call_1', name: 'save_note'),
          _toolCall('call_2'),
        ]),
        _done,
      ]),
      tools: AgentToolRegistry()
        ..add(_saveNote())
        ..add(_lookup()),
    );
    final streamedDone = Completer<void>();
    final streamedRecording = collect(
      streamedConversation,
      onEvent: (event) {
        if (event is TurnFinished && !streamedDone.isCompleted) {
          streamedDone.complete();
        }
      },
    );
    final subscription = streamedConversation.sendStream('Go').listen((_) {});
    await subscription.cancel();
    await streamedDone.future;
    await streamedRecording.stop();
    expect(streamedRecording.events.map(_kindOf).toList(), ['turn:cancelled']);

    // runActionStream: cancelled the same way; the outcome still arrives.
    final directConversation = _conversation(
      provider: ScriptedProvider(const []),
      tools: AgentToolRegistry()..add(_lookup()),
    );
    final directDone = Completer<void>();
    final directRecording = collect(
      directConversation,
      onEvent: (event) {
        if (event is TurnFinished && !directDone.isCompleted) {
          directDone.complete();
        }
      },
    );
    final directSubscription = directConversation
        .runActionStream('lookup_status', {'id': 'a'})
        .listen((_) {});
    await directSubscription.cancel();
    await directDone.future;
    await directRecording.stop();
    expect(directRecording.events.map(_kindOf).toList(), [
      'finished:lookup_status:declined',
      'turn:cancelled',
    ]);
  });

  test(
    'SC-002: runActionStream reports all four statuses plus signed-out',
    () async {
      // Succeeded: the handler returns.
      var events = await _quickReplyTurn(
        tools: AgentToolRegistry()..add(_lookup()),
      );
      _expectQuickReplyFinish(events, ActionStatus.succeeded);
      expect(_stopReasonOf(events), TurnStopReason.completed);

      // Failed: the handler throws.
      events = await _quickReplyTurn(
        tools: AgentToolRegistry()
          ..add(_lookup(error: StateError('disk full'))),
      );
      _expectQuickReplyFinish(events, ActionStatus.failed);
      expect(_stopReasonOf(events), TurnStopReason.providerError);

      // Declined: the live decision on the run's own stream is rejected.
      events = await _quickReplyTurn(
        tools: AgentToolRegistry()..add(_saveNote()),
        actionName: 'save_note',
        onLiveConfirmation: (confirmation) => confirmation.decision.reject(),
      );
      _expectQuickReplyFinish(events, ActionStatus.declined);
      expect(_stopReasonOf(events), TurnStopReason.completed);

      // Invalid: schema violation.
      events = await _quickReplyTurn(
        tools: AgentToolRegistry()..add(_lookup()),
        arguments: {'id': 7},
      );
      _expectQuickReplyFinish(events, ActionStatus.invalidArguments);
      expect(_stopReasonOf(events), TurnStopReason.providerError);

      // Signed out: failed without running the handler.
      events = await _quickReplyTurn(
        tools: AgentToolRegistry()..add(_lookup()),
        signedOut: true,
      );
      _expectQuickReplyFinish(events, ActionStatus.failed);
      expect(_stopReasonOf(events), TurnStopReason.unauthenticated);
    },
  );

  test('US2: a continueTurn run reaches the observer', () async {
    final provider = ScriptedProvider([
      () async => ModelResponse(
        toolCalls: [_toolCall('call_1')],
        finishReason: 'tool_calls',
      ),
      () async => throw ProviderException('down'),
      () async =>
          const ModelResponse(content: 'after tool', finishReason: 'stop'),
    ]);
    final conversation = _conversation(
      provider: provider,
      tools: AgentToolRegistry()..add(_lookup()),
    );
    final recording = collect(conversation);

    final first = await conversation.send('Look');
    expect(first.stopReason, TurnStopReason.providerError);
    await conversation.continueTurn().toList();
    await recording.stop();

    // The first run announces its failing second model call (thinking:1)
    // before it fails; the continued run then answers with text.
    expect(recording.events.map(_kindOf), [
      'thinking:0',
      'started:lookup_status',
      'finished:lookup_status:succeeded',
      'thinking:1',
      'turn:providerError',
      'thinking:0',
      'delta',
      'text',
      'turn:completed',
    ]);
  });

  test('US2: outcomes say who started the action', () async {
    final provider = ScriptedProvider([
      () async => ModelResponse(
        toolCalls: [_toolCall('call_1')],
        finishReason: 'tool_calls',
      ),
      () async => const ModelResponse(content: 'Done', finishReason: 'stop'),
    ]);
    final conversation = _conversation(
      provider: provider,
      tools: AgentToolRegistry()..add(_lookup()),
    );
    final recording = collect(conversation);

    await conversation.send('Go');
    await conversation.runActionStream('lookup_status', {'id': 'b'}).toList();
    await recording.stop();

    final finishes = recording.events.whereType<ActionFinished>().toList();
    expect(finishes, hasLength(2));
    expect(finishes[0].outcome.origin, ActionOrigin.assistant);
    expect(finishes[0].outcome.toolCallId, 'call_1');
    expect(finishes[1].outcome.origin, ActionOrigin.quickReply);
    expect(finishes[1].outcome.toolCallId, startsWith('quickreply-'));
  });

  test('US2: an observer cannot decide a confirmation', () async {
    // Non-streaming: the observer approves the decision it sees, but only
    // onConfirm decides, and it declines.
    final sent = _conversation(
      provider: ScriptedProvider([
        () async => ModelResponse(
          toolCalls: [_toolCall('call_1', name: 'save_note')],
          finishReason: 'tool_calls',
        ),
        () async => const ModelResponse(content: 'Done', finishReason: 'stop'),
      ]),
      tools: AgentToolRegistry()..add(_saveNote()),
      onConfirm: (_) async => false,
    );
    ConfirmationRequested? observedOnSend;
    final sentRecording = collect(
      sent,
      onEvent: (event) {
        if (event is ConfirmationRequested) {
          observedOnSend ??= event;
          event.decision.approve();
        }
      },
    );

    final result = await sent.send('Go');
    await sentRecording.stop();

    expect(observedOnSend, isNotNull);
    expect(result.stopReason, TurnStopReason.completed);
    expect(
      sentRecording.events.whereType<ActionFinished>().single.outcome.status,
      ActionStatus.declined,
    );

    // Streaming: the observer approves its copy; the live listener rejects;
    // the live reject wins, so the observer's copy decided nothing.
    final attacked = _conversation(
      provider: ScriptedStreamingProvider([
        _callResponse([_toolCall('call_1', name: 'save_note')]),
        _done,
      ]),
      tools: AgentToolRegistry()..add(_saveNote()),
    );
    ConfirmationRequested? liveOnAttack;
    ConfirmationRequested? observedOnAttack;
    final attackRecording = collect(
      attacked,
      onEvent: (event) {
        if (event is ConfirmationRequested) {
          observedOnAttack ??= event;
          event.decision.approve();
        }
      },
    );
    final attackSubscription = attacked.sendStream('Go').listen((event) {
      if (event is ConfirmationRequested) {
        liveOnAttack ??= event;
        event.decision.reject();
      }
    });
    await attackSubscription.asFuture<void>();
    await attackSubscription.cancel();
    await attackRecording.stop();

    expect(liveOnAttack, isNotNull);
    expect(observedOnAttack, isNotNull);
    expect(
      identical(liveOnAttack!.decision, observedOnAttack!.decision),
      isFalse,
    );
    expect(
      attackRecording.events.whereType<ActionFinished>().single.outcome.status,
      ActionStatus.declined,
    );

    // Streaming: the live decision is still live for the run's own stream.
    final live = _conversation(
      provider: ScriptedStreamingProvider([
        _callResponse([_toolCall('call_1', name: 'save_note')]),
        _done,
      ]),
      tools: AgentToolRegistry()..add(_saveNote()),
    );
    ConfirmationRequested? liveSeen;
    final liveRecording = collect(
      live,
      onEvent: (event) {
        if (event is ConfirmationRequested) event.decision.reject();
      },
    );
    final liveSubscription = live.sendStream('Go').listen((event) {
      if (event is ConfirmationRequested) {
        liveSeen ??= event;
        event.decision.approve();
      }
    });
    await liveSubscription.asFuture<void>();
    await liveSubscription.cancel();
    await liveRecording.stop();

    expect(liveSeen, isNotNull);
    expect(
      liveRecording.events.whereType<ActionFinished>().single.outcome.status,
      ActionStatus.succeeded,
    );
  });

  test(
    'US1: a non-streaming decline is reported at the decision, not turn end',
    () async {
      final provider = ScriptedProvider([
        () async => ModelResponse(
          toolCalls: [
            _toolCall('call_1', name: 'save_note'),
            _toolCall('call_2'),
          ],
          finishReason: 'tool_calls',
        ),
        () async => const ModelResponse(content: 'Done', finishReason: 'stop'),
      ]);
      final conversation = _conversation(
        provider: provider,
        tools: AgentToolRegistry()
          ..add(_saveNote())
          ..add(_lookup(result: {'saved': true})),
        onConfirm: (_) async => false,
      );
      var requestsAtDecline = -1;
      var sawTurnFinishedAtDecline = false;
      late final Observed recording;
      recording = collect(
        conversation,
        onEvent: (event) {
          if (event is ActionFinished &&
              event.outcome.status == ActionStatus.declined) {
            requestsAtDecline = modelCalls(provider);
            sawTurnFinishedAtDecline = recording.events.any(
              (seen) => seen is TurnFinished,
            );
          }
        },
      );

      final result = await conversation.send('Go');
      await recording.stop();

      expect(result.stopReason, TurnStopReason.completed);
      // The decline is delivered while the turn is still on its first model
      // step: the next model call and TurnFinished have not happened yet.
      expect(requestsAtDecline, 1);
      expect(sawTurnFinishedAtDecline, isFalse);
      expect(
        recording.events
            .whereType<ActionFinished>()
            .map((finish) => finish.outcome.status)
            .toList(),
        [ActionStatus.declined, ActionStatus.succeeded],
      );
    },
  );

  test(
    'SC-004: a throwing observer does not change the conversation',
    () async {
      for (final kind in _RunKind.values) {
        Future<({TurnResult result, AgentProvider provider})> runTurn(
          void Function(AgentConversation conversation)? attach,
        ) {
          return _turnWithResult(
            kind,
            callList: [
              _toolCall('call_1', name: 'save_note'),
              _toolCall('call_2'),
            ],
            tools: AgentToolRegistry()
              ..add(_saveNote())
              ..add(_lookup()),
            onConfirm: kind == _RunKind.send ? (_) async => true : null,
            onLiveConfirmation: kind == _RunKind.sendStream
                ? (confirmation) => confirmation.decision.approve()
                : null,
            attach: attach,
          );
        }

        // Baseline: the same turn with no observer attached at all.
        final baseline = await runTurn(null);

        final zoneErrors = <Object>[];
        TurnResult? attacked;
        Observed? plain;
        AgentProvider? watchedProvider;
        StreamSubscription<AgentEvent>? throwing;
        await runZonedGuarded(
          () async {
            final outcome = await runTurn((conversation) {
              plain = collect(conversation);
              throwing = conversation.observedEvents.listen((_) {
                throw StateError('observer failed');
              });
            });
            attacked = outcome.result;
            watchedProvider = outcome.provider;
            await throwing!.cancel();
            await plain!.stop();
          },
          (error, stackTrace) {
            zoneErrors.add(error);
          },
        );

        // Same turn result and same number of model calls as the run
        // without any observer (FR-006).
        expect(attacked!.stopReason, baseline.result.stopReason);
        expect(attacked!.finalText, baseline.result.finalText);
        expect(attacked!.steps, baseline.result.steps);
        expect(attacked!.calls, hasLength(baseline.result.calls.length));
        expect(modelCalls(watchedProvider!), modelCalls(baseline.provider));
        // The plain observer still receives everything, in order (FR-008).
        expect(plain!.events.map(_kindOf), _mixedTurnKinds);
        // The throwing observer threw once per delivered event, including
        // the last one (TurnFinished), and the loop never noticed.
        expect(zoneErrors, hasLength(_mixedTurnKinds.length));
        expect(plain!.events.last, isA<TurnFinished>());
      }
    },
  );

  test('SC-005: a slow observer does not delay the turn', () async {
    for (final kind in _RunKind.values) {
      // A listener that never finishes. A never-completing completer is used
      // instead of a long Future.delayed so the test leaves no pending
      // timer behind.
      final hung = Completer<void>();
      var sawEvent = false;
      void hang(AgentConversation conversation) {
        conversation.observedEvents.listen((event) async {
          sawEvent = true;
          await hung.future;
        });
      }

      if (kind == _RunKind.send) {
        final conversation = _conversation(
          provider: ScriptedProvider([
            () async => ModelResponse(
              toolCalls: [_toolCall('call_1')],
              finishReason: 'tool_calls',
            ),
            () async =>
                const ModelResponse(content: 'Done', finishReason: 'stop'),
          ]),
          tools: AgentToolRegistry()..add(_lookup()),
        );
        hang(conversation);
        final result = await conversation
            .send('Go')
            .timeout(const Duration(seconds: 2));
        expect(result.stopReason, TurnStopReason.completed);
      } else {
        final conversation = _conversation(
          provider: ScriptedStreamingProvider([
            _callResponse([_toolCall('call_1')]),
            _done,
          ]),
          tools: AgentToolRegistry()..add(_lookup()),
        );
        hang(conversation);
        final events = await conversation
            .sendStream('Go')
            .toList()
            .timeout(const Duration(seconds: 2));
        expect(
          events.whereType<TurnFinished>().single.result.stopReason,
          TurnStopReason.completed,
        );
      }
      // The short timeout above is the assertion: a turn that waited for
      // the listener would fail with TimeoutException instead.
      expect(sawEvent, isTrue);
      expect(hung.isCompleted, isFalse);
    }
  });

  test(
    'US3: a late observer sees only later events, a removed one sees no more',
    () async {
      final pause = Completer<void>();
      final release = Completer<void>();
      final provider = ScriptedProvider([
        () async => ModelResponse(
          toolCalls: [
            _toolCall('call_1', name: 'save_note'),
            _toolCall('call_2'),
          ],
          finishReason: 'tool_calls',
        ),
        () async => const ModelResponse(content: 'Done', finishReason: 'stop'),
      ]);
      final conversation = _conversation(
        provider: provider,
        tools: AgentToolRegistry()
          ..add(
            _saveNote(
              handler: (args, _) async {
                pause.complete();
                await release.future;
                return 'saved';
              },
            ),
          )
          ..add(_lookup()),
        onConfirm: (_) async => true,
      );
      final early = collect(conversation);

      final running = conversation.send('Go');
      await pause.future;
      // Mid-run: the first action is blocked inside its handler, and
      // everything so far reached only the early observer.
      expect(early.events.map(_kindOf), [
        'thinking:0',
        'confirm:save_note',
        'started:save_note',
      ]);

      // Attached now: sees only what happens from this moment on, so the
      // others keep working whether or not it is there.
      final late = collect(conversation);
      // Removed now: sees nothing after this point.
      final earlyKinds = early.events.map(_kindOf).toList();
      await early.stop();

      release.complete();
      final result = await running;
      await late.stop();

      expect(result.stopReason, TurnStopReason.completed);
      expect(early.events.map(_kindOf), earlyKinds);
      expect(late.events.map(_kindOf), [
        'finished:save_note:succeeded',
        'started:lookup_status',
        'finished:lookup_status:succeeded',
        'thinking:1',
        'delta',
        'text',
        'turn:completed',
      ]);
    },
  );

  test('US3: two conversations reach only their own observers', () async {
    final first = _conversation(
      provider: ScriptedStreamingProvider([
        _callResponse([_toolCall('call_1')]),
        _done,
      ]),
      tools: AgentToolRegistry()..add(_lookup()),
    );
    final second = _conversation(
      provider: ScriptedProvider([
        () async => ModelResponse(
          toolCalls: [
            _toolCall('call_1', name: 'save_note'),
            _toolCall('call_2'),
          ],
          finishReason: 'tool_calls',
        ),
        () async => const ModelResponse(content: 'Done', finishReason: 'stop'),
      ]),
      tools: AgentToolRegistry()
        ..add(_saveNote())
        ..add(_lookup()),
      onConfirm: (_) async => true,
    );
    final firstObserver = collect(first);
    final secondObserver = collect(second);

    await first.sendStream('Go').toList();
    await second.send('Go');
    await firstObserver.stop();
    await secondObserver.stop();

    // Each observer sees exactly its own conversation's turn: the second
    // turn's confirmation and write never reach the first observer, and
    // the first turn's read never reaches the second.
    expect(firstObserver.events.map(_kindOf), [
      'thinking:0',
      'started:lookup_status',
      'finished:lookup_status:succeeded',
      'thinking:1',
      'delta',
      'text',
      'turn:completed',
    ]);
    expect(secondObserver.events.map(_kindOf), _mixedTurnKinds);
  });

  test(
    'US3: the model sees the same requests with and without an observer',
    () async {
      for (final kind in _RunKind.values) {
        Future<({TurnResult result, AgentProvider provider})> runTurn(
          void Function(AgentConversation conversation)? attach,
        ) {
          return _turnWithResult(
            kind,
            callList: [
              _toolCall('call_1', name: 'save_note'),
              _toolCall('call_2'),
            ],
            tools: AgentToolRegistry()
              ..add(_saveNote())
              ..add(_lookup()),
            onConfirm: kind == _RunKind.send ? (_) async => true : null,
            onLiveConfirmation: kind == _RunKind.sendStream
                ? (confirmation) => confirmation.decision.approve()
                : null,
            attach: attach,
          );
        }

        final bare = await runTurn(null);
        final watched = await runTurn(collect);

        final bareFingerprints = [
          for (final request in modelRequests(bare.provider))
            _requestFingerprint(request),
        ];
        final watchedFingerprints = [
          for (final request in modelRequests(watched.provider))
            _requestFingerprint(request),
        ];
        // Same system text, tool set, token cap, history and number of
        // model calls (FR-011, S4).
        expect(watchedFingerprints, bareFingerprints);
      }
    },
  );

  test(
    'US4: actionOutcomes keeps succeeded and failed only, at the same moment',
    () async {
      // One declined and one invalid action alongside one succeeded and
      // one failed action: the legacy stream must carry only the last two,
      // each published while the action just ended, not at turn end.
      void checkLegacy(
        List<({ActionOutcome outcome, int calls, bool turnDone})> captured, {
        required int expectedCalls,
        required ActionOrigin expectedOrigin,
      }) {
        expect(captured.map((entry) => entry.outcome.status), [
          ActionStatus.succeeded,
          ActionStatus.failed,
        ]);
        expect(
          captured.map((entry) => entry.outcome.origin),
          everyElement(expectedOrigin),
        );
        expect(
          captured.map((entry) => entry.calls),
          everyElement(expectedCalls),
        );
        expect(captured.map((entry) => entry.turnDone), everyElement(isFalse));
      }

      // send: the host declines the write, the second call misses the
      // schema, then one read succeeds and one fails.
      {
        final provider = ScriptedProvider([
          () async => ModelResponse(
            toolCalls: [
              _toolCall('call_1', name: 'save_note'),
              _toolCall('call_2', argumentsJson: '{"id": 7}'),
              _toolCall('call_3'),
              _toolCall('call_4', idArg: 'boom'),
            ],
            finishReason: 'tool_calls',
          ),
          () async =>
              const ModelResponse(content: 'Done', finishReason: 'stop'),
        ]);
        final conversation = _conversation(
          provider: provider,
          tools: AgentToolRegistry()
            ..add(_saveNote())
            ..add(_failingLookup()),
          onConfirm: (_) async => false,
        );
        final recording = collect(conversation);
        final captured =
            <({ActionOutcome outcome, int calls, bool turnDone})>[];
        conversation.actionOutcomes.listen((outcome) {
          captured.add((
            outcome: outcome,
            calls: modelCalls(provider),
            turnDone: recording.events.any((seen) => seen is TurnFinished),
          ));
        });
        final result = await conversation.send('Go');
        await recording.stop();

        expect(result.stopReason, TurnStopReason.completed);
        // The observer sees all four, once each, in order.
        expect(
          recording.events.whereType<ActionFinished>().map(
            (finish) => finish.outcome.status,
          ),
          [
            ActionStatus.declined,
            ActionStatus.invalidArguments,
            ActionStatus.succeeded,
            ActionStatus.failed,
          ],
        );
        checkLegacy(
          captured,
          expectedCalls: 1,
          expectedOrigin: ActionOrigin.assistant,
        );
      }

      // sendStream: same turn, declined through the live decision.
      {
        final provider = ScriptedStreamingProvider([
          _callResponse([
            _toolCall('call_1', name: 'save_note'),
            _toolCall('call_2', argumentsJson: '{"id": 7}'),
            _toolCall('call_3'),
            _toolCall('call_4', idArg: 'boom'),
          ]),
          _done,
        ]);
        final conversation = _conversation(
          provider: provider,
          tools: AgentToolRegistry()
            ..add(_saveNote())
            ..add(_failingLookup()),
        );
        final recording = collect(conversation);
        final captured =
            <({ActionOutcome outcome, int calls, bool turnDone})>[];
        conversation.actionOutcomes.listen((outcome) {
          captured.add((
            outcome: outcome,
            calls: modelCalls(provider),
            turnDone: recording.events.any((seen) => seen is TurnFinished),
          ));
        });
        final subscription = conversation.sendStream('Go').listen((event) {
          if (event is ConfirmationRequested) event.decision.reject();
        });
        await subscription.asFuture<void>();
        await subscription.cancel();
        await recording.stop();

        expect(
          recording.events.whereType<ActionFinished>().map(
            (finish) => finish.outcome.status,
          ),
          [
            ActionStatus.declined,
            ActionStatus.invalidArguments,
            ActionStatus.succeeded,
            ActionStatus.failed,
          ],
        );
        checkLegacy(
          captured,
          expectedCalls: 1,
          expectedOrigin: ActionOrigin.assistant,
        );
      }

      // runActionStream: four quick replies, one per status.
      {
        final provider = ScriptedProvider(const []);
        final conversation = _conversation(
          provider: provider,
          tools: AgentToolRegistry()
            ..add(_saveNote())
            ..add(_failingLookup()),
        );
        var runFinished = false;
        final recording = collect(
          conversation,
          onEvent: (event) {
            if (event is TurnFinished) runFinished = true;
          },
        );
        final captured =
            <({ActionOutcome outcome, int calls, bool turnDone})>[];
        conversation.actionOutcomes.listen((outcome) {
          captured.add((
            outcome: outcome,
            calls: modelCalls(provider),
            turnDone: runFinished,
          ));
        });
        Future<void> run(
          String name,
          Map<String, Object?> arguments, {
          void Function(ConfirmationRequested confirmation)? onLiveConfirmation,
        }) async {
          runFinished = false;
          final subscription = conversation
              .runActionStream(name, arguments)
              .listen((event) {
                if (event is ConfirmationRequested) {
                  onLiveConfirmation?.call(event);
                }
              });
          await subscription.asFuture<void>();
          await subscription.cancel();
        }

        await run(
          'save_note',
          {'id': 'a'},
          onLiveConfirmation: (confirmation) => confirmation.decision.reject(),
        );
        await run('lookup_status', {'id': 7});
        await run('lookup_status', {'id': 'a'});
        await run('lookup_status', {'id': 'boom'});
        await recording.stop();

        expect(
          recording.events.whereType<ActionFinished>().map(
            (finish) => finish.outcome.status,
          ),
          [
            ActionStatus.declined,
            ActionStatus.invalidArguments,
            ActionStatus.succeeded,
            ActionStatus.failed,
          ],
        );
        checkLegacy(
          captured,
          expectedCalls: 0,
          expectedOrigin: ActionOrigin.quickReply,
        );
      }
    },
  );

  test(
    'US4: a run stream is unchanged by an observer, and its decision stays live',
    () async {
      final callList = [
        _toolCall('call_1', name: 'save_note'),
        _toolCall('call_2'),
      ];
      final tools = AgentToolRegistry()
        ..add(_saveNote())
        ..add(_lookup());

      // No observer: the run's own stream as it was before this change.
      final bare = _conversation(
        provider: ScriptedStreamingProvider([_callResponse(callList), _done]),
        tools: tools,
      );
      final bareKinds = <String>[];
      final bareSubscription = bare.sendStream('Go').listen((event) {
        bareKinds.add(_kindOf(event));
        if (event is ConfirmationRequested) event.decision.approve();
      });
      await bareSubscription.asFuture<void>();
      await bareSubscription.cancel();

      // With a plain observer attached, the run's own stream delivers the
      // same events in the same order (FR-010).
      final watched = _conversation(
        provider: ScriptedStreamingProvider([_callResponse(callList), _done]),
        tools: tools,
      );
      ConfirmationRequested? observedConfirmation;
      final recording = collect(
        watched,
        onEvent: (event) {
          if (event is ConfirmationRequested) {
            observedConfirmation ??= event;
          }
        },
      );
      final watchedKinds = <String>[];
      ConfirmationRequested? liveConfirmation;
      final watchedSubscription = watched.sendStream('Go').listen((event) {
        watchedKinds.add(_kindOf(event));
        if (event is ConfirmationRequested) {
          liveConfirmation ??= event;
          event.decision.approve();
        }
      });
      await watchedSubscription.asFuture<void>();
      await watchedSubscription.cancel();
      await recording.stop();

      expect(watchedKinds, bareKinds);
      expect(bareKinds, _mixedTurnKinds);
      // The live decision on the run's own stream is not the inert copy
      // the observer receives, and approving through it still works.
      expect(
        identical(liveConfirmation!.decision, observedConfirmation!.decision),
        isFalse,
      );
      expect(
        recording.events
            .whereType<ActionFinished>()
            .map((finish) => finish.outcome.status)
            .first,
        ActionStatus.succeeded,
      );
    },
  );

  test('SC-007: the README counting example runs as written', () async {
    // The ```dart readme-count fence in README.md ("Watching every action")
    // and the <readme-count> markers around countDeclinedAndInvalidActions
    // below hold the same code; this comparison is what stops the documented
    // example from drifting.
    final readme = _readRepoFile('packages/shikkit_core/README.md');
    final source = _readRepoFile(
      'packages/shikkit_core/test/observation_point_test.dart',
    );
    expect(
      _fenced(readme, 'dart readme-count'),
      _marked(source, 'readme-count'),
    );

    // One declined action (the host rejects the confirmation) and one
    // invalid call (schema violation), through both entry points.
    final sent = _conversation(
      provider: ScriptedProvider([
        () async => ModelResponse(
          toolCalls: [
            _toolCall('call_1', name: 'save_note'),
            _toolCall('call_2', argumentsJson: '{"id": 7}'),
          ],
          finishReason: 'tool_calls',
        ),
        () async => const ModelResponse(content: 'Done', finishReason: 'stop'),
      ]),
      tools: AgentToolRegistry()
        ..add(_saveNote())
        ..add(_lookup()),
      onConfirm: (_) async => false,
    );
    final sentCounts = await countDeclinedAndInvalidActions(
      sent,
      () => sent.send('Go'),
    );
    expect(sentCounts, {'declined': 1, 'invalid': 1});

    final streamed = _conversation(
      provider: ScriptedStreamingProvider([
        _callResponse([
          _toolCall('call_1', name: 'save_note'),
          _toolCall('call_2', argumentsJson: '{"id": 7}'),
        ]),
        _done,
      ]),
      tools: AgentToolRegistry()
        ..add(_saveNote())
        ..add(_lookup()),
    );
    final streamedCounts = await countDeclinedAndInvalidActions(
      streamed,
      () async {
        final subscription = streamed.sendStream('Go').listen((event) {
          if (event is ConfirmationRequested) event.decision.reject();
        });
        await subscription.asFuture<void>();
        await subscription.cancel();
      },
    );
    expect(streamedCounts, {'declined': 1, 'invalid': 1});
  });
}

/// Counts the actions a run declined and the calls it made with invalid
/// arguments, on top of [AgentConversation.observedEvents].
///
/// The code between the `<readme-count>` markers is the example published in
/// README.md ("Watching every action"); the SC-007 test compares the two
/// copies and fails when either drifts.
// <readme-count>
Future<Map<String, int>> countDeclinedAndInvalidActions(
  AgentConversation conversation,
  Future<void> Function() run,
) async {
  var declined = 0, invalid = 0;
  final sub = conversation.observedEvents.listen((event) {
    if (event is! ActionFinished) return;
    switch (event.outcome.status) {
      case ActionStatus.declined:
        declined++;
      case ActionStatus.invalidArguments:
        invalid++;
      case ActionStatus.succeeded:
      case ActionStatus.failed:
        break;
    }
  });
  await run();
  await sub.cancel();
  return {'declined': declined, 'invalid': invalid};
}
// </readme-count>

/// Which entry point a scenario drives.
enum _RunKind {
  /// [AgentConversation.send]: no run stream, provider.complete.
  send('send (non-streaming)'),

  /// [AgentConversation.sendStream]: a run stream and text deltas.
  sendStream('sendStream');

  const _RunKind(this.label);

  /// Human-readable name used in test descriptions.
  final String label;
}

/// Runs one scripted turn for [kind] while an observer records every event.
///
/// The model first requests [callList], then answers 'Done'. Returns what the
/// observer received. [onConfirm] drives non-streaming confirmations,
/// [onLiveConfirmation] the live decisions of a streamed run's own stream,
/// and [onEvent] runs synchronously at observer delivery time.
Future<List<AgentEvent>> _runTurn(
  _RunKind kind, {
  required List<ToolCall> callList,
  required AgentToolRegistry tools,
  ConfirmationHandler? onConfirm,
  TurnCancellation? cancellation,
  void Function(ConfirmationRequested confirmation)? onLiveConfirmation,
  void Function(AgentEvent event)? onEvent,
}) {
  return switch (kind) {
    _RunKind.send => _sendTurn(
      callList: callList,
      tools: tools,
      onConfirm: onConfirm,
      onEvent: onEvent,
    ),
    _RunKind.sendStream => _sendStreamTurn(
      callList: callList,
      tools: tools,
      cancellation: cancellation,
      onLiveConfirmation: onLiveConfirmation,
      onEvent: onEvent,
    ),
  };
}

Future<List<AgentEvent>> _sendTurn({
  required List<ToolCall> callList,
  required AgentToolRegistry tools,
  ConfirmationHandler? onConfirm,
  void Function(AgentEvent event)? onEvent,
}) async {
  final provider = ScriptedProvider([
    () async => ModelResponse(toolCalls: callList, finishReason: 'tool_calls'),
    () async => const ModelResponse(content: 'Done', finishReason: 'stop'),
  ]);
  final conversation = _conversation(
    provider: provider,
    tools: tools,
    onConfirm: onConfirm,
  );
  final recording = collect(conversation, onEvent: onEvent);
  await conversation.send('Go');
  await recording.stop();
  return recording.events;
}

Future<List<AgentEvent>> _sendStreamTurn({
  required List<ToolCall> callList,
  required AgentToolRegistry tools,
  TurnCancellation? cancellation,
  void Function(ConfirmationRequested confirmation)? onLiveConfirmation,
  void Function(AgentEvent event)? onEvent,
}) async {
  final provider = ScriptedStreamingProvider([_callResponse(callList), _done]);
  final conversation = _conversation(provider: provider, tools: tools);
  final recording = collect(conversation, onEvent: onEvent);
  final subscription = conversation
      .sendStream('Go', cancellation: cancellation)
      .listen((event) {
        if (event is ConfirmationRequested) {
          onLiveConfirmation?.call(event);
        }
      });
  await subscription.asFuture<void>();
  await subscription.cancel();
  await recording.stop();
  return recording.events;
}

/// Runs one scripted turn for [kind] and reports how it ended.
///
/// No listener is attached to [AgentConversation.observedEvents] unless
/// [attach] adds one; it runs on the fresh conversation before the turn
/// starts, inside the caller's zone. [onConfirm] answers a non-streaming
/// confirmation and [onLiveConfirmation] drives the live decision on the
/// run's own stream.
Future<({TurnResult result, AgentProvider provider})> _turnWithResult(
  _RunKind kind, {
  required List<ToolCall> callList,
  required AgentToolRegistry tools,
  ConfirmationHandler? onConfirm,
  void Function(ConfirmationRequested confirmation)? onLiveConfirmation,
  void Function(AgentConversation conversation)? attach,
}) async {
  switch (kind) {
    case _RunKind.send:
      final provider = ScriptedProvider([
        () async =>
            ModelResponse(toolCalls: callList, finishReason: 'tool_calls'),
        () async => const ModelResponse(content: 'Done', finishReason: 'stop'),
      ]);
      final conversation = _conversation(
        provider: provider,
        tools: tools,
        onConfirm: onConfirm,
      );
      attach?.call(conversation);
      return (result: await conversation.send('Go'), provider: provider);
    case _RunKind.sendStream:
      final provider = ScriptedStreamingProvider([
        _callResponse(callList),
        _done,
      ]);
      final conversation = _conversation(provider: provider, tools: tools);
      attach?.call(conversation);
      TurnResult? result;
      final subscription = conversation.sendStream('Go').listen((event) {
        if (event is TurnFinished) result = event.result;
        if (event is ConfirmationRequested) onLiveConfirmation?.call(event);
      });
      await subscription.asFuture<void>();
      await subscription.cancel();
      return (result: result!, provider: provider);
  }
}

/// Asserts the observer received exactly one [ActionFinished], with the
/// expected [status], id, assistant origin, and the result/error fields the
/// contract ties to that status.
void _expectFinishes(
  List<AgentEvent> events, {
  required ActionStatus status,
  required String id,
}) {
  final finishes = events.whereType<ActionFinished>().toList();
  expect(
    finishes,
    hasLength(1),
    reason:
        'expected exactly one ActionFinished for $id, got '
        '${finishes.map((finish) => finish.outcome)}',
  );
  final outcome = finishes.single.outcome;
  expect(outcome.status, status);
  expect(outcome.toolCallId, id);
  expect(outcome.origin, ActionOrigin.assistant);
  switch (status) {
    case ActionStatus.succeeded:
      expect(outcome.result, isNotNull);
      expect(outcome.error, isNull);
    case ActionStatus.failed:
    case ActionStatus.invalidArguments:
      expect(outcome.error, isNotNull);
      expect(outcome.result, isNull);
    case ActionStatus.declined:
      expect(outcome.result, isNull);
      expect(outcome.error, isNull);
  }
}

/// Event kinds of the scripted mixed turn: one confirmed write, one plain
/// read, then a final text answer. Shared by the send/sendStream parity and
/// the no-listener scenarios.
const _mixedTurnKinds = [
  'thinking:0',
  'confirm:save_note',
  'started:save_note',
  'finished:save_note:succeeded',
  'started:lookup_status',
  'finished:lookup_status:succeeded',
  'thinking:1',
  'delta',
  'text',
  'turn:completed',
];

/// One comparable token per event, so whole sequences can be asserted.
String _kindOf(AgentEvent event) {
  return switch (event) {
    ThinkingStarted(:final step) => 'thinking:$step',
    TextDelta() => 'delta',
    TextCompleted() => 'text',
    ActionStarted(:final actionName) => 'started:$actionName',
    ConfirmationRequested(:final request) => 'confirm:${request.actionName}',
    ActionFinished(:final outcome) =>
      'finished:${outcome.actionName}:${outcome.status.name}',
    TurnFinished(:final result) => 'turn:${result.stopReason.name}',
  };
}

/// Runs one quick reply while an observer records every event.
///
/// [onLiveConfirmation] drives the live decision on the run's own stream;
/// [signedOut] makes the authentication check fail.
Future<List<AgentEvent>> _quickReplyTurn({
  required AgentToolRegistry tools,
  String actionName = 'lookup_status',
  Map<String, Object?> arguments = const {'id': 'a'},
  bool signedOut = false,
  void Function(ConfirmationRequested confirmation)? onLiveConfirmation,
}) async {
  final conversation = _conversation(
    provider: ScriptedProvider(const []),
    tools: tools,
    isAuthenticated: signedOut ? () async => false : null,
  );
  final recording = collect(conversation);
  final subscription = conversation
      .runActionStream(actionName, arguments)
      .listen((event) {
        if (event is ConfirmationRequested) {
          onLiveConfirmation?.call(event);
        }
      });
  await subscription.asFuture<void>();
  await subscription.cancel();
  await recording.stop();
  return recording.events;
}

/// Asserts the observer received exactly one quick-reply [ActionFinished]
/// with [status] and the fields the contract ties to that status.
void _expectQuickReplyFinish(List<AgentEvent> events, ActionStatus status) {
  final finishes = events.whereType<ActionFinished>().toList();
  expect(
    finishes,
    hasLength(1),
    reason:
        'expected exactly one ActionFinished, got '
        '${finishes.map((finish) => finish.outcome)}',
  );
  final outcome = finishes.single.outcome;
  expect(outcome.status, status);
  expect(outcome.origin, ActionOrigin.quickReply);
  switch (status) {
    case ActionStatus.succeeded:
      expect(outcome.result, isNotNull);
      expect(outcome.error, isNull);
    case ActionStatus.failed:
    case ActionStatus.invalidArguments:
      expect(outcome.error, isNotNull);
      expect(outcome.result, isNull);
    case ActionStatus.declined:
      expect(outcome.result, isNull);
      expect(outcome.error, isNull);
  }
}

/// The stop reason of the single [TurnFinished] in [events].
TurnStopReason _stopReasonOf(List<AgentEvent> events) {
  return events.whereType<TurnFinished>().single.result.stopReason;
}

AgentConversation _conversation({
  required AgentProvider provider,
  required AgentToolRegistry tools,
  UsageCallback? onUsage,
  ConfirmationHandler? onConfirm,
  FutureOr<bool> Function()? isAuthenticated,
}) {
  return AgentConversation(
    provider: provider,
    tools: tools,
    isAuthenticated: isAuthenticated ?? () => true,
    onUsage: onUsage,
    onConfirm: onConfirm,
  );
}

/// An observer attached to [AgentConversation.observedEvents].
///
/// [events] holds everything received so far; [stop] detaches the observer.
class Observed {
  Observed._(this._subscription, this.events);

  final StreamSubscription<AgentEvent> _subscription;

  /// Events received by this observer, in delivery order.
  final List<AgentEvent> events;

  Future<void> stop() => _subscription.cancel();
}

/// Attaches an observer to [conversation] and returns what it receives.
///
/// The subscription is attached before the caller starts a run, so a
/// synchronous broadcast stream cannot drop an event. [onEvent] runs after the
/// event is recorded, at the moment of delivery.
Observed collect(
  AgentConversation conversation, {
  void Function(AgentEvent event)? onEvent,
}) {
  final events = <AgentEvent>[];
  final subscription = conversation.observedEvents.listen((event) {
    events.add(event);
    onEvent?.call(event);
  });
  return Observed._(subscription, events);
}

/// Model-call counter: how many requests the scripted provider has served.
int modelCalls(AgentProvider provider) {
  return switch (provider) {
    ScriptedStreamingProvider(:final requests) => requests.length,
    ScriptedProvider(:final requests) => requests.length,
    _ => throw StateError('Unsupported provider for modelCalls.'),
  };
}

/// Requests the scripted providers recorded, in call order.
List<ModelRequest> modelRequests(AgentProvider provider) {
  return switch (provider) {
    ScriptedStreamingProvider(:final requests) => requests,
    ScriptedProvider(:final requests) => requests,
    _ => throw StateError('Unsupported provider for modelRequests.'),
  };
}

/// Structural fingerprint of one request the loop sent to the provider.
///
/// [ModelRequest] has no equality, so requests are compared as these nested
/// lists: system text, token cap, tool names, then every history message
/// with its tool calls.
List<Object?> _requestFingerprint(ModelRequest request) {
  return [
    request.system,
    request.maxTokens,
    [for (final tool in request.tools) tool.name],
    [
      for (final message in request.history)
        [
          message.role.name,
          message.content,
          message.toolCallId,
          [
            for (final call in message.toolCalls ?? const <ToolCall>[])
              [call.id, call.name, call.argumentsJson],
          ],
        ],
    ],
  ];
}

const _done = ScriptedStreamResponse(
  response: ModelResponse(content: 'Done', finishReason: 'stop'),
);

ScriptedStreamResponse _callResponse(List<ToolCall> calls) {
  return ScriptedStreamResponse(
    response: ModelResponse(toolCalls: calls, finishReason: 'tool_calls'),
  );
}

ToolCall _toolCall(
  String id, {
  String name = 'lookup_status',
  String? argumentsJson,
  String? idArg,
}) {
  return ToolCall(
    id: id,
    name: name,
    argumentsJson: argumentsJson ?? jsonEncode({'id': idArg ?? 'a'}),
  );
}

/// Read action that succeeds with [result], throws [error], or runs [handler].
///
/// The single string parameter `id` also serves the schema-violation case.
AgentTool _lookup({
  Object? result,
  Object? error,
  FutureOr<Object?> Function(Map<String, Object?> args, ActionContext ctx)?
  handler,
}) {
  return AgentTool(
    name: 'lookup_status',
    description: 'Look up the status of one item.',
    params: [ParamSpec.string('id', 'Item id.')],
    risk: Risk.read,
    resultMapper: result == null ? null : (value) => 'mapped',
    handler:
        handler ??
        (args, _) {
          if (error != null) throw error;
          return result ?? {'id': args['id'], 'status': 'ready'};
        },
  );
}

/// Read action that succeeds for id 'a' and throws for id 'boom'.
///
/// One registered name covering both the succeeded and the failed case of
/// the legacy-stream regression.
AgentTool _failingLookup() {
  return AgentTool(
    name: 'lookup_status',
    description: 'Look up the status of one item.',
    params: [ParamSpec.string('id', 'Item id.')],
    risk: Risk.read,
    handler: (args, _) {
      if (args['id'] == 'boom') throw StateError('disk full');
      return {'id': args['id'], 'status': 'ready'};
    },
  );
}

/// Confirmation-required write action.
AgentTool _saveNote({
  FutureOr<Object?> Function(Map<String, Object?> args, ActionContext ctx)?
  handler,
}) {
  return AgentTool(
    name: 'save_note',
    description: 'Save a note',
    params: [ParamSpec.string('id', 'Identifier')],
    risk: Risk.write,
    requiresConfirmation: true,
    handler: handler ?? (args, _) async => 'saved',
  );
}

/// Body of a fenced block whose info string is [info], without the fences.
String _fenced(String markdown, String info) {
  final opener = '```$info\n';
  final start = markdown.indexOf(opener);
  if (start < 0) fail('Missing fence $info');
  final bodyStart = start + opener.length;
  final end = markdown.indexOf('\n```', bodyStart);
  if (end < 0) fail('Unclosed fence $info');
  return markdown.substring(bodyStart, end).trim();
}

/// Source between `// <name>` and `// </name>`, excluding the markers.
String _marked(String source, String name) {
  final startMark = '// <$name>\n';
  final endMark = '\n// </$name>';
  final start = source.indexOf(startMark);
  if (start < 0) fail('Missing marker $name');
  final bodyStart = start + startMark.length;
  final end = source.indexOf(endMark, bodyStart);
  if (end < 0) fail('Unclosed marker $name');
  return source.substring(bodyStart, end).trim();
}

/// Reads [relative] from the repository root, walking up from the current
/// directory, so the test works from the package folder and the repo root.
String _readRepoFile(String relative) {
  var dir = Directory.current;
  while (true) {
    final file = File('${dir.path}/$relative');
    if (file.existsSync()) return file.readAsStringSync();
    final parent = dir.parent;
    if (parent.path == dir.path) {
      fail('Could not find $relative from ${Directory.current.path}.');
    }
    dir = parent;
  }
}
