import 'dart:async';
import 'dart:convert';

import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

import 'support/scripted_streaming_provider.dart';

void main() {
  test('actionOutcomes is a broadcast stream', () {
    final conversation = _conversation(
      provider: ScriptedStreamingProvider(const []),
      tools: AgentToolRegistry(),
    );

    expect(conversation.actionOutcomes.isBroadcast, isTrue);
    final first = conversation.actionOutcomes.listen((_) {});
    final second = conversation.actionOutcomes.listen((_) {});
    return Future.wait([first.cancel(), second.cancel()]);
  });

  test('sendStream emits one succeeded outcome with the raw result', () async {
    final provider = ScriptedStreamingProvider([
      _callResponse([_toolCall('call_1')]),
      _done,
    ]);
    final conversation = _conversation(
      provider: provider,
      tools: AgentToolRegistry()..add(_lookup(result: {'saved': true})),
    );
    final outcomes = await _record(conversation, () {
      return conversation.sendStream('Save a').toList();
    });

    expect(outcomes, hasLength(1));
    final outcome = outcomes.single;
    expect(outcome.toolCallId, 'call_1');
    expect(outcome.actionName, 'lookup_status');
    expect(outcome.arguments, {'id': 'a'});
    expect(outcome.status, ActionStatus.succeeded);
    expect(outcome.origin, ActionOrigin.assistant);
    expect(outcome.result, {'saved': true});
    expect(outcome.error, isNull);
    expect(
      provider.requests.last.history
          .where((message) => message.role == MessageRole.tool)
          .single
          .content,
      '"mapped"',
    );
  });

  test(
    'runActionStream emits one succeeded outcome with quickReply origin',
    () async {
      final conversation = _conversation(
        provider: ScriptedStreamingProvider(const []),
        tools: AgentToolRegistry()..add(_lookup(result: {'id': 'a'})),
      );
      final outcomes = await _record(conversation, () {
        return conversation.runActionStream('lookup_status', {
          'id': 'a',
        }).toList();
      });

      expect(outcomes, hasLength(1));
      final outcome = outcomes.single;
      expect(outcome.toolCallId, 'quickreply-1');
      expect(outcome.actionName, 'lookup_status');
      expect(outcome.arguments, {'id': 'a'});
      expect(outcome.status, ActionStatus.succeeded);
      expect(outcome.origin, ActionOrigin.quickReply);
      expect(outcome.result, {'id': 'a'});
      expect(outcome.error, isNull);
    },
  );

  test(
    'a thrown handler emits one failed outcome from either entry point',
    () async {
      final streamProvider = ScriptedStreamingProvider([
        _callResponse([_toolCall('call_1')]),
        _done,
      ]);
      final streamConversation = _conversation(
        provider: streamProvider,
        tools: AgentToolRegistry()
          ..add(_lookup(error: StateError('disk full'))),
      );
      final streamOutcomes = await _record(streamConversation, () {
        return streamConversation.sendStream('Save a').toList();
      });

      expect(streamOutcomes, hasLength(1));
      expect(streamOutcomes.single.status, ActionStatus.failed);
      expect(streamOutcomes.single.origin, ActionOrigin.assistant);
      expect(streamOutcomes.single.result, isNull);
      expect(streamOutcomes.single.error, StateError('disk full').toString());

      final directConversation = _conversation(
        provider: ScriptedStreamingProvider(const []),
        tools: AgentToolRegistry()
          ..add(_lookup(error: StateError('disk full'))),
      );
      final directOutcomes = await _record(directConversation, () {
        return directConversation.runActionStream('lookup_status', {
          'id': 'a',
        }).toList();
      });

      expect(directOutcomes, hasLength(1));
      expect(directOutcomes.single.status, ActionStatus.failed);
      expect(directOutcomes.single.origin, ActionOrigin.quickReply);
      expect(directOutcomes.single.result, isNull);
      expect(directOutcomes.single.error, StateError('disk full').toString());
    },
  );

  test('declined and invalid runs emit nothing', () async {
    final provider = ScriptedStreamingProvider([
      _callResponse([_toolCall('call_1', name: 'save_note')]),
      _done,
    ]);
    final conversation = _conversation(
      provider: provider,
      tools: AgentToolRegistry()
        ..add(_saveNote(handler: (args, _) async => 'saved'))
        ..add(_lookup()),
    );
    final outcomes = <ActionOutcome>[];
    conversation.actionOutcomes.listen(outcomes.add);

    final requested = Completer<ConfirmationRequested>();
    final subscription = conversation.sendStream('Save a').listen((event) {
      if (event is ConfirmationRequested && !requested.isCompleted) {
        requested.complete(event);
      }
    });
    (await requested.future).decision.reject();
    await subscription.asFuture<void>();

    final invalid = await conversation.runActionStream('lookup_status', {
      'id': 7,
    }).toList();
    expect(
      invalid.whereType<ActionFinished>().single.outcome.status,
      ActionStatus.invalidArguments,
    );

    final declinedDirect = Completer<ConfirmationRequested>();
    final direct = conversation
        .runActionStream('save_note', {'id': 'a'})
        .listen((event) {
          if (event is ConfirmationRequested && !declinedDirect.isCompleted) {
            declinedDirect.complete(event);
          }
        });
    (await declinedDirect.future).decision.reject();
    await direct.asFuture<void>();

    final legacy = _conversation(
      provider: ScriptedProvider([
        () async => ModelResponse(
          toolCalls: [_toolCall('call_9', name: 'save_note')],
          finishReason: 'tool_calls',
        ),
        () async => const ModelResponse(content: 'Noted', finishReason: 'stop'),
      ]),
      tools: AgentToolRegistry()
        ..add(_saveNote(handler: (args, _) async => 'saved')),
      onConfirm: (request) async => false,
    );
    final legacyOutcomes = <ActionOutcome>[];
    legacy.actionOutcomes.listen(legacyOutcomes.add);
    await legacy.send('Save a');

    expect(outcomes, isEmpty);
    expect(legacyOutcomes, isEmpty);
  });

  test(
    'cancelling the run subscription during the handler still delivers',
    () async {
      final started = Completer<void>();
      final release = Completer<void>();
      final finished = Completer<void>();
      final provider = ScriptedStreamingProvider([
        _callResponse([_toolCall('call_1')]),
        _done,
      ]);
      final conversation = _conversation(
        provider: provider,
        tools: AgentToolRegistry()
          ..add(
            _lookup(
              handler: (args, _) async {
                started.complete();
                await release.future;
                return {'saved': true};
              },
            ),
          ),
        onUsage: (turn, total) {
          if (!finished.isCompleted) finished.complete();
        },
      );
      final outcomes = <ActionOutcome>[];
      conversation.actionOutcomes.listen(outcomes.add);

      final subscription = conversation.sendStream('Save a').listen((_) {});
      await started.future.timeout(const Duration(seconds: 2));
      expect(outcomes, isEmpty);
      await subscription.cancel();
      release.complete();
      await finished.future.timeout(const Duration(seconds: 2));

      expect(outcomes, hasLength(1));
      expect(outcomes.single.status, ActionStatus.succeeded);
      expect(outcomes.single.result, {'saved': true});
      expect(outcomes.single.origin, ActionOrigin.assistant);
    },
  );

  test('a throwing listener does not stop the loop', () async {
    final provider = ScriptedStreamingProvider([
      _callResponse([_toolCall('call_1')]),
      _done,
    ]);
    final conversation = _conversation(
      provider: provider,
      tools: AgentToolRegistry()..add(_lookup(result: 'saved')),
    );
    final errors = <Object>[];
    final other = <ActionOutcome>[];
    late List<AgentEvent> events;
    await runZonedGuarded(
      () async {
        conversation.actionOutcomes.listen((_) {
          throw StateError('listener failed');
        });
        conversation.actionOutcomes.listen(other.add);
        events = await conversation.sendStream('Save a').toList();
      },
      (error, stackTrace) {
        errors.add(error);
      },
    );

    expect(errors.single, isA<StateError>());
    expect(other, hasLength(1));
    expect(other.single.status, ActionStatus.succeeded);
    expect(
      events.whereType<TurnFinished>().single.result.stopReason,
      TurnStopReason.completed,
    );
  });

  test('a listener future does not delay TurnFinished', () async {
    final provider = ScriptedStreamingProvider([
      _callResponse([_toolCall('call_1')]),
      _done,
    ]);
    final conversation = _conversation(
      provider: provider,
      tools: AgentToolRegistry()..add(_lookup(result: 'saved')),
    );
    final hung = Completer<void>();
    var sawOutcome = false;
    conversation.actionOutcomes.listen((_) async {
      sawOutcome = true;
      await hung.future;
    });

    final events = await conversation
        .sendStream('Save a')
        .toList()
        .timeout(const Duration(seconds: 2));

    expect(sawOutcome, isTrue);
    expect(hung.isCompleted, isFalse);
    expect(
      events.whereType<TurnFinished>().single.result.stopReason,
      TurnStopReason.completed,
    );
  });

  test('every listener receives every outcome', () async {
    final provider = ScriptedStreamingProvider([
      _callResponse([_toolCall('call_1'), _toolCall('call_2', idArg: 'b')]),
      _done,
    ]);
    final conversation = _conversation(
      provider: provider,
      tools: AgentToolRegistry()..add(_lookup(result: 'saved')),
    );
    final first = <ActionOutcome>[];
    final second = <ActionOutcome>[];
    conversation.actionOutcomes.listen(first.add);
    conversation.actionOutcomes.listen(second.add);

    await conversation.sendStream('Save both').toList();
    await conversation.runActionStream('lookup_status', {'id': 'a'}).toList();

    expect(first.map((outcome) => outcome.toolCallId), [
      'call_1',
      'call_2',
      'quickreply-1',
    ]);
    expect(second.map((outcome) => outcome.toolCallId), [
      'call_1',
      'call_2',
      'quickreply-1',
    ]);
    expect(first.map((outcome) => outcome.origin), [
      ActionOrigin.assistant,
      ActionOrigin.assistant,
      ActionOrigin.quickReply,
    ]);
  });

  test('send emits an outcome for an executed action', () async {
    final provider = ScriptedProvider([
      () async => ModelResponse(
        toolCalls: [_toolCall('call_1')],
        finishReason: 'tool_calls',
      ),
      () async => const ModelResponse(content: 'Done', finishReason: 'stop'),
    ]);
    final conversation = _conversation(
      provider: provider,
      tools: AgentToolRegistry()..add(_lookup(result: {'saved': true})),
    );
    final outcomes = <ActionOutcome>[];
    conversation.actionOutcomes.listen(outcomes.add);

    final result = await conversation.send('Save a');

    expect(result.stopReason, TurnStopReason.completed);
    expect(outcomes, hasLength(1));
    expect(outcomes.single.status, ActionStatus.succeeded);
    expect(outcomes.single.origin, ActionOrigin.assistant);
    expect(outcomes.single.result, {'saved': true});
    expect(outcomes.single.actionName, 'lookup_status');
    expect(provider.requests, hasLength(2));
  });

  test('events are not buffered when nobody is listening', () async {
    final conversation = _conversation(
      provider: ScriptedStreamingProvider(const []),
      tools: AgentToolRegistry()..add(_lookup(result: 'saved')),
    );

    await conversation.runActionStream('lookup_status', {'id': 'a'}).toList();
    final late = <ActionOutcome>[];
    conversation.actionOutcomes.listen(late.add);
    await Future<void>.delayed(Duration.zero);

    expect(late, isEmpty);
  });
}

AgentConversation _conversation({
  required AgentProvider provider,
  required AgentToolRegistry tools,
  UsageCallback? onUsage,
  ConfirmationHandler? onConfirm,
}) {
  return AgentConversation(
    provider: provider,
    tools: tools,
    isAuthenticated: () => true,
    onUsage: onUsage,
    onConfirm: onConfirm,
  );
}

/// Records outcomes delivered while [run] is in progress.
///
/// The subscription is attached before [run] so a synchronous broadcast
/// cannot drop the event.
Future<List<ActionOutcome>> _record(
  AgentConversation conversation,
  Future<void> Function() run,
) async {
  final outcomes = <ActionOutcome>[];
  final subscription = conversation.actionOutcomes.listen(outcomes.add);
  await run();
  await subscription.cancel();
  return outcomes;
}

const _done = ScriptedStreamResponse(
  response: ModelResponse(content: 'Done', finishReason: 'stop'),
);

ScriptedStreamResponse _callResponse(List<ToolCall> calls) {
  return ScriptedStreamResponse(
    response: ModelResponse(toolCalls: calls, finishReason: 'tool_calls'),
  );
}

ToolCall _toolCall(String id, {String name = 'lookup_status', String? idArg}) {
  return ToolCall(
    id: id,
    name: name,
    argumentsJson: jsonEncode({'id': idArg ?? 'a'}),
  );
}

AgentTool _lookup({
  Object? result,
  Object? error,
  FutureOr<Object?> Function(Map<String, Object?> args, ActionContext ctx)?
  handler,
}) {
  return AgentTool(
    name: 'lookup_status',
    description: 'Look up the status of one item.',
    params: [ParamSpec.string('id', 'Item id.')],
    risk: Risk.read,
    resultMapper: result == null ? null : (value) => 'mapped',
    handler:
        handler ??
        (args, _) {
          if (error != null) throw error;
          return result ?? {'id': args['id'], 'status': 'ready'};
        },
  );
}

AgentTool _saveNote({
  required FutureOr<Object?> Function(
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
