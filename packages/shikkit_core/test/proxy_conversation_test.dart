import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'support/proxy_fixtures.dart';

const _proxyBase = 'https://proxy.example.test/v1';
const _directBase = 'https://vendor.example.test/v1';
const _model = 'demo-model';
const _sentinelKey = 'sk-sentinel-direct-9f3e2c';
const _pricing = Pricing(inputPerMillionTokens: 3, outputPerMillionTokens: 15);

void main() {
  test(
    'a proxy conversation matches direct mode and never sends the key',
    () async {
      final proxy = await _run(
        proxy: true,
        responses: _fullScript(),
        approve: true,
      );
      final direct = await _run(
        proxy: false,
        responses: _fullScript(),
        approve: true,
      );

      expect(proxy.result.stopReason, TurnStopReason.completed);
      expect(proxy.result.finalText, 'Order submitted.');
      expect(proxy.result.steps, 2);
      expect(proxy.lookupRuns, 1);
      expect(proxy.submitRuns, 1);
      expect(proxy.confirmed, ['submit_order']);

      expect(proxy.client.requests, hasLength(3));
      expect(proxy.tokenCalls, proxy.client.requests.length);
      for (var i = 0; i < proxy.client.requests.length; i++) {
        final request = proxy.client.requests[i];
        expect(request.url.host, 'proxy.example.test');
        expect(request.url.toString(), '$_proxyBase/chat/completions');
        expect(_header(request, 'authorization'), 'Bearer user-token-${i + 1}');
        expect(request.body, isNot(contains(_sentinelKey)));
        for (final header in request.headers.values) {
          expect(header, isNot(contains(_sentinelKey)));
        }
      }

      expect(
        _header(direct.client.requests.first, 'authorization'),
        'Bearer $_sentinelKey',
      );
      expect(proxy.result.finalText, direct.result.finalText);
      expect(proxy.result.steps, direct.result.steps);
      expect(proxy.result.stopReason, direct.result.stopReason);
      _expectSameUsage(proxy.result.usage, direct.result.usage);

      expect(proxy.usageReports, hasLength(1));
      expect(proxy.usageReports.single.inputTokens, 66);
      expect(proxy.usageReports.single.outputTokens, 18);
      expect(proxy.usageReports.single.source, UsageSource.provider);
      expect(proxy.result.usage.inputTokens, 66);
      expect(proxy.result.usage.outputTokens, 18);
    },
  );

  test(
    'declining confirmation still blocks the action in proxy mode',
    () async {
      final run = await _run(
        proxy: true,
        responses: [
          okCompletion(
            toolCalls: [_call('call_submit', 'submit_order', '{"id":"abc"}')],
            promptTokens: 12,
            completionTokens: 3,
          ),
          okCompletion(
            text: 'Okay, I will not submit it.',
            promptTokens: 18,
            completionTokens: 7,
          ),
        ],
        approve: false,
      );

      expect(run.submitRuns, 0);
      expect(run.lookupRuns, 0);
      expect(run.confirmed, ['submit_order']);
      expect(run.result.stopReason, TurnStopReason.completed);
      expect(run.result.finalText, 'Okay, I will not submit it.');
      expect(run.client.requests, hasLength(2));
      expect(run.client.requests[1].body, contains('user declined'));
    },
  );

  test('a conversation budget still stops a proxy-mode turn', () async {
    final run = await _run(
      proxy: true,
      responses: [
        okCompletion(
          toolCalls: [_call('call_read', 'lookup_status', '{"id":"abc"}')],
          promptTokens: 10000,
          completionTokens: 10,
        ),
        okCompletion(
          text: 'should not run',
          promptTokens: 1,
          completionTokens: 1,
        ),
      ],
      approve: true,
      budget: ConversationBudgetGuard(
        2,
        const Pricing(
          inputPerMillionTokens: 1000,
          outputPerMillionTokens: 1000,
        ),
      ),
      limits: const AgentLimits(maxSteps: 4, maxResponseTokens: 100),
    );

    expect(run.result.stopReason, TurnStopReason.budgetExceeded);
    expect(run.client.requests, hasLength(1));
    expect(run.lookupRuns, 1);
  });

  test('maxSteps still stops a proxy-mode turn', () async {
    final run = await _run(
      proxy: true,
      responses: [
        okCompletion(
          toolCalls: [_call('call_read', 'lookup_status', '{"id":"abc"}')],
          promptTokens: 5,
          completionTokens: 2,
        ),
        okCompletion(
          text: 'should not run',
          promptTokens: 1,
          completionTokens: 1,
        ),
      ],
      approve: true,
      limits: const AgentLimits(maxSteps: 1),
    );

    expect(run.result.stopReason, TurnStopReason.maxSteps);
    expect(run.result.steps, 1);
    expect(run.client.requests, hasLength(1));
    expect(run.usageReports, hasLength(1));
  });
}

List<http.Response> _fullScript() {
  return [
    okCompletion(
      toolCalls: [_call('call_read', 'lookup_status', '{"id":"abc"}')],
      promptTokens: 11,
      completionTokens: 4,
    ),
    okCompletion(
      toolCalls: [_call('call_submit', 'submit_order', '{"id":"abc"}')],
      promptTokens: 22,
      completionTokens: 6,
    ),
    okCompletion(
      text: 'Order submitted.',
      promptTokens: 33,
      completionTokens: 8,
    ),
  ];
}

Map<String, Object?> _call(String id, String name, String arguments) {
  return {
    'id': id,
    'type': 'function',
    'function': {'name': name, 'arguments': arguments},
  };
}

String? _header(RecordedRequest request, String name) {
  for (final entry in request.headers.entries) {
    if (entry.key.toLowerCase() == name) return entry.value;
  }
  return null;
}

void _expectSameUsage(UsageReport proxy, UsageReport direct) {
  expect(proxy.inputTokens, direct.inputTokens);
  expect(proxy.outputTokens, direct.outputTokens);
  expect(proxy.source, direct.source);
  expect(proxy.estimatedCostUsd, direct.estimatedCostUsd);
  expect(proxy.cachedInputTokens, direct.cachedInputTokens);
}

class _Run {
  _Run({
    required this.result,
    required this.client,
    required this.tokenCalls,
    required this.usageReports,
    required this.lookupRuns,
    required this.submitRuns,
    required this.confirmed,
  });

  final TurnResult result;
  final RecordingClient client;
  final int tokenCalls;
  final List<UsageReport> usageReports;
  final int lookupRuns;
  final int submitRuns;
  final List<String> confirmed;
}

Future<_Run> _run({
  required bool proxy,
  required List<http.Response> responses,
  required bool approve,
  AgentLimits limits = const AgentLimits(),
  ConversationBudgetGuard? budget,
}) async {
  var index = 0;
  final client = RecordingClient.handler((request) async {
    return responses[index++];
  });
  var tokenCalls = 0;
  final usageReports = <UsageReport>[];
  var lookupRuns = 0;
  var submitRuns = 0;
  final confirmed = <String>[];

  final config = proxy
      ? ProviderConfig.proxy(
          baseUrl: Uri.parse(_proxyBase),
          model: _model,
          tokenProvider: () async {
            tokenCalls++;
            return 'user-token-$tokenCalls';
          },
        )
      : ProviderConfig.direct(
          baseUrl: Uri.parse(_directBase),
          model: _model,
          apiKey: _sentinelKey,
        );

  final conversation = AgentConversation(
    provider: OpenAiCompatibleProvider(
      config,
      client: client,
      warningSink: (_) {},
    ),
    tools: AgentToolRegistry()
      ..add(
        AgentTool(
          name: 'lookup_status',
          description: 'Look up an order status',
          params: [ParamSpec.string('id', 'Identifier')],
          risk: Risk.read,
          handler: (args, ctx) async {
            lookupRuns++;
            return {'status': 'open'};
          },
        ),
      )
      ..add(
        AgentTool(
          name: 'submit_order',
          description: 'Submit an order',
          params: [ParamSpec.string('id', 'Identifier')],
          risk: Risk.critical,
          requiresConfirmation: true,
          handler: (args, ctx) async {
            submitRuns++;
            return {'status': 'submitted'};
          },
        ),
      ),
    isAuthenticated: () => true,
    limits: limits,
    budget: budget ?? ConversationBudgetGuard(1000, _pricing),
    onConfirm: (request) async {
      confirmed.add(request.actionName);
      return approve;
    },
    onUsage: (turn, total) => usageReports.add(turn),
  );

  final result = await conversation.send('Look up abc, then submit it');
  return _Run(
    result: result,
    client: client,
    tokenCalls: tokenCalls,
    usageReports: usageReports,
    lookupRuns: lookupRuns,
    submitRuns: submitRuns,
    confirmed: confirmed,
  );
}
