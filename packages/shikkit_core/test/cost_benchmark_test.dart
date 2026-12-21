import 'dart:convert';

import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

import 'support/benchmark_provider.dart';

/// A/B benchmark for research R12.
///
/// Catalog actions return 50 items × 12 fields. Each value is 48 characters.
/// The reduced view keeps 4 items and the `id` field.
///
/// History keeps one completed turn and drops anything older. Catalog turns
/// alternate with small talk, so each large result stays in the request for
/// its own follow-up call and the next turn, then drops. Savings are priced
/// at the full input rate on every call that would have carried those bytes,
/// while the Baseline Run serves the resend from cache at one tenth of that
/// price. This window is the data-size calibration that keeps savings plus
/// reported cost within 10% of the Baseline Run: keeping the result longer
/// over-attributes the cached resends, and dropping it before the next turn
/// under-attributes them.
const int _itemCount = 50;
const int _fieldCount = 12;
const int _fieldChars = 48;
const int _viewItems = 4;

const HistoryPolicy _history = HistoryPolicy(maxTurns: 1, keepRecentTurns: 0);

const Pricing _pricing = Pricing(
  inputPerMillionTokens: 2.5,
  cachedInputPerMillionTokens: 0.25,
  outputPerMillionTokens: 10,
);

void main() {
  test(
    'prompt tokens are the serialized request length divided by 4',
    () async {
      final provider = BenchmarkProvider(const [ModelResponse(content: 'ok')]);
      final request = ModelRequest(
        system: 'system',
        history: const [Message(role: MessageRole.user, content: 'hi')],
        maxTokens: 16,
      );
      final response = await provider.complete(request);
      final serialized = benchmarkSerializedRequest(request);
      expect(response.usage, isNotNull);
      expect(response.usage!.promptTokens, serialized.length ~/ 4);
      expect(response.usage!.cachedPromptTokens, 0);
      expect(response.usage!.completionTokens, greaterThan(0));
    },
  );

  test('cached tokens round down to 128 and only above 1024', () {
    expect(benchmarkCachedPromptTokens(0), 0);
    expect(benchmarkCachedPromptTokens(1024), 0);
    expect(benchmarkCachedPromptTokens(1025), 1024);
    expect(benchmarkCachedPromptTokens(1151), 1024);
    expect(benchmarkCachedPromptTokens(1152), 1152);
    expect(benchmarkCachedPromptTokens(2049), 2048);
  });

  test(
    'a longer follow-up reports the shared prefix as cached tokens',
    () async {
      final provider = BenchmarkProvider(const [
        ModelResponse(content: 'one'),
        ModelResponse(content: 'two'),
      ]);
      final stem = 'p' * 5000;
      Future<ModelResponse> send(String text) {
        return provider.complete(
          ModelRequest(
            system: stem,
            history: [Message(role: MessageRole.user, content: text)],
            maxTokens: 8,
          ),
        );
      }

      final first = await send('a');
      final second = await send('ab');
      expect(first.usage!.cachedPromptTokens, 0);
      final cached = second.usage!.cachedPromptTokens!;
      expect(cached, greaterThan(1024));
      expect(cached % 128, 0);
      expect(cached, lessThanOrEqualTo(second.usage!.promptTokens));
    },
  );

  test(
    'controls cost less and savings reconcile with the Baseline Run',
    () async {
      final baseline = await _run(controls: false);
      final controls = await _run(controls: true);

      final baselineCost = baseline.usage.estimatedCostUsd;
      final controlsCost = controls.usage.estimatedCostUsd;
      final savings = controls.usage.savings;
      final savingsUsd = savings.estimatedUsd!;
      final reduction = (baselineCost - controlsCost) / baselineCost;
      final reconciled = controlsCost + savingsUsd;
      final error = (reconciled - baselineCost).abs() / baselineCost;
      final portion = _resultPortionReduction(controls);

      _printTable(
        baselineCost: baselineCost,
        controlsCost: controlsCost,
        reduction: reduction,
        savings: savings,
        savingsUsd: savingsUsd,
        error: error,
        portion: portion,
        baselineSubmitted: baseline.submitted,
        controlsSubmitted: controls.submitted,
      );

      expect(reduction, greaterThanOrEqualTo(0.40), reason: 'SC-001');
      expect(baseline.submitted, 1);
      expect(controls.submitted, 1);
      expect(baseline.added, 1);
      expect(controls.added, 1);
      expect(controls.texts, baseline.texts);
      expect(controls.stops, baseline.stops);
      expect(savings.shapingTokens, greaterThan(0));
      expect(savings.staleResultTokens, greaterThan(0));
      expect(savings.historyTextTokens, greaterThan(0));
      expect(savings.withheldActionTokens, greaterThan(0));
      expect(savings.withheldActionCalls, greaterThan(0));
      expect(error, lessThanOrEqualTo(0.10), reason: 'SC-009');
      expect(portion, greaterThanOrEqualTo(0.70), reason: 'SC-004');
      for (final catalog in controls.catalogs) {
        final items = catalog['items'] as List;
        expect(items, hasLength(_itemCount));
        expect((items.first as Map).length, _fieldCount);
      }
    },
  );
}

void _printTable({
  required double baselineCost,
  required double controlsCost,
  required double reduction,
  required CostSavings savings,
  required double savingsUsd,
  required double error,
  required double portion,
  required int baselineSubmitted,
  required int controlsSubmitted,
}) {
  String money(double value) => value.toStringAsFixed(6);
  String pct(double value) => (value * 100).toStringAsFixed(2);
  print('''
Baseline cost: \$${money(baselineCost)}
Controls cost: \$${money(controlsCost)}
Reduction: ${pct(reduction)}%
Result portion reduction: ${pct(portion)}%
Reconciled cost: \$${money(controlsCost + savingsUsd)} (error ${pct(error)}%)
request submitted once: ${baselineSubmitted == 1 && controlsSubmitted == 1 ? 'yes' : 'no'}
Per-control savings:
  shaping tokens: ${savings.shapingTokens}
  stale-result tokens: ${savings.staleResultTokens}
  history-text tokens: ${savings.historyTextTokens}
  withheld-action tokens: ${savings.withheldActionTokens}
  withheld-action calls: ${savings.withheldActionCalls}
  estimated USD: \$${money(savingsUsd)}
''');
}

double _resultPortionReduction(_ScenarioRun run) {
  const ids = ['search_1', 'search_2', 'details_1'];
  var worst = 1.0;
  for (var i = 0; i < ids.length; i++) {
    final sent = _toolContent(run.provider, ids[i]);
    final full = jsonEncode(run.catalogs[i]);
    expect(sent, isNotNull, reason: ids[i]);
    final cut = 1 - sent!.length / full.length;
    if (cut < worst) worst = cut;
  }
  return worst;
}

String? _toolContent(BenchmarkProvider provider, String id) {
  for (final request in provider.requests) {
    for (final message in request.history) {
      if (message.role == MessageRole.tool && message.toolCallId == id) {
        return message.content;
      }
    }
  }
  return null;
}

class _ScenarioRun {
  _ScenarioRun({
    required this.usage,
    required this.texts,
    required this.stops,
    required this.submitted,
    required this.added,
    required this.catalogs,
    required this.provider,
  });

  final UsageReport usage;
  final List<String?> texts;
  final List<String> stops;
  final int submitted;
  final int added;
  final List<Map<String, Object?>> catalogs;
  final BenchmarkProvider provider;
}

Future<_ScenarioRun> _run({required bool controls}) async {
  final catalogs = <Map<String, Object?>>[];
  var submitted = 0;
  var added = 0;
  var selected = false;
  var seed = 0;

  Map<String, Object?> catalog() {
    final result = _catalog(seed: seed);
    seed++;
    catalogs.add(result);
    return result;
  }

  final view = controls
      ? const ResultView(
          fields: ['id'],
          maxItems: _viewItems,
          itemsKey: 'items',
        )
      : null;
  final registry = AgentToolRegistry()
    ..add(
      AgentTool(
        name: 'catalog_search',
        description: 'Search the catalog',
        params: [ParamSpec.string('query', 'Search text')],
        resultView: view,
        handler: (args, ctx) => catalog(),
      ),
    )
    ..add(
      AgentTool(
        name: 'catalog_details',
        description: 'Show one catalog group',
        params: [ParamSpec.string('id', 'Item id')],
        resultView: view,
        handler: (args, ctx) {
          selected = true;
          return catalog();
        },
      ),
    )
    ..add(
      AgentTool(
        name: 'add_to_list',
        description: 'Add a catalog item to the working list',
        params: [ParamSpec.string('id', 'Item id')],
        risk: Risk.write,
        availableWhen: controls ? () => selected : null,
        handler: (args, ctx) {
          added++;
          return {'added': true, 'id': args['id']};
        },
      ),
    )
    ..add(
      AgentTool(
        name: 'submit_request',
        description: 'Submit the prepared request',
        params: [ParamSpec.string('note', 'Request note')],
        risk: Risk.critical,
        handler: (args, ctx) {
          submitted++;
          return {'accepted': true, 'id': 'req-1'};
        },
      ),
    );

  final provider = BenchmarkProvider(_script());
  UsageReport? total;
  final conversation = AgentConversation(
    provider: provider,
    tools: registry,
    isAuthenticated: () => true,
    systemPrompt: 'Use the registered actions. Do not invent data.',
    budget: ConversationBudgetGuard(1000, _pricing),
    onConfirm: (request) async => request.actionName == 'submit_request',
    onUsage: (turn, conversationTotal) => total = conversationTotal,
    // The Baseline arm reproduces pre-change behavior — unbounded history
    // and no result ceiling — so the A/B and its reconciliation still
    // measure what the explicit controls save against sending everything.
    costControls: controls
        ? const CostControls(history: _history)
        : const CostControls(
            history: HistoryPolicy.unlimited,
            defaultResultMaxChars: 1 << 20,
          ),
  );

  final texts = <String?>[];
  final stops = <String>[];
  for (final message in _userMessages) {
    final turn = await conversation.send(message);
    texts.add(turn.finalText);
    stops.add(turn.stopReason.name);
  }
  expect(total, isNotNull);
  return _ScenarioRun(
    usage: total!,
    texts: texts,
    stops: stops,
    submitted: submitted,
    added: added,
    catalogs: catalogs,
    provider: provider,
  );
}

Map<String, Object?> _catalog({required int seed}) {
  return {
    'items': [
      for (var index = 0; index < _itemCount; index++)
        {
          'id': 'item-$seed-$index',
          for (var field = 1; field < _fieldCount; field++)
            'f${field.toString().padLeft(2, '0')}':
                'v$seed-$index-$field-${'x' * _fieldChars}',
        },
    ],
  };
}

const List<String> _userMessages = [
  'Hello.',
  'Search the catalog for lamps.',
  'What can you help with?',
  'Search the catalog for chairs.',
  'Tell me how a request is filed.',
  'Show details for the first lamp.',
  'Is the list ready?',
  'Add the first lamp to the list.',
  'Submit the request.',
  'Thanks, that is all.',
];

List<ModelResponse> _script() {
  ModelResponse answer(String text) => ModelResponse(content: text);
  ModelResponse call(String id, String name, String arguments) {
    return ModelResponse(
      toolCalls: [ToolCall(id: id, name: name, argumentsJson: arguments)],
    );
  }

  return [
    answer('Hello.'),
    call('search_1', 'catalog_search', '{"query":"lamps"}'),
    answer('Found 50 lamps.'),
    answer('I can search the catalog and file a request.'),
    call('search_2', 'catalog_search', '{"query":"chairs"}'),
    answer('Found 50 chairs.'),
    answer('Search, review details, add an item, then submit.'),
    call('details_1', 'catalog_details', '{"id":"item-0-0"}'),
    answer('Here are the details.'),
    answer('Yes. The list is ready.'),
    call('add_1', 'add_to_list', '{"id":"item-0-0"}'),
    answer('Added to the list.'),
    call('submit_1', 'submit_request', '{"note":"file the list"}'),
    answer('The request was submitted.'),
    answer('You are welcome.'),
  ];
}
