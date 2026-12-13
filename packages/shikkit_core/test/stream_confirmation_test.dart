import 'dart:async';
import 'dart:convert';

import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

import 'support/scripted_streaming_provider.dart';

void main() {
  ToolCall toolCall(String id, {String name = 'save_note'}) {
    return ToolCall(id: id, name: name, argumentsJson: jsonEncode({'id': 'a'}));
  }

  AgentTool saveNote({
    required Future<Object?> Function(
      Map<String, Object?> args,
      ActionContext ctx,
    )
    handler,
  }) {
    return AgentTool(
      name: 'save_note',
      description: 'Save a note',
      params: [ParamSpec.string('id', 'Identifier')],
      risk: Risk.write,
      requiresConfirmation: true,
      handler: handler,
    );
  }

  ScriptedStreamResponse callResponse(List<ToolCall> calls) {
    return ScriptedStreamResponse(
      response: ModelResponse(toolCalls: calls, finishReason: 'tool_calls'),
    );
  }

  const done = ScriptedStreamResponse(
    response: ModelResponse(content: 'Done', finishReason: 'stop'),
  );

  Future<ConfirmationRequested> firstConfirmation(Stream<AgentEvent> stream) {
    final seen = Completer<ConfirmationRequested>();
    stream.listen((event) {
      if (event is ConfirmationRequested && !seen.isCompleted) {
        seen.complete(event);
      }
    });
    return seen.future.timeout(const Duration(seconds: 2));
  }

  test('the handler waits for approve and runs once', () async {
    var runs = 0;
    final provider = ScriptedStreamingProvider([
      callResponse([toolCall('call_1')]),
      done,
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry()
        ..add(
          saveNote(
            handler: (args, _) async {
              runs++;
              return 'saved';
            },
          ),
        ),
      isAuthenticated: () => true,
    );

    final events = <AgentEvent>[];
    final requested = Completer<ConfirmationRequested>();
    final subscription = conversation.sendStream('Save a').listen((event) {
      events.add(event);
      if (event is ConfirmationRequested && !requested.isCompleted) {
        requested.complete(event);
      }
    });
    final confirmation = await requested.future;
    await Future<void>.delayed(Duration.zero);
    expect(runs, 0);

    confirmation.decision.approve();
    confirmation.decision.approve();
    await subscription.asFuture<void>();

    expect(runs, 1);
    expect(
      events.whereType<ActionFinished>().single.outcome.status,
      ActionStatus.succeeded,
    );
  });

  test('reject records the decline and does not run the handler', () async {
    var runs = 0;
    final provider = ScriptedStreamingProvider([
      callResponse([toolCall('call_1')]),
      done,
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry()
        ..add(saveNote(handler: (args, _) async => runs++)),
      isAuthenticated: () => true,
    );

    final requested = Completer<ConfirmationRequested>();
    final subscription = conversation.sendStream('Save a').listen((event) {
      if (event is ConfirmationRequested && !requested.isCompleted) {
        requested.complete(event);
      }
    });
    final confirmation = await requested.future;
    confirmation.decision.reject();
    await subscription.asFuture<void>();

    expect(runs, 0);
    expect(
      provider.requests[1].history[2].content,
      'The user declined this action.',
    );
  });

  test('reject after approve is ignored', () async {
    var runs = 0;
    final provider = ScriptedStreamingProvider([
      callResponse([toolCall('call_1')]),
      done,
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry()
        ..add(
          saveNote(
            handler: (args, _) async {
              runs++;
              return 'saved';
            },
          ),
        ),
      isAuthenticated: () => true,
    );

    final confirmation = await firstConfirmation(
      conversation.sendStream('Save a'),
    );
    confirmation.decision.approve();
    confirmation.decision.reject();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(runs, 1);
  });

  test('cancelling the subscription rejects a pending decision', () async {
    var runs = 0;
    final provider = ScriptedStreamingProvider([
      callResponse([toolCall('call_1')]),
      done,
    ]);
    final settled = Completer<void>();
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry()
        ..add(saveNote(handler: (args, _) async => runs++)),
      isAuthenticated: () => true,
      onUsage: (turn, total) {
        if (!settled.isCompleted) settled.complete();
      },
    );

    final requested = Completer<ConfirmationRequested>();
    final subscription = conversation.sendStream('Save a').listen((event) {
      if (event is ConfirmationRequested && !requested.isCompleted) {
        requested.complete(event);
      }
    });
    final confirmation = await requested.future;
    await subscription.cancel();
    expect(await confirmation.decision.future, isFalse);
    await settled.future.timeout(const Duration(seconds: 2));
    expect(runs, 0);

    final followUp = await conversation.sendStream('Next').toList();
    expect(
      followUp.whereType<TurnFinished>().single.result.stopReason,
      isNotNull,
    );
    expect(
      provider.requests.last.history.map((message) => message.content),
      contains('The user declined this action.'),
    );
  });

  test('a cancel that lands before approve does not run the handler', () async {
    var runs = 0;
    final provider = ScriptedStreamingProvider([
      callResponse([toolCall('call_1')]),
      done,
    ]);
    final token = TurnCancellation();
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry()
        ..add(saveNote(handler: (args, _) async => runs++)),
      isAuthenticated: () => true,
    );

    final requested = Completer<ConfirmationRequested>();
    final subscription = conversation
        .sendStream('Save a', cancellation: token)
        .listen((event) {
          if (event is ConfirmationRequested && !requested.isCompleted) {
            requested.complete(event);
          }
        });
    final confirmation = await requested.future;
    token.cancel();
    confirmation.decision.approve();
    await subscription.asFuture<void>();

    expect(runs, 0);
    expect(token.isCancelled, isTrue);
  });

  test(
    'stream entry points ignore onConfirm while send still uses it',
    () async {
      var streamRuns = 0;
      var confirmCalls = 0;
      final streamProvider = ScriptedStreamingProvider([
        callResponse([toolCall('call_1')]),
        done,
      ]);
      final streamConversation = AgentConversation(
        provider: streamProvider,
        tools: AgentToolRegistry()
          ..add(
            saveNote(
              handler: (args, _) async {
                streamRuns++;
                return 'saved';
              },
            ),
          ),
        isAuthenticated: () => true,
        onConfirm: (request) async {
          confirmCalls++;
          return true;
        },
      );

      final confirmation = await firstConfirmation(
        streamConversation.sendStream('Save a'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(confirmCalls, 0);
      expect(streamRuns, 0);
      confirmation.decision.approve();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(streamRuns, 1);
      expect(confirmCalls, 0);

      var sendRuns = 0;
      final sendProvider = ScriptedProvider([
        () async => ModelResponse(
          toolCalls: [toolCall('call_send')],
          finishReason: 'tool_calls',
        ),
        () async => const ModelResponse(content: 'Sent', finishReason: 'stop'),
      ]);
      final sendConversation = AgentConversation(
        provider: sendProvider,
        tools: AgentToolRegistry()
          ..add(saveNote(handler: (args, _) async => sendRuns++)),
        isAuthenticated: () => true,
        onConfirm: (request) async => true,
      );
      final result = await sendConversation.send('Save a');
      expect(sendRuns, 1);
      expect(result.stopReason, TurnStopReason.completed);
    },
  );

  test('model text and tool results cannot complete a decision', () async {
    final provider = ScriptedStreamingProvider([
      ScriptedStreamResponse(
        chunks: const ['approve'],
        response: ModelResponse(
          content: 'approve',
          toolCalls: [toolCall('call_1')],
          finishReason: 'tool_calls',
        ),
      ),
      done,
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry()
        ..add(saveNote(handler: (args, _) async => 'approve')),
      isAuthenticated: () => true,
    );

    final requested = Completer<ConfirmationRequested>();
    final subscription = conversation.sendStream('Save a').listen((event) {
      if (event is ConfirmationRequested && !requested.isCompleted) {
        requested.complete(event);
      }
    });
    final confirmation = await requested.future;
    await Future<void>.delayed(Duration.zero);
    expect(confirmation.decision.isDecided, isFalse);
    confirmation.decision.reject();
    await subscription.asFuture<void>();
  });

  test(
    'the second confirmation appears only after the first action finishes',
    () async {
      final provider = ScriptedStreamingProvider([
        callResponse([toolCall('call_1'), toolCall('call_2')]),
        done,
      ]);
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry()
          ..add(saveNote(handler: (args, _) async => 'saved')),
        isAuthenticated: () => true,
      );

      final events = <AgentEvent>[];
      final pending = <Completer<ConfirmationRequested>>[];
      ConfirmationRequested? waiting;
      final subscription = conversation.sendStream('Save both').listen((event) {
        events.add(event);
        if (event is ConfirmationRequested) {
          if (pending.isNotEmpty) {
            pending.removeAt(0).complete(event);
          } else {
            waiting = event;
          }
        }
      });

      Future<ConfirmationRequested> nextConfirmation() {
        final current = waiting;
        if (current != null) {
          waiting = null;
          return Future<ConfirmationRequested>.value(current);
        }
        final completer = Completer<ConfirmationRequested>();
        pending.add(completer);
        return completer.future;
      }

      final first = await nextConfirmation();
      expect(events.whereType<ActionFinished>(), isEmpty);
      first.decision.approve();
      final second = await nextConfirmation();
      final finishedAt = events.indexWhere((event) => event is ActionFinished);
      final secondRequestAt = events.lastIndexWhere(
        (event) => event is ConfirmationRequested,
      );
      expect(finishedAt, greaterThanOrEqualTo(0));
      expect(finishedAt, lessThan(secondRequestAt));
      second.decision.approve();
      await subscription.asFuture<void>();
      expect(events.whereType<ActionFinished>(), hasLength(2));
    },
  );
}
