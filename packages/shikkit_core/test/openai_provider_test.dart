import 'dart:async';
import 'dart:convert';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  const base = 'https://example.test/v1';

  ModelRequest request() {
    return ModelRequest(
      system: 'Answer with the tool result as data.',
      tools: [
        AgentTool(
          name: 'get_status',
          description: 'Look up a status',
          params: [ParamSpec.string('id', 'Identifier')],
          handler: (args, _) async => args['id'],
        ),
      ],
      history: [
        const Message(role: MessageRole.user, content: 'What is the status?'),
        const Message(
          role: MessageRole.assistant,
          content: null,
          toolCalls: [
            ToolCall(
              id: 'call_1',
              name: 'get_status',
              argumentsJson: '{"id":"abc"}',
            ),
          ],
        ),
        const Message(
          role: MessageRole.tool,
          toolCallId: 'call_1',
          content: '{"status":"open"}',
        ),
      ],
      maxTokens: 128,
    );
  }

  Map<String, Object?> decode(http.Request sent) {
    return jsonDecode(sent.body) as Map<String, Object?>;
  }

  Future<Map<String, Object?>> sentBody(
    ModelRequest request, {
    required bool streamed,
  }) async {
    Map<String, Object?>? sent;
    final provider = OpenAiCompatibleProvider(
      ProviderConfig(
        baseUrl: Uri.parse(base),
        model: 'demo-model',
        apiKey: 'test-key',
      ),
      client: streamed
          ? MockClient.streaming((httpRequest, bodyStream) async {
              final bytes = await bodyStream.toBytes();
              sent = jsonDecode(utf8.decode(bytes)) as Map<String, Object?>;
              return http.StreamedResponse(
                Stream<List<int>>.value(
                  utf8.encode(
                    'data: ${jsonEncode({
                      'choices': [
                        {
                          'delta': {'content': 'ok'},
                          'finish_reason': 'stop',
                        },
                      ],
                    })}\n\ndata: [DONE]\n\n',
                  ),
                ),
                200,
              );
            })
          : MockClient((httpRequest) async {
              sent = jsonDecode(httpRequest.body) as Map<String, Object?>;
              return http.Response(
                jsonEncode({
                  'choices': [
                    {
                      'finish_reason': 'stop',
                      'message': {'content': 'ok'},
                    },
                  ],
                }),
                200,
              );
            }),
      warningSink: (_) {},
    );
    if (streamed) {
      await provider.completeStream(request).toList();
    } else {
      await provider.complete(request);
    }
    return sent!;
  }

  test('posts the wire body with max_tokens and a bearer api key', () async {
    http.Request? sent;
    final provider = OpenAiCompatibleProvider(
      ProviderConfig(
        baseUrl: Uri.parse(base),
        model: 'demo-model',
        apiKey: 'test-key',
        headers: {'X-Trace': 'abc'},
      ),
      client: MockClient((httpRequest) async {
        sent = httpRequest;
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'finish_reason': 'stop',
                'message': {'content': 'It is open.'},
              },
            ],
            'usage': {'prompt_tokens': 11, 'completion_tokens': 4},
          }),
          200,
        );
      }),
      warningSink: (_) {},
    );

    final response = await provider.complete(request());
    final captured = sent!;
    final body = decode(captured);

    expect(captured.method, 'POST');
    expect(captured.url.toString(), '$base/chat/completions');
    expect(captured.headers['authorization'], 'Bearer test-key');
    expect(captured.headers['content-type'], contains('application/json'));
    expect(captured.headers['x-trace'], 'abc');
    expect(body['model'], 'demo-model');
    expect(body['max_tokens'], 128);
    expect(body['tool_choice'], 'auto');

    final messages = body['messages'] as List<Object?>;
    expect(messages.map((message) => (message as Map)['role']), [
      'system',
      'user',
      'assistant',
      'tool',
    ]);
    final assistant = messages[2] as Map<String, Object?>;
    final toolCalls = assistant['tool_calls'] as List<Object?>;
    expect(toolCalls.single, {
      'id': 'call_1',
      'type': 'function',
      'function': {'name': 'get_status', 'arguments': '{"id":"abc"}'},
    });
    expect((messages[3] as Map)['tool_call_id'], 'call_1');

    final tools = body['tools'] as List<Object?>;
    expect(tools.single, request().tools.single.toToolDefinition());

    expect(response.content, 'It is open.');
    expect(response.finishReason, 'stop');
    expect(response.toolCalls, isEmpty);
    expect(response.usage?.promptTokens, 11);
    expect(response.usage?.completionTokens, 4);
  });

  test(
    'parses tool calls and omits usage when the provider leaves it out',
    () async {
      final provider = OpenAiCompatibleProvider(
        ProviderConfig(
          baseUrl: Uri.parse('$base/'),
          model: 'demo-model',
          tokenProvider: () async => 'proxy-token',
        ),
        client: MockClient((httpRequest) async {
          expect(httpRequest.headers['authorization'], 'Bearer proxy-token');
          expect(httpRequest.url.toString(), '$base/chat/completions');
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'finish_reason': 'tool_calls',
                  'message': {
                    'content': null,
                    'tool_calls': [
                      {
                        'id': 'call_9',
                        'type': 'function',
                        'function': {
                          'name': 'get_status',
                          'arguments': '{"id":"abc"}',
                        },
                      },
                    ],
                  },
                },
              ],
            }),
            200,
          );
        }),
        warningSink: (_) => fail('proxy mode must not warn'),
      );

      final response = await provider.complete(
        const ModelRequest(maxTokens: 16, history: []),
      );

      expect(response.content, isNull);
      expect(response.finishReason, 'tool_calls');
      expect(response.usage, isNull);
      expect(response.toolCalls.single.id, 'call_9');
      expect(response.toolCalls.single.name, 'get_status');
      expect(response.toolCalls.single.argumentsJson, '{"id":"abc"}');
    },
  );

  test('always sends max_tokens when there are no tools', () async {
    Map<String, Object?>? body;
    final provider = OpenAiCompatibleProvider(
      ProviderConfig(baseUrl: Uri.parse(base), model: 'demo-model'),
      client: MockClient((httpRequest) async {
        body = jsonDecode(httpRequest.body) as Map<String, Object?>;
        expect(httpRequest.headers.containsKey('authorization'), isFalse);
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'finish_reason': 'stop',
                'message': {'content': 'ok'},
              },
            ],
          }),
          200,
        );
      }),
    );

    await provider.complete(const ModelRequest(maxTokens: 32));
    expect(body!['max_tokens'], 32);
    expect(body!.containsKey('tools'), isFalse);
  });

  group('tool_choice follows actionsAllowed', () {
    for (final streamed in [false, true]) {
      final label = streamed ? 'streamed' : 'not streamed';
      test('$label: allowed sends auto, closing sends none with the same '
          'tools, no tools sends no choice', () async {
        final tools = request().tools;
        final allowed = ModelRequest(tools: tools, maxTokens: 128);
        final closing = ModelRequest(
          tools: tools,
          maxTokens: 128,
          actionsAllowed: false,
        );
        const withoutTools = ModelRequest(maxTokens: 128);

        final allowedBody = await sentBody(allowed, streamed: streamed);
        final closingBody = await sentBody(closing, streamed: streamed);
        final withoutToolsBody = await sentBody(
          withoutTools,
          streamed: streamed,
        );

        expect(allowedBody['tool_choice'], 'auto');
        expect(closingBody['tool_choice'], 'none');
        expect(
          jsonEncode(closingBody['tools']),
          jsonEncode(allowedBody['tools']),
        );
        expect(withoutToolsBody.containsKey('tool_choice'), isFalse);
        expect(withoutToolsBody.containsKey('tools'), isFalse);
      });
    }
  });

  test('direct mode warns once per provider', () async {
    final warnings = <String>[];
    Future<http.Response> ok(http.Request request) async {
      return http.Response(
        jsonEncode({
          'choices': [
            {
              'finish_reason': 'stop',
              'message': {'content': 'ok'},
            },
          ],
        }),
        200,
      );
    }

    final provider = OpenAiCompatibleProvider(
      ProviderConfig(
        baseUrl: Uri.parse(base),
        model: 'demo-model',
        apiKey: 'test-key',
      ),
      client: MockClient(ok),
      warningSink: warnings.add,
    );

    await provider.complete(const ModelRequest(maxTokens: 8));
    await provider.complete(const ModelRequest(maxTokens: 8));

    expect(warnings, hasLength(1));
    expect(warnings.single.toLowerCase(), contains('production'));
    expect(warnings.single.toLowerCase(), contains('proxy'));
  });

  test('empty apiKey is a configuration error', () {
    expect(
      () => ProviderConfig(
        baseUrl: Uri.parse(base),
        model: 'demo-model',
        apiKey: '',
      ),
      throwsArgumentError,
    );
  });

  test('HTTP errors become ProviderException with developer detail', () async {
    final provider = OpenAiCompatibleProvider(
      ProviderConfig(
        baseUrl: Uri.parse(base),
        model: 'demo-model',
        apiKey: 'test-key',
      ),
      client: MockClient((_) async => http.Response('upstream failed', 502)),
      warningSink: (_) {},
    );

    await expectLater(
      provider.complete(const ModelRequest(maxTokens: 8)),
      throwsA(
        isA<ProviderException>()
            .having((error) => error.statusCode, 'statusCode', 502)
            .having(
              (error) => error.message,
              'message',
              contains('upstream failed'),
            )
            .having((error) => error.toString(), 'toString', contains('502')),
      ),
    );
  });

  test('timeouts and network errors become ProviderException', () async {
    final timeoutProvider = OpenAiCompatibleProvider(
      ProviderConfig(baseUrl: Uri.parse(base), model: 'demo-model'),
      client: MockClient((_) async => throw TimeoutException('slow')),
    );
    await expectLater(
      timeoutProvider.complete(const ModelRequest(maxTokens: 8)),
      throwsA(
        isA<ProviderException>().having(
          (error) => error.cause,
          'cause',
          isA<TimeoutException>(),
        ),
      ),
    );

    final networkProvider = OpenAiCompatibleProvider(
      ProviderConfig(baseUrl: Uri.parse(base), model: 'demo-model'),
      client: MockClient(
        (_) async => throw http.ClientException('connection refused'),
      ),
    );
    await expectLater(
      networkProvider.complete(const ModelRequest(maxTokens: 8)),
      throwsA(
        isA<ProviderException>().having(
          (error) => error.cause,
          'cause',
          isA<http.ClientException>(),
        ),
      ),
    );
  });
}
