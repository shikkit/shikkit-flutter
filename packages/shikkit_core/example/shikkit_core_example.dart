import 'dart:convert';

import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Future<Map<String, Object?>> getItemStatus(String id) async {
  return {'id': id, 'status': 'open'};
}

Future<Map<String, Object?>> submitRequest(String id, ActionContext ctx) async {
  return {'id': id, 'accepted': true, 'idempotencyKey': ctx.idempotencyKey};
}

Future<Map<String, Object?>> searchRecords(String query) async {
  return {
    'query': query,
    'entries': [
      {'id': '1', 'label': 'alpha', 'detail': 'kept by the host'},
    ],
  };
}

/// Registers a read action and a confirmation-gated action, then sends once.
///
/// The client is local and does not call a network endpoint.
Future<void> main() async {
  final registry = AgentToolRegistry()
    ..add(
      AgentTool(
        name: 'getItemStatus',
        description: 'Look up the status of an item',
        params: [ParamSpec.string('id', 'Item id', required: true)],
        risk: Risk.read,
        handler: (args, ctx) => getItemStatus(args['id'] as String),
      ),
    )
    ..add(
      AgentTool(
        name: 'submitRequest',
        description: 'Submit a request',
        params: [ParamSpec.string('id', 'Request id', required: true)],
        risk: Risk.critical,
        requiresConfirmation: true,
        handler: (args, ctx) => submitRequest(args['id'] as String, ctx),
      ),
    )
    ..add(
      AgentTool(
        name: 'searchRecords',
        description: 'Search records',
        params: [ParamSpec.string('query', 'Search text', required: true)],
        risk: Risk.read,
        resultView: const ResultView(
          fields: ['id', 'label'],
          maxItems: 5,
          itemsKey: 'entries',
          maxChars: 2000,
        ),
        handler: (args, ctx) => searchRecords(args['query'] as String),
      ),
    );

  var completions = 0;
  final provider = OpenAiCompatibleProvider(
    ProviderConfig(
      baseUrl: Uri.parse('https://proxy.example/v1'),
      model: 'demo-model',
      tokenProvider: () async => 'session-token',
    ),
    client: MockClient((request) async {
      completions++;
      if (completions == 1) {
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'finish_reason': 'tool_calls',
                'message': {
                  'tool_calls': [
                    {
                      'id': 'call_1',
                      'type': 'function',
                      'function': {
                        'name': 'getItemStatus',
                        'arguments': '{"id":"abc"}',
                      },
                    },
                  ],
                },
              },
            ],
            'usage': {'prompt_tokens': 20, 'completion_tokens': 8},
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({
          'choices': [
            {
              'finish_reason': 'stop',
              'message': {'content': 'The item is open.'},
            },
          ],
          'usage': {'prompt_tokens': 30, 'completion_tokens': 6},
        }),
        200,
      );
    }),
  );

  final usage = <UsageReport>[];
  final conversation = AgentConversation(
    provider: provider,
    tools: registry,
    isAuthenticated: () => true,
    systemPrompt: 'Answer using the registered actions.',
    limits: const AgentLimits(maxSteps: 5, maxResponseTokens: 1024),
    budget: ConversationBudgetGuard(
      1,
      const Pricing(inputPerMillionTokens: 1, outputPerMillionTokens: 2),
    ),
    onConfirm: (request) async => request.actionName == 'submitRequest',
    onUsage: (turn, total) => usage.add(turn),
  );

  final result = await conversation.send('What is the status of item abc?');
  if (result.finalText == null || usage.isEmpty) {
    throw StateError('The turn did not finish with usage.');
  }
}
