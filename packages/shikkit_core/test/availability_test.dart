import 'dart:async';
import 'dart:convert';

import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

import 'support/scripted_provider.dart';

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

int _withheldTokens(List<AgentTool> withheld) {
  var chars = 0;
  for (final tool in withheld) {
    chars += jsonEncode(tool.toToolDefinition()).length;
  }
  return chars ~/ 4;
}
