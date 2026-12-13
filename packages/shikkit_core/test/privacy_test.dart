import 'dart:convert';

import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  const apiKey = 'sk-privacy-sentinel';
  const inputPrice = 123456.789;
  const outputPrice = 987654.321;

  test('send posts only task data on the provider body', () async {
    final sent = <http.Request>[];
    final provider = OpenAiCompatibleProvider(
      ProviderConfig(
        baseUrl: Uri.parse('https://example.test/v1'),
        model: 'demo-model',
        apiKey: apiKey,
      ),
      client: MockClient((request) async {
        sent.add(request);
        if (sent.length == 1) {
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
              'usage': {'prompt_tokens': 12, 'completion_tokens': 4},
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
            'usage': {'prompt_tokens': 18, 'completion_tokens': 5},
          }),
          200,
        );
      }),
      warningSink: (_) {},
    );

    final registry = AgentToolRegistry()
      ..add(
        AgentTool(
          name: 'getItemStatus',
          description: 'Look up the status of an item',
          params: [ParamSpec.string('id', 'Item id')],
          risk: Risk.read,
          handler: (args, ctx) async => {'status': 'open'},
        ),
      )
      ..add(
        AgentTool(
          name: 'submitRequest',
          description: 'Submit a request',
          params: [ParamSpec.string('id', 'Request id')],
          risk: Risk.critical,
          requiresConfirmation: true,
          handler: (args, ctx) async => {'accepted': true},
        ),
      );

    final conversation = AgentConversation(
      provider: provider,
      tools: registry,
      isAuthenticated: () => true,
      systemPrompt: 'Answer from tool results.',
      limits: const AgentLimits(maxSteps: 4, maxResponseTokens: 128),
      budget: ConversationBudgetGuard(
        1000000,
        const Pricing(
          inputPerMillionTokens: inputPrice,
          outputPerMillionTokens: outputPrice,
        ),
      ),
      onConfirm: (request) async => false,
      onUsage: (turn, total) {},
    );

    final result = await conversation.send('What is the status of item abc?');

    expect(result.stopReason, TurnStopReason.completed);
    expect(sent, hasLength(2));

    final followUp = jsonDecode(sent[1].body) as Map<String, Object?>;
    final roles = (followUp['messages'] as List<Object?>)
        .map((message) => (message as Map)['role'])
        .toList();
    expect(roles, ['system', 'user', 'assistant', 'tool']);

    for (final request in sent) {
      expect(request.headers['authorization'], 'Bearer $apiKey');
      expect(request.body.contains(apiKey), isFalse);
      expect(request.body.contains('Bearer'), isFalse);
      expect(request.body.contains('Authorization'), isFalse);
      expect(request.body.contains('$inputPrice'), isFalse);
      expect(request.body.contains('$outputPrice'), isFalse);

      final body = jsonDecode(request.body) as Map<String, Object?>;
      expect(body.keys.toSet(), {
        'model',
        'messages',
        'max_tokens',
        'tools',
        'tool_choice',
      });
      expect(body['tool_choice'], 'auto');
      expect(body['max_tokens'], 128);

      final messages = body['messages'] as List<Object?>;
      for (final raw in messages) {
        final message = raw as Map<String, Object?>;
        final role = message['role'];
        switch (role) {
          case 'system':
          case 'user':
            expect(message.keys.toSet(), {'role', 'content'});
          case 'assistant':
            expect(message.keys.toSet(), {'role', 'tool_calls'});
            final calls = message['tool_calls'] as List<Object?>;
            final call = calls.single as Map<String, Object?>;
            expect(call.keys.toSet(), {'id', 'type', 'function'});
            final function = call['function'] as Map<String, Object?>;
            expect(function.keys.toSet(), {'name', 'arguments'});
          case 'tool':
            expect(message.keys.toSet(), {'role', 'content', 'tool_call_id'});
            expect(message['content'], '{"status":"open"}');
          default:
            fail('Unexpected message role $role');
        }
      }

      final tools = body['tools'] as List<Object?>;
      expect(tools, hasLength(2));
      for (final raw in tools) {
        final tool = raw as Map<String, Object?>;
        expect(tool.keys.toSet(), {'type', 'function'});
        expect(tool['type'], 'function');
        final function = tool['function'] as Map<String, Object?>;
        expect(function.keys.toSet(), {'name', 'description', 'parameters'});
        final parameters = function['parameters'] as Map<String, Object?>;
        expect(parameters.keys.toSet(), {
          'type',
          'properties',
          'required',
          'additionalProperties',
        });
        final properties = parameters['properties'] as Map<String, Object?>;
        expect(properties.keys.toSet(), {'id'});
        final id = properties['id'] as Map<String, Object?>;
        expect(id.keys.toSet(), {'description', 'type'});
      }
    }
  });

  test(
    'a field excluded by ResultView.fields never reaches the provider',
    () async {
      const sentinel = 'hidden-sentinel-value';
      final sent = <http.Request>[];
      final provider = OpenAiCompatibleProvider(
        ProviderConfig(
          baseUrl: Uri.parse('https://example.test/v1'),
          model: 'demo-model',
          apiKey: apiKey,
        ),
        client: MockClient((request) async {
          sent.add(request);
          if (sent.length < 3) {
            return http.Response(
              jsonEncode({
                'choices': [
                  {
                    'finish_reason': 'tool_calls',
                    'message': {
                      'tool_calls': [
                        {
                          'id': 'call_${sent.length}',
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
                'usage': {'prompt_tokens': 12, 'completion_tokens': 4},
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
              'usage': {'prompt_tokens': 18, 'completion_tokens': 5},
            }),
            200,
          );
        }),
        warningSink: (_) {},
      );

      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry()
          ..add(
            AgentTool(
              name: 'getItemStatus',
              description: 'Look up the status of an item',
              params: [ParamSpec.string('id', 'Item id')],
              risk: Risk.read,
              resultView: const ResultView(fields: ['status']),
              handler: (args, ctx) async => {
                'status': 'open',
                'internalNote': sentinel,
              },
            ),
          ),
        isAuthenticated: () => true,
        systemPrompt: 'Answer from tool results.',
        limits: const AgentLimits(maxSteps: 4, maxResponseTokens: 128),
      );

      final result = await conversation.send('What is the status of item abc?');

      expect(result.stopReason, TurnStopReason.completed);
      expect(sent.length, greaterThan(1));
      for (final request in sent.skip(1)) {
        expect(request.body.contains(sentinel), isFalse);
        expect(request.body.contains('internalNote'), isFalse);
      }
      expect(sent[1].body, contains(r'\"status\":\"open\"'));
    },
  );
}
