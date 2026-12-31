import 'dart:async';
import 'dart:convert';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

const _stepLimitMessage =
    'The assistant reached its step limit for this request.';

enum _Mode { streamed, notStreamed }

class _Read {
  const _Read.ok(this.response, {this.chunks = const []}) : failure = null;

  const _Read.refused(this.failure) : response = null, chunks = const [];

  final ModelResponse? response;
  final ProviderFailure? failure;
  final List<String> chunks;
}

class _Script {
  _Script(Iterable<_Read> reads) : _reads = List<_Read>.of(reads);

  final List<_Read> _reads;
  final List<ModelRequest> requests = [];

  _Read next(ModelRequest request) {
    requests.add(request);
    if (_reads.isEmpty) {
      throw StateError('script queue is empty');
    }
    return _reads.removeAt(0);
  }
}

class _PlainProvider implements AgentProvider {
  _PlainProvider(this.script);

  final _Script script;

  @override
  Future<ModelResponse> complete(ModelRequest request) async {
    final read = script.next(request);
    final failure = read.failure;
    if (failure != null) {
      throw ProviderException('scripted failure', failure: failure);
    }
    return read.response!;
  }
}

class _StreamingProvider implements AgentProvider, StreamingAgentProvider {
  _StreamingProvider(this.script);

  final _Script script;

  @override
  Future<ModelResponse> complete(ModelRequest request) async {
    final read = script.next(request);
    final failure = read.failure;
    if (failure != null) {
      throw ProviderException('scripted failure', failure: failure);
    }
    return read.response!;
  }

  @override
  Stream<ModelStreamEvent> completeStream(
    ModelRequest request, {
    Future<void>? abort,
  }) async* {
    final read = script.next(request);
    for (final chunk in read.chunks) {
      yield ModelTextDelta(chunk);
    }
    final failure = read.failure;
    if (failure != null) {
      throw ProviderException('scripted failure', failure: failure);
    }
    yield ModelCompleted(read.response!);
  }
}

({AgentProvider provider, _Script script}) _provider(
  _Mode mode,
  List<_Read> reads,
) {
  final script = _Script(reads);
  final AgentProvider provider = mode == _Mode.streamed
      ? _StreamingProvider(script)
      : _PlainProvider(script);
  return (provider: provider, script: script);
}

ModelResponse _toolCall(String id, String name) {
  return ModelResponse(
    toolCalls: [
      ToolCall(id: id, name: name, argumentsJson: jsonEncode({'id': 'a'})),
    ],
    finishReason: 'tool_calls',
  );
}

ModelResponse _text(String content) {
  return ModelResponse(content: content, finishReason: 'stop');
}

AgentTool _readTool(void Function() onRun) {
  return AgentTool(
    name: 'get_status',
    description: 'Look up a status',
    params: [ParamSpec.string('id', 'Identifier')],
    handler: (args, _) {
      onRun();
      return 'ok';
    },
  );
}

AgentTool _confirmTool(void Function() onRun) {
  return AgentTool(
    name: 'submit_order',
    description: 'Submit an order',
    params: [ParamSpec.string('id', 'Identifier')],
    requiresConfirmation: true,
    handler: (args, _) {
      onRun();
      return 'ok';
    },
  );
}

List<Map<String, Object?>> _toolDefinitions(ModelRequest request) {
  return [for (final tool in request.tools) tool.toToolDefinition()];
}

Future<(List<AgentEvent>, TurnResult)> _sendStream(
  AgentConversation conversation,
  String message,
) async {
  final events = await conversation.sendStream(message).toList();
  final result = events.whereType<TurnFinished>().single.result;
  return (events, result);
}

Future<(List<AgentEvent>, TurnResult)> _continueStream(
  AgentConversation conversation,
) async {
  final events = await conversation.continueTurn().toList();
  final result = events.whereType<TurnFinished>().single.result;
  return (events, result);
}

void main() {
  for (final mode in _Mode.values) {
    group(mode.name, () {
      test('calls allow actions, allow actions, then close with the same '
          'tool definitions; text on the closing call completes', () async {
        var runs = 0;
        final built = _provider(mode, [
          _Read.ok(_toolCall('call-1', 'get_status')),
          _Read.ok(_toolCall('call-2', 'get_status')),
          _Read.ok(_text('Final answer'), chunks: const ['Final answer']),
        ]);
        final conversation = AgentConversation(
          provider: built.provider,
          tools: AgentToolRegistry()..add(_readTool(() => runs++)),
          isAuthenticated: () => true,
          limits: const AgentLimits(maxSteps: 3),
        );

        final (_, result) = await _sendStream(conversation, 'Do the work');

        expect(result.stopReason, TurnStopReason.completed);
        expect(result.finalText, 'Final answer');
        expect(runs, 2);
        expect(built.script.requests, hasLength(3));
        expect(built.script.requests.map((request) => request.actionsAllowed), [
          true,
          true,
          false,
        ]);
        final definitions = built.script.requests
            .map(_toolDefinitions)
            .toList();
        expect(jsonEncode(definitions[1]), jsonEncode(definitions[0]));
        expect(jsonEncode(definitions[2]), jsonEncode(definitions[0]));
      });

      test(
        'a confirmation-required call on the closing call runs nothing, '
        'asks nothing, keeps no tool call and ends at the step limit',
        () async {
          var readRuns = 0;
          var submitRuns = 0;
          var confirmCalls = 0;
          final built = _provider(mode, [
            _Read.ok(_toolCall('call-1', 'get_status')),
            _Read.ok(_toolCall('call-2', 'get_status')),
            _Read.ok(_toolCall('call-3', 'submit_order')),
          ]);
          final conversation = AgentConversation(
            provider: built.provider,
            tools: AgentToolRegistry()
              ..add(_readTool(() => readRuns++))
              ..add(_confirmTool(() => submitRuns++)),
            isAuthenticated: () => true,
            onConfirm: (request) async {
              confirmCalls++;
              return true;
            },
            limits: const AgentLimits(maxSteps: 3),
          );

          final (events, result) = await _sendStream(conversation, 'Do it');

          expect(result.stopReason, TurnStopReason.maxSteps);
          expect(result.steps, 3);
          expect(result.finalText, isNull);
          expect(result.userMessage, _stepLimitMessage);
          expect(readRuns, 2);
          expect(submitRuns, 0);
          expect(confirmCalls, 0);
          expect(
            events.whereType<ActionStarted>().where(
              (event) => event.toolCallId == 'call-3',
            ),
            isEmpty,
          );
          expect(events.whereType<ConfirmationRequested>(), isEmpty);
          expect(
            events.whereType<ActionFinished>().where(
              (event) => event.outcome.toolCallId == 'call-3',
            ),
            isEmpty,
          );
          final history = conversation.exportHistory();
          expect(
            history.where(
              (message) =>
                  message.toolCalls?.any((call) => call.id == 'call-3') ??
                  false,
            ),
            isEmpty,
          );
          expect(
            history.where(
              (message) =>
                  message.role == MessageRole.assistant &&
                  (message.toolCalls == null || message.toolCalls!.isEmpty),
            ),
            isEmpty,
          );
          expect(built.script.requests, hasLength(3));
          expect(built.script.requests[2].actionsAllowed, isFalse);
        },
      );

      test('non-blank text with a closing tool call stays on screen and in '
          'history as assistant text', () async {
        var readRuns = 0;
        var submitRuns = 0;
        var confirmCalls = 0;
        const closingText = 'Here is what I found';
        final built = _provider(mode, [
          _Read.ok(_toolCall('call-1', 'get_status')),
          _Read.ok(_toolCall('call-2', 'get_status')),
          _Read.ok(
            ModelResponse(
              content: closingText,
              toolCalls: const [
                ToolCall(
                  id: 'call-3',
                  name: 'submit_order',
                  argumentsJson: '{"id":"a"}',
                ),
              ],
              finishReason: 'tool_calls',
            ),
            chunks: const [closingText],
          ),
        ]);
        final conversation = AgentConversation(
          provider: built.provider,
          tools: AgentToolRegistry()
            ..add(_readTool(() => readRuns++))
            ..add(_confirmTool(() => submitRuns++)),
          isAuthenticated: () => true,
          onConfirm: (request) async {
            confirmCalls++;
            return true;
          },
          limits: const AgentLimits(maxSteps: 3),
        );

        final (events, result) = await _sendStream(conversation, 'Do it');

        expect(result.stopReason, TurnStopReason.maxSteps);
        expect(result.steps, 3);
        expect(result.finalText, isNull);
        expect(result.userMessage, _stepLimitMessage);
        expect(readRuns, 2);
        expect(submitRuns, 0);
        expect(confirmCalls, 0);
        expect(
          events.whereType<ActionStarted>().where(
            (event) => event.toolCallId == 'call-3',
          ),
          isEmpty,
        );
        expect(events.whereType<ConfirmationRequested>(), isEmpty);
        expect(
          events.whereType<ActionFinished>().where(
            (event) => event.outcome.toolCallId == 'call-3',
          ),
          isEmpty,
        );
        expect(
          events.whereType<TextDelta>().map((event) => event.text).join(),
          closingText,
        );
        expect(events.whereType<TextCompleted>().single.text, closingText);

        final history = conversation.exportHistory();
        final closing = history.last;
        expect(closing.role, MessageRole.assistant);
        expect(closing.content, closingText);
        expect(closing.toolCalls, isNull);
        expect(
          history.where(
            (message) =>
                message.toolCalls?.any((call) => call.id == 'call-3') ?? false,
          ),
          isEmpty,
        );
      });

      test('blank text with a closing tool call adds nothing', () async {
        var readRuns = 0;
        var submitRuns = 0;
        final built = _provider(mode, [
          _Read.ok(_toolCall('call-1', 'get_status')),
          _Read.ok(_toolCall('call-2', 'get_status')),
          _Read.ok(
            const ModelResponse(
              content: '  \n ',
              toolCalls: [
                ToolCall(
                  id: 'call-3',
                  name: 'submit_order',
                  argumentsJson: '{"id":"a"}',
                ),
              ],
              finishReason: 'tool_calls',
            ),
            chunks: const ['  ', '\n '],
          ),
        ]);
        final conversation = AgentConversation(
          provider: built.provider,
          tools: AgentToolRegistry()
            ..add(_readTool(() => readRuns++))
            ..add(_confirmTool(() => submitRuns++)),
          isAuthenticated: () => true,
          onConfirm: (request) async => true,
          limits: const AgentLimits(maxSteps: 3),
        );

        final (events, result) = await _sendStream(conversation, 'Do it');

        expect(result.stopReason, TurnStopReason.maxSteps);
        expect(result.steps, 3);
        expect(result.finalText, isNull);
        expect(result.userMessage, _stepLimitMessage);
        expect(readRuns, 2);
        expect(submitRuns, 0);
        expect(events.whereType<TextDelta>(), isEmpty);
        expect(events.whereType<TextCompleted>(), isEmpty);
        expect(events.whereType<ConfirmationRequested>(), isEmpty);
        final history = conversation.exportHistory();
        expect(
          history.where(
            (message) =>
                message.toolCalls?.any((call) => call.id == 'call-3') ?? false,
          ),
          isEmpty,
        );
        expect(
          history.where(
            (message) =>
                message.role == MessageRole.assistant &&
                (message.toolCalls == null || message.toolCalls!.isEmpty),
          ),
          isEmpty,
        );
      });

      test(
        'maxSteps 1 leaves actionsAllowed true and runs the action',
        () async {
          var runs = 0;
          final built = _provider(mode, [
            _Read.ok(_toolCall('call-1', 'get_status')),
          ]);
          final conversation = AgentConversation(
            provider: built.provider,
            tools: AgentToolRegistry()..add(_readTool(() => runs++)),
            isAuthenticated: () => true,
            limits: const AgentLimits(maxSteps: 1),
          );

          final (_, result) = await _sendStream(conversation, 'Do one thing');

          expect(result.stopReason, TurnStopReason.maxSteps);
          expect(result.steps, 1);
          expect(runs, 1);
          expect(built.script.requests, hasLength(1));
          expect(built.script.requests.single.actionsAllowed, isTrue);
        },
      );

      test('a 413 on the closing call retries with actionsAllowed false and '
          'the same maxTokens', () async {
        const maxResponseTokens = 321;
        final bigTurns = [
          for (var i = 0; i < 6; i++) 'Question $i ${'q' * 2300}',
        ];
        final built = _provider(mode, [
          for (final _ in bigTurns) _Read.ok(_text('earlier')),
          _Read.ok(_toolCall('call-1', 'get_status')),
          _Read.ok(_toolCall('call-2', 'get_status')),
          const _Read.refused(
            ProviderFailure(ProviderFailureKind.unavailable, statusCode: 413),
          ),
          _Read.ok(_text('Recovered'), chunks: const ['Recovered']),
        ]);
        final conversation = AgentConversation(
          provider: built.provider,
          tools: AgentToolRegistry()..add(_readTool(() {})),
          isAuthenticated: () => true,
          limits: const AgentLimits(
            maxSteps: 3,
            maxResponseTokens: maxResponseTokens,
          ),
        );

        for (final text in bigTurns) {
          await conversation.send(text);
        }
        final (_, result) = await _sendStream(conversation, 'Now finish');

        expect(result.stopReason, TurnStopReason.completed);
        expect(result.finalText, 'Recovered');
        expect(built.script.requests, hasLength(bigTurns.length + 4));
        final refused = built.script.requests[bigTurns.length + 2];
        final retried = built.script.requests[bigTurns.length + 3];
        expect(refused.actionsAllowed, isFalse);
        expect(retried.actionsAllowed, isFalse);
        expect(refused.maxTokens, maxResponseTokens);
        expect(retried.maxTokens, maxResponseTokens);
      });

      test(
        'continueTurn after a closing-call step limit counts from 0',
        () async {
          var runs = 0;
          final built = _provider(mode, [
            _Read.ok(_toolCall('call-1', 'get_status')),
            _Read.ok(_toolCall('call-2', 'get_status')),
            _Read.ok(_toolCall('call-3', 'get_status')),
            _Read.ok(_toolCall('call-4', 'get_status')),
            _Read.ok(_text('Done'), chunks: const ['Done']),
          ]);
          final conversation = AgentConversation(
            provider: built.provider,
            tools: AgentToolRegistry()..add(_readTool(() => runs++)),
            isAuthenticated: () => true,
            limits: const AgentLimits(maxSteps: 3),
          );

          final (_, first) = await _sendStream(conversation, 'Do it');
          expect(first.stopReason, TurnStopReason.maxSteps);
          expect(first.steps, 3);
          expect(runs, 2);

          final (_, second) = await _continueStream(conversation);

          expect(second.stopReason, TurnStopReason.completed);
          expect(second.finalText, 'Done');
          expect(second.steps, 1);
          expect(runs, 3);
          expect(built.script.requests, hasLength(5));
          expect(built.script.requests[3].actionsAllowed, isTrue);
          expect(built.script.requests[4].actionsAllowed, isTrue);
        },
      );
    });
  }
}
