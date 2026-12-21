import 'dart:async';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
// The banner reads the done-action name through this file's top-level
// accessor, which the package export hides.
// ignore: implementation_imports
import 'package:shikkit_ui/src/controller/agent_chat_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';

/// CR-0023 (US4): when an action succeeded and the follow-up reply failed for
/// a reason other than the usage limit, the controller keeps the action's
/// name for the banner, keeps the failure retryable, and clears the name on
/// every later turn start so an old success is never named again.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a succeeded action then a provider error keeps the name, retryable',
    () async {
      final harness = _Harness([
        _lookupCall(),
        _unavailable(),
        const ScriptedStreamResponse(
          chunks: ['Recovered'],
          response: ModelResponse(content: 'Recovered', finishReason: 'stop'),
        ),
      ]);
      addTearDown(harness.controller.dispose);

      await harness.send('Look it up');
      expect(harness.controller.phase, ChatPhase.error);
      expect(harness.controller.lastStop?.reason, TurnStopReason.providerError);
      expect(chatLastDoneAction(harness.controller), 'lookup_status');
      expect(harness.controller.canRetry, isTrue);
      expect(harness.controller.canSend, isTrue);
      expect(harness.lookupRuns, 1);
    },
  );

  test('retry continues without running the handler again', () async {
    final harness = _Harness([
      _lookupCall(),
      _unavailable(),
      const ScriptedStreamResponse(
        chunks: ['Recovered'],
        response: ModelResponse(content: 'Recovered', finishReason: 'stop'),
      ),
    ]);
    addTearDown(harness.controller.dispose);
    await harness.send('Look it up');
    await harness.controller.retry();
    await _idle(harness.controller);

    expect(harness.controller.phase, ChatPhase.idle);
    expect(harness.lookupRuns, 1, reason: 'the action never re-ran');
    expect(findNothingPending(harness.controller), isTrue);
  });

  test('a second failure shows the done notice again', () async {
    final harness = _Harness([
      _lookupCall(),
      _unavailable(),
      _unavailable(),
      const ScriptedStreamResponse(
        chunks: ['Recovered'],
        response: ModelResponse(content: 'Recovered', finishReason: 'stop'),
      ),
    ]);
    addTearDown(harness.controller.dispose);
    await harness.send('Look it up');
    await harness.controller.retry();
    await _phase(harness.controller, ChatPhase.error);

    expect(harness.controller.phase, ChatPhase.error);
    expect(chatLastDoneAction(harness.controller), 'lookup_status');
    expect(harness.controller.canRetry, isTrue);
    expect(harness.lookupRuns, 1);
  });

  test('mixed succeeded and failed actions still name the done one', () async {
    final harness = _Harness([
      const ScriptedStreamResponse(
        response: ModelResponse(
          toolCalls: [
            ToolCall(
              id: 'call-ok',
              name: 'lookup_status',
              argumentsJson: '{"id": "1"}',
            ),
            ToolCall(id: 'call-bad', name: 'fail_action', argumentsJson: '{}'),
          ],
          finishReason: 'tool_calls',
        ),
      ),
      _unavailable(),
    ]);
    addTearDown(harness.controller.dispose);
    await harness.send('Try both');

    expect(harness.controller.phase, ChatPhase.error);
    expect(chatLastDoneAction(harness.controller), 'lookup_status');
  });

  test('declined or failed actions alone leave the generic error', () async {
    // Only a failed action.
    final failed = _Harness([
      ScriptedStreamResponse(
        response: const ModelResponse(
          toolCalls: [
            ToolCall(id: 'call-bad', name: 'fail_action', argumentsJson: '{}'),
          ],
          finishReason: 'tool_calls',
        ),
      ),
      _unavailable(),
    ]);
    addTearDown(failed.controller.dispose);
    await failed.send('Break it');
    expect(failed.controller.phase, ChatPhase.error);
    expect(chatLastDoneAction(failed.controller), isNull);
    expect(failed.controller.canRetry, isTrue);

    // Only a declined action: the card opens and the user rejects it.
    final declined = _Harness([
      ScriptedStreamResponse(
        response: const ModelResponse(
          toolCalls: [
            ToolCall(id: 'call-gate', name: 'gate_action', argumentsJson: '{}'),
          ],
          finishReason: 'tool_calls',
        ),
      ),
      _unavailable(),
    ]);
    addTearDown(declined.controller.dispose);
    unawaited(declined.controller.send('Gate it'));
    await _phase(declined.controller, ChatPhase.awaitingConfirmation);
    final pending = declined.controller.entries
        .whereType<ConfirmationEntry>()
        .single;
    declined.controller.resolveConfirmation(pending.id, approve: false);
    await _phase(declined.controller, ChatPhase.error);
    expect(chatLastDoneAction(declined.controller), isNull);
  });

  test(
    'a failed quick reply after a done notice shows the generic error',
    () async {
      final harness = _Harness([_lookupCall(), _unavailable()]);
      addTearDown(harness.controller.dispose);
      await harness.send('Look it up');
      expect(chatLastDoneAction(harness.controller), 'lookup_status');

      await harness.controller.runQuickReply(
        const QuickReply(
          id: 'q1',
          label: 'Fail now',
          actionName: 'fail_action',
          arguments: {},
        ),
      );
      await _phase(harness.controller, ChatPhase.error);

      expect(harness.controller.phase, ChatPhase.error);
      expect(chatLastDoneAction(harness.controller), isNull);
      expect(harness.controller.canRetry, isFalse);
    },
  );

  test('sending after a done notice clears it and is accepted', () async {
    final harness = _Harness([
      _lookupCall(),
      _unavailable(),
      const ScriptedStreamResponse(
        chunks: ['Back'],
        response: ModelResponse(content: 'Back', finishReason: 'stop'),
      ),
    ]);
    addTearDown(harness.controller.dispose);
    await harness.send('Look it up');
    expect(harness.controller.canSend, isTrue);

    await harness.controller.send('Still here?');
    await _idle(harness.controller);

    expect(chatLastDoneAction(harness.controller), isNull);
    expect(harness.controller.phase, ChatPhase.idle);
    expect(harness.provider.requests, hasLength(3));
  });
}

bool findNothingPending(AgentChatController controller) =>
    controller.phase != ChatPhase.thinking;

ScriptedStreamResponse _lookupCall() {
  return const ScriptedStreamResponse(
    response: ModelResponse(
      toolCalls: [
        ToolCall(
          id: 'call-1',
          name: 'lookup_status',
          argumentsJson: '{"id": "1"}',
        ),
      ],
      finishReason: 'tool_calls',
    ),
  );
}

ScriptedStreamResponse _unavailable() {
  return const ScriptedStreamResponse(
    chunks: ['Partial'],
    response: ModelResponse(content: 'Partial', finishReason: 'stop'),
    failure: ProviderFailure(ProviderFailureKind.unavailable),
  );
}

Future<void> _idle(AgentChatController controller) async {
  await _phase(controller, ChatPhase.idle);
}

Future<void> _phase(AgentChatController controller, ChatPhase phase) async {
  for (var i = 0; i < 40 && controller.phase != phase; i++) {
    await pumpEventQueue();
  }
  expect(controller.phase, phase);
}

/// Scripted streaming conversation with one succeeding, one failing, and one
/// confirmation-gated action, plus a controller that counts handler runs.
class _Harness {
  _Harness(List<ScriptedStreamResponse> responses)
    : provider = ScriptedStreamingProvider(responses) {
    conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry()
        ..add(
          AgentTool(
            name: 'lookup_status',
            description: 'Look up the status of one item.',
            params: [ParamSpec.string('id', 'Item id.')],
            handler: (args, _) {
              lookupRuns++;
              return {'id': args['id'], 'status': 'ready'};
            },
          ),
        )
        ..add(
          AgentTool(
            name: 'fail_action',
            description: 'Always fails.',
            params: const [],
            handler: (args, _) => throw StateError('broken on purpose'),
          ),
        )
        ..add(
          AgentTool(
            name: 'gate_action',
            description: 'Needs confirmation.',
            params: const [],
            requiresConfirmation: true,
            handler: (args, _) => {'gated': true},
          ),
        ),
      isAuthenticated: () => true,
      onConfirm: (_) async => false,
    );
    controller = AgentChatController(conversation: conversation);
  }

  final ScriptedStreamingProvider provider;
  late final AgentConversation conversation;
  late final AgentChatController controller;
  var lookupRuns = 0;

  Future<void> send(String text) async {
    await controller.send(text);
    await _phase(controller, ChatPhase.error);
  }
}
