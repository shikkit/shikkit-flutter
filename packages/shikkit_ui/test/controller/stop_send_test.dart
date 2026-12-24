import 'dart:async';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';

/// The chat keeps answering after Stop.
///
/// Stop can land while a run waits on something it cannot interrupt: a reply
/// that has not arrived, an access token, an availability check, an action,
/// or the provider closing its stream. The next message must still be shown
/// at once and answered, nothing of the stopped run may land on the newer
/// turn, and no action may run twice.
void main() {
  const answer = ScriptedStreamResponse(
    chunks: ['Answer'],
    response: ModelResponse(content: 'Answer', finishReason: 'stop'),
  );
  const gatedReply = QuickReply(
    id: 'gated',
    label: 'Gated',
    actionName: 'gated',
  );
  const lookupReply = QuickReply(
    id: 'lookup',
    label: 'Look up',
    actionName: 'lookup',
  );

  group('a message sent after Stop', () {
    final lingering = <String, _LingeringProvider Function()>{
      'a stream that never finishes closing': _StuckCancelProvider.new,
      'an access token that never arrives': _TokenPendingProvider.new,
    };
    for (final entry in lingering.entries) {
      test(
        'is answered although the stopped run waits on ${entry.key}',
        () async {
          final provider = entry.value();
          final controller = AgentChatController(
            conversation: _conversation(provider),
          );
          addTearDown(controller.dispose);

          final first = controller.send('one');
          await _until(
            () => provider.requests.isNotEmpty,
            'the first run never reached the provider',
          );
          controller.stop();
          // Sent at once, while the stopped run is still ending.
          await controller.send('two');
          await first;

          expect(_userTexts(controller), ['one', 'two']);
          final replies = controller.entries.whereType<AssistantMessageEntry>();
          expect(replies.last.text, 'Answer');
          expect(replies.last.status, AssistantMessageStatus.complete);
          expect(provider.requests, hasLength(2));
          expect(controller.phase, ChatPhase.idle);
          expect(controller.lastStop?.reason, TurnStopReason.completed);
        },
      );
    }

    test('waits for a stopped run the provider has not answered, and only the '
        'last message runs', () async {
      final provider = _HeldProvider();
      final controller = AgentChatController(
        conversation: _conversation(provider),
      );
      addTearDown(controller.dispose);

      final first = controller.send('one');
      await _until(
        () => provider.requests.isNotEmpty,
        'the first run never reached the provider',
      );
      controller.stop();
      final second = controller.send('two');
      await _until(
        () => _userTexts(controller).contains('two'),
        'the message sent after Stop was not shown at once',
      );
      expect(controller.phase, ChatPhase.thinking);
      expect(controller.canStop, isTrue);

      // One run waits at most: a third message is not accepted.
      expect(controller.canSend, isFalse);
      await controller.send('too many');
      expect(_userTexts(controller), ['one', 'two']);

      // Stopped again while it waits: this one never reaches the model.
      controller.stop();
      expect(controller.phase, ChatPhase.idle);
      final third = controller.send('three');
      await _until(
        () => _userTexts(controller).contains('three'),
        'the third message was not shown at once',
      );
      expect(provider.requests, hasLength(1));

      provider.release();
      await first;
      await second;
      await third;

      expect(_userTexts(controller), ['one', 'two', 'three']);
      // The reply the provider gave the stopped run belongs to no message.
      expect(_replyTexts(controller), ['Answer']);
      expect(provider.requests, hasLength(2));
      expect(provider.maxActive, 1);
      expect(controller.phase, ChatPhase.idle);
      expect(controller.lastStop?.reason, TurnStopReason.completed);
    });

    test('is shown at once and answered once an unanswered availability check '
        'completes', () async {
      final gated = _GatedAction();
      final provider = ScriptedStreamingProvider(const [answer]);
      final controller = AgentChatController(
        conversation: _conversation(provider, [gated.tool]),
      );
      addTearDown(controller.dispose);

      final first = controller.send('one');
      await _until(() => gated.checks == 1, 'the run never reached its check');
      controller.stop();
      expect(controller.phase, ChatPhase.idle);

      final second = controller.send('two');
      await _until(
        () => _userTexts(controller).contains('two'),
        'the message sent after Stop was not shown at once',
      );
      expect(controller.phase, ChatPhase.thinking);
      expect(controller.canStop, isTrue);
      expect(provider.requests, isEmpty);

      gated.answer();
      await first;
      await second;

      expect(provider.requests, hasLength(1));
      expect(_replyTexts(controller), ['Answer']);
      expect(controller.phase, ChatPhase.idle);
    });

    test('stopped while it waits stays in the chat and the history, and makes '
        'no model call', () async {
      final gated = _GatedAction();
      final provider = ScriptedStreamingProvider(const [answer]);
      final conversation = _conversation(provider, [gated.tool]);
      final controller = AgentChatController(conversation: conversation);
      addTearDown(controller.dispose);

      final first = controller.send('one');
      await _until(() => gated.checks == 1, 'the run never reached its check');
      controller.stop();
      final second = controller.send('two');
      await _until(
        () => _userTexts(controller).contains('two'),
        'the message sent after Stop was not shown at once',
      );
      controller.stop();
      expect(controller.phase, ChatPhase.idle);
      expect(controller.lastStop?.reason, TurnStopReason.cancelled);

      gated.answer();
      await first;
      await second;

      expect(provider.requests, isEmpty);
      expect(_userTexts(controller), ['one', 'two']);
      expect(controller.phase, ChatPhase.idle);
      expect(controller.canSend, isTrue);
      expect(
        conversation
            .exportHistory()
            .where((message) => message.role == MessageRole.user)
            .map((message) => message.content),
        ['one', 'two'],
      );

      await controller.send('three');
      expect(provider.requests, hasLength(1));
      expect(_replyTexts(controller), ['Answer']);
    });

    test('a new chat while it waits: it never starts', () async {
      final provider = _HeldProvider();
      final controller = AgentChatController(
        conversation: _conversation(provider),
      );
      addTearDown(controller.dispose);

      final first = controller.send('one');
      await _until(
        () => provider.requests.isNotEmpty,
        'the first run never reached the provider',
      );
      controller.stop();
      final second = controller.send('two');
      await _until(
        () => _userTexts(controller).contains('two'),
        'the message sent after Stop was not shown at once',
      );
      final newChat = controller.startNewChat();
      provider.release();
      await first;
      await second;
      await newChat;
      await pumpEventQueue();

      expect(provider.requests, hasLength(1));
      expect(controller.entries, isEmpty);
      expect(controller.phase, ChatPhase.idle);
      expect(controller.canSend, isTrue);
    });

    test('leaving the chat while it waits: it never starts', () async {
      final provider = _HeldProvider();
      final controller = AgentChatController(
        conversation: _conversation(provider),
      );

      final first = controller.send('one');
      await _until(
        () => provider.requests.isNotEmpty,
        'the first run never reached the provider',
      );
      controller.stop();
      final second = controller.send('two');
      await _until(
        () => _userTexts(controller).contains('two'),
        'the message sent after Stop was not shown at once',
      );
      controller.dispose();
      provider.release();
      await first;
      await second;

      expect(provider.requests, hasLength(1));
    });
  });

  test('a run a closed screen left on an action: the next screen sends at once '
      'and is answered after the action', () async {
    final release = Completer<void>();
    var runs = 0;
    final provider = ScriptedStreamingProvider(const [_callLookup, answer]);
    final conversation = _conversation(provider, [
      _slowLookup(release, () => runs++),
    ]);

    // The first screen leaves while the action runs, and is closed.
    final first = AgentChatController(conversation: conversation);
    first.attach();
    var left = false;
    first.addListener(() {
      if (!left && first.phase == ChatPhase.runningAction) {
        left = true;
        first.detach();
      }
    });
    final firstRun = first.send('Look up 1');
    await _until(() => left, 'the action never started');
    first.dispose();

    final second = AgentChatController(conversation: conversation);
    addTearDown(second.dispose);
    final pending = second.send('and now?');
    await _until(
      () => _userTexts(second).contains('and now?'),
      'the message was not shown at once',
    );
    expect(second.phase, ChatPhase.thinking);
    expect(provider.requests, hasLength(1));

    release.complete();
    await firstRun;
    await pending;

    expect(runs, 1);
    expect(provider.requests, hasLength(2));
    expect(_replyTexts(second), ['Answer']);
    expect(second.phase, ChatPhase.idle);
    expect(second.lastStop?.reason, TurnStopReason.completed);
  });

  group('what a stopped run reports after the next one began', () {
    test('text, a confirmation and an error change nothing', () async {
      final conversation = _ScriptedConversation();
      final controller = AgentChatController(conversation: conversation);
      addTearDown(controller.dispose);
      await pumpEventQueue();

      final first = controller.send('one');
      await _until(
        () => conversation.runs.isNotEmpty,
        'the first run never opened',
      );
      final stopped = conversation.runs.single;
      controller.stop();
      final second = controller.send('two');
      await _until(
        () => _userTexts(controller).contains('two'),
        'the message sent after Stop was not shown at once',
      );
      expect(conversation.runs, hasLength(1));
      expect(controller.phase, ChatPhase.thinking);
      // The newer message's own send cleared the stop value. The stopped run
      // must not set it again, neither as cancelled nor as a failure.
      final stopBefore = controller.lastStop;
      expect(stopBefore, isNull);

      final decision = ConfirmationDecision();
      stopped
        ..add(const TextDelta('late text'))
        ..add(
          ConfirmationRequested(
            request: const ConfirmationRequest(
              toolCallId: 'call-1',
              actionName: 'submit',
              description: 'Submits.',
              arguments: {},
              idempotencyKey: 'key-1',
            ),
            decision: decision,
          ),
        )
        ..addError(StateError('late failure'));
      await stopped.close();
      await _until(
        () => conversation.runs.length == 2,
        'the next run never opened',
      );

      expect(await decision.future, isFalse);
      expect(controller.phase, ChatPhase.thinking);
      expect(controller.lastStop, stopBefore);
      expect(controller.entries.whereType<ConfirmationEntry>(), isEmpty);
      expect(controller.entries.whereType<NoticeEntry>(), isEmpty);
      expect(_replyTexts(controller), isEmpty);

      conversation.runs.last
        ..add(const TextDelta('Answer'))
        ..add(
          const TurnFinished(
            TurnResult(
              stopReason: TurnStopReason.completed,
              steps: 1,
              usage: UsageReport(
                inputTokens: 0,
                outputTokens: 0,
                estimatedCostUsd: 0,
                source: UsageSource.estimated,
              ),
            ),
          ),
        );
      await conversation.runs.last.close();
      await first;
      await second;

      expect(_replyTexts(controller), ['Answer']);
      expect(controller.phase, ChatPhase.idle);
      expect(controller.lastStop?.reason, TurnStopReason.completed);
    });

    test(
      'a confirmation it asks for is refused and its action never runs',
      () async {
        final executed = <String>[];
        final gate = Completer<bool>();
        var checks = 0;
        final provider = ScriptedStreamingProvider(const [_callSubmit, answer]);
        final controller = AgentChatController(
          conversation: _conversation(provider, [
            AgentTool(
              name: 'submit',
              description: 'Submits the request.',
              params: const [],
              requiresConfirmation: true,
              // Held only at the check made right before the confirmation.
              availableWhen: () => ++checks == 2 ? gate.future : true,
              handler: (args, _) {
                executed.add('submit');
                return {'ok': true};
              },
            ),
          ]),
        );
        addTearDown(controller.dispose);

        final first = controller.send('one');
        await _until(() => checks == 2, 'the run never reached its check');
        controller.stop();
        final second = controller.send('two');
        await _until(
          () => _userTexts(controller).contains('two'),
          'the message sent after Stop was not shown at once',
        );
        gate.complete(true);
        await first;
        await second;

        expect(controller.entries.whereType<ConfirmationEntry>(), isEmpty);
        expect(executed, isEmpty);
        expect(_replyTexts(controller), ['Answer']);
        expect(controller.phase, ChatPhase.idle);
      },
    );

    test('an action it had already started still fills its own row', () async {
      final release = Completer<void>();
      var runs = 0;
      final provider = ScriptedStreamingProvider(const [_callLookup, answer]);
      final controller = AgentChatController(
        conversation: _conversation(provider, [
          _slowLookup(release, () => runs++),
        ]),
      );
      addTearDown(controller.dispose);

      final first = controller.send('one');
      await _until(
        () => controller.entries.whereType<ActionEntry>().isNotEmpty,
        'the action never started',
      );
      final action = controller.entries.whereType<ActionEntry>().single;
      expect(action.status, ActionEntryStatus.running);
      controller.stop();
      final second = controller.send('two');
      await _until(
        () => _userTexts(controller).contains('two'),
        'the message sent after Stop was not shown at once',
      );
      expect(controller.phase, ChatPhase.thinking);

      release.complete();
      await first;
      await second;

      expect(runs, 1);
      expect(controller.entries.whereType<ActionEntry>(), hasLength(1));
      expect(action.status, ActionEntryStatus.succeeded);
      expect(action.result, {'id': '1', 'status': 'ready'});
      expect(_replyTexts(controller), ['Answer']);
      expect(controller.phase, ChatPhase.idle);
      expect(controller.lastStop?.reason, TurnStopReason.completed);
    });
  });

  group('a quick reply tapped after Stop', () {
    test('waits for the stopped run, then runs', () async {
      final provider = _HeldProvider();
      final executed = <String>[];
      final controller = AgentChatController(
        conversation: _conversation(provider, [_counter(executed)]),
      );
      addTearDown(controller.dispose);

      final first = controller.send('one');
      await _until(
        () => provider.requests.isNotEmpty,
        'the first run never reached the provider',
      );
      controller.stop();

      final reply = controller.runQuickReply(lookupReply);
      await _until(
        () => controller.phase == ChatPhase.thinking,
        'the quick reply did not wait for the stopped run',
      );
      expect(controller.canStop, isTrue);
      expect(controller.canSend, isFalse);
      expect(executed, isEmpty);

      provider.release();
      await reply;
      await first;

      expect(executed, ['lookup']);
      final action = controller.entries.whereType<ActionEntry>().single;
      expect(action.status, ActionEntryStatus.succeeded);
      expect(controller.phase, ChatPhase.idle);
      expect(provider.requests, hasLength(1));
      expect(controller.lastStop?.reason, TurnStopReason.completed);
    });

    test('stopped while it waits never runs', () async {
      final provider = _HeldProvider();
      final executed = <String>[];
      final controller = AgentChatController(
        conversation: _conversation(provider, [_counter(executed)]),
      );
      addTearDown(controller.dispose);

      final first = controller.send('one');
      await _until(
        () => provider.requests.isNotEmpty,
        'the first run never reached the provider',
      );
      controller.stop();
      final reply = controller.runQuickReply(lookupReply);
      await _until(
        () => controller.phase == ChatPhase.thinking,
        'the quick reply did not wait for the stopped run',
      );
      controller.stop();
      expect(controller.phase, ChatPhase.idle);
      expect(controller.lastStop?.reason, TurnStopReason.cancelled);

      provider.release();
      await reply;
      await first;

      expect(executed, isEmpty);
      expect(controller.entries.whereType<ActionEntry>(), isEmpty);
      expect(controller.phase, ChatPhase.idle);
      expect(provider.requests, hasLength(1));

      await controller.send('three');
      expect(_replyTexts(controller), ['Answer']);
      expect(provider.requests, hasLength(2));
    });

    test(
      'a second tap while the first reply is in flight is ignored',
      () async {
        final executed = <String>[];
        final diagnostics = <Object>[];
        final controller = AgentChatController(
          conversation: _conversation(ScriptedStreamingProvider(const []), [
            _counter(executed),
          ]),
          onDiagnostic: (error, stackTrace) => diagnostics.add(error),
        );
        addTearDown(controller.dispose);
        await pumpEventQueue();

        final first = controller.runQuickReply(lookupReply);
        // The second tap lands before the first run has begun.
        await controller.runQuickReply(lookupReply);
        await first;

        expect(executed, ['lookup']);
        expect(controller.entries.whereType<ActionEntry>(), hasLength(1));
        expect(diagnostics, isEmpty);
        expect(controller.lastStop?.reason, TurnStopReason.completed);
      },
    );
  });

  group('Stop during an unanswered availability check of a quick reply', () {
    late _GatedAction gated;
    late ScriptedStreamingProvider provider;
    late AgentChatController controller;

    setUp(() {
      gated = _GatedAction();
      provider = ScriptedStreamingProvider(const [answer]);
      controller = AgentChatController(
        conversation: _conversation(provider, [gated.tool]),
      );
      addTearDown(controller.dispose);
    });

    test('sending is available again', () async {
      final reply = controller.runQuickReply(gatedReply);
      await _until(() => gated.checks == 1, 'the tap never reached its check');
      expect(controller.canSend, isFalse);
      expect(controller.canRetry, isFalse);

      controller.stop();
      expect(controller.canSend, isTrue);
      expect(controller.canRetry, isFalse);

      gated.answer();
      await reply;
      // Stopped while the check was pending: nothing runs.
      expect(gated.executed, isEmpty);
      expect(controller.phase, ChatPhase.idle);
      expect(controller.lastStop?.reason, TurnStopReason.cancelled);
    });

    test('a message sent then waits for the check and is answered', () async {
      final reply = controller.runQuickReply(gatedReply);
      await _until(() => gated.checks == 1, 'the tap never reached its check');
      controller.stop();

      final sent = controller.send('two');
      await _until(
        () => _userTexts(controller).contains('two'),
        'the message sent after Stop was not shown at once',
      );
      expect(controller.phase, ChatPhase.thinking);
      expect(controller.canStop, isTrue);

      gated.answer();
      await reply;
      await sent;

      expect(gated.executed, isEmpty);
      expect(provider.requests, hasLength(1));
      expect(_replyTexts(controller), ['Answer']);
      expect(controller.phase, ChatPhase.idle);
    });
  });
}

/// Lets events run until [holds] is true, or fails with [why].
Future<void> _until(bool Function() holds, String why) async {
  for (var i = 0; i < 100 && !holds(); i++) {
    await pumpEventQueue();
  }
  expect(holds(), isTrue, reason: why);
}

List<String> _userTexts(AgentChatController controller) {
  return [
    for (final entry in controller.entries)
      if (entry is UserMessageEntry) entry.text,
  ];
}

List<String> _replyTexts(AgentChatController controller) {
  return [
    for (final entry in controller.entries)
      if (entry is AssistantMessageEntry) entry.text,
  ];
}

/// A signed-in conversation on [provider] that registers [tools].
AgentConversation _conversation(
  AgentProvider provider, [
  Iterable<AgentTool> tools = const [],
]) {
  return AgentConversation(
    provider: provider,
    tools: AgentToolRegistry()..addAll(tools),
    isAuthenticated: () => true,
  );
}

const _callLookup = ScriptedStreamResponse(
  response: ModelResponse(
    toolCalls: [
      ToolCall(
        id: 'call-1',
        name: 'lookup_status',
        argumentsJson: '{"id":"1"}',
      ),
    ],
    finishReason: 'tool_calls',
  ),
);

const _callSubmit = ScriptedStreamResponse(
  response: ModelResponse(
    toolCalls: [ToolCall(id: 'call-1', name: 'submit', argumentsJson: '{}')],
    finishReason: 'tool_calls',
  ),
);

/// `lookup_status`, which records each run through [onRun] and ends when
/// [release] completes.
AgentTool _slowLookup(Completer<void> release, void Function() onRun) {
  return AgentTool(
    name: 'lookup_status',
    description: 'Look up the status of one item.',
    params: [ParamSpec.string('id', 'Item id.')],
    handler: (args, _) async {
      onRun();
      await release.future;
      return {'id': args['id'], 'status': 'ready'};
    },
  );
}

/// `lookup`, an action with no condition that records each run in [executed].
AgentTool _counter(List<String> executed) {
  return AgentTool(
    name: 'lookup',
    description: 'Looks something up.',
    params: const [],
    handler: (args, _) {
      executed.add('lookup');
      return {'ok': true};
    },
  );
}

/// `gated`, an action whose availability check waits for [gate].
class _GatedAction {
  /// Lets every check answer that the action is available.
  void answer() => gate.complete(true);

  /// Completes to allow the action.
  final gate = Completer<bool>();

  /// Names of the handler runs so far.
  final executed = <String>[];

  /// Availability checks made so far.
  var checks = 0;

  late final AgentTool tool = AgentTool(
    name: 'gated',
    description: 'Runs a gated action.',
    params: const [],
    availableWhen: () {
      checks++;
      return gate.future;
    },
    handler: (args, _) {
      executed.add('gated');
      return {'ok': true};
    },
  );
}

/// A provider with no stream, so a run cannot be cancelled.
///
/// Stop leaves the first run open until the provider answers. The first
/// answer waits for [release] and reads "Late"; later ones come at once.
class _HeldProvider implements AgentProvider {
  /// Lets the first answer arrive.
  void release() => _gate.complete();

  final _gate = Completer<void>();

  /// Requests in call order.
  final List<ModelRequest> requests = [];

  var _active = 0;

  /// The most requests answered at the same time.
  var maxActive = 0;

  static const _answer = ModelResponse(content: 'Answer', finishReason: 'stop');

  @override
  Future<ModelResponse> complete(ModelRequest request) async {
    requests.add(request);
    _active++;
    if (_active > maxActive) maxActive = _active;
    try {
      if (requests.length > 1) return _answer;
      await _gate.future;
      return const ModelResponse(content: 'Late', finishReason: 'stop');
    } finally {
      _active--;
    }
  }
}

/// A streaming provider that keeps a stopped run from ending.
///
/// The first run waits on something Stop cannot interrupt; later runs are
/// answered at once with a complete reply.
abstract class _LingeringProvider
    implements AgentProvider, StreamingAgentProvider {
  /// Requests in call order.
  final List<ModelRequest> requests = [];

  static const _answer = ModelCompleted(
    ModelResponse(content: 'Answer', finishReason: 'stop'),
  );

  @override
  Future<ModelResponse> complete(ModelRequest request) async =>
      _answer.response;

  @override
  Stream<ModelStreamEvent> completeStream(
    ModelRequest request, {
    Future<void>? abort,
  }) {
    requests.add(request);
    if (requests.length > 1) return Stream<ModelStreamEvent>.value(_answer);
    return firstStream();
  }

  /// The stream of the first run.
  Stream<ModelStreamEvent> firstStream();
}

class _StuckCancelProvider extends _LingeringProvider {
  final _controller = StreamController<ModelStreamEvent>();

  @override
  Stream<ModelStreamEvent> firstStream() {
    _controller.onListen = () =>
        _controller.add(const ModelTextDelta('Partial'));
    // Closing this stream never ends.
    _controller.onCancel = () => Completer<void>().future;
    return _controller.stream;
  }
}

class _TokenPendingProvider extends _LingeringProvider {
  final _token = Completer<String>();

  @override
  Stream<ModelStreamEvent> firstStream() async* {
    // As with the real provider: the request opens once the token arrives.
    await _token.future;
    yield const ModelTextDelta('Partial');
    yield _LingeringProvider._answer;
  }
}

/// A conversation whose message runs are scripted by the test.
///
/// Each [AgentConversation.sendStream] hands out one stream the test fills,
/// closes or fails by hand, so a stopped run can be made to report events
/// after a newer run has begun.
class _ScriptedConversation extends AgentConversation {
  _ScriptedConversation()
    : super(
        provider: ScriptedStreamingProvider(const []),
        tools: AgentToolRegistry(),
        isAuthenticated: () => true,
      );

  /// One stream per message run, oldest first.
  final List<StreamController<AgentEvent>> runs = [];

  @override
  Stream<AgentEvent> sendStream(
    String userMessage, {
    TurnCancellation? cancellation,
  }) {
    final run = StreamController<AgentEvent>();
    runs.add(run);
    return run.stream;
  }
}
