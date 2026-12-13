import 'dart:convert';
import 'dart:io';

import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

import 'support/scripted_provider.dart';

void main() {
  test('shaping savings appear on the turn and accumulate', () async {
    final perCall = _shapingTokens();
    final reports = <UsageReport>[];
    final turns = await _shapedConversation(
      onUsage: (turn, total) {
        reports.add(total);
      },
    );

    expect(turns, hasLength(2));
    expect(turns[0].usage.savings.shapingTokens, perCall);
    expect(turns[1].usage.savings.shapingTokens, perCall);
    expect(turns[0].usage.savings.staleResultTokens, 0);
    expect(turns[0].usage.savings.historyTextTokens, 0);
    expect(turns[0].usage.savings.withheldActionTokens, 0);
    expect(reports, hasLength(2));
    expect(reports[0].savings.shapingTokens, perCall);
    expect(reports[1].savings.shapingTokens, perCall * 2);
    expect(
      reports[1].savings.shapingTokens,
      turns[0].usage.savings.shapingTokens +
          turns[1].usage.savings.shapingTokens,
    );
  });

  test('stale-result and history-text savings are separate', () async {
    final reports = <UsageReport>[];
    final turns = await _historyConversation(
      onUsage: (turn, total) => reports.add(total),
    );

    expect(turns[1].usage.savings.staleResultTokens, greaterThan(0));
    expect(turns[1].usage.savings.historyTextTokens, 0);
    expect(turns[2].usage.savings.staleResultTokens, greaterThan(0));
    expect(turns[2].usage.savings.historyTextTokens, greaterThan(0));
    expect(
      turns[2].usage.savings.staleResultTokens,
      isNot(turns[2].usage.savings.historyTextTokens),
    );
    expect(turns[2].usage.savings.shapingTokens, 0);
    expect(turns[2].usage.savings.withheldActionTokens, 0);
    expect(
      reports.last.savings.staleResultTokens,
      greaterThan(turns[2].usage.savings.staleResultTokens),
    );
    expect(
      reports.last.savings.historyTextTokens,
      turns.fold<int>(
        0,
        (sum, turn) => sum + turn.usage.savings.historyTextTokens,
      ),
    );
    expect(
      reports.last.savings.staleResultTokens,
      turns.fold<int>(
        0,
        (sum, turn) => sum + turn.usage.savings.staleResultTokens,
      ),
    );
  });

  test('withheld action count and tokens appear on the report', () async {
    final hidden = AgentTool(
      name: 'hidden_action',
      description: 'Offered only when the list already has an entry',
      params: const [],
      availableWhen: () => false,
      handler: (args, ctx) => 'ran',
    );
    final reports = <UsageReport>[];
    final turn = await _send(
      tools: [
        AgentTool(
          name: 'lookup_record',
          description: 'Look up a record',
          params: const [],
          handler: (args, ctx) => 'ok',
        ),
        hidden,
      ],
      responses: const [ModelResponse(content: 'Nothing to add.')],
      onUsage: (turn, total) => reports.add(total),
    );

    final tokens = jsonEncode(hidden.toToolDefinition()).length ~/ 4;
    expect(tokens, greaterThan(0));
    expect(turn.usage.savings.withheldActionCalls, 1);
    expect(turn.usage.savings.withheldActionTokens, tokens);
    expect(turn.calls.single.withheldActions, 1);
    expect(reports.single.savings.withheldActionCalls, 1);
    expect(reports.single.savings.withheldActionTokens, tokens);
    expect(turn.usage.savings.shapingTokens, 0);
    expect(turn.usage.savings.staleResultTokens, 0);
    expect(turn.usage.savings.historyTextTokens, 0);
  });

  test('controls off match the Baseline figures with no savings', () async {
    const pricing = Pricing(
      inputPerMillionTokens: 2.5,
      outputPerMillionTokens: 10,
    );
    final baseline = await _fixedUsageRun(
      budget: ConversationBudgetGuard(50, pricing),
    );
    final controlsOff = await _fixedUsageRun(
      budget: ConversationBudgetGuard(50, pricing),
    );

    expect(controlsOff.savings, CostSavings.none);
    expect(baseline.savings, CostSavings.none);
    expect(controlsOff.inputTokens, baseline.inputTokens);
    expect(controlsOff.outputTokens, baseline.outputTokens);
    expect(controlsOff.estimatedCostUsd, baseline.estimatedCostUsd);
    expect(controlsOff.inputTokens, 100);
    expect(controlsOff.outputTokens, 20);
  });

  test('estimated USD uses the guard input price, otherwise null', () async {
    const pricing = Pricing(
      inputPerMillionTokens: 2.5,
      outputPerMillionTokens: 10,
      cachedInputPerMillionTokens: 0.25,
    );
    final reports = <UsageReport>[];
    final priced = await _shapedConversation(
      budget: ConversationBudgetGuard(100, pricing),
      onUsage: (turn, total) => reports.add(total),
    );
    final unpriced = await _shapedConversation();

    for (final turn in priced) {
      expect(turn.usage.savings.totalTokens, greaterThan(0));
      expect(
        turn.usage.savings.estimatedUsd,
        turn.usage.savings.totalTokens *
            pricing.inputPerMillionTokens /
            1000000,
      );
    }
    expect(reports, isNotEmpty);
    expect(
      reports.last.savings.estimatedUsd,
      reports.last.savings.totalTokens *
          pricing.inputPerMillionTokens /
          1000000,
    );
    expect(
      reports.last.savings.estimatedUsd,
      priced.fold<double>(
        0,
        (sum, turn) => sum + turn.usage.savings.estimatedUsd!,
      ),
    );
    for (final turn in unpriced) {
      expect(turn.usage.savings.totalTokens, greaterThan(0));
      expect(turn.usage.savings.estimatedUsd, isNull);
    }
  });

  test('savings do not change spend or token totals', () async {
    const pricing = Pricing(
      inputPerMillionTokens: 2.5,
      outputPerMillionTokens: 10,
    );
    final open = await _fixedUsageRun(
      budget: ConversationBudgetGuard(50, pricing),
    );
    final shaped = await _fixedUsageRun(
      budget: ConversationBudgetGuard(50, pricing),
      resultView: const ResultView(fields: ['id']),
    );

    expect(shaped.savings.totalTokens, greaterThan(0));
    expect(open.savings, CostSavings.none);
    expect(shaped.inputTokens, open.inputTokens);
    expect(shaped.outputTokens, open.outputTokens);
    expect(shaped.estimatedCostUsd, open.estimatedCostUsd);
    expect(
      shaped.estimatedCostUsd,
      pricing.costOf(inputTokens: 100, outputTokens: 20),
    );
    expect(
      shaped.estimatedCostUsd,
      isNot(
        pricing.costOf(
          inputTokens: 100 - shaped.savings.totalTokens,
          outputTokens: 20,
        ),
      ),
    );
  });

  test('every savings field is documented as an estimate', () {
    final source = _readCoreFile('lib/src/cost/cost_savings.dart');
    final classDoc = source.split('class CostSavings').first;
    expect(classDoc, contains('Every value is an estimate'));
    final body = source
        .split('class CostSavings')[1]
        .split('class ModelCallInfo')
        .first;
    for (final field in [
      'shapingTokens',
      'staleResultTokens',
      'historyTextTokens',
      'withheldActionTokens',
      'withheldActionCalls',
      'estimatedUsd',
    ]) {
      expect(body, contains(field), reason: field);
    }
    expect(body, contains('estimate'));
    expect(
      source.split('class ModelCallInfo').last,
      contains('Every value is an estimate'),
    );
  });
}

int _shapingTokens() {
  final full = jsonEncode(_payload()).length;
  final shaped = jsonEncode({'id': 'a'}).length;
  return (full - shaped) ~/ 4;
}

Map<String, Object?> _payload() => {'id': 'a', 'note': 'n' * 400};

Future<List<TurnResult>> _shapedConversation({
  BudgetGuard? budget,
  UsageCallback? onUsage,
}) {
  return _run(
    tools: [
      AgentTool(
        name: 'lookup_record',
        description: 'Look up a record',
        params: const [],
        resultView: const ResultView(fields: ['id']),
        handler: (args, ctx) => _payload(),
      ),
    ],
    responses: const [
      ModelResponse(
        toolCalls: [
          ToolCall(id: 'call_1', name: 'lookup_record', argumentsJson: '{}'),
        ],
        usage: ModelUsage(promptTokens: 40, completionTokens: 8),
      ),
      ModelResponse(
        content: 'Found it.',
        usage: ModelUsage(promptTokens: 80, completionTokens: 4),
      ),
      ModelResponse(
        content: 'Nothing else.',
        usage: ModelUsage(promptTokens: 90, completionTokens: 4),
      ),
    ],
    messages: const ['Look up a.', 'Anything else?'],
    budget: budget,
    onUsage: onUsage,
  );
}

Future<List<TurnResult>> _historyConversation({UsageCallback? onUsage}) {
  return _run(
    tools: [
      AgentTool(
        name: 'lookup_record',
        description: 'Look up a record',
        params: const [],
        handler: (args, ctx) => 'R' * 80,
      ),
    ],
    responses: [
      for (var turn = 0; turn < 3; turn++) ...[
        ModelResponse(
          toolCalls: [
            ToolCall(
              id: 'call_$turn',
              name: 'lookup_record',
              argumentsJson: '{}',
            ),
          ],
          usage: const ModelUsage(promptTokens: 30, completionTokens: 6),
        ),
        ModelResponse(
          content: 'a$turn',
          usage: const ModelUsage(promptTokens: 50, completionTokens: 4),
        ),
      ],
    ],
    messages: const ['u0', 'u1', 'u2'],
    costControls: const CostControls(
      history: HistoryPolicy(
        staleResultAfterTurns: 1,
        keepRecentTurns: 0,
        maxTurns: 1,
      ),
    ),
    onUsage: onUsage,
  );
}

/// Two calls with fixed provider usage. A [resultView] adds shaping savings
/// without changing the scripted token counts.
Future<UsageReport> _fixedUsageRun({
  BudgetGuard? budget,
  ResultView? resultView,
}) async {
  final turns = await _run(
    tools: [
      AgentTool(
        name: 'lookup_record',
        description: 'Look up a record',
        params: const [],
        resultView: resultView,
        handler: (args, ctx) => _payload(),
      ),
    ],
    responses: const [
      ModelResponse(
        toolCalls: [
          ToolCall(id: 'call_1', name: 'lookup_record', argumentsJson: '{}'),
        ],
        usage: ModelUsage(promptTokens: 40, completionTokens: 8),
      ),
      ModelResponse(
        content: 'Found it.',
        usage: ModelUsage(promptTokens: 60, completionTokens: 12),
      ),
    ],
    messages: const ['Look up a.'],
    budget: budget,
  );
  expect(turns, hasLength(1));
  return turns.single.usage;
}

Future<TurnResult> _send({
  required List<AgentTool> tools,
  required List<ModelResponse> responses,
  UsageCallback? onUsage,
}) {
  return _run(
    tools: tools,
    responses: responses,
    messages: const ['Go'],
    onUsage: onUsage,
  ).then((turns) => turns.single);
}

Future<List<TurnResult>> _run({
  required List<AgentTool> tools,
  required List<ModelResponse> responses,
  required List<String> messages,
  BudgetGuard? budget,
  CostControls? costControls,
  UsageCallback? onUsage,
}) async {
  final provider = ScriptedProvider(responses);
  final registry = AgentToolRegistry();
  for (final tool in tools) {
    registry.add(tool);
  }
  final conversation = AgentConversation(
    provider: provider,
    tools: registry,
    isAuthenticated: () => true,
    budget: budget,
    costControls: costControls,
    onUsage: onUsage,
  );
  final turns = <TurnResult>[];
  for (final message in messages) {
    turns.add(await conversation.send(message));
  }
  for (final turn in turns) {
    expect(turn.stopReason, TurnStopReason.completed);
  }
  return turns;
}

String _readCoreFile(String relative) {
  var dir = Directory.current;
  while (true) {
    final local = File('${dir.path}/$relative');
    final pubspec = File('${dir.path}/pubspec.yaml');
    if (pubspec.existsSync() && local.existsSync()) {
      final name = pubspec.readAsStringSync();
      if (name.contains('name: shikkit_core')) {
        return local.readAsStringSync();
      }
    }
    final nested = File('${dir.path}/packages/shikkit_core/$relative');
    if (nested.existsSync()) return nested.readAsStringSync();
    final parent = dir.parent;
    if (parent.path == dir.path) {
      fail('Could not find $relative from ${Directory.current.path}.');
    }
    dir = parent;
  }
}
