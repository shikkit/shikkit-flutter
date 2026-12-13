import 'dart:async';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

import 'support/scripted_streaming_provider.dart';

void main() {
  final provider = ScriptedStreamingProvider(const []);

  AgentConversation conversation({bool signedIn = true}) {
    return AgentConversation(
      provider: provider,
      tools: AgentToolRegistry()
        ..add(
          AgentTool(
            name: 'lookup_status',
            description: 'Look up the status of one item.',
            params: [ParamSpec.string('id', 'Item id.')],
            handler: (args, _) => {'id': args['id'], 'status': 'ready'},
          ),
        )
        ..add(
          AgentTool(
            name: 'boom',
            description: 'Always fails.',
            params: const [],
            handler: (args, _) => throw StateError('disk full'),
          ),
        ),
      isAuthenticated: () async => signedIn,
    );
  }

  test(
    'a succeeded quick reply streams started, finished, then TurnFinished',
    () async {
      final events = await conversation().runActionStream('lookup_status', {
        'id': '3',
      }).toList();

      expect(events, [
        isA<ActionStarted>().having(
          (event) => event.actionName,
          'actionName',
          'lookup_status',
        ),
        isA<ActionFinished>().having(
          (event) => event.outcome.status,
          'status',
          ActionStatus.succeeded,
        ),
        isA<TurnFinished>().having(
          (event) => event.result.stopReason,
          'stopReason',
          TurnStopReason.completed,
        ),
      ]);
      // Every other field of the trailing result stays as today's dropped
      // TurnResult: a completed no-model-call turn.
      final result = events.whereType<TurnFinished>().single.result;
      expect(result.steps, 0);
      expect(result.usage.inputTokens, 0);
      expect(result.failure, isNull);
    },
  );

  test('a failed quick reply ends with TurnFinished(providerError)', () async {
    final events = await conversation()
        .runActionStream('boom', <String, Object?>{})
        .toList();

    expect(
      events.whereType<ActionFinished>().single.outcome.status,
      ActionStatus.failed,
    );
    expect(events.whereType<ActionStarted>(), hasLength(1));
    // The trailing result reports the same stop reason an equivalent failed
    // send would, so a listener never sees (completed, null) on a failure.
    final result = events.whereType<TurnFinished>().single.result;
    expect(result.stopReason, TurnStopReason.providerError);
    expect(result.failure, isNull);
    expect(result.steps, 0);
    expect(result.usage.inputTokens, 0);
  });

  test(
    'a signed-out quick reply ends with TurnFinished(unauthenticated)',
    () async {
      final events = await conversation(
        signedIn: false,
      ).runActionStream('lookup_status', {'id': '3'}).toList();

      expect(
        events.whereType<ActionFinished>().single.outcome.status,
        ActionStatus.failed,
      );
      expect(events.whereType<ActionStarted>(), isEmpty);
      // The same stop reason an equivalent signed-out send reports.
      final result = events.whereType<TurnFinished>().single.result;
      expect(result.stopReason, TurnStopReason.unauthenticated);
      expect(result.failure, isNull);
    },
  );

  test('a cancelled quick reply ends with TurnFinished(cancelled)', () async {
    // Cancel while the handler is in flight: the handler still finishes,
    // but the trailing result reports the user's cancel, never completed.
    final gate = Completer<void>();
    final cancelledConversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry()
        ..add(
          AgentTool(
            name: 'slow',
            description: 'Runs slowly.',
            params: [ParamSpec.string('id', 'Item id.')],
            handler: (args, _) async {
              await gate.future;
              return {'ok': true};
            },
          ),
        ),
      isAuthenticated: () async => true,
    );
    final token = TurnCancellation();
    final events = <AgentEvent>[];
    final started = Completer<void>();
    final closed = Completer<void>();
    late final StreamSubscription<AgentEvent> subscription;
    subscription = cancelledConversation
        .runActionStream('slow', {'id': '1'}, cancellation: token)
        .listen((event) {
          events.add(event);
          if (event is ActionStarted && !started.isCompleted) {
            started.complete();
          }
        }, onDone: closed.complete);
    await started.future;
    token.cancel();
    gate.complete();
    await closed.future;
    await subscription.cancel();
    // The handler succeeded, yet the run reports the cancel.
    expect(
      events.whereType<ActionFinished>().single.outcome.status,
      ActionStatus.succeeded,
    );
    expect(
      events.whereType<TurnFinished>().single.result.stopReason,
      TurnStopReason.cancelled,
    );
  });
}
