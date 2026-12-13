import 'dart:convert';

import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

/// Provider that returns scripted responses, or throws, in order.
class ScriptedProvider implements AgentProvider {
  ScriptedProvider(this._steps);

  final List<Future<ModelResponse> Function()> _steps;

  /// Requests in call order. History is the list the loop passed in.
  final List<ModelRequest> requests = [];

  @override
  Future<ModelResponse> complete(ModelRequest request) {
    requests.add(request);
    return _steps.removeAt(0)();
  }
}

AgentTool statusTool({
  Future<Object?> Function(Map<String, Object?> args, ActionContext ctx)?
  handler,
}) {
  return AgentTool(
    name: 'get_status',
    description: 'Look up a status',
    params: [ParamSpec.string('id', 'Identifier')],
    handler: handler ?? (args, _) async => args['id'],
  );
}

void main() {
  test('runs a tool call then returns the final answer', () async {
    ActionContext? seen;
    var handlerCalls = 0;
    final registry = AgentToolRegistry()
      ..add(
        statusTool(
          handler: (args, ctx) async {
            handlerCalls++;
            seen = ctx;
            expect(args['id'], 'abc');
            return {'status': 'open'};
          },
        ),
      );
    final provider = ScriptedProvider([
      () async => const ModelResponse(
        toolCalls: [
          ToolCall(
            id: 'call_1',
            name: 'get_status',
            argumentsJson: '{"id":"abc"}',
          ),
        ],
      ),
      () async => const ModelResponse(content: 'It is open.'),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: registry,
      isAuthenticated: () => true,
      systemPrompt: 'Be brief.',
    );

    final result = await conversation.send('What is abc?');

    expect(result.finalText, 'It is open.');
    expect(result.stopReason, TurnStopReason.completed);
    expect(result.steps, 1);
    expect(result.userMessage, isNull);
    expect(handlerCalls, 1);
    expect(seen!.toolCallId, 'call_1');
    expect(seen!.idempotencyKey, 'call_1');
    expect(provider.requests, hasLength(2));
    expect(provider.requests.first.maxTokens, 1024);
    expect(provider.requests.first.tools.map((tool) => tool.name), [
      'get_status',
    ]);
    expect(provider.requests.first.history.map((message) => message.role), [
      MessageRole.user,
    ]);
    expect(provider.requests.first.history.single.content, 'What is abc?');

    final followUp = provider.requests[1];
    expect(followUp.history.map((message) => message.role), [
      MessageRole.user,
      MessageRole.assistant,
      MessageRole.tool,
    ]);
    expect(followUp.history[1].toolCalls!.single.id, 'call_1');
    expect(followUp.history[2].toolCallId, 'call_1');
    expect(followUp.history[2].content, jsonEncode({'status': 'open'}));
  });

  test('answers with no tool call on the first response', () async {
    final provider = ScriptedProvider([
      () async => const ModelResponse(content: 'Hi there.'),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry(),
      isAuthenticated: () async => true,
    );

    final result = await conversation.send('Hello');

    expect(result.finalText, 'Hi there.');
    expect(result.stopReason, TurnStopReason.completed);
    expect(result.steps, 0);
    expect(provider.requests, hasLength(1));
    expect(provider.requests.single.history.single.content, 'Hello');
    expect(provider.requests.single.maxTokens, 1024);
  });

  test('does not run a handler when arguments are invalid', () async {
    var handlerCalls = 0;
    final registry = AgentToolRegistry()
      ..add(
        statusTool(
          handler: (args, ctx) async {
            handlerCalls++;
            return 'ran';
          },
        ),
      );
    const argumentsJson = '{"wrong":1}';
    final problems = validateArguments(
      [ParamSpec.string('id', 'Identifier')],
      {'wrong': 1},
    );
    expect(problems, isNotEmpty);
    final provider = ScriptedProvider([
      () async => const ModelResponse(
        toolCalls: [
          ToolCall(
            id: 'call_bad',
            name: 'get_status',
            argumentsJson: argumentsJson,
          ),
        ],
      ),
      () async => const ModelResponse(content: 'I need an id.'),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: registry,
      isAuthenticated: () => true,
    );

    final result = await conversation.send('Look it up');

    expect(handlerCalls, 0);
    expect(result.finalText, 'I need an id.');
    expect(result.stopReason, TurnStopReason.completed);
    final toolMessage = provider.requests[1].history[2];
    expect(toolMessage.role, MessageRole.tool);
    expect(toolMessage.toolCallId, 'call_bad');
    for (final problem in problems) {
      expect(toolMessage.content, contains(problem));
    }
  });

  test('reports an unknown tool name and does not run a handler', () async {
    var handlerCalls = 0;
    final registry = AgentToolRegistry()
      ..add(
        statusTool(
          handler: (args, ctx) async {
            handlerCalls++;
            return 'ran';
          },
        ),
      );
    final provider = ScriptedProvider([
      () async => const ModelResponse(
        toolCalls: [
          ToolCall(id: 'call_x', name: 'missing', argumentsJson: '{}'),
        ],
      ),
      () async => const ModelResponse(content: 'That action does not exist.'),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: registry,
      isAuthenticated: () => true,
    );

    final result = await conversation.send('Do the missing thing');

    expect(handlerCalls, 0);
    expect(result.finalText, 'That action does not exist.');
    final toolMessage = provider.requests[1].history[2];
    expect(toolMessage.role, MessageRole.tool);
    expect(toolMessage.toolCallId, 'call_x');
    expect(toolMessage.content, "Unknown tool 'missing'.");
  });

  test(
    'malformed arguments are a tool error and the handler does not run',
    () async {
      var handlerCalls = 0;
      final registry = AgentToolRegistry()
        ..add(
          statusTool(
            handler: (args, ctx) async {
              handlerCalls++;
              return 'ran';
            },
          ),
        );
      const argumentsJson = '{';
      String parseMessage;
      try {
        jsonDecode(argumentsJson);
        fail('expected malformed JSON');
      } on FormatException catch (error) {
        parseMessage = error.message;
      }
      final provider = ScriptedProvider([
        () async => const ModelResponse(
          toolCalls: [
            ToolCall(
              id: 'call_json',
              name: 'get_status',
              argumentsJson: argumentsJson,
            ),
          ],
        ),
        () async =>
            const ModelResponse(content: 'Those arguments were unusable.'),
      ]);
      final conversation = AgentConversation(
        provider: provider,
        tools: registry,
        isAuthenticated: () => true,
      );

      await conversation.send('Look it up');

      expect(handlerCalls, 0);
      expect(provider.requests[1].history[2].content, contains(parseMessage));
    },
  );

  test(
    'a handler exception becomes a tool error and a later send works',
    () async {
      final registry = AgentToolRegistry()
        ..add(statusTool(handler: (args, ctx) => throw Exception('disk full')));
      final provider = ScriptedProvider([
        () async => const ModelResponse(
          toolCalls: [
            ToolCall(
              id: 'call_err',
              name: 'get_status',
              argumentsJson: '{"id":"abc"}',
            ),
          ],
        ),
        () async => const ModelResponse(content: 'Sorry, that failed.'),
        () async => const ModelResponse(content: 'Ready when you are.'),
      ]);
      final conversation = AgentConversation(
        provider: provider,
        tools: registry,
        isAuthenticated: () => true,
      );

      final first = await conversation.send('Look up abc');
      final second = await conversation.send('Try again');

      expect(first.stopReason, TurnStopReason.completed);
      expect(first.finalText, 'Sorry, that failed.');
      expect(
        provider.requests[1].history[2].content,
        '{"error":"tool_execution_failed"}',
      );
      expect(second.finalText, 'Ready when you are.');
      expect(second.stopReason, TurnStopReason.completed);
      expect(
        provider.requests[2].history.map((message) => message.content),
        contains('Sorry, that failed.'),
      );
    },
  );

  test('distinct calls in one step get distinct idempotency keys', () async {
    final contexts = <ActionContext>[];
    final registry = AgentToolRegistry()
      ..add(
        statusTool(
          handler: (args, ctx) async {
            contexts.add(ctx);
            return args['id'];
          },
        ),
      );
    final provider = ScriptedProvider([
      () async => const ModelResponse(
        toolCalls: [
          ToolCall(
            id: 'call_a',
            name: 'get_status',
            argumentsJson: '{"id":"1"}',
          ),
          ToolCall(
            id: 'call_b',
            name: 'get_status',
            argumentsJson: '{"id":"2"}',
          ),
        ],
      ),
      () async => const ModelResponse(content: 'Both done.'),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: registry,
      isAuthenticated: () => true,
    );

    await conversation.send('Check both');

    expect(contexts.map((ctx) => ctx.toolCallId), ['call_a', 'call_b']);
    expect(contexts.map((ctx) => ctx.idempotencyKey), ['call_a', 'call_b']);
    final toolMessages = provider.requests[1].history.where(
      (message) => message.role == MessageRole.tool,
    );
    expect(toolMessages.map((message) => message.toolCallId), [
      'call_a',
      'call_b',
    ]);
    expect(toolMessages.map((message) => message.content), [
      jsonEncode('1'),
      jsonEncode('2'),
    ]);
  });

  test('a provider failure is a plain message and does not throw', () async {
    final provider = ScriptedProvider([
      () async => const ModelResponse(
        toolCalls: [
          ToolCall(
            id: 'call_1',
            name: 'get_status',
            argumentsJson: '{"id":"abc"}',
          ),
        ],
      ),
      () async => throw ProviderException('timeout at 10.1.2.3 token=secret'),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry()..add(statusTool()),
      isAuthenticated: () => true,
    );

    final result = await conversation.send('Look up abc');

    expect(result.stopReason, TurnStopReason.providerError);
    expect(result.finalText, isNull);
    expect(result.steps, 1);
    expect(
      result.userMessage,
      'The assistant service is unavailable right now. Please try again later.',
    );
    expect(result.userMessage, isNot(contains('secret')));
    expect(result.userMessage, isNot(contains('10.1.2.3')));
  });
}
