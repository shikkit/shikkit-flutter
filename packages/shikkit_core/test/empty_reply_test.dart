import 'dart:async';
import 'dart:convert';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

import 'support/scripted_provider.dart' as plain;
import 'support/scripted_streaming_provider.dart';

const _unfinishedMessage =
    "The assistant couldn't finish its reply. Please try again.";
const _filteredMessage =
    "The assistant can't answer this message. Try asking in a different way.";
const _truncationNote =
    '\n\n[Response truncated: the model hit its output token limit.]';
const _whitespace = '  \n ';

enum _Mode { streamed, notStreamed }

class _Reply {
  const _Reply({this.chunks = const [], required this.response});

  final List<String> chunks;
  final ModelResponse response;
}

({AgentProvider provider}) _provider(_Mode mode, List<_Reply> replies) {
  if (mode == _Mode.streamed) {
    return (
      provider: ScriptedStreamingProvider([
        for (final reply in replies)
          ScriptedStreamResponse(
            chunks: reply.chunks,
            response: reply.response,
          ),
      ]),
    );
  }
  return (
    provider: plain.ScriptedProvider([
      for (final reply in replies) reply.response,
    ]),
  );
}

List<ModelRequest> _requests(AgentProvider provider) {
  if (provider is ScriptedStreamingProvider) return provider.requests;
  return (provider as plain.ScriptedProvider).requests;
}

AgentTool _lookupTool(void Function() onRun) {
  return AgentTool(
    name: 'lookup_record',
    description: 'Look up a record',
    params: const [],
    handler: (args, ctx) {
      onRun();
      return 'found';
    },
  );
}

AgentConversation _conversation(
  AgentProvider provider, {
  AgentToolRegistry? tools,
  AgentLimits limits = const AgentLimits(),
  UsageCallback? onUsage,
}) {
  return AgentConversation(
    provider: provider,
    tools: tools ?? AgentToolRegistry(),
    isAuthenticated: () => true,
    limits: limits,
    onUsage: onUsage,
  );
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
  final blankContents = <String?>[null, '', '   ', _whitespace];
  final finishReasons = <String?>[
    'stop',
    'length',
    'content_filter',
    'something_new',
    null,
  ];

  group('an empty reply ends the turn as a provider error', () {
    for (final mode in _Mode.values) {
      for (final content in blankContents) {
        for (final finishReason in finishReasons) {
          test('${mode.name}: ${jsonEncode(content)} with finish '
              '${finishReason ?? 'null'}', () async {
            final chunks = content == null || content.isEmpty
                ? const <String>[]
                : <String>[content];
            final response = ModelResponse(
              content: content,
              finishReason: finishReason,
              relayRequestId: 'req-42',
            );
            final built = _provider(mode, [
              const _Reply(
                response: ModelResponse(content: 'ok', finishReason: 'stop'),
              ),
              const _Reply(
                response: ModelResponse(content: 'again', finishReason: 'stop'),
              ),
              _Reply(chunks: chunks, response: response),
              const _Reply(
                response: ModelResponse(
                  content: 'summary should not run',
                  finishReason: 'stop',
                ),
              ),
            ]);
            var usageCalls = 0;
            UsageReport? reportedTurn;
            final conversation = _conversation(
              built.provider,
              onUsage: (turn, total) {
                usageCalls++;
                reportedTurn = turn;
              },
            );
            await _sendStream(conversation, 'u0');
            await _sendStream(conversation, 'u1');
            usageCalls = 0;
            reportedTurn = null;
            final historyBefore = conversation.exportHistory().toList();
            final longPrompt = 'L' * 19000;

            final (events, result) = await _sendStream(
              conversation,
              longPrompt,
            );

            expect(result.stopReason, TurnStopReason.providerError);
            expect(result.finalText, isNull);
            expect(result.steps, 0);
            final failure = result.failure;
            expect(failure, isNotNull);
            expect(failure!.kind, ProviderFailureKind.unavailable);
            expect(failure.relayRequestId, 'req-42');
            expect(failure.noAnswer, isFalse);
            expect(failure.detail, contains('empty'));
            if (finishReason != null) {
              expect(failure.detail, contains(finishReason));
            }
            final reason = switch (finishReason) {
              'length' => EmptyReplyReason.cut,
              'content_filter' => EmptyReplyReason.filtered,
              _ => EmptyReplyReason.other,
            };
            expect(failure.emptyReply, reason);
            expect(
              result.userMessage,
              reason == EmptyReplyReason.filtered
                  ? _filteredMessage
                  : _unfinishedMessage,
            );
            expect(result.calls, hasLength(1));
            expect(usageCalls, 1);
            expect(reportedTurn, isNotNull);

            final history = conversation.exportHistory();
            expect(history, hasLength(historyBefore.length + 1));
            for (var i = 0; i < historyBefore.length; i++) {
              expect(history[i].role, historyBefore[i].role);
              expect(history[i].content, historyBefore[i].content);
            }
            expect(history.last.role, MessageRole.user);
            expect(history.last.content, longPrompt);

            expect(events.whereType<TextDelta>(), isEmpty);
            expect(events.whereType<TextCompleted>(), isEmpty);
            expect(
              events.whereType<TurnFinished>().single.result.stopReason,
              TurnStopReason.providerError,
            );
            // Two setup turns and the empty reply: no summary request.
            expect(_requests(built.provider), hasLength(3));
          });
        }
      }
    }
  });

  for (final mode in _Mode.values) {
    group(mode.name, () {
      test('an empty reply after a finished action then continueTurn answers, '
          'handler ran once', () async {
        var runs = 0;
        final built = _provider(mode, [
          _Reply(
            response: const ModelResponse(
              toolCalls: [
                ToolCall(
                  id: 'call-1',
                  name: 'lookup_record',
                  argumentsJson: '{}',
                ),
              ],
              finishReason: 'tool_calls',
            ),
          ),
          _Reply(
            chunks: const [],
            response: const ModelResponse(content: '', finishReason: 'stop'),
          ),
          _Reply(
            chunks: const ['Answered'],
            response: const ModelResponse(
              content: 'Answered',
              finishReason: 'stop',
            ),
          ),
        ]);
        final conversation = _conversation(
          built.provider,
          tools: AgentToolRegistry()..add(_lookupTool(() => runs++)),
        );

        final (_, failed) = await _sendStream(conversation, 'Find it');
        expect(failed.stopReason, TurnStopReason.providerError);
        expect(failed.failure!.emptyReply, EmptyReplyReason.other);
        expect(failed.userMessage, _unfinishedMessage);
        expect(runs, 1);
        expect(_requests(built.provider), hasLength(2));
        expect(conversation.exportHistory().last.role, MessageRole.tool);

        final (_, answered) = await _continueStream(conversation);
        expect(answered.stopReason, TurnStopReason.completed);
        expect(answered.finalText, 'Answered');
        expect(runs, 1);
        expect(_requests(built.provider), hasLength(3));
        expect(conversation.exportHistory().last.content, 'Answered');
      });

      test('empty reply on the last allowed call is providerError', () async {
        var runs = 0;
        final built = _provider(mode, [
          _Reply(
            response: const ModelResponse(
              toolCalls: [
                ToolCall(
                  id: 'call-1',
                  name: 'lookup_record',
                  argumentsJson: '{}',
                ),
              ],
              finishReason: 'tool_calls',
            ),
          ),
          _Reply(
            chunks: const [],
            response: const ModelResponse(content: null, finishReason: 'stop'),
          ),
        ]);
        final conversation = _conversation(
          built.provider,
          tools: AgentToolRegistry()..add(_lookupTool(() => runs++)),
          limits: const AgentLimits(maxSteps: 2),
        );

        final (_, result) = await _sendStream(conversation, 'Find it');

        expect(result.stopReason, TurnStopReason.providerError);
        expect(result.stopReason, isNot(TurnStopReason.maxSteps));
        expect(result.failure!.emptyReply, EmptyReplyReason.other);
        expect(result.userMessage, _unfinishedMessage);
        expect(runs, 1);
      });

      test('closing call with a length empty reply says cut', () async {
        var runs = 0;
        final built = _provider(mode, [
          _Reply(
            response: const ModelResponse(
              toolCalls: [
                ToolCall(
                  id: 'call-1',
                  name: 'lookup_record',
                  argumentsJson: '{}',
                ),
              ],
              finishReason: 'tool_calls',
            ),
          ),
          _Reply(
            chunks: const [],
            response: const ModelResponse(
              content: null,
              finishReason: 'length',
            ),
          ),
        ]);
        final conversation = _conversation(
          built.provider,
          tools: AgentToolRegistry()..add(_lookupTool(() => runs++)),
          limits: const AgentLimits(maxSteps: 2),
        );

        final (_, result) = await _sendStream(conversation, 'Find it');

        expect(result.stopReason, TurnStopReason.providerError);
        expect(result.stopReason, isNot(TurnStopReason.maxSteps));
        expect(result.failure!.emptyReply, EmptyReplyReason.cut);
        expect(result.userMessage, _unfinishedMessage);
        expect(runs, 1);
      });

      test('length with text keeps text, note and truncated mark', () async {
        final built = _provider(mode, [
          _Reply(
            chunks: const ['Partial ', 'answer'],
            response: const ModelResponse(
              content: 'Partial answer',
              finishReason: 'length',
            ),
          ),
        ]);
        final conversation = _conversation(built.provider);

        final (events, result) = await _sendStream(conversation, 'Explain');

        expect(result.stopReason, TurnStopReason.completed);
        expect(result.failure, isNull);
        expect(result.finalText, 'Partial answer$_truncationNote');
        final completed = events.whereType<TextCompleted>().single;
        expect(completed.text, 'Partial answer');
        expect(completed.truncated, isTrue);
        expect(
          conversation.exportHistory().last.content,
          'Partial answer$_truncationNote',
        );
      });

      test('white space with a tool call runs it and emits no text', () async {
        var runs = 0;
        final built = _provider(mode, [
          const _Reply(
            chunks: ['  ', '\n '],
            response: ModelResponse(
              content: _whitespace,
              toolCalls: [
                ToolCall(
                  id: 'call-1',
                  name: 'lookup_record',
                  argumentsJson: '{}',
                ),
              ],
              finishReason: 'tool_calls',
            ),
          ),
          const _Reply(
            chunks: ['Done'],
            response: ModelResponse(content: 'Done', finishReason: 'stop'),
          ),
        ]);
        final conversation = _conversation(
          built.provider,
          tools: AgentToolRegistry()..add(_lookupTool(() => runs++)),
        );

        final (events, result) = await _sendStream(conversation, 'Look');

        expect(result.stopReason, TurnStopReason.completed);
        expect(runs, 1);
        expect(
          events.whereType<TextDelta>().map((event) => event.text).join(),
          'Done',
        );
        expect(events.whereType<TextCompleted>().single.text, 'Done');
        final assistantWithCall = conversation.exportHistory().firstWhere(
          (message) =>
              message.role == MessageRole.assistant &&
              (message.toolCalls?.isNotEmpty ?? false),
        );
        expect(assistantWithCall.content, _whitespace);
      });
    });
  }

  test('streamed leading white space joins the first text delta', () async {
    final built = _provider(_Mode.streamed, [
      const _Reply(
        chunks: ['  ', '\n ', 'Hello', '!'],
        response: ModelResponse(content: '  \n Hello!', finishReason: 'stop'),
      ),
    ]);
    final conversation = _conversation(built.provider);

    final (events, result) = await _sendStream(conversation, 'Hi');

    final deltas = events.whereType<TextDelta>().toList();
    expect(deltas.map((event) => event.text), ['  \n Hello', '!']);
    expect(result.finalText, '  \n Hello!');
    expect(events.whereType<TextCompleted>().single.text, '  \n Hello!');
  });

  test('cancelling with only streamed white space emits no delta and adds no '
      'partial entry', () async {
    final provider = _WhitespaceStreamProvider();
    final conversation = _conversation(provider);
    final token = TurnCancellation();
    final events = <AgentEvent>[];
    final finished = Completer<void>();
    conversation
        .sendStream('Hi', cancellation: token)
        .listen(events.add, onDone: finished.complete);

    await provider.whitespaceSent.future.timeout(const Duration(seconds: 2));
    await Future<void>.delayed(Duration.zero);
    token.cancel();
    await finished.future.timeout(const Duration(seconds: 2));

    expect(events.whereType<TextDelta>(), isEmpty);
    expect(events.whereType<TextCompleted>(), isEmpty);
    final result = events.whereType<TurnFinished>().single.result;
    expect(result.stopReason, TurnStopReason.cancelled);
    // Usage is still estimated from the length of the received white space.
    expect(result.usage.outputTokens, _whitespace.length ~/ 4);
    expect(conversation.exportHistory().map((message) => message.role), [
      MessageRole.user,
    ]);
  });

  test('cancelling a non-streamed blank reply emits no delta and adds no '
      'partial entry', () async {
    final provider = _PendingReplyProvider(
      const ModelResponse(content: _whitespace, finishReason: 'stop'),
    );
    final conversation = _conversation(provider);
    final token = TurnCancellation();
    final events = <AgentEvent>[];
    final finished = Completer<void>();
    conversation
        .sendStream('Hi', cancellation: token)
        .listen(events.add, onDone: finished.complete);

    await provider.started.future.timeout(const Duration(seconds: 2));
    token.cancel();
    provider.release();
    await finished.future.timeout(const Duration(seconds: 2));

    expect(events.whereType<TextDelta>(), isEmpty);
    expect(events.whereType<TextCompleted>(), isEmpty);
    final result = events.whereType<TurnFinished>().single.result;
    expect(result.stopReason, TurnStopReason.cancelled);
    expect(result.usage.outputTokens, _whitespace.length ~/ 4);
    expect(conversation.exportHistory().map((message) => message.role), [
      MessageRole.user,
    ]);
  });
}

class _WhitespaceStreamProvider implements StreamingAgentProvider {
  final List<ModelRequest> requests = [];
  final Completer<void> whitespaceSent = Completer<void>();

  @override
  Future<ModelResponse> complete(ModelRequest request) {
    throw UnimplementedError();
  }

  @override
  Stream<ModelStreamEvent> completeStream(
    ModelRequest request, {
    Future<void>? abort,
  }) async* {
    requests.add(request);
    yield const ModelTextDelta('  ');
    yield const ModelTextDelta('\n ');
    if (!whitespaceSent.isCompleted) whitespaceSent.complete();
    final done = Completer<void>();
    if (abort != null) {
      unawaited(
        abort.then((_) {
          if (!done.isCompleted) done.complete();
        }),
      );
    }
    await done.future;
  }
}

class _PendingReplyProvider implements AgentProvider {
  _PendingReplyProvider(this.response);

  final ModelResponse response;
  final Completer<void> started = Completer<void>();
  final Completer<void> _gate = Completer<void>();

  void release() {
    if (!_gate.isCompleted) _gate.complete();
  }

  @override
  Future<ModelResponse> complete(ModelRequest request) async {
    started.complete();
    await _gate.future;
    return response;
  }
}
