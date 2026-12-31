import 'dart:convert';
import 'dart:io';

import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

/// Feature 001 baseline. Later cost controls must leave this session unchanged
/// when they are left unset: the same request bodies, and the same per-turn
/// token, cost, source, step, and stop figures.
void main() {
  test('scripted session matches the baseline golden', () async {
    final record = _largeRecord();
    final encodedRecord = jsonEncode(record);
    expect(encodedRecord.length, inInclusiveRange(10 * 1024, 11 * 1024));

    final confirmations = <ConfirmationRequest>[];
    final capturedBodies = <String>[];
    final scripts = _scripts();
    var scriptIndex = 0;
    final provider = OpenAiCompatibleProvider(
      ProviderConfig(
        baseUrl: Uri.parse('https://example.test/v1'),
        model: 'baseline-model',
        tokenProvider: () async => 'test-token',
      ),
      client: MockClient((request) async {
        capturedBodies.add(request.body);
        if (scriptIndex >= scripts.length) {
          throw StateError('Scripted provider responses are exhausted.');
        }
        final payload = scripts[scriptIndex++];
        return http.Response(jsonEncode(payload), 200);
      }),
      warningSink: (_) => fail('proxy mode must not warn'),
    );

    const pricing = Pricing(
      inputPerMillionTokens: 2.5,
      outputPerMillionTokens: 10,
    );
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry()
        ..add(
          AgentTool(
            name: 'lookup_record',
            description: 'Look up a stored record',
            params: [ParamSpec.string('id', 'Record identifier')],
            risk: Risk.read,
            handler: (args, ctx) async => record,
          ),
        )
        ..add(
          AgentTool(
            name: 'submit_request',
            description: 'Submit the prepared request',
            params: [ParamSpec.string('note', 'Request note')],
            risk: Risk.critical,
            handler: (args, ctx) async => {'accepted': true, 'id': 'req-1'},
          ),
        ),
      isAuthenticated: () => true,
      systemPrompt: 'Use the registered actions. Do not invent data.',
      limits: const AgentLimits(maxResponseTokens: 4096),
      budget: ConversationBudgetGuard(50, pricing),
      onConfirm: (request) async {
        confirmations.add(request);
        return true;
      },
      // Send-everything keeps this compatibility proof at the pre-change
      // request bytes. The ceiling is raised because this session's record
      // is larger than the default result ceiling; the standard default
      // policy is covered by history_default_policy_test.dart.
      costControls: const CostControls(
        history: HistoryPolicy.unlimited,
        defaultResultMaxChars: 1 << 20,
      ),
    );

    const userMessages = [
      'Look up record rec-1.',
      'Is there anything else to add?',
      'Submit the request.',
      'Did it go through?',
    ];
    final turns = <Map<String, Object?>>[];
    for (final message in userMessages) {
      final start = capturedBodies.length;
      final result = await conversation.send(message);
      turns.add({
        'requestBodies': [
          for (final raw in capturedBodies.sublist(start)) jsonDecode(raw),
        ],
        'inputTokens': result.usage.inputTokens,
        'outputTokens': result.usage.outputTokens,
        'estimatedCostUsd': result.usage.estimatedCostUsd,
        'source': result.usage.source.name,
        'steps': result.steps,
        'stopReason': result.stopReason.name,
      });
    }

    expect(confirmations, hasLength(1));
    expect(confirmations.single.actionName, 'submit_request');
    expect(turns, hasLength(4));
    expect(turns[0]['steps'], 1);
    expect(turns[2]['steps'], 1);
    expect(turns[1]['steps'], 0);
    expect(turns[3]['steps'], 0);
    for (final turn in turns) {
      expect(turn['estimatedCostUsd'], greaterThan(0));
      expect(turn['source'], 'provider');
      expect(turn['stopReason'], 'completed');
    }
    expect(scriptIndex, scripts.length);

    final actual = jsonDecode(jsonEncode({'turns': turns}));
    final golden = _goldenFile();
    if (Platform.environment['UPDATE_GOLDEN'] == '1') {
      golden.parent.createSync(recursive: true);
      golden.writeAsStringSync('${_encoder.convert(actual)}\n');
    }
    if (!golden.existsSync()) {
      fail('Missing ${golden.path}. Re-run with UPDATE_GOLDEN=1.');
    }
    expect(actual, jsonDecode(golden.readAsStringSync()));
  });

  test(
    'default cost controls match the no-controls run when results fit the ceiling',
    () async {
      final record = {'id': 'rec-1', 'note': 'on file'};
      expect(jsonEncode(record).length, lessThan(8000));
      final tools = _sessionTools(record);
      for (final tool in tools) {
        expect(tool.resultView, isNull);
        expect(tool.resultMapper, isNull);
        expect(tool.availableWhen, isNull);
      }

      final golden = await _captureSession(record);
      final withControls = await _captureSession(
        record,
        costControls: const CostControls(),
      );

      expect(withControls.turns, golden.turns);
      // Both runs use the standard default policy now, so both compact the
      // same way: a small stale result replaced by the placeholder counts
      // as negative savings, identically in each run.
      for (var i = 0; i < withControls.results.length; i++) {
        expect(
          withControls.results[i].usage.savings.totalTokens,
          golden.results[i].usage.savings.totalTokens,
        );
      }
      expect(
        withControls.conversationSavings.totalTokens,
        golden.conversationSavings.totalTokens,
      );

      final fileTurns =
          (jsonDecode(_goldenFile().readAsStringSync())
                  as Map<String, Object?>)['turns']!
              as List<Object?>;
      expect(withControls.turns, hasLength(fileTurns.length));
      for (var i = 0; i < fileTurns.length; i++) {
        final expected = fileTurns[i]! as Map<String, Object?>;
        final actual = withControls.turns[i];
        expect(actual['inputTokens'], expected['inputTokens']);
        expect(actual['outputTokens'], expected['outputTokens']);
        expect(actual['estimatedCostUsd'], expected['estimatedCostUsd']);
        expect(actual['source'], expected['source']);
        expect(actual['steps'], expected['steps']);
        expect(actual['stopReason'], expected['stopReason']);
      }
    },
  );
}

List<AgentTool> _sessionTools(Map<String, Object?> record) {
  return [
    AgentTool(
      name: 'lookup_record',
      description: 'Look up a stored record',
      params: [ParamSpec.string('id', 'Record identifier')],
      risk: Risk.read,
      handler: (args, ctx) async => record,
    ),
    AgentTool(
      name: 'submit_request',
      description: 'Submit the prepared request',
      params: [ParamSpec.string('note', 'Request note')],
      risk: Risk.critical,
      handler: (args, ctx) async => {'accepted': true, 'id': 'req-1'},
    ),
  ];
}

Future<
  ({
    List<Map<String, Object?>> turns,
    List<TurnResult> results,
    CostSavings conversationSavings,
  })
>
_captureSession(
  Map<String, Object?> record, {
  CostControls? costControls,
}) async {
  final capturedBodies = <String>[];
  final scripts = _scripts();
  var scriptIndex = 0;
  final provider = OpenAiCompatibleProvider(
    ProviderConfig(
      baseUrl: Uri.parse('https://example.test/v1'),
      model: 'baseline-model',
      tokenProvider: () async => 'test-token',
    ),
    client: MockClient((request) async {
      capturedBodies.add(request.body);
      if (scriptIndex >= scripts.length) {
        throw StateError('Scripted provider responses are exhausted.');
      }
      final payload = scripts[scriptIndex++];
      return http.Response(jsonEncode(payload), 200);
    }),
    warningSink: (_) => fail('proxy mode must not warn'),
  );
  const pricing = Pricing(
    inputPerMillionTokens: 2.5,
    outputPerMillionTokens: 10,
  );
  CostSavings conversationSavings = CostSavings.none;
  final conversation = AgentConversation(
    provider: provider,
    tools: AgentToolRegistry()..addAll(_sessionTools(record)),
    isAuthenticated: () => true,
    systemPrompt: 'Use the registered actions. Do not invent data.',
    budget: ConversationBudgetGuard(50, pricing),
    onConfirm: (request) async => true,
    onUsage: (turn, total) => conversationSavings = total.savings,
    costControls: costControls,
  );
  const userMessages = [
    'Look up record rec-1.',
    'Is there anything else to add?',
    'Submit the request.',
    'Did it go through?',
  ];
  final turns = <Map<String, Object?>>[];
  final results = <TurnResult>[];
  for (final message in userMessages) {
    final start = capturedBodies.length;
    final result = await conversation.send(message);
    results.add(result);
    turns.add({
      'requestBodies': [
        for (final raw in capturedBodies.sublist(start)) jsonDecode(raw),
      ],
      'inputTokens': result.usage.inputTokens,
      'outputTokens': result.usage.outputTokens,
      'estimatedCostUsd': result.usage.estimatedCostUsd,
      'source': result.usage.source.name,
      'steps': result.steps,
      'stopReason': result.stopReason.name,
    });
  }
  expect(scriptIndex, scripts.length);
  return (
    turns: turns,
    results: results,
    conversationSavings: conversationSavings,
  );
}

const JsonEncoder _encoder = JsonEncoder.withIndent('  ');

/// About 10 KB of deterministic record JSON. The handler returns this object;
/// the loop encodes it into the tool message.
Map<String, Object?> _largeRecord() {
  final items = <Map<String, Object?>>[];
  while (jsonEncode({'records': items}).length < 10 * 1024) {
    final index = items.length.toString().padLeft(4, '0');
    items.add({
      'id': 'item-$index',
      'label': 'Record field $index',
      'note': 'n' * 48,
    });
  }
  return {'records': items};
}

List<Map<String, Object?>> _scripts() {
  return [
    _toolCall(
      id: 'call_lookup',
      name: 'lookup_record',
      arguments: '{"id":"rec-1"}',
      promptTokens: 40,
      completionTokens: 12,
    ),
    _answer(
      'Record rec-1 is on file.',
      promptTokens: 2800,
      completionTokens: 18,
    ),
    _answer('Nothing else to add.', promptTokens: 2900, completionTokens: 10),
    _toolCall(
      id: 'call_submit',
      name: 'submit_request',
      arguments: '{"note":"file the record"}',
      promptTokens: 3000,
      completionTokens: 14,
    ),
    _answer(
      'The request was submitted.',
      promptTokens: 3100,
      completionTokens: 16,
    ),
    _answer('Yes. It went through.', promptTokens: 3200, completionTokens: 12),
  ];
}

Map<String, Object?> _toolCall({
  required String id,
  required String name,
  required String arguments,
  required int promptTokens,
  required int completionTokens,
}) {
  return {
    'choices': [
      {
        'finish_reason': 'tool_calls',
        'message': {
          'content': null,
          'tool_calls': [
            {
              'id': id,
              'type': 'function',
              'function': {'name': name, 'arguments': arguments},
            },
          ],
        },
      },
    ],
    'usage': {
      'prompt_tokens': promptTokens,
      'completion_tokens': completionTokens,
    },
  };
}

Map<String, Object?> _answer(
  String content, {
  required int promptTokens,
  required int completionTokens,
}) {
  return {
    'choices': [
      {
        'finish_reason': 'stop',
        'message': {'content': content},
      },
    ],
    'usage': {
      'prompt_tokens': promptTokens,
      'completion_tokens': completionTokens,
    },
  };
}

File _goldenFile() {
  var dir = Directory.current;
  while (true) {
    if (File('${dir.path}/packages/shikkit_core/pubspec.yaml').existsSync()) {
      return File(
        '${dir.path}/packages/shikkit_core/test/golden/baseline_session.json',
      );
    }
    final parent = dir.parent;
    if (parent.path == dir.path) {
      fail('Could not locate the repository root for the baseline golden.');
    }
    dir = parent;
  }
}
