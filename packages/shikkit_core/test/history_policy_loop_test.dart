import 'dart:convert';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

import 'support/scripted_provider.dart';

void main() {
  test(
    'turn 30 stays within 150% of turn 10 only when a policy is set',
    () async {
      final withPolicy = await _runTurns(
        30,
        history: const HistoryPolicy(maxTurns: 3, keepRecentTurns: 1),
      );
      final baseline = await _runTurns(30);

      expect(withPolicy[29], lessThanOrEqualTo(withPolicy[9] * 1.5));
      for (var i = 1; i < baseline.length; i++) {
        expect(
          baseline[i],
          greaterThan(baseline[i - 1]),
          reason: 'turn ${i + 1}',
        );
      }
    },
  );

  test('requests within one turn share the history prefix', () async {
    const marker = 'KEEP-PREFIX-TOKEN';
    final provider = ScriptedProvider([
      const ModelResponse(content: 'noted'),
      ModelResponse(
        toolCalls: [
          ToolCall(id: 'call_1', name: 'lookup_record', argumentsJson: '{}'),
        ],
      ),
      const ModelResponse(content: 'done'),
    ]);
    final conversation = _conversation(
      provider,
      tool: _lookup((args, ctx) => 'r' * 2000),
      history: const HistoryPolicy(maxTokens: 20, keepRecentTurns: 0),
    );

    await conversation.send(marker);
    await conversation.send('go');

    expect(provider.requests, hasLength(3));
    final first = provider.requests[1].history;
    final second = provider.requests[2].history;
    expect(second.length, greaterThan(first.length));
    for (var i = 0; i < first.length; i++) {
      expect(second[i].role, first[i].role);
      expect(second[i].content, first[i].content);
      expect(second[i].toolCallId, first[i].toolCallId);
    }
    expect(second.map((message) => message.content), contains(marker));
  });

  test('a confirmation pending during a turn keeps its tool call', () async {
    final provider = ScriptedProvider([
      const ModelResponse(content: 'ready'),
      ModelResponse(
        toolCalls: [
          ToolCall(id: 'call_1', name: 'submit_record', argumentsJson: '{}'),
        ],
      ),
      const ModelResponse(content: 'submitted'),
    ]);
    var confirmations = 0;
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry()
        ..add(
          AgentTool(
            name: 'submit_record',
            description: 'Submit the record',
            params: const [],
            requiresConfirmation: true,
            handler: (args, ctx) => 'saved',
          ),
        ),
      isAuthenticated: () => true,
      onConfirm: (request) async {
        confirmations++;
        expect(request.actionName, 'submit_record');
        expect(request.toolCallId, 'call_1');
        return true;
      },
      costControls: const CostControls(
        history: HistoryPolicy(
          maxTurns: 1,
          keepRecentTurns: 0,
          staleResultAfterTurns: 1,
        ),
      ),
    );

    await conversation.send('prepare');
    final turn = await conversation.send('submit it');

    expect(confirmations, 1);
    expect(turn.stopReason, TurnStopReason.completed);
    expect(turn.finalText, 'submitted');
    final followUp = provider.requests.last.history;
    expect(
      followUp.any(
        (message) =>
            message.toolCalls?.any((call) => call.id == 'call_1') ?? false,
      ),
      isTrue,
    );
    expect(
      followUp.any(
        (message) =>
            message.role == MessageRole.tool && message.toolCallId == 'call_1',
      ),
      isTrue,
    );
  });

  test('stale savings are counted before history text savings', () async {
    final resultBody = jsonEncode('R' * 80);
    final provider = ScriptedProvider([
      for (var turn = 0; turn < 3; turn++) ...[
        ModelResponse(
          toolCalls: [
            ToolCall(
              id: 'call_$turn',
              name: 'lookup_record',
              argumentsJson: '{}',
            ),
          ],
        ),
        ModelResponse(content: 'a$turn'),
      ],
    ]);
    final conversation = _conversation(
      provider,
      tool: _lookup((args, ctx) => 'R' * 80),
      history: const HistoryPolicy(
        staleResultAfterTurns: 1,
        keepRecentTurns: 0,
        maxTurns: 1,
      ),
    );

    final turns = <TurnResult>[];
    for (var turn = 0; turn < 3; turn++) {
      turns.add(await conversation.send('u$turn'));
    }

    expect(resultBody.length, 82);
    // A cleared result keeps its outcome, so it saves 24 of the 82
    // characters, not 44.
    expect(turns[1].calls.first.savings.staleResultTokens, 6);
    expect(turns[1].calls.first.savings.historyTextTokens, 0);
    expect(turns[2].calls.first.savings.staleResultTokens, 26);
    expect(turns[2].calls.first.savings.historyTextTokens, 1);
    expect(turns[1].calls.last.savings.staleResultTokens, 6);
    expect(turns[2].calls.last.savings.historyTextTokens, 1);
  });

  test('no history policy sends the same requests as Baseline', () async {
    Future<List<ModelRequest>> run(CostControls? costControls) async {
      final provider = ScriptedProvider([
        ModelResponse(
          toolCalls: [
            const ToolCall(
              id: 'call_1',
              name: 'lookup_record',
              argumentsJson: '{}',
            ),
          ],
        ),
        const ModelResponse(content: 'found'),
        const ModelResponse(content: 'again'),
      ]);
      final conversation = _conversation(
        provider,
        tool: _lookup((args, ctx) => {'id': 'a', 'note': 'short'}),
        costControls: costControls,
      );
      await conversation.send('look');
      await conversation.send('next');
      return provider.requests;
    }

    final baseline = await run(null);
    final controls = await run(const CostControls());
    expect(controls, hasLength(baseline.length));
    for (var i = 0; i < baseline.length; i++) {
      _expectSameRequest(baseline[i], controls[i]);
    }
  });

  test('a question about a dropped detail still completes', () async {
    const secret = 'DETAIL-OMEGA-7741';
    final provider = ScriptedProvider([
      ModelResponse(
        toolCalls: [
          const ToolCall(
            id: 'call_1',
            name: 'lookup_record',
            argumentsJson: '{}',
          ),
        ],
      ),
      const ModelResponse(content: 'stored'),
      const ModelResponse(content: 'ok'),
      const ModelResponse(content: 'I can continue without that detail.'),
    ]);
    final conversation = _conversation(
      provider,
      tool: _lookup((args, ctx) => secret),
      history: const HistoryPolicy(maxTurns: 1, keepRecentTurns: 0),
    );

    await conversation.send('remember this');
    await conversation.send('thanks');
    final turn = await conversation.send('What about DETAIL-OMEGA-7741?');

    expect(turn.stopReason, TurnStopReason.completed);
    expect(turn.finalText, 'I can continue without that detail.');
    expect(
      provider.requests.last.history.where(
        (message) => message.role == MessageRole.tool,
      ),
      isEmpty,
    );
  });

  test(
    'a shorter request after compaction scales the budget projection down',
    () async {
      const pricing = Pricing(
        inputPerMillionTokens: 1000000,
        outputPerMillionTokens: 1000000,
      );
      final guard = ConversationBudgetGuard(160, pricing);
      final provider = ScriptedProvider(
        [
          ModelResponse(
            toolCalls: [
              const ToolCall(
                id: 'call_1',
                name: 'lookup_record',
                argumentsJson: '{}',
              ),
            ],
          ),
          const ModelResponse(content: 'ok'),
          const ModelResponse(content: 'continued'),
        ],
        usageFor: (request) {
          final big = request.history.any(
            (message) => (message.content?.length ?? 0) > 1000,
          );
          return ModelUsage(promptTokens: big ? 100 : 1, completionTokens: 1);
        },
      );
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry()..add(_lookup((args, ctx) => 'H' * 20000)),
        isAuthenticated: () => true,
        limits: const AgentLimits(maxResponseTokens: 10),
        budget: guard,
        costControls: const CostControls(
          defaultResultMaxChars: 100000,
          history: HistoryPolicy(maxTokens: 30, keepRecentTurns: 0),
        ),
      );

      final first = await conversation.send('hi');
      final second = await conversation.send('next');

      expect(first.stopReason, TurnStopReason.completed);
      expect(second.stopReason, TurnStopReason.completed);
      expect(second.finalText, 'continued');
    },
  );
}

Future<List<int>> _runTurns(int count, {HistoryPolicy? history}) async {
  final provider = ScriptedProvider(
    [for (var i = 0; i < count; i++) ModelResponse(content: _assistantText(i))],
    usageFor: (request) {
      var chars = 0;
      for (final message in request.history) {
        chars += message.content?.length ?? 0;
      }
      return ModelUsage(promptTokens: chars ~/ 4, completionTokens: 1);
    },
  );
  final conversation = _conversation(provider, history: history);
  final sizes = <int>[];
  for (var i = 0; i < count; i++) {
    final turn = await conversation.send(_userText(i));
    sizes.add(turn.calls.first.inputTokens);
  }
  return sizes;
}

String _userText(int i) => 'U${i.toString().padLeft(2, '0')}${'x' * 200}';

String _assistantText(int i) => 'A${i.toString().padLeft(2, '0')}${'y' * 200}';

AgentTool _lookup(
  Object? Function(Map<String, Object?> args, Object ctx) handler,
) {
  return AgentTool(
    name: 'lookup_record',
    description: 'Look up a record',
    params: const [],
    handler: (args, ctx) => handler(args, ctx),
  );
}

AgentConversation _conversation(
  ScriptedProvider provider, {
  AgentTool? tool,
  HistoryPolicy? history,
  CostControls? costControls,
}) {
  return AgentConversation(
    provider: provider,
    tools: AgentToolRegistry()..add(tool ?? _lookup((args, ctx) => 'ok')),
    isAuthenticated: () => true,
    costControls:
        costControls ??
        (history == null ? null : CostControls(history: history)),
  );
}

void _expectSameRequest(ModelRequest expected, ModelRequest actual) {
  expect(actual.system, expected.system);
  expect(actual.maxTokens, expected.maxTokens);
  expect(
    actual.tools.map((tool) => tool.name).toList(),
    expected.tools.map((tool) => tool.name).toList(),
  );
  expect(actual.history, hasLength(expected.history.length));
  for (var i = 0; i < expected.history.length; i++) {
    expect(actual.history[i].role, expected.history[i].role);
    expect(actual.history[i].content, expected.history[i].content);
    expect(actual.history[i].toolCallId, expected.history[i].toolCallId);
    expect(
      actual.history[i].toolCalls
          ?.map((call) => '${call.id}:${call.name}:${call.argumentsJson}')
          .toList(),
      expected.history[i].toolCalls
          ?.map((call) => '${call.id}:${call.name}:${call.argumentsJson}')
          .toList(),
    );
  }
}
