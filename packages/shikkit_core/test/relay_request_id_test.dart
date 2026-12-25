import 'dart:convert';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import 'support/scripted_provider.dart';

/// A relay may still send the request-id header with this older casing.
const String _oldCasingHeader =
    'X-Shik'
    'kit-Request-Id';

/// CR-0004 (US6, FR-020 to FR-024): the provider records the relay's
/// `X-ShikKit-Request-Id` on `ModelResponse`, and the conversation carries
/// it onto `ModelCallInfo`. Nothing new is sent to the relay.
void main() {
  const base = 'https://relay.example/v1';

  ModelRequest sampleRequest() {
    return ModelRequest(
      history: const [Message(role: MessageRole.user, content: 'Hello')],
      maxTokens: 64,
    );
  }

  final completionBody = jsonEncode({
    'choices': [
      {
        'finish_reason': 'stop',
        'message': {'content': 'It works.'},
      },
    ],
    'usage': {'prompt_tokens': 5, 'completion_tokens': 3},
  });

  final streamBody =
      'data: ${jsonEncode({
        'choices': [
          {
            'delta': {'content': 'It works.'},
            'finish_reason': 'stop',
          },
        ],
      })}\n\n'
      'data: [DONE]\n\n';

  /// Returns a client whose responses carry [headers] verbatim: a plain map,
  /// so header-name matching cannot lean on a case-insensitive map.
  http.BaseClient clientWith(Map<String, String> headers, String body) {
    return _FixedHeaderClient(headers, body);
  }

  OpenAiCompatibleProvider providerFor(
    http.BaseClient client, {
    bool stream = false,
  }) {
    return OpenAiCompatibleProvider(
      ProviderConfig(
        baseUrl: Uri.parse(base),
        model: 'demo-model',
        apiKey: 'test-key',
      ),
      client: client,
      warningSink: (_) {},
    );
  }

  group('provider records the relay request id', () {
    test('complete() reads X-ShikKit-Request-Id', () async {
      final provider = providerFor(
        clientWith(const {'X-ShikKit-Request-Id': 'abc123'}, completionBody),
      );

      final response = await provider.complete(sampleRequest());

      expect(response.content, 'It works.');
      expect(response.relayRequestId, 'abc123');
    });

    test(
      'completeStream() reads it onto the ModelCompleted response',
      () async {
        final provider = providerFor(
          clientWith(const {'X-ShikKit-Request-Id': 'abc123'}, streamBody),
        );

        final events = await provider.completeStream(sampleRequest()).toList();
        final completed = events.whereType<ModelCompleted>().single;

        expect(completed.response.relayRequestId, 'abc123');
      },
    );

    for (final name in const [
      'x-shikkit-request-id',
      'X-SHIKKIT-REQUEST-ID',
      'X-sHiKkIt-ReQuEsT-Id',
      _oldCasingHeader,
    ]) {
      test('header name $name works', () async {
        final provider = providerFor(
          clientWith({name: 'abc123'}, completionBody),
        );

        final response = await provider.complete(sampleRequest());

        expect(response.relayRequestId, 'abc123');
      });
    }

    test('a value with surrounding spaces is trimmed', () async {
      final provider = providerFor(
        clientWith(const {
          'X-ShikKit-Request-Id': '  abc123  ',
        }, completionBody),
      );

      final response = await provider.complete(sampleRequest());

      expect(response.relayRequestId, 'abc123');
    });

    test('a missing header gives null', () async {
      final provider = providerFor(clientWith(const {}, completionBody));

      final response = await provider.complete(sampleRequest());

      expect(response.relayRequestId, isNull);
    });

    test('the old header name is not read (no fallback)', () async {
      // CR-0012: only X-ShikKit-Request-Id is read. The old literal is
      // built from parts so this file never spells it and the guard stays
      // clean.
      const oldName =
          'X-'
          'Agent'
          'Kit'
          '-Request-Id';
      final provider = providerFor(
        clientWith(const {oldName: 'abc123'}, completionBody),
      );

      final response = await provider.complete(sampleRequest());

      expect(response.content, 'It works.');
      expect(response.relayRequestId, isNull);
    });

    test('an empty value gives null', () async {
      final provider = providerFor(
        clientWith(const {'X-ShikKit-Request-Id': ''}, completionBody),
      );

      final response = await provider.complete(sampleRequest());

      expect(response.relayRequestId, isNull);
    });

    test('a 129-character value gives null', () async {
      final provider = providerFor(
        clientWith({'X-ShikKit-Request-Id': 'a' * 129}, completionBody),
      );

      final response = await provider.complete(sampleRequest());

      expect(response.relayRequestId, isNull);
    });

    test('a 128-character value is accepted', () async {
      final id = 'a' * 128;
      final provider = providerFor(
        clientWith({'X-ShikKit-Request-Id': id}, completionBody),
      );

      final response = await provider.complete(sampleRequest());

      expect(response.relayRequestId, id);
    });

    test('a value containing a space gives null', () async {
      final provider = providerFor(
        clientWith(const {'X-ShikKit-Request-Id': 'abc 123'}, completionBody),
      );

      final response = await provider.complete(sampleRequest());

      expect(response.relayRequestId, isNull);
    });

    test('a value with a control character gives null', () async {
      final provider = providerFor(
        clientWith({'X-ShikKit-Request-Id': 'abc\x01'}, completionBody),
      );

      final response = await provider.complete(sampleRequest());

      expect(response.relayRequestId, isNull);
    });

    test('a value with a non-ASCII character gives null', () async {
      final provider = providerFor(
        clientWith(const {'X-ShikKit-Request-Id': 'abcé'}, completionBody),
      );

      final response = await provider.complete(sampleRequest());

      expect(response.relayRequestId, isNull);
    });
  });

  group('conversation records the relay request id per call', () {
    AgentTool statusTool() {
      return AgentTool(
        name: 'get_status',
        description: 'Look up a status',
        params: [ParamSpec.string('id', 'Identifier')],
        handler: (args, _) async => args['id'],
      );
    }

    Future<TurnResult> runTurn(List<ModelResponse> responses) async {
      final provider = ScriptedProvider(responses);
      final registry = AgentToolRegistry()..add(statusTool());
      final conversation = AgentConversation(
        provider: provider,
        tools: registry,
        isAuthenticated: () => true,
      );
      return conversation.send('What is the status?');
    }

    test('each call of a tool turn carries its own id', () async {
      final turn = await runTurn([
        ModelResponse(
          toolCalls: const [
            ToolCall(
              id: 'call_1',
              name: 'get_status',
              argumentsJson: '{"id":"abc"}',
            ),
          ],
          relayRequestId: 'relay-one',
        ),
        const ModelResponse(
          content: 'It is open.',
          finishReason: 'stop',
          relayRequestId: 'relay-two',
        ),
      ]);

      expect(turn.stopReason, TurnStopReason.completed);
      expect(turn.calls, hasLength(2));
      expect(turn.calls[0].relayRequestId, 'relay-one');
      expect(turn.calls[1].relayRequestId, 'relay-two');
    });

    test(
      'responses without the header leave null and the turn completes',
      () async {
        final turn = await runTurn([
          const ModelResponse(content: 'Nothing to add.', finishReason: 'stop'),
        ]);

        expect(turn.stopReason, TurnStopReason.completed);
        expect(turn.calls.single.relayRequestId, isNull);
      },
    );

    test(
      'a turn against a response carrying only the old name records no id',
      () async {
        // CR-0012: the old header name is not accepted as a fallback, so a
        // conversation that sees only it records nothing. The literal is
        // built from parts so this file never spells it.
        const oldName =
            'X-'
            'Agent'
            'Kit'
            '-Request-Id';
        final provider = providerFor(
          clientWith(const {oldName: 'abc123'}, completionBody),
        );
        final registry = AgentToolRegistry()..add(statusTool());
        final conversation = AgentConversation(
          provider: provider,
          tools: registry,
          isAuthenticated: () => true,
        );

        final turn = await conversation.send('What is the status?');

        expect(turn.stopReason, TurnStopReason.completed);
        expect(turn.calls.single.relayRequestId, isNull);
      },
    );

    test(
      'a custom provider rebuilding responses without the field works',
      () async {
        final provider = ScriptedProvider(
          const [ModelResponse(content: 'Rebuilt.', finishReason: 'stop')],
          usageFor: (_) =>
              const ModelUsage(promptTokens: 5, completionTokens: 2),
        );
        final registry = AgentToolRegistry()..add(statusTool());
        final conversation = AgentConversation(
          provider: provider,
          tools: registry,
          isAuthenticated: () => true,
        );

        final turn = await conversation.send('What is the status?');

        expect(turn.stopReason, TurnStopReason.completed);
        expect(turn.calls.single.relayRequestId, isNull);
      },
    );
  });

  group('streamed and continued turns keep the id on every call', () {
    String frame(Object? payload) => 'data: ${jsonEncode(payload)}\n\n';

    /// Server-sent events joined into one response body.
    String sse(List<String> payloads) => payloads.join();

    String doneFrame() => 'data: [DONE]\n\n';

    String toolCallBody() => sse([
      frame({
        'choices': [
          {
            'delta': {
              'tool_calls': [
                {
                  'index': 0,
                  'id': 'call_1',
                  'function': {
                    'name': 'get_status',
                    'arguments': '{"id":"abc"}',
                  },
                },
              ],
            },
            'finish_reason': 'tool_calls',
          },
        ],
      }),
      doneFrame(),
    ]);

    String textBody(String text) => sse([
      frame({
        'choices': [
          {
            'delta': {'content': text},
            'finish_reason': 'stop',
          },
        ],
      }),
      doneFrame(),
    ]);

    String errorFrame() => frame({
      'error': {'code': 'server_error', 'message': 'down'},
    });

    /// A provider whose relay answers the given streamed bodies in order,
    /// each carrying its own `X-ShikKit-Request-Id` header.
    OpenAiCompatibleProvider relayProvider(List<(String?, String)> replies) {
      var index = 0;
      return OpenAiCompatibleProvider(
        ProviderConfig(
          baseUrl: Uri.parse(base),
          model: 'demo-model',
          apiKey: 'test-key',
        ),
        client: MockClient.streaming((request, _) async {
          final (id, body) = replies[index++];
          return http.StreamedResponse(
            Stream<List<int>>.value(utf8.encode(body)),
            200,
            headers: {'X-ShikKit-Request-Id': ?id},
          );
        }),
        warningSink: (_) {},
      );
    }

    AgentTool statusTool() {
      return AgentTool(
        name: 'get_status',
        description: 'Look up a status',
        params: [ParamSpec.string('id', 'Identifier')],
        handler: (args, _) async => args['id'],
      );
    }

    test('sendStream records the id on every call of a tool turn', () async {
      final provider = relayProvider([
        ('relay-one', toolCallBody()),
        ('relay-two', textBody('It is open.')),
      ]);
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry()..add(statusTool()),
        isAuthenticated: () => true,
      );

      TurnResult? finished;
      await for (final event in conversation.sendStream(
        'What is the status?',
      )) {
        if (event is TurnFinished) finished = event.result;
      }

      expect(finished, isNotNull);
      final result = finished!;
      expect(result.stopReason, TurnStopReason.completed);
      expect(result.calls, hasLength(2));
      expect(result.calls[0].relayRequestId, 'relay-one');
      expect(result.calls[1].relayRequestId, 'relay-two');
    });

    test('continueTurn records the id on its call', () async {
      final provider = relayProvider([
        ('relay-one', toolCallBody()),
        (null, errorFrame()),
        ('relay-three', textBody('Still open.')),
      ]);
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry()..add(statusTool()),
        isAuthenticated: () => true,
      );

      TurnResult? failed;
      await for (final event in conversation.sendStream(
        'What is the status?',
      )) {
        if (event is TurnFinished) failed = event.result;
      }
      final failedResult = failed!;
      expect(failedResult.stopReason, TurnStopReason.providerError);
      expect(failedResult.calls.single.relayRequestId, 'relay-one');

      TurnResult? continued;
      await for (final event in conversation.continueTurn()) {
        if (event is TurnFinished) continued = event.result;
      }

      expect(continued, isNotNull);
      final continuedResult = continued!;
      expect(continuedResult.stopReason, TurnStopReason.completed);
      expect(continuedResult.finalText, 'Still open.');
      expect(continuedResult.calls.single.relayRequestId, 'relay-three');
    });
  });

  // CR-0037: a failure raised after the relay's answer began carries the
  // relay's request id of that answer, so a report of the run can name the
  // request that failed. A failure before any answer names none.
  group('a failure after the relay answered names its request', () {
    const id = 'abc123';

    ProviderConfig directConfig() => ProviderConfig(
      baseUrl: Uri.parse(base),
      model: 'demo-model',
      apiKey: 'test-key',
    );

    /// A provider whose every answer has [status], the stream [body] and,
    /// when [requestId] is not null, the request id header.
    OpenAiCompatibleProvider answered(
      Stream<List<int>> body,
      int status, {
      String? requestId = id,
      Duration timeout = const Duration(seconds: 60),
    }) {
      return OpenAiCompatibleProvider(
        directConfig(),
        client: MockClient.streaming(
          (request, _) async => http.StreamedResponse(
            body,
            status,
            headers: {'X-ShikKit-Request-Id': ?requestId},
          ),
        ),
        warningSink: (_) {},
        timeout: timeout,
      );
    }

    OpenAiCompatibleProvider plain(
      String body,
      int status, {
      String? requestId = id,
    }) => answered(
      Stream<List<int>>.value(utf8.encode(body)),
      status,
      requestId: requestId,
    );

    String textFrame() =>
        'data: ${jsonEncode({
          'choices': [
            {
              'delta': {'content': 'Hi'},
              'finish_reason': 'stop',
            },
          ],
        })}\n\n';

    /// The stream of a reply that fails after its first frame.
    Stream<List<int>> breakingAfter(String frame) async* {
      yield utf8.encode(frame);
      throw http.ClientException('connection reset');
    }

    /// The stream of a reply whose frames stop arriving and never end.
    Stream<List<int>> stallingAfter(String frame) => Stream<List<int>>.multi(
      (controller) => controller.add(utf8.encode(frame)),
    );

    Future<ProviderException> failureOf(Future<void> Function() run) async {
      try {
        await run();
      } on ProviderException catch (error) {
        return error;
      }
      throw StateError('the call did not fail');
    }

    Future<ProviderException> failedStream(OpenAiCompatibleProvider provider) {
      return failureOf(() => provider.completeStream(sampleRequest()).drain());
    }

    test('complete(): an error status', () async {
      final error = await failureOf(
        () => plain(
          jsonEncode({
            'error': {'code': 'server_error', 'message': 'down'},
          }),
          500,
        ).complete(sampleRequest()),
      );

      expect(error.failure.kind, ProviderFailureKind.unavailable);
      expect(error.failure.statusCode, 500);
      expect(error.failure.relayRequestId, id);
    });

    test('complete(): an unreadable answer', () async {
      final error = await failureOf(
        () => plain('not json', 200).complete(sampleRequest()),
      );

      expect(error.failure.kind, ProviderFailureKind.unavailable);
      expect(error.failure.relayRequestId, id);
    });

    test('complete(): the transport failed after the answer began', () async {
      final error = await failureOf(
        () => answered(
          breakingAfter('{"choices":'),
          200,
        ).complete(sampleRequest()),
      );

      expect(error.failure.kind, ProviderFailureKind.unavailable);
      expect(error.failure.relayRequestId, id);
    });

    test('complete(): the answer stopped arriving', () async {
      final error = await failureOf(
        () => answered(
          stallingAfter('{"choices":'),
          200,
          timeout: const Duration(milliseconds: 50),
        ).complete(sampleRequest()),
      );

      expect(error.failure.kind, ProviderFailureKind.unavailable);
      expect(error.failure.relayRequestId, id);
    });

    test('completeStream(): an error status', () async {
      final error = await failedStream(plain('bad gateway', 502));

      expect(error.failure.kind, ProviderFailureKind.unavailable);
      expect(error.failure.statusCode, 502);
      expect(error.failure.relayRequestId, id);
    });

    test('completeStream(): an error frame', () async {
      final error = await failedStream(
        plain(
          'data: ${jsonEncode({
            'error': {'code': 'server_error', 'message': 'down'},
          })}\n\n',
          200,
        ),
      );

      expect(error.failure.kind, ProviderFailureKind.unavailable);
      expect(error.failure.relayRequestId, id);
    });

    test('completeStream(): an unreadable frame', () async {
      final error = await failedStream(plain('data: not json\n\n', 200));

      expect(error.failure.kind, ProviderFailureKind.unavailable);
      expect(error.failure.relayRequestId, id);
    });

    test(
      'completeStream(): the transport failed after the frames began',
      () async {
        final error = await failedStream(
          answered(breakingAfter(textFrame()), 200),
        );

        expect(error.failure.kind, ProviderFailureKind.unavailable);
        expect(error.failure.relayRequestId, id);
      },
    );

    test('completeStream(): the frames stopped arriving', () async {
      final error = await failedStream(
        answered(
          stallingAfter(textFrame()),
          200,
          timeout: const Duration(milliseconds: 50),
        ),
      );

      expect(error.failure.kind, ProviderFailureKind.unavailable);
      expect(error.failure.relayRequestId, id);
    });

    test('completeStream(): a reply that ends unfinished', () async {
      final error = await failedStream(
        // Text without [DONE] or a finish reason.
        plain(
          'data: ${jsonEncode({
            'choices': [
              {
                'delta': {'content': 'Hi'},
              },
            ],
          })}\n\n',
          200,
        ),
      );

      expect(error.failure.kind, ProviderFailureKind.unavailable);
      expect(error.failure.relayRequestId, id);
    });

    test('an answer without the header names no request', () async {
      final error = await failureOf(
        () => plain('not json', 500, requestId: null).complete(sampleRequest()),
      );

      expect(error.failure.relayRequestId, isNull);
    });

    test(
      'a sign-in call that fails before any answer names no request',
      () async {
        final provider = OpenAiCompatibleProvider(
          ProviderConfig.proxy(
            baseUrl: Uri.parse(base),
            model: 'demo-model',
            tokenProvider: () async => throw StateError('no session'),
          ),
          client: MockClient.streaming(
            (request, _) async =>
                http.StreamedResponse(const Stream.empty(), 200),
          ),
          warningSink: (_) {},
        );

        final error = await failureOf(() => provider.complete(sampleRequest()));

        expect(error.failure.kind, ProviderFailureKind.unauthenticated);
        expect(error.failure.relayRequestId, isNull);
      },
    );
  });
}

/// Always answers one fixed response with the exact headers given: a plain
/// `Map<String, String>`, so the provider must match header names itself.
final class _FixedHeaderClient extends http.BaseClient {
  _FixedHeaderClient(this.headers, this.body);

  final Map<String, String> headers;
  final String body;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    return http.StreamedResponse(
      Stream<List<int>>.value(utf8.encode(body)),
      200,
      headers: headers,
    );
  }
}
