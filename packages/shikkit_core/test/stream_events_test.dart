import 'dart:async';
import 'dart:convert';

import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

import 'support/scripted_streaming_provider.dart';

void main() {
  AgentTool lookup({
    bool confirm = false,
    Future<Object?> Function(Map<String, Object?> args, ActionContext ctx)?
    handler,
  }) {
    return AgentTool(
      name: 'get_status',
      description: 'Look up a status',
      params: [ParamSpec.string('id', 'Identifier')],
      risk: Risk.read,
      requiresConfirmation: confirm,
      handler: handler ?? (args, _) async => {'id': args['id']},
    );
  }

  ToolCall toolCall(
    String id, {
    String name = 'get_status',
    Object? arguments,
  }) {
    return ToolCall(
      id: id,
      name: name,
      argumentsJson: jsonEncode(arguments ?? {'id': 'a'}),
    );
  }

  ScriptedStreamResponse textTurn(
    List<String> chunks, {
    String? finishReason = 'stop',
    ModelUsage? usage,
  }) {
    return ScriptedStreamResponse(
      chunks: chunks,
      response: ModelResponse(
        content: chunks.join(),
        finishReason: finishReason,
        usage: usage,
      ),
    );
  }

  AgentConversation conversation({
    required AgentProvider provider,
    AgentToolRegistry? tools,
    FutureOr<bool> Function()? isAuthenticated,
    AgentLimits limits = const AgentLimits(),
    BudgetGuard? budget,
    UsageCallback? onUsage,
    ConfirmationHandler? onConfirm,
  }) {
    return AgentConversation(
      provider: provider,
      tools: tools ?? AgentToolRegistry(),
      isAuthenticated: isAuthenticated ?? () => true,
      limits: limits,
      budget: budget,
      onUsage: onUsage,
      onConfirm: onConfirm,
    );
  }

  test('a text-only turn emits deltas then completion', () async {
    final provider = ScriptedStreamingProvider([
      textTurn(['Hel', 'lo']),
    ]);
    final events = await conversation(
      provider: provider,
    ).sendStream('Hello').toList();

    expect(events.map((event) => event.runtimeType), [
      ThinkingStarted,
      TextDelta,
      TextDelta,
      TextCompleted,
      TurnFinished,
    ]);
    expect((events[0] as ThinkingStarted).step, 0);
    expect((events[1] as TextDelta).text, 'Hel');
    expect((events[2] as TextDelta).text, 'lo');
    final completed = events[3] as TextCompleted;
    expect(completed.text, 'Hello');
    expect(completed.truncated, isFalse);
    final finished = events[4] as TurnFinished;
    expect(finished.result.stopReason, TurnStopReason.completed);
    expect(finished.result.finalText, 'Hello');
  });

  test('a tool turn emits action events around the next model step', () async {
    final provider = ScriptedStreamingProvider([
      ScriptedStreamResponse(
        response: ModelResponse(
          toolCalls: [toolCall('call_1')],
          finishReason: 'tool_calls',
        ),
      ),
      textTurn(['Done']),
    ]);
    final events = await conversation(
      provider: provider,
      tools: AgentToolRegistry()..add(lookup()),
    ).sendStream('Look up a').toList();

    expect(events.map((event) => event.runtimeType), [
      ThinkingStarted,
      ActionStarted,
      ActionFinished,
      ThinkingStarted,
      TextDelta,
      TextCompleted,
      TurnFinished,
    ]);
    expect((events[0] as ThinkingStarted).step, 0);
    final started = events[1] as ActionStarted;
    expect(started.toolCallId, 'call_1');
    expect(started.actionName, 'get_status');
    expect(started.arguments, {'id': 'a'});
    expect(started.origin, ActionOrigin.assistant);
    final finished = events[2] as ActionFinished;
    expect(finished.outcome.status, ActionStatus.succeeded);
    expect(finished.outcome.result, {'id': 'a'});
    expect((events[3] as ThinkingStarted).step, 1);
    expect((events.last as TurnFinished).result.steps, 1);
  });

  test('confirmation is requested before the action starts', () async {
    final provider = ScriptedStreamingProvider([
      ScriptedStreamResponse(
        response: ModelResponse(
          toolCalls: [toolCall('call_1')],
          finishReason: 'tool_calls',
        ),
      ),
      textTurn(['Done']),
    ]);
    final events = <AgentEvent>[];
    final requested = Completer<ConfirmationRequested>();
    final stream = conversation(
      provider: provider,
      tools: AgentToolRegistry()..add(lookup(confirm: true)),
    ).sendStream('Look up a');
    final subscription = stream.listen((event) {
      events.add(event);
      if (event is ConfirmationRequested && !requested.isCompleted) {
        requested.complete(event);
      }
    });
    final confirmation = await requested.future;
    expect(events.whereType<ActionStarted>(), isEmpty);
    confirmation.decision.approve();
    await subscription.asFuture<void>();

    final types = events.map((event) => event.runtimeType).toList();
    expect(
      types.indexOf(ConfirmationRequested),
      lessThan(types.indexOf(ActionStarted)),
    );
    expect(
      events.whereType<ActionStarted>().length,
      events.whereType<ActionFinished>().length,
    );
  });

  test('invalid arguments and an unknown tool skip ActionStarted', () async {
    final provider = ScriptedStreamingProvider([
      ScriptedStreamResponse(
        response: ModelResponse(
          toolCalls: [
            toolCall('call_bad', arguments: {'id': 1}),
            toolCall('call_missing', name: 'missing_tool'),
          ],
          finishReason: 'tool_calls',
        ),
      ),
      textTurn(['Noted']),
    ]);
    final events = await conversation(
      provider: provider,
      tools: AgentToolRegistry()..add(lookup()),
    ).sendStream('Do both').toList();

    final outcomes = events.whereType<ActionFinished>().map(
      (event) => event.outcome,
    );
    expect(events.whereType<ActionStarted>(), isEmpty);
    expect(outcomes.map((outcome) => outcome.status), [
      ActionStatus.invalidArguments,
      ActionStatus.invalidArguments,
    ]);
    final followUp = provider.requests[1].history;
    expect(followUp[2].content, contains('must be a string'));
    expect(followUp[3].content, "Unknown tool 'missing_tool'.");
  });

  test(
    'a throwing handler finishes as failed with a developer error',
    () async {
      final provider = ScriptedStreamingProvider([
        ScriptedStreamResponse(
          response: ModelResponse(
            toolCalls: [toolCall('call_1')],
            finishReason: 'tool_calls',
          ),
        ),
        textTurn(['Stopped']),
      ]);
      final events = await conversation(
        provider: provider,
        tools: AgentToolRegistry()
          ..add(
            lookup(handler: (args, _) async => throw StateError('disk full')),
          ),
      ).sendStream('Look up a').toList();

      final outcome = events.whereType<ActionFinished>().single.outcome;
      expect(outcome.status, ActionStatus.failed);
      expect(outcome.error, contains('disk full'));
      expect(outcome.result, isNull);
    },
  );

  test('a non-streaming provider emits one text delta', () async {
    final provider = ScriptedProvider([
      () async =>
          const ModelResponse(content: 'All at once', finishReason: 'stop'),
    ]);
    final events = await conversation(
      provider: provider,
    ).sendStream('Hi').toList();

    expect(events.whereType<TextDelta>().map((event) => event.text), [
      'All at once',
    ]);
    expect(events.whereType<TextCompleted>().single.text, 'All at once');
  });

  test('length finish marks the text truncated', () async {
    final provider = ScriptedStreamingProvider([
      textTurn(['cut'], finishReason: 'length'),
    ]);
    final events = await conversation(
      provider: provider,
    ).sendStream('Hi').toList();

    expect(events.whereType<TextCompleted>().single.truncated, isTrue);
  });

  test('budget, step limit, and provider failure finish the turn', () async {
    final budgetProvider = ScriptedStreamingProvider([
      textTurn(['nope']),
    ]);
    final budgetEvents = await conversation(
      provider: budgetProvider,
      budget: ConversationBudgetGuard(
        0,
        const Pricing(inputPerMillionTokens: 1, outputPerMillionTokens: 1),
      ),
    ).sendStream('Hi').toList();
    expect(
      (budgetEvents.single as TurnFinished).result.stopReason,
      TurnStopReason.budgetExceeded,
    );
    expect(budgetProvider.requests, isEmpty);

    final stepProvider = ScriptedStreamingProvider([
      ScriptedStreamResponse(
        response: ModelResponse(
          toolCalls: [toolCall('call_1')],
          finishReason: 'tool_calls',
        ),
      ),
      textTurn(['should not run']),
    ]);
    final stepEvents = await conversation(
      provider: stepProvider,
      tools: AgentToolRegistry()..add(lookup()),
      limits: const AgentLimits(maxSteps: 1),
    ).sendStream('Hi').toList();
    expect(
      stepEvents.whereType<TurnFinished>().single.result.stopReason,
      TurnStopReason.maxSteps,
    );
    expect(stepProvider.requests, hasLength(1));

    final failing = ScriptedProvider([
      () async => throw ProviderException('down'),
    ]);
    final failed = await conversation(
      provider: failing,
    ).sendStream('Hi').toList();
    expect(
      (failed.last as TurnFinished).result.stopReason,
      TurnStopReason.providerError,
    );
  });

  test('a signed-out user finishes unauthenticated without throwing', () async {
    final provider = ScriptedStreamingProvider([
      textTurn(['secret']),
    ]);
    final events = await conversation(
      provider: provider,
      isAuthenticated: () => false,
    ).sendStream('Hi').toList();

    expect(events, hasLength(1));
    expect(
      (events.single as TurnFinished).result.stopReason,
      TurnStopReason.unauthenticated,
    );
    expect(provider.requests, isEmpty);
  });

  test('overlapping sendStream calls throw StateError', () async {
    final gate = Completer<void>();
    final provider = ScriptedStreamingProvider([
      ScriptedStreamResponse(
        chunks: ['Hi'],
        gates: [gate],
        response: const ModelResponse(content: 'Hi', finishReason: 'stop'),
      ),
    ]);
    final conversationUnderTest = conversation(provider: provider);
    final started = Completer<void>();
    final subscription = conversationUnderTest.sendStream('one').listen((
      event,
    ) {
      if (event is ThinkingStarted && !started.isCompleted) {
        started.complete();
      }
    });
    await started.future.timeout(const Duration(seconds: 2));

    expect(() => conversationUnderTest.sendStream('two'), throwsStateError);
    await subscription.cancel();
  });

  test('provider usage is reported once and estimated when absent', () async {
    final reported = <UsageReport>[];
    final withUsage = ScriptedStreamingProvider([
      textTurn([
        'Hi',
      ], usage: const ModelUsage(promptTokens: 11, completionTokens: 4)),
    ]);
    await conversation(
      provider: withUsage,
      onUsage: (turn, _) => reported.add(turn),
    ).sendStream('Hi').toList();
    expect(reported, hasLength(1));
    expect(reported.single.source, UsageSource.provider);
    expect(reported.single.inputTokens, 11);
    expect(reported.single.outputTokens, 4);

    final estimated = <UsageReport>[];
    final withoutUsage = ScriptedProvider([
      () async => const ModelResponse(content: 'Hi', finishReason: 'stop'),
    ]);
    await conversation(
      provider: withoutUsage,
      onUsage: (turn, _) => estimated.add(turn),
      budget: ConversationBudgetGuard(
        100,
        const Pricing(inputPerMillionTokens: 1, outputPerMillionTokens: 1),
      ),
    ).sendStream('Hi').toList();
    expect(estimated, hasLength(1));
    expect(estimated.single.source, UsageSource.estimated);
  });
}
