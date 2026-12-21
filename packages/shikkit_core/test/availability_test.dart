import 'dart:async';
import 'dart:convert';

import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

import 'support/scripted_provider.dart';
import 'support/scripted_streaming_provider.dart' hide ScriptedProvider;

void main() {
  test('an unmet condition removes the tool from the request', () async {
    final provider = await _converse(
      tools: [
        _tool('lookup_record', description: 'Look up a record'),
        _tool(
          'submit_request',
          description: 'Submit a request',
          availableWhen: () => false,
        ),
      ],
      responses: const [ModelResponse(content: 'Done.')],
    );

    expect(_names(provider.requests.last), ['lookup_record']);
  });

  test('a tool with no condition is always offered', () async {
    final provider = await _converse(
      tools: [
        _tool('lookup_record', description: 'Look up a record'),
        _tool(
          'submit_request',
          description: 'Submit a request',
          availableWhen: () => false,
        ),
      ],
      responses: const [ModelResponse(content: 'Done.')],
    );

    expect(_names(provider.requests.last), contains('lookup_record'));
  });

  test('the offered set follows state changes between model calls', () async {
    var open = false;
    final provider = await _converse(
      tools: [
        _tool(
          'open_gate',
          description: 'Open the gate',
          handler: (args, ctx) {
            open = true;
            return 'opened';
          },
        ),
        _tool(
          'submit_request',
          description: 'Submit a request',
          availableWhen: () => open,
        ),
      ],
      responses: [
        ModelResponse(
          toolCalls: [
            ToolCall(id: 'call_open', name: 'open_gate', argumentsJson: '{}'),
          ],
        ),
        const ModelResponse(content: 'Done.'),
      ],
    );

    expect(_names(provider.requests[0]), ['open_gate']);
    expect(_names(provider.requests[1]), ['open_gate', 'submit_request']);
  });

  test('an async condition is awaited', () async {
    final provider = await _converse(
      tools: [
        _tool(
          'lookup_record',
          description: 'Look up a record',
          availableWhen: () async => true,
        ),
        _tool(
          'submit_request',
          description: 'Submit a request',
          availableWhen: () async => false,
        ),
      ],
      responses: const [ModelResponse(content: 'Done.')],
    );

    expect(_names(provider.requests.last), ['lookup_record']);
  });

  test(
    'a call for an unoffered tool is unavailable before validation',
    () async {
      var handlerCalls = 0;
      var confirmations = 0;
      final provider = await _converse(
        tools: [
          _tool(
            'submit_request',
            description: 'Submit a request',
            params: [ParamSpec.string('id', 'Request id')],
            risk: Risk.critical,
            availableWhen: () => false,
            handler: (args, ctx) {
              handlerCalls++;
              throw StateError('handler ran');
            },
          ),
        ],
        responses: [
          ModelResponse(
            toolCalls: [
              ToolCall(
                id: 'call_submit',
                name: 'submit_request',
                argumentsJson: '{',
              ),
            ],
          ),
          const ModelResponse(content: 'Done.'),
        ],
        onConfirm: (request) async {
          confirmations++;
          return true;
        },
      );

      final message = _toolMessage(provider, 'call_submit');
      expect(message.content, 'The action is currently unavailable.');
      expect(message.content, isNot(contains('Invalid arguments')));
      expect(handlerCalls, 0);
      expect(confirmations, 0);
      expect(_names(provider.requests.first), isEmpty);
    },
  );

  test(
    'a condition that turns false before execution rejects the later call',
    () async {
      var open = true;
      var submitCalls = 0;
      final provider = await _converse(
        tools: [
          _tool(
            'close_gate',
            description: 'Close the gate',
            handler: (args, ctx) {
              open = false;
              return 'closed';
            },
          ),
          _tool(
            'submit_request',
            description: 'Submit a request',
            availableWhen: () => open,
            handler: (args, ctx) {
              submitCalls++;
              throw StateError('handler ran');
            },
          ),
        ],
        responses: [
          ModelResponse(
            toolCalls: [
              ToolCall(
                id: 'call_close',
                name: 'close_gate',
                argumentsJson: '{}',
              ),
              ToolCall(
                id: 'call_submit',
                name: 'submit_request',
                argumentsJson: '{}',
              ),
            ],
          ),
          const ModelResponse(content: 'Done.'),
        ],
      );

      expect(_names(provider.requests.first), ['close_gate', 'submit_request']);
      expect(
        _toolMessage(provider, 'call_close').content,
        jsonEncode('closed'),
      );
      expect(
        _toolMessage(provider, 'call_submit').content,
        'The action is currently unavailable.',
      );
      expect(submitCalls, 0);
    },
  );

  test(
    'a throwing condition withholds the tool and the conversation continues',
    () async {
      final failure = StateError('closed');
      final diagnostics = <CostDiagnostic>[];
      var lookupCalls = 0;
      final provider = await _converse(
        tools: [
          _tool(
            'boom',
            description: 'Unstable action',
            availableWhen: () => throw failure,
            handler: (args, ctx) => throw StateError('handler ran'),
          ),
          _tool(
            'lookup_record',
            description: 'Look up a record',
            handler: (args, ctx) {
              lookupCalls++;
              return 'found';
            },
          ),
        ],
        responses: [
          ModelResponse(
            toolCalls: [
              ToolCall(
                id: 'call_lookup',
                name: 'lookup_record',
                argumentsJson: '{}',
              ),
            ],
          ),
          const ModelResponse(content: 'Done.'),
        ],
        costControls: CostControls(onDiagnostic: diagnostics.add),
      );

      expect(_names(provider.requests.first), ['lookup_record']);
      expect(diagnostics, hasLength(provider.requests.length));
      for (final diagnostic in diagnostics) {
        expect(diagnostic, isA<AvailabilityFailed>());
        final failed = diagnostic as AvailabilityFailed;
        expect(failed.toolName, 'boom');
        expect(failed.error, same(failure));
      }
      expect(lookupCalls, 1);
      expect(
        _toolMessage(provider, 'call_lookup').content,
        jsonEncode('found'),
      );
    },
  );

  test('an offered critical tool still requires confirmation', () async {
    var handlerCalls = 0;
    final seen = <ConfirmationRequest>[];
    final provider = await _converse(
      tools: [
        _tool(
          'submit_request',
          description: 'Submit a request',
          risk: Risk.critical,
          availableWhen: () => true,
          handler: (args, ctx) {
            handlerCalls++;
            return 'submitted';
          },
        ),
      ],
      responses: [
        ModelResponse(
          toolCalls: [
            ToolCall(
              id: 'call_submit',
              name: 'submit_request',
              argumentsJson: '{}',
            ),
          ],
        ),
        const ModelResponse(content: 'Done.'),
      ],
      onConfirm: (request) async {
        seen.add(request);
        return true;
      },
    );

    expect(_names(provider.requests.first), ['submit_request']);
    expect(seen, hasLength(1));
    expect(seen.single.actionName, 'submit_request');
    expect(handlerCalls, 1);
    expect(
      _toolMessage(provider, 'call_submit').content,
      jsonEncode('submitted'),
    );
  });

  test('copyWith(availableWhen:) keeps needsConfirmation', () {
    final tool = AgentTool(
      name: 'submit_request',
      description: 'Submit a request',
      params: const [],
      risk: Risk.critical,
      handler: (args, ctx) => 'ran',
    );

    final copied = tool.copyWith(availableWhen: () => false);

    expect(copied.needsConfirmation, isTrue);
    expect(copied.risk, Risk.critical);
    expect(copied.requiresConfirmation, isFalse);
    expect(copied.name, tool.name);
    expect(copied.handler, same(tool.handler));
    expect(copied.availableWhen, isNotNull);
  });

  test('offered tools stay in registration order', () async {
    final provider = await _converse(
      tools: [
        _tool('gamma', description: 'Third registered action'),
        _tool(
          'alpha',
          description: 'First registered action',
          availableWhen: () => false,
        ),
        _tool('beta', description: 'Second registered action'),
      ],
      responses: const [ModelResponse(content: 'Done.')],
    );

    expect(_names(provider.requests.last), ['gamma', 'beta']);
  });

  test('offered and withheld counts match each call', () async {
    var open = false;
    final alpha = _tool(
      'alpha',
      description: 'First action',
      handler: (args, ctx) {
        open = true;
        return 'opened';
      },
    );
    final beta = _tool(
      'beta',
      description: 'Second action',
      availableWhen: () => open,
    );
    final gamma = _tool(
      'gamma',
      description: 'Third action',
      availableWhen: () => false,
    );
    final registered = [alpha, beta, gamma];
    final turn = await _send(
      tools: registered,
      responses: [
        ModelResponse(
          toolCalls: [
            ToolCall(id: 'call_alpha', name: 'alpha', argumentsJson: '{}'),
          ],
        ),
        const ModelResponse(content: 'Done.'),
      ],
    );

    expect(turn.result.calls, hasLength(turn.provider.requests.length));
    expect(_names(turn.provider.requests[0]), ['alpha']);
    expect(_names(turn.provider.requests[1]), ['alpha', 'beta']);
    for (var i = 0; i < turn.result.calls.length; i++) {
      final request = turn.provider.requests[i];
      final call = turn.result.calls[i];
      final withheld = [
        for (final tool in registered)
          if (!request.tools.contains(tool)) tool,
      ];
      expect(call.offeredActions, request.tools.length);
      expect(call.withheldActions, withheld.length);
      expect(call.savings.withheldActionCalls, withheld.length);
      expect(call.savings.withheldActionTokens, _withheldTokens(withheld));
    }
    expect(turn.result.calls[0].offeredActions, 1);
    expect(turn.result.calls[0].withheldActions, 2);
    expect(turn.result.calls[1].offeredActions, 2);
    expect(turn.result.calls[1].withheldActions, 1);
    expect(
      turn.result.usage.savings.withheldActionCalls,
      turn.result.calls[0].withheldActions +
          turn.result.calls[1].withheldActions,
    );
  });

  group('direct run', () {
    ({AgentConversation conversation, ScriptedProvider provider}) direct({
      required List<AgentTool> tools,
      CostControls? costControls,
    }) {
      final provider = ScriptedProvider(const [
        ModelResponse(content: 'Done.'),
      ]);
      return (
        conversation: AgentConversation(
          provider: provider,
          tools: AgentToolRegistry()..addAll(tools),
          isAuthenticated: () => true,
          costControls: costControls,
        ),
        provider: provider,
      );
    }

    test('a false condition refuses the run and appends nothing', () async {
      var handlerRuns = 0;
      final directFixture = direct(
        tools: [
          _tool(
            'submit_request',
            description: 'Submit a request',
            availableWhen: () => false,
            handler: (args, ctx) {
              handlerRuns++;
              return 'ran';
            },
          ),
        ],
      );
      final conversation = directFixture.conversation;
      final outcomes = <ActionOutcome>[];
      final subscription = conversation.actionOutcomes.listen(outcomes.add);

      final events = await conversation
          .runActionStream('submit_request', const {})
          .toList();

      expect(handlerRuns, 0);
      final finished = events.whereType<ActionFinished>().single;
      expect(finished.outcome.status, ActionStatus.invalidArguments);
      expect(finished.outcome.error, 'The action is currently unavailable.');
      expect(
        events.whereType<TurnFinished>().single.result.stopReason,
        TurnStopReason.providerError,
      );
      expect(events.whereType<ActionStarted>(), isEmpty);
      expect(events.whereType<ConfirmationRequested>(), isEmpty);
      expect(directFixture.provider.requests, isEmpty);

      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();
      expect(outcomes, isEmpty);

      // History gains nothing: the next request carries only the new message.
      await conversation.send('Next');
      expect(
        directFixture.provider.requests.single.history.map(
          (message) => message.role,
        ),
        [MessageRole.user],
      );
    });

    test(
      'a throwing condition refuses the run and reports the failure',
      () async {
        final failure = StateError('closed');
        var handlerRuns = 0;
        final diagnostics = <CostDiagnostic>[];
        final directFixture = direct(
          tools: [
            _tool(
              'submit_request',
              description: 'Submit a request',
              availableWhen: () => throw failure,
              handler: (args, ctx) {
                handlerRuns++;
                return 'ran';
              },
            ),
          ],
          costControls: CostControls(onDiagnostic: diagnostics.add),
        );

        final events = await directFixture.conversation
            .runActionStream('submit_request', const {})
            .toList();

        expect(handlerRuns, 0);
        final finished = events.whereType<ActionFinished>().single;
        expect(finished.outcome.status, ActionStatus.invalidArguments);
        expect(finished.outcome.error, 'The action is currently unavailable.');
        expect(
          events.whereType<TurnFinished>().single.result.stopReason,
          TurnStopReason.providerError,
        );
        final availability = diagnostics.whereType<AvailabilityFailed>().single;
        expect(availability.toolName, 'submit_request');
        expect(availability.error, same(failure));
        expect(directFixture.provider.requests, isEmpty);

        await directFixture.conversation.send('Next');
        expect(
          directFixture.provider.requests.single.history.map(
            (message) => message.role,
          ),
          [MessageRole.user],
        );
      },
    );

    test('no confirmation is requested for an unavailable action', () async {
      final directFixture = direct(
        tools: [
          _tool(
            'submit_request',
            description: 'Submit a request',
            risk: Risk.critical,
            availableWhen: () => false,
          ),
        ],
      );

      final events = await directFixture.conversation
          .runActionStream('submit_request', const {})
          .toList();

      expect(events.whereType<ConfirmationRequested>(), isEmpty);
      final finished = events.whereType<ActionFinished>().single;
      expect(finished.outcome.status, ActionStatus.invalidArguments);
      expect(finished.outcome.error, 'The action is currently unavailable.');
    });

    test('an unavailable action refuses before argument validation', () async {
      final directFixture = direct(
        tools: [
          _tool(
            'submit_request',
            description: 'Submit a request',
            params: [ParamSpec.string('id', 'Request id')],
            availableWhen: () => false,
          ),
        ],
      );

      final events = await directFixture.conversation.runActionStream(
        'submit_request',
        const {'id': 7},
      ).toList();

      final finished = events.whereType<ActionFinished>().single;
      expect(finished.outcome.status, ActionStatus.invalidArguments);
      expect(finished.outcome.error, 'The action is currently unavailable.');
      expect(finished.outcome.error, isNot(contains('must be a string')));
    });

    test('a true condition runs the handler once as before', () async {
      var handlerRuns = 0;
      final directFixture = direct(
        tools: [
          _tool(
            'submit_request',
            description: 'Submit a request',
            availableWhen: () => true,
            handler: (args, ctx) {
              handlerRuns++;
              return 'ran';
            },
          ),
        ],
      );

      final events = await directFixture.conversation
          .runActionStream('submit_request', const {})
          .toList();

      expect(handlerRuns, 1);
      final finished = events.whereType<ActionFinished>().single;
      expect(finished.outcome.status, ActionStatus.succeeded);
      expect(
        events.whereType<TurnFinished>().single.result.stopReason,
        TurnStopReason.completed,
      );
    });
  });

  group('second check after approval', () {
    const unavailable = 'The action is currently unavailable.';
    const declinedText = 'The user declined this action.';

    ToolCall callOf(String id, String name) =>
        ToolCall(id: id, name: name, argumentsJson: '{}');

    /// Two scripted responses for the non-streaming path: the submit call,
    /// then the follow-up completion after the second check answered.
    List<ModelResponse> callThenDone(String id) {
      return [
        ModelResponse(
          toolCalls: [callOf(id, 'submit_request')],
          finishReason: 'tool_calls',
        ),
        const ModelResponse(content: 'Done.', finishReason: 'stop'),
      ];
    }

    ScriptedStreamResponse streamCall(String id, String name) {
      return ScriptedStreamResponse(
        response: ModelResponse(
          toolCalls: [callOf(id, name)],
          finishReason: 'tool_calls',
        ),
      );
    }

    const streamDone = ScriptedStreamResponse(
      response: ModelResponse(content: 'Done.', finishReason: 'stop'),
    );

    AgentTool submitTool({
      required FutureOr<bool> Function() availableWhen,
      FutureOr<Object?> Function(Map<String, Object?>, ActionContext)? handler,
    }) {
      return _tool(
        'submit_request',
        description: 'Submit a request',
        risk: Risk.critical,
        availableWhen: availableWhen,
        handler: handler,
      );
    }

    AgentConversation conversation({
      required AgentProvider provider,
      required List<AgentTool> tools,
      ConfirmationHandler? onConfirm,
      CostControls? costControls,
      AgentLimits limits = const AgentLimits(),
    }) {
      return AgentConversation(
        provider: provider,
        tools: AgentToolRegistry()..addAll(tools),
        isAuthenticated: () => true,
        onConfirm: onConfirm,
        costControls: costControls,
        limits: limits,
      );
    }

    /// Runs [stream] until its confirmation, applies [onRequested] while the
    /// card is open, then approves or rejects, and returns the run's events.
    Future<List<AgentEvent>> runStreaming(
      Stream<AgentEvent> stream, {
      required void Function() onRequested,
      required bool approve,
    }) async {
      final events = <AgentEvent>[];
      final requested = Completer<ConfirmationRequested>();
      final subscription = stream.listen((event) {
        events.add(event);
        if (event is ConfirmationRequested && !requested.isCompleted) {
          requested.complete(event);
        }
      });
      final confirmation = await requested.future.timeout(
        const Duration(seconds: 2),
      );
      onRequested();
      if (approve) {
        confirmation.decision.approve();
      } else {
        confirmation.decision.reject();
      }
      await subscription.asFuture<void>();
      return events;
    }

    test('send: false at approval ends the call unavailable', () async {
      var open = true;
      var handlerRuns = 0;
      final provider = ScriptedProvider(callThenDone('call_submit'));
      final seen = <AgentEvent>[];
      final conversationUnderTest = conversation(
        provider: provider,
        tools: [
          submitTool(
            availableWhen: () => open,
            handler: (args, ctx) {
              handlerRuns++;
              return 'ran';
            },
          ),
        ],
        onConfirm: (request) async {
          open = false;
          return true;
        },
      );
      final observed = conversationUnderTest.observedEvents.listen(seen.add);

      final result = await conversationUnderTest.send('Go');

      await observed.cancel();
      expect(handlerRuns, 0);
      expect(result.stopReason, TurnStopReason.completed);
      expect(seen.whereType<ActionStarted>(), isEmpty);
      final finished = seen.whereType<ActionFinished>().single;
      expect(finished.outcome.status, ActionStatus.invalidArguments);
      expect(finished.outcome.error, unavailable);
      expect(_toolMessage(provider, 'call_submit').content, unavailable);
    });

    test('send: a throw at approval reports AvailabilityFailed', () async {
      final failure = StateError('closed');
      var throwNow = false;
      var handlerRuns = 0;
      final diagnostics = <CostDiagnostic>[];
      final provider = ScriptedProvider(callThenDone('call_submit'));
      final conversationUnderTest = conversation(
        provider: provider,
        tools: [
          submitTool(
            availableWhen: () {
              if (throwNow) {
                throwNow = false;
                throw failure;
              }
              return true;
            },
            handler: (args, ctx) {
              handlerRuns++;
              return 'ran';
            },
          ),
        ],
        onConfirm: (request) async {
          throwNow = true;
          return true;
        },
        costControls: CostControls(onDiagnostic: diagnostics.add),
      );

      final result = await conversationUnderTest.send('Go');

      expect(handlerRuns, 0);
      expect(result.stopReason, TurnStopReason.completed);
      expect(_toolMessage(provider, 'call_submit').content, unavailable);
      final availability = diagnostics.whereType<AvailabilityFailed>().single;
      expect(availability.toolName, 'submit_request');
      expect(availability.error, same(failure));
    });

    test('send: still true at approval runs the handler once', () async {
      var handlerRuns = 0;
      final provider = ScriptedProvider(callThenDone('call_submit'));
      final conversationUnderTest = conversation(
        provider: provider,
        tools: [
          submitTool(
            availableWhen: () => true,
            handler: (args, ctx) {
              handlerRuns++;
              return 'ran';
            },
          ),
        ],
        onConfirm: (request) async => true,
      );

      final result = await conversationUnderTest.send('Go');

      expect(handlerRuns, 1);
      expect(result.stopReason, TurnStopReason.completed);
      expect(_toolMessage(provider, 'call_submit').content, jsonEncode('ran'));
    });

    test('send: a rejected card stays declined with no second read', () async {
      var reads = 0;
      var readsAtDecision = 0;
      var handlerRuns = 0;
      final provider = ScriptedProvider(callThenDone('call_submit'));
      final conversationUnderTest = conversation(
        provider: provider,
        tools: [
          submitTool(
            availableWhen: () {
              reads++;
              return true;
            },
            handler: (args, ctx) {
              handlerRuns++;
              return 'ran';
            },
          ),
        ],
        onConfirm: (request) async {
          readsAtDecision = reads;
          return false;
        },
      );

      final result = await conversationUnderTest.send('Go');

      expect(handlerRuns, 0);
      expect(result.stopReason, TurnStopReason.completed);
      expect(_toolMessage(provider, 'call_submit').content, declinedText);
      // Only the follow-up call's offer read the condition again after the
      // rejection: no second check ran for the rejected card.
      expect(reads, readsAtDecision + 1);
    });

    test('sendStream: false at approval ends the call unavailable', () async {
      var open = true;
      var handlerRuns = 0;
      final provider = ScriptedStreamingProvider([
        streamCall('call_submit', 'submit_request'),
        streamDone,
      ]);
      final conversationUnderTest = conversation(
        provider: provider,
        tools: [
          submitTool(
            availableWhen: () => open,
            handler: (args, ctx) {
              handlerRuns++;
              return 'ran';
            },
          ),
        ],
      );

      final events = await runStreaming(
        conversationUnderTest.sendStream('Go'),
        onRequested: () => open = false,
        approve: true,
      );

      expect(handlerRuns, 0);
      expect(events.whereType<ActionStarted>(), isEmpty);
      final finished = events.whereType<ActionFinished>().single;
      expect(finished.outcome.status, ActionStatus.invalidArguments);
      expect(finished.outcome.error, unavailable);
      expect(
        events.whereType<TurnFinished>().single.result.stopReason,
        TurnStopReason.completed,
      );
      expect(
        _toolMessageIn(provider.requests.last, 'call_submit').content,
        unavailable,
      );
    });

    test(
      'sendStream: a throw at approval reports AvailabilityFailed',
      () async {
        final failure = StateError('closed');
        var throwNow = false;
        var handlerRuns = 0;
        final diagnostics = <CostDiagnostic>[];
        final provider = ScriptedStreamingProvider([
          streamCall('call_submit', 'submit_request'),
          streamDone,
        ]);
        final conversationUnderTest = conversation(
          provider: provider,
          tools: [
            submitTool(
              availableWhen: () {
                if (throwNow) {
                  throwNow = false;
                  throw failure;
                }
                return true;
              },
              handler: (args, ctx) {
                handlerRuns++;
                return 'ran';
              },
            ),
          ],
          costControls: CostControls(onDiagnostic: diagnostics.add),
        );

        final events = await runStreaming(
          conversationUnderTest.sendStream('Go'),
          onRequested: () => throwNow = true,
          approve: true,
        );

        expect(handlerRuns, 0);
        final finished = events.whereType<ActionFinished>().single;
        expect(finished.outcome.status, ActionStatus.invalidArguments);
        expect(finished.outcome.error, unavailable);
        expect(
          _toolMessageIn(provider.requests.last, 'call_submit').content,
          unavailable,
        );
        final availability = diagnostics.whereType<AvailabilityFailed>().single;
        expect(availability.toolName, 'submit_request');
        expect(availability.error, same(failure));
      },
    );

    test('sendStream: still true at approval runs the handler once', () async {
      var handlerRuns = 0;
      final provider = ScriptedStreamingProvider([
        streamCall('call_submit', 'submit_request'),
        streamDone,
      ]);
      final conversationUnderTest = conversation(
        provider: provider,
        tools: [
          submitTool(
            availableWhen: () => true,
            handler: (args, ctx) {
              handlerRuns++;
              return 'ran';
            },
          ),
        ],
      );

      final events = await runStreaming(
        conversationUnderTest.sendStream('Go'),
        onRequested: () {},
        approve: true,
      );

      expect(handlerRuns, 1);
      expect(events.whereType<ActionStarted>(), hasLength(1));
      final finished = events.whereType<ActionFinished>().single;
      expect(finished.outcome.status, ActionStatus.succeeded);
      expect(
        events.whereType<TurnFinished>().single.result.stopReason,
        TurnStopReason.completed,
      );
      expect(
        _toolMessageIn(provider.requests.last, 'call_submit').content,
        jsonEncode('ran'),
      );
    });

    test(
      'sendStream: a rejected card stays declined with no second read',
      () async {
        var reads = 0;
        var readsAtDecision = 0;
        var handlerRuns = 0;
        final provider = ScriptedStreamingProvider([
          streamCall('call_submit', 'submit_request'),
          streamDone,
        ]);
        final conversationUnderTest = conversation(
          provider: provider,
          tools: [
            submitTool(
              availableWhen: () {
                reads++;
                return true;
              },
              handler: (args, ctx) {
                handlerRuns++;
                return 'ran';
              },
            ),
          ],
        );

        final events = await runStreaming(
          conversationUnderTest.sendStream('Go'),
          onRequested: () => readsAtDecision = reads,
          approve: false,
        );

        expect(handlerRuns, 0);
        final finished = events.whereType<ActionFinished>().single;
        expect(finished.outcome.status, ActionStatus.declined);
        expect(
          _toolMessageIn(provider.requests.last, 'call_submit').content,
          declinedText,
        );
        expect(reads, readsAtDecision + 1);
      },
    );

    test('continueTurn: false at approval ends the call unavailable', () async {
      var open = true;
      var handlerRuns = 0;
      final provider = ScriptedStreamingProvider([
        streamCall('call_lookup_1', 'lookup_record'),
        streamCall('call_lookup_2', 'lookup_record'),
        streamCall('call_submit', 'submit_request'),
        streamDone,
      ]);
      final conversationUnderTest = conversation(
        provider: provider,
        limits: const AgentLimits(maxSteps: 2),
        tools: [
          _tool('lookup_record', description: 'Look up a record'),
          submitTool(
            availableWhen: () => open,
            handler: (args, ctx) {
              handlerRuns++;
              return 'ran';
            },
          ),
        ],
      );
      // The prelude stops at the step limit with a tool message last, which
      // is what continueTurn requires.
      await conversationUnderTest.sendStream('Go').toList();

      final events = await runStreaming(
        conversationUnderTest.continueTurn(),
        onRequested: () => open = false,
        approve: true,
      );

      expect(handlerRuns, 0);
      expect(events.whereType<ActionStarted>(), isEmpty);
      final finished = events.whereType<ActionFinished>().single;
      expect(finished.outcome.status, ActionStatus.invalidArguments);
      expect(finished.outcome.error, unavailable);
      expect(
        events.whereType<TurnFinished>().single.result.stopReason,
        TurnStopReason.completed,
      );
      expect(
        _toolMessageIn(provider.requests.last, 'call_submit').content,
        unavailable,
      );
    });

    test(
      'continueTurn: a throw at approval reports AvailabilityFailed',
      () async {
        final failure = StateError('closed');
        var throwNow = false;
        var handlerRuns = 0;
        final diagnostics = <CostDiagnostic>[];
        final provider = ScriptedStreamingProvider([
          streamCall('call_lookup_1', 'lookup_record'),
          streamCall('call_lookup_2', 'lookup_record'),
          streamCall('call_submit', 'submit_request'),
          streamDone,
        ]);
        final conversationUnderTest = conversation(
          provider: provider,
          limits: const AgentLimits(maxSteps: 2),
          tools: [
            _tool('lookup_record', description: 'Look up a record'),
            submitTool(
              availableWhen: () {
                if (throwNow) {
                  throwNow = false;
                  throw failure;
                }
                return true;
              },
              handler: (args, ctx) {
                handlerRuns++;
                return 'ran';
              },
            ),
          ],
          costControls: CostControls(onDiagnostic: diagnostics.add),
        );
        await conversationUnderTest.sendStream('Go').toList();

        final events = await runStreaming(
          conversationUnderTest.continueTurn(),
          onRequested: () => throwNow = true,
          approve: true,
        );

        expect(handlerRuns, 0);
        final finished = events.whereType<ActionFinished>().single;
        expect(finished.outcome.status, ActionStatus.invalidArguments);
        expect(finished.outcome.error, unavailable);
        final availability = diagnostics.whereType<AvailabilityFailed>().single;
        expect(availability.toolName, 'submit_request');
        expect(availability.error, same(failure));
      },
    );

    test(
      'continueTurn: still true at approval runs the handler once',
      () async {
        var handlerRuns = 0;
        final provider = ScriptedStreamingProvider([
          streamCall('call_lookup_1', 'lookup_record'),
          streamCall('call_lookup_2', 'lookup_record'),
          streamCall('call_submit', 'submit_request'),
          streamDone,
        ]);
        final conversationUnderTest = conversation(
          provider: provider,
          limits: const AgentLimits(maxSteps: 2),
          tools: [
            _tool('lookup_record', description: 'Look up a record'),
            submitTool(
              availableWhen: () => true,
              handler: (args, ctx) {
                handlerRuns++;
                return 'ran';
              },
            ),
          ],
        );
        await conversationUnderTest.sendStream('Go').toList();

        final events = await runStreaming(
          conversationUnderTest.continueTurn(),
          onRequested: () {},
          approve: true,
        );

        expect(handlerRuns, 1);
        expect(events.whereType<ActionStarted>(), hasLength(1));
        final finished = events.whereType<ActionFinished>().single;
        expect(finished.outcome.status, ActionStatus.succeeded);
        expect(
          events.whereType<TurnFinished>().single.result.stopReason,
          TurnStopReason.completed,
        );
      },
    );

    test(
      'continueTurn: a rejected card stays declined with no second read',
      () async {
        var reads = 0;
        var readsAtDecision = 0;
        var handlerRuns = 0;
        final provider = ScriptedStreamingProvider([
          streamCall('call_lookup_1', 'lookup_record'),
          streamCall('call_lookup_2', 'lookup_record'),
          streamCall('call_submit', 'submit_request'),
          streamDone,
        ]);
        final conversationUnderTest = conversation(
          provider: provider,
          limits: const AgentLimits(maxSteps: 2),
          tools: [
            _tool('lookup_record', description: 'Look up a record'),
            submitTool(
              availableWhen: () {
                reads++;
                return true;
              },
              handler: (args, ctx) {
                handlerRuns++;
                return 'ran';
              },
            ),
          ],
        );
        await conversationUnderTest.sendStream('Go').toList();

        final events = await runStreaming(
          conversationUnderTest.continueTurn(),
          onRequested: () => readsAtDecision = reads,
          approve: false,
        );

        expect(handlerRuns, 0);
        final finished = events.whereType<ActionFinished>().single;
        expect(finished.outcome.status, ActionStatus.declined);
        expect(
          _toolMessageIn(provider.requests.last, 'call_submit').content,
          declinedText,
        );
        expect(reads, readsAtDecision + 1);
      },
    );

    test(
      'runActionStream: false at approval ends the run unavailable',
      () async {
        var open = true;
        var handlerRuns = 0;
        final provider = ScriptedStreamingProvider([streamDone]);
        final conversationUnderTest = conversation(
          provider: provider,
          tools: [
            submitTool(
              availableWhen: () => open,
              handler: (args, ctx) {
                handlerRuns++;
                return 'ran';
              },
            ),
          ],
        );

        final events = await runStreaming(
          conversationUnderTest.runActionStream('submit_request', const {}),
          onRequested: () => open = false,
          approve: true,
        );

        expect(handlerRuns, 0);
        expect(events.whereType<ActionStarted>(), isEmpty);
        final finished = events.whereType<ActionFinished>().single;
        expect(finished.outcome.status, ActionStatus.invalidArguments);
        expect(finished.outcome.error, unavailable);
        expect(
          events.whereType<TurnFinished>().single.result.stopReason,
          TurnStopReason.providerError,
        );
        expect(provider.requests, isEmpty);

        // A UI-started run adds nothing to the history of the next request.
        final followUp = await conversationUnderTest
            .sendStream('Next')
            .toList();
        expect(
          followUp.whereType<TurnFinished>().single.result.stopReason,
          TurnStopReason.completed,
        );
        expect(
          provider.requests.single.history.map((message) => message.role),
          [MessageRole.user],
        );
      },
    );

    test(
      'runActionStream: a throw at approval reports AvailabilityFailed',
      () async {
        final failure = StateError('closed');
        var throwNow = false;
        var handlerRuns = 0;
        final diagnostics = <CostDiagnostic>[];
        final provider = ScriptedStreamingProvider([streamDone]);
        final conversationUnderTest = conversation(
          provider: provider,
          tools: [
            submitTool(
              availableWhen: () {
                if (throwNow) {
                  throwNow = false;
                  throw failure;
                }
                return true;
              },
              handler: (args, ctx) {
                handlerRuns++;
                return 'ran';
              },
            ),
          ],
          costControls: CostControls(onDiagnostic: diagnostics.add),
        );

        final events = await runStreaming(
          conversationUnderTest.runActionStream('submit_request', const {}),
          onRequested: () => throwNow = true,
          approve: true,
        );

        expect(handlerRuns, 0);
        final finished = events.whereType<ActionFinished>().single;
        expect(finished.outcome.status, ActionStatus.invalidArguments);
        expect(finished.outcome.error, unavailable);
        final availability = diagnostics.whereType<AvailabilityFailed>().single;
        expect(availability.toolName, 'submit_request');
        expect(availability.error, same(failure));

        // Nothing is added to the history of the next request.
        await conversationUnderTest.sendStream('Next').toList();
        expect(
          provider.requests.single.history.map((message) => message.role),
          [MessageRole.user],
        );
      },
    );

    test(
      'runActionStream: still true at approval runs the handler once',
      () async {
        var handlerRuns = 0;
        final provider = ScriptedStreamingProvider([streamDone]);
        final conversationUnderTest = conversation(
          provider: provider,
          tools: [
            submitTool(
              availableWhen: () => true,
              handler: (args, ctx) {
                handlerRuns++;
                return 'ran';
              },
            ),
          ],
        );

        final events = await runStreaming(
          conversationUnderTest.runActionStream('submit_request', const {}),
          onRequested: () {},
          approve: true,
        );

        expect(handlerRuns, 1);
        expect(events.whereType<ActionStarted>(), hasLength(1));
        final finished = events.whereType<ActionFinished>().single;
        expect(finished.outcome.status, ActionStatus.succeeded);
        expect(
          events.whereType<TurnFinished>().single.result.stopReason,
          TurnStopReason.completed,
        );
      },
    );

    test(
      'runActionStream: a rejected card stays declined with no second read',
      () async {
        var reads = 0;
        var readsAtDecision = 0;
        var handlerRuns = 0;
        final provider = ScriptedStreamingProvider([streamDone]);
        final conversationUnderTest = conversation(
          provider: provider,
          tools: [
            submitTool(
              availableWhen: () {
                reads++;
                return true;
              },
              handler: (args, ctx) {
                handlerRuns++;
                return 'ran';
              },
            ),
          ],
        );

        final events = await runStreaming(
          conversationUnderTest.runActionStream('submit_request', const {}),
          onRequested: () => readsAtDecision = reads,
          approve: false,
        );

        expect(handlerRuns, 0);
        final finished = events.whereType<ActionFinished>().single;
        expect(finished.outcome.status, ActionStatus.declined);
        expect(
          events.whereType<TurnFinished>().single.result.stopReason,
          TurnStopReason.completed,
          reason: 'a rejection ends the run as completed, as today',
        );

        // The declined pair the run records today is the prefix of the next
        // request, and only that request's offer read the condition again.
        await conversationUnderTest.sendStream('Next').toList();
        expect(
          provider.requests.single.history.map((message) => message.role),
          [MessageRole.assistant, MessageRole.tool, MessageRole.user],
        );
        expect(reads, readsAtDecision + 1);
      },
    );

    for (final lateAnswer in [false, true]) {
      test('sendStream: a cancel during the second check declines at once '
          '(late answer $lateAnswer)', () async {
        var reads = 0;
        var handlerRuns = 0;
        final gate = Completer<bool>();
        final provider = ScriptedStreamingProvider([
          streamCall('call_submit', 'submit_request'),
          streamDone,
        ]);
        final token = TurnCancellation();
        final conversationUnderTest = conversation(
          provider: provider,
          tools: [
            submitTool(
              availableWhen: () {
                reads++;
                // The offer and the first check answer; the second check
                // after approval stays pending on the gate.
                return reads == 3 ? gate.future : true;
              },
              handler: (args, ctx) {
                handlerRuns++;
                return 'ran';
              },
            ),
          ],
        );

        final events = <AgentEvent>[];
        final requested = Completer<ConfirmationRequested>();
        final closed = Completer<void>();
        conversationUnderTest
            .sendStream('Go', cancellation: token)
            .listen(
              (event) {
                events.add(event);
                if (event is ConfirmationRequested && !requested.isCompleted) {
                  requested.complete(event);
                }
              },
              onDone: () {
                if (!closed.isCompleted) closed.complete();
              },
            );
        final confirmation = await requested.future.timeout(
          const Duration(seconds: 2),
        );
        confirmation.decision.approve();
        await Future<void>.delayed(Duration.zero);
        expect(handlerRuns, 0);

        token.cancel();
        await closed.future.timeout(const Duration(seconds: 2));

        expect(handlerRuns, 0);
        final finished = events.whereType<ActionFinished>().single;
        expect(finished.outcome.status, ActionStatus.declined);
        expect(
          events.whereType<TurnFinished>().single.result.stopReason,
          TurnStopReason.cancelled,
        );

        // The run closed without waiting for the condition's answer, so
        // the next send starts cleanly and carries the declined pair.
        final followUp = await conversationUnderTest
            .sendStream('Next')
            .toList();
        expect(
          followUp.whereType<TurnFinished>().single.result.stopReason,
          TurnStopReason.completed,
        );
        expect(
          _toolMessageIn(provider.requests.last, 'call_submit').content,
          declinedText,
        );

        // The late answer changes nothing.
        gate.complete(lateAnswer);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(handlerRuns, 0);
      });
    }

    for (final lateAnswer in [false, true]) {
      test('runActionStream: a cancel during the second check declines at once '
          '(late answer $lateAnswer)', () async {
        var reads = 0;
        var handlerRuns = 0;
        final gate = Completer<bool>();
        final provider = ScriptedStreamingProvider([streamDone]);
        final token = TurnCancellation();
        final conversationUnderTest = conversation(
          provider: provider,
          tools: [
            submitTool(
              availableWhen: () {
                reads++;
                // The first check answers; the second check after
                // approval stays pending on the gate.
                return reads == 2 ? gate.future : true;
              },
              handler: (args, ctx) {
                handlerRuns++;
                return 'ran';
              },
            ),
          ],
        );

        final events = <AgentEvent>[];
        final requested = Completer<ConfirmationRequested>();
        final closed = Completer<void>();
        conversationUnderTest
            .runActionStream('submit_request', const {}, cancellation: token)
            .listen(
              (event) {
                events.add(event);
                if (event is ConfirmationRequested && !requested.isCompleted) {
                  requested.complete(event);
                }
              },
              onDone: () {
                if (!closed.isCompleted) closed.complete();
              },
            );
        final confirmation = await requested.future.timeout(
          const Duration(seconds: 2),
        );
        confirmation.decision.approve();
        await Future<void>.delayed(Duration.zero);
        expect(handlerRuns, 0);

        token.cancel();
        await closed.future.timeout(const Duration(seconds: 2));

        expect(handlerRuns, 0);
        final finished = events.whereType<ActionFinished>().single;
        expect(finished.outcome.status, ActionStatus.declined);
        expect(
          events.whereType<TurnFinished>().single.result.stopReason,
          TurnStopReason.cancelled,
        );

        // History as a cancellation leaves it today: the declined pair the
        // run recorded is the prefix of the next request.
        final followUp = await conversationUnderTest
            .sendStream('Next')
            .toList();
        expect(
          followUp.whereType<TurnFinished>().single.result.stopReason,
          TurnStopReason.completed,
        );
        final history = provider.requests.single.history;
        expect(history.map((message) => message.role), [
          MessageRole.assistant,
          MessageRole.tool,
          MessageRole.user,
        ]);
        expect(history[0].toolCalls, hasLength(1));
        expect(history[1].toolCallId, history[0].toolCalls!.single.id);
        expect(history[1].content, declinedText);

        // The late answer changes nothing.
        gate.complete(lateAnswer);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(handlerRuns, 0);
      });
    }

    test(
      'a confirmation-required action with no condition runs as before',
      () async {
        var handlerRuns = 0;
        final provider = ScriptedProvider(callThenDone('call_submit'));
        final conversationUnderTest = conversation(
          provider: provider,
          tools: [
            _tool(
              'submit_request',
              description: 'Submit a request',
              risk: Risk.critical,
              handler: (args, ctx) {
                handlerRuns++;
                return 'ran';
              },
            ),
          ],
          onConfirm: (request) async => true,
        );

        final result = await conversationUnderTest.send('Go');

        expect(handlerRuns, 1);
        expect(result.stopReason, TurnStopReason.completed);
        expect(
          _toolMessage(provider, 'call_submit').content,
          jsonEncode('ran'),
        );
      },
    );

    test(
      'an action with a condition but no confirmation reads it no extra time '
      'at execution',
      () async {
        var reads = 0;
        var handlerRuns = 0;
        final provider = ScriptedProvider([
          ModelResponse(
            toolCalls: [callOf('call_checked', 'checked')],
            finishReason: 'tool_calls',
          ),
          const ModelResponse(content: 'Done.', finishReason: 'stop'),
        ]);
        final conversationUnderTest = conversation(
          provider: provider,
          tools: [
            _tool(
              'checked',
              description: 'Conditioned action',
              availableWhen: () {
                reads++;
                return true;
              },
              handler: (args, ctx) {
                handlerRuns++;
                return 'ran';
              },
            ),
          ],
        );

        final result = await conversationUnderTest.send('Go');

        expect(handlerRuns, 1);
        expect(result.stopReason, TurnStopReason.completed);
        // One read when the tool is offered, one before execution, one for
        // the follow-up offer: no extra read at execution time.
        expect(reads, 3);

        var directReads = 0;
        var directRuns = 0;
        final directConversation = conversation(
          provider: ScriptedProvider(const []),
          tools: [
            _tool(
              'checked',
              description: 'Conditioned action',
              availableWhen: () {
                directReads++;
                return true;
              },
              handler: (args, ctx) {
                directRuns++;
                return 'ran';
              },
            ),
          ],
        );
        final events = await directConversation
            .runActionStream('checked', const {})
            .toList();

        expect(directRuns, 1);
        expect(
          events.whereType<ActionFinished>().single.outcome.status,
          ActionStatus.succeeded,
        );
        // One check before the run starts and none at execution.
        expect(directReads, 1);
      },
    );
  });

  group('isActionAvailable', () {
    AgentConversation conversationWith(
      List<AgentTool> tools, {
      CostControls? costControls,
    }) {
      return AgentConversation(
        provider: ScriptedProvider(const []),
        tools: AgentToolRegistry()..addAll(tools),
        isAuthenticated: () => true,
        costControls: costControls,
      );
    }

    test('true for a registered action with no condition', () async {
      final conversation = conversationWith([
        _tool('lookup_record', description: 'Look up a record'),
      ]);

      expect(await conversation.isActionAvailable('lookup_record'), isTrue);
    });

    test('true for a sync condition returning true', () async {
      final conversation = conversationWith([
        _tool(
          'submit_request',
          description: 'Submit a request',
          availableWhen: () => true,
        ),
      ]);

      expect(await conversation.isActionAvailable('submit_request'), isTrue);
    });

    test('true for an async condition returning true', () async {
      final conversation = conversationWith([
        _tool(
          'submit_request',
          description: 'Submit a request',
          availableWhen: () async => true,
        ),
      ]);

      expect(await conversation.isActionAvailable('submit_request'), isTrue);
    });

    test('false for a condition returning false', () async {
      final conversation = conversationWith([
        _tool(
          'submit_request',
          description: 'Submit a request',
          availableWhen: () => false,
        ),
      ]);

      expect(await conversation.isActionAvailable('submit_request'), isFalse);
    });

    test('false and AvailabilityFailed for a throwing condition', () async {
      final failure = StateError('closed');
      final diagnostics = <CostDiagnostic>[];
      final conversation = conversationWith([
        _tool(
          'submit_request',
          description: 'Submit a request',
          availableWhen: () => throw failure,
        ),
      ], costControls: CostControls(onDiagnostic: diagnostics.add));

      expect(await conversation.isActionAvailable('submit_request'), isFalse);
      final availability = diagnostics.whereType<AvailabilityFailed>().single;
      expect(availability.toolName, 'submit_request');
      expect(availability.error, same(failure));
    });

    test('false for an unregistered name', () async {
      final conversation = conversationWith([
        _tool('lookup_record', description: 'Look up a record'),
      ]);

      expect(await conversation.isActionAvailable('missing_action'), isFalse);
    });
  });
}

AgentTool _tool(
  String name, {
  required String description,
  List<ParamSpec> params = const [],
  Risk risk = Risk.read,
  FutureOr<bool> Function()? availableWhen,
  FutureOr<Object?> Function(Map<String, Object?>, ActionContext)? handler,
}) {
  return AgentTool(
    name: name,
    description: description,
    params: params,
    risk: risk,
    availableWhen: availableWhen,
    handler: handler ?? (args, ctx) => 'ok',
  );
}

Future<ScriptedProvider> _converse({
  required List<AgentTool> tools,
  required List<ModelResponse> responses,
  CostControls? costControls,
  ConfirmationHandler? onConfirm,
}) async {
  final turn = await _send(
    tools: tools,
    responses: responses,
    costControls: costControls,
    onConfirm: onConfirm,
  );
  expect(turn.result.stopReason, TurnStopReason.completed);
  expect(turn.result.finalText, 'Done.');
  return turn.provider;
}

Future<({ScriptedProvider provider, TurnResult result})> _send({
  required List<AgentTool> tools,
  required List<ModelResponse> responses,
  CostControls? costControls,
  ConfirmationHandler? onConfirm,
}) async {
  final provider = ScriptedProvider(responses);
  final result = await AgentConversation(
    provider: provider,
    tools: AgentToolRegistry()..addAll(tools),
    isAuthenticated: () => true,
    costControls: costControls,
    onConfirm: onConfirm,
  ).send('Go');
  return (provider: provider, result: result);
}

List<String> _names(ModelRequest request) => [
  for (final tool in request.tools) tool.name,
];

Message _toolMessage(ScriptedProvider provider, String id) {
  return provider.requests.last.history.firstWhere(
    (message) => message.toolCallId == id,
  );
}

Message _toolMessageIn(ModelRequest request, String id) {
  return request.history.firstWhere((message) => message.toolCallId == id);
}

int _withheldTokens(List<AgentTool> withheld) {
  var chars = 0;
  for (final tool in withheld) {
    chars += jsonEncode(tool.toToolDefinition()).length;
  }
  return chars ~/ 4;
}
