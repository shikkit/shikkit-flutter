import 'dart:async';
import 'dart:convert';

import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

import 'support/scripted_streaming_provider.dart';

void main() {
  const pricing = Pricing(
    inputPerMillionTokens: 1000000,
    outputPerMillionTokens: 1000000,
  );

  ToolCall toolCall(String id) {
    return ToolCall(
      id: id,
      name: 'get_status',
      argumentsJson: jsonEncode({'id': 'a'}),
    );
  }

  AgentTool lookup({
    Future<Object?> Function(Map<String, Object?> args, ActionContext ctx)?
    handler,
  }) {
    return AgentTool(
      name: 'get_status',
      description: 'Look up a status',
      params: [ParamSpec.string('id', 'Identifier')],
      handler: handler ?? (args, _) async => 'ok',
    );
  }

  test(
    'cancel during streaming drops unfinished tool calls from history',
    () async {
      final gate = Completer<void>();
      final provider = ScriptedStreamingProvider([
        ScriptedStreamResponse(
          chunks: const ['Hello!!!', 'more'],
          gates: [null, gate],
          response: ModelResponse(
            content: 'Hello!!!more',
            toolCalls: [toolCall('call_1')],
            finishReason: 'tool_calls',
          ),
        ),
        const ScriptedStreamResponse(
          response: ModelResponse(content: 'after', finishReason: 'stop'),
        ),
      ]);
      final token = TurnCancellation();
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry()..add(lookup()),
        isAuthenticated: () => true,
      );
      final events = <AgentEvent>[];
      final sawDelta = Completer<void>();
      final subscription = conversation
          .sendStream('Hi', cancellation: token)
          .listen((event) {
            events.add(event);
            if (event is TextDelta && !sawDelta.isCompleted) {
              sawDelta.complete();
            }
          });
      await sawDelta.future.timeout(const Duration(seconds: 2));
      token.cancel();
      await subscription.asFuture<void>();

      expect(provider.aborted, isTrue);
      final finished = events.whereType<TurnFinished>().single;
      expect(finished.result.stopReason, TurnStopReason.cancelled);
      expect(finished.result.finalText, isNull);

      final followUp = await conversation.sendStream('next').toList();
      expect(
        followUp.whereType<TurnFinished>().single.result.stopReason,
        TurnStopReason.completed,
      );
      final history = provider.requests.last.history;
      expect(
        history.where(
          (message) =>
              message.role == MessageRole.assistant &&
              message.toolCalls != null &&
              message.toolCalls!.isNotEmpty,
        ),
        isEmpty,
      );
      expect(
        history
            .where((message) => message.role == MessageRole.assistant)
            .single
            .content,
        'Hello!!!',
      );
    },
  );

  test('cancel before the first model call makes no provider call', () async {
    var usageCalls = 0;
    final provider = ScriptedStreamingProvider([
      const ScriptedStreamResponse(
        response: ModelResponse(content: 'nope', finishReason: 'stop'),
      ),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry(),
      isAuthenticated: () => true,
      onUsage: (turn, total) => usageCalls++,
    );
    final token = TurnCancellation()..cancel();
    final events = await conversation
        .sendStream('Hi', cancellation: token)
        .toList();

    expect(provider.requests, isEmpty);
    expect(
      events.whereType<TurnFinished>().single.result.stopReason,
      TurnStopReason.cancelled,
    );
    expect(events.whereType<TurnFinished>().single.result.finalText, isNull);
    expect(usageCalls, 0);
  });

  test(
    'cancel while a handler runs lets it finish and stops the turn',
    () async {
      final started = Completer<void>();
      final release = Completer<void>();
      var runs = 0;
      final provider = ScriptedStreamingProvider([
        ScriptedStreamResponse(
          response: ModelResponse(
            toolCalls: [toolCall('call_1')],
            finishReason: 'tool_calls',
          ),
        ),
        const ScriptedStreamResponse(
          response: ModelResponse(
            content: 'should not run',
            finishReason: 'stop',
          ),
        ),
      ]);
      final token = TurnCancellation();
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry()
          ..add(
            lookup(
              handler: (args, _) async {
                runs++;
                started.complete();
                await release.future;
                return 'done';
              },
            ),
          ),
        isAuthenticated: () => true,
      );

      final events = <AgentEvent>[];
      final subscription = conversation
          .sendStream('Hi', cancellation: token)
          .listen(events.add);
      await started.future.timeout(const Duration(seconds: 2));
      token.cancel();
      release.complete();
      await subscription.asFuture<void>();

      expect(runs, 1);
      expect(
        events.whereType<ActionFinished>().single.outcome.status,
        ActionStatus.succeeded,
      );
      expect(
        events.whereType<TurnFinished>().single.result.stopReason,
        TurnStopReason.cancelled,
      );
      expect(provider.requests, hasLength(1));
    },
  );

  test('cancel between tool calls skips the remaining calls', () async {
    var secondRuns = 0;
    final firstStarted = Completer<void>();
    final provider = ScriptedStreamingProvider([
      ScriptedStreamResponse(
        response: ModelResponse(
          toolCalls: [toolCall('call_1'), toolCall('call_2')],
          finishReason: 'tool_calls',
        ),
      ),
      const ScriptedStreamResponse(
        response: ModelResponse(
          content: 'should not run',
          finishReason: 'stop',
        ),
      ),
    ]);
    final token = TurnCancellation();
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry()
        ..add(
          AgentTool(
            name: 'get_status',
            description: 'Look up a status',
            params: [ParamSpec.string('id', 'Identifier')],
            handler: (args, ctx) async {
              if (ctx.toolCallId == 'call_1') {
                firstStarted.complete();
                token.cancel();
                return 'first';
              }
              secondRuns++;
              return 'second';
            },
          ),
        ),
      isAuthenticated: () => true,
    );

    final events = <AgentEvent>[];
    final subscription = conversation
        .sendStream('Hi', cancellation: token)
        .listen(events.add);
    await firstStarted.future.timeout(const Duration(seconds: 2));
    await subscription.asFuture<void>();

    expect(secondRuns, 0);
    expect(events.whereType<ActionFinished>(), hasLength(1));
    expect(provider.requests, hasLength(1));

    final followUpProviderRequests = provider.requests.length;
    await conversation.continueTurn().toList();
    final history = provider.requests[followUpProviderRequests].history;
    final assistant = history
        .where((message) => message.role == MessageRole.assistant)
        .single;
    expect(assistant.toolCalls?.map((call) => call.id), ['call_1']);
    expect(
      history
          .where((message) => message.role == MessageRole.tool)
          .map((message) => message.toolCallId),
      ['call_1'],
    );
  });

  test(
    'a cancelled call is estimated and recorded on the budget guard',
    () async {
      final gate = Completer<void>();
      const partial = 'Hello!!!';
      final provider = ScriptedStreamingProvider([
        ScriptedStreamResponse(
          chunks: const [partial, 'more'],
          gates: [null, gate],
          response: const ModelResponse(
            content: 'Hello!!!more',
            finishReason: 'stop',
          ),
        ),
      ]);
      final guard = ConversationBudgetGuard(1000000, pricing);
      UsageReport? reported;
      final token = TurnCancellation();
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry(),
        isAuthenticated: () => true,
        budget: guard,
        onUsage: (turn, total) => reported = turn,
      );
      final sawDelta = Completer<void>();
      final subscription = conversation
          .sendStream('Hi', cancellation: token)
          .listen((event) {
            if (event is TextDelta && !sawDelta.isCompleted) {
              sawDelta.complete();
            }
          });
      await sawDelta.future.timeout(const Duration(seconds: 2));
      token.cancel();
      await subscription.asFuture<void>();

      expect(reported, isNotNull);
      expect(reported!.source, UsageSource.estimated);
      expect(reported!.outputTokens, partial.length ~/ 4);
      expect(guard.spentUsd, reported!.inputTokens + reported!.outputTokens);
      expect(reported!.inputTokens, greaterThan(0));
    },
  );

  test('send never returns cancelled', () async {
    final provider = ScriptedProvider([
      () async => const ModelResponse(content: 'ok', finishReason: 'stop'),
      () async => throw ProviderException('down'),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry(),
      isAuthenticated: () => true,
    );

    final completed = await conversation.send('Hi');
    final failed = await conversation.send('Again');
    expect(completed.stopReason, isNot(TurnStopReason.cancelled));
    expect(failed.stopReason, isNot(TurnStopReason.cancelled));
  });
}
