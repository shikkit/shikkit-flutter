import 'dart:convert';
import 'dart:io';

import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

/// Compatibility proof for [AgentConversation.send]. Later work on this branch
/// must leave this session unchanged: the same request bodies, and the same
/// per-turn token, cost, source, step, stop, and [onUsage] figures.
void main() {
  test('scripted send session matches the send golden', () async {
    final handlerCalls = <String>[];
    final confirmations = <ConfirmationRequest>[];
    final capturedBodies = <String>[];
    final usageInvocations = <Map<String, Object?>>[];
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
            name: 'lookup_status',
            description: 'Look up a stored status',
            params: [ParamSpec.string('id', 'Status identifier')],
            risk: Risk.read,
            handler: (args, ctx) async {
              handlerCalls.add('lookup_status');
              return {'id': args['id'], 'status': 'open'};
            },
          ),
        )
        ..add(
          AgentTool(
            name: 'submit_request',
            description: 'Submit the prepared request',
            params: [ParamSpec.string('note', 'Request note')],
            risk: Risk.critical,
            handler: (args, ctx) async {
              handlerCalls.add('submit_request');
              return {'accepted': true, 'id': 'req-1'};
            },
          ),
        ),
      isAuthenticated: () => true,
      systemPrompt: 'Use the registered actions. Do not invent data.',
      limits: const AgentLimits(maxResponseTokens: 4096),
      budget: ConversationBudgetGuard(50, pricing),
      onConfirm: (request) async {
        confirmations.add(request);
        return confirmations.length == 1;
      },
      onUsage: (turn, total) {
        usageInvocations.add({
          'turn': _usagePayload(turn),
          'conversation': _usagePayload(total),
        });
      },
      // Send-everything keeps this compatibility proof at the pre-change
      // request bytes; the standard default policy is covered elsewhere.
      costControls: const CostControls(history: HistoryPolicy.unlimited),
    );

    const userMessages = [
      'Look up status item-1.',
      'Submit the request.',
      'Submit the request again.',
    ];
    final turns = <Map<String, Object?>>[];
    for (final message in userMessages) {
      final bodyStart = capturedBodies.length;
      final usageStart = usageInvocations.length;
      final result = await conversation.send(message);
      turns.add({
        'requestBodies': [
          for (final raw in capturedBodies.sublist(bodyStart)) jsonDecode(raw),
        ],
        'inputTokens': result.usage.inputTokens,
        'outputTokens': result.usage.outputTokens,
        'estimatedCostUsd': result.usage.estimatedCostUsd,
        'source': result.usage.source.name,
        'steps': result.steps,
        'stopReason': result.stopReason.name,
        'onUsage': usageInvocations.sublist(usageStart),
      });
    }

    expect(handlerCalls, ['lookup_status', 'submit_request']);
    expect(confirmations, hasLength(2));
    expect(confirmations[0].actionName, 'submit_request');
    expect(confirmations[1].actionName, 'submit_request');
    expect(turns, hasLength(3));
    for (final turn in turns) {
      expect(turn['steps'], 1);
      expect(turn['estimatedCostUsd'], greaterThan(0));
      expect(turn['source'], 'provider');
      expect(turn['stopReason'], 'completed');
      expect(turn['onUsage'], hasLength(1));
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
}

const JsonEncoder _encoder = JsonEncoder.withIndent('  ');

Map<String, Object?> _usagePayload(UsageReport report) {
  final savings = report.savings;
  return {
    'inputTokens': report.inputTokens,
    'outputTokens': report.outputTokens,
    'estimatedCostUsd': report.estimatedCostUsd,
    'source': report.source.name,
    'cachedInputTokens': report.cachedInputTokens,
    'savings': {
      'shapingTokens': savings.shapingTokens,
      'staleResultTokens': savings.staleResultTokens,
      'historyTextTokens': savings.historyTextTokens,
      'withheldActionTokens': savings.withheldActionTokens,
      'withheldActionCalls': savings.withheldActionCalls,
      'estimatedUsd': savings.estimatedUsd,
    },
  };
}

List<Map<String, Object?>> _scripts() {
  return [
    _toolCall(
      id: 'call_lookup',
      name: 'lookup_status',
      arguments: '{"id":"item-1"}',
      promptTokens: 40,
      completionTokens: 12,
    ),
    _answer('Status item-1 is open.', promptTokens: 80, completionTokens: 14),
    _toolCall(
      id: 'call_submit',
      name: 'submit_request',
      arguments: '{"note":"file the status"}',
      promptTokens: 120,
      completionTokens: 16,
    ),
    _answer(
      'The request was submitted.',
      promptTokens: 160,
      completionTokens: 18,
    ),
    _toolCall(
      id: 'call_submit_again',
      name: 'submit_request',
      arguments: '{"note":"repeat the status"}',
      promptTokens: 200,
      completionTokens: 16,
    ),
    _answer(
      'The request was not submitted.',
      promptTokens: 220,
      completionTokens: 14,
    ),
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
        '${dir.path}/packages/shikkit_core/test/golden/send_session.json',
      );
    }
    final parent = dir.parent;
    if (parent.path == dir.path) {
      fail('Could not locate the repository root for the send golden.');
    }
    dir = parent;
  }
}
