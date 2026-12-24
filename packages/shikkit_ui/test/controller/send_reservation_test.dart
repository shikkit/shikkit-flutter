import 'dart:async';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';

/// What the user types is never lost, and whatever appears is run.
///
/// A send and a quick reply each wait for a sign-in check first. While that
/// check runs the turn belongs to that one call: nothing else is accepted,
/// and a call that could not be accepted when it was made is not accepted
/// later either. A check that fails is reported to the host and leaves the
/// chat usable.
void main() {
  const answer = ScriptedStreamResponse(
    chunks: ['Answer'],
    response: ModelResponse(content: 'Answer', finishReason: 'stop'),
  );
  const lookupReply = QuickReply(
    id: 'lookup',
    label: 'Look up',
    actionName: 'lookup',
  );
  const gatedReply = QuickReply(
    id: 'gated',
    label: 'Gated',
    actionName: 'gated',
  );

  group('while a sign-in check runs', () {
    test('a send, then a quick reply: only the first runs', () async {
      final auth = _Auth();
      final executed = <String>[];
      final provider = ScriptedStreamingProvider(const [answer]);
      final controller = AgentChatController(
        conversation: _chat(auth, provider, executed: executed),
      );
      addTearDown(controller.dispose);
      await pumpEventQueue();
      final checksBefore = auth.calls;

      // The send's own check waits.
      auth.holdNext = true;
      final sent = controller.send('one');
      expect(controller.canSend, isFalse);
      expect(controller.canRetry, isFalse);

      await controller.runQuickReply(lookupReply);
      expect(controller.canSend, isFalse);
      expect(executed, isEmpty);
      // The tap was turned away before it could make a check of its own.
      expect(auth.calls, checksBefore + 1);

      auth.gate.complete(true);
      await sent;

      expect(_userTexts(controller), ['one']);
      expect(executed, isEmpty);
      expect(provider.requests, hasLength(1));
      expect(controller.canSend, isTrue);
    });

    test('a send, then another send: only the first runs', () async {
      final auth = _Auth();
      final provider = ScriptedStreamingProvider(const [answer, answer]);
      final controller = AgentChatController(
        conversation: _chat(auth, provider),
      );
      addTearDown(controller.dispose);
      await pumpEventQueue();

      auth.holdNext = true;
      final sent = controller.send('one');
      await controller.send('two');
      expect(_userTexts(controller), isEmpty);

      auth.gate.complete(true);
      await sent;

      expect(_userTexts(controller), ['one']);
      expect(provider.requests, hasLength(1));
    });

    test('a quick reply, then a send: only the quick reply runs', () async {
      final auth = _Auth();
      final executed = <String>[];
      final provider = ScriptedStreamingProvider(const [answer]);
      final controller = AgentChatController(
        conversation: _chat(auth, provider, executed: executed),
      );
      addTearDown(controller.dispose);
      await pumpEventQueue();

      // The tap's own check waits.
      auth.holdNext = true;
      final reply = controller.runQuickReply(lookupReply);
      expect(controller.canSend, isFalse);
      expect(controller.canRetry, isFalse);

      await controller.send('one');
      expect(_userTexts(controller), isEmpty);

      auth.gate.complete(true);
      await reply;

      expect(executed, ['lookup']);
      expect(_userTexts(controller), isEmpty);
      expect(provider.requests, isEmpty);
      expect(controller.phase, ChatPhase.idle);
      expect(controller.canSend, isTrue);
    });

    test('a send made while sending was already unavailable is never accepted '
        'later', () async {
      final auth = _Auth();
      final gated = _GatedAction();
      final provider = ScriptedStreamingProvider(const [answer]);
      final controller = AgentChatController(
        conversation: _chat(auth, provider, tools: [gated.tool]),
      );
      addTearDown(controller.dispose);
      await pumpEventQueue();

      final reply = controller.runQuickReply(gatedReply);
      await _until(
        () => gated.checks == 1,
        'the tap never reached its availability check',
      );
      // Sending is unavailable while the tapped reply's check is pending.
      expect(controller.canSend, isFalse);

      // That send's own check then waits.
      auth.holdNext = true;
      final sent = controller.send('one');
      expect(_userTexts(controller), isEmpty);

      // The quick reply runs and ends: sending is available again, but the
      // send made earlier stays unanswered.
      gated.answer();
      await reply;
      expect(gated.executed, ['gated']);
      expect(controller.canSend, isTrue);

      auth.gate.complete(true);
      await sent;

      expect(_userTexts(controller), isEmpty);
      expect(provider.requests, isEmpty);
    });

    test('a send that was not accepted does not end a later turn', () async {
      final auth = _Auth();
      final gated = _GatedAction();
      final executed = <String>[];
      final provider = ScriptedStreamingProvider(const [answer]);
      final controller = AgentChatController(
        conversation: _chat(
          auth,
          provider,
          tools: [gated.tool],
          executed: executed,
        ),
      );
      addTearDown(controller.dispose);
      await pumpEventQueue();

      final reply = controller.runQuickReply(gatedReply);
      await _until(
        () => gated.checks == 1,
        'the tap never reached its availability check',
      );
      auth.holdNext = true;
      final refused = controller.send('one');
      gated.answer();
      await reply;

      // A later send now holds the turn, with a check of its own.
      final refusedGate = auth.gate;
      auth
        ..gate = Completer<bool>()
        ..holdNext = true;
      final accepted = controller.send('two');

      refusedGate.complete(true);
      await refused;
      expect(controller.canSend, isFalse);
      await controller.runQuickReply(lookupReply);
      expect(executed, isEmpty);

      auth.gate.complete(true);
      await accepted;
      expect(_userTexts(controller), ['two']);
    });

    test(
      'signed out: nothing is added and the signed-out phase stays',
      () async {
        final auth = _Auth()..signedIn = false;
        final provider = ScriptedStreamingProvider(const [answer]);
        final controller = AgentChatController(
          conversation: _chat(auth, provider),
        );
        addTearDown(controller.dispose);
        await _until(
          () => controller.phase == ChatPhase.signedOut,
          'the opening check never reported signed out',
        );

        await controller.send('hello');

        expect(_userTexts(controller), isEmpty);
        expect(controller.phase, ChatPhase.signedOut);
        expect(controller.canSend, isFalse);
        expect(provider.requests, isEmpty);
      },
    );
  });

  group('a sign-in check that fails', () {
    test('in a send is reported and the chat goes on', () async {
      final auth = _Auth();
      final diagnostics = <Object>[];
      final provider = ScriptedStreamingProvider(const [answer]);
      final controller = AgentChatController(
        conversation: _chat(auth, provider),
        onDiagnostic: (error, stackTrace) => diagnostics.add(error),
      );
      addTearDown(controller.dispose);
      await pumpEventQueue();
      var notifications = 0;
      controller.addListener(() => notifications++);
      final before = notifications;

      auth.failNext = true;
      Object? escaped;
      try {
        await controller.send('one');
      } on Object catch (error) {
        escaped = error;
      }

      expect(escaped, isNull);
      expect(diagnostics, [same(auth.error)]);
      expect(notifications, greaterThan(before));
      expect(_userTexts(controller), isEmpty);
      expect(controller.phase, ChatPhase.idle);
      expect(controller.canSend, isTrue);

      await controller.send('two');
      expect(_userTexts(controller), ['two']);
      expect(_replyTexts(controller), ['Answer']);
    });

    test('in a quick reply is reported and the chat goes on', () async {
      final auth = _Auth();
      final diagnostics = <Object>[];
      final executed = <String>[];
      final provider = ScriptedStreamingProvider(const [answer]);
      final controller = AgentChatController(
        conversation: _chat(auth, provider, executed: executed),
        onDiagnostic: (error, stackTrace) => diagnostics.add(error),
      );
      addTearDown(controller.dispose);
      await pumpEventQueue();
      var notifications = 0;
      controller.addListener(() => notifications++);
      final before = notifications;

      auth.failNext = true;
      Object? escaped;
      try {
        await controller.runQuickReply(lookupReply);
      } on Object catch (error) {
        escaped = error;
      }

      expect(escaped, isNull);
      expect(diagnostics, [same(auth.error)]);
      expect(notifications, greaterThan(before));
      expect(executed, isEmpty);
      expect(controller.phase, ChatPhase.idle);
      expect(controller.canSend, isTrue);

      await controller.runQuickReply(lookupReply);
      expect(executed, ['lookup']);
    });

    test('at construction is reported, and nothing escapes', () async {
      final auth = _Auth()..failNext = true;
      final diagnostics = <Object>[];
      final zoneErrors = <Object>[];
      // A guarded zone keeps an unhandled error from failing the test
      // before it can be read. It is an error zone, so nothing may be thrown
      // inside it: the checks run once it has returned.
      await runZonedGuarded(() async {
        final controller = AgentChatController(
          conversation: _chat(auth, ScriptedStreamingProvider(const [])),
          onDiagnostic: (error, stackTrace) => diagnostics.add(error),
        );
        addTearDown(controller.dispose);
        await pumpEventQueue();
      }, (error, stackTrace) => zoneErrors.add(error));

      expect(zoneErrors, isEmpty);
      expect(diagnostics, [same(auth.error)]);
    });

    test('from a direct refreshAuth call still reaches the caller', () async {
      final auth = _Auth();
      final provider = ScriptedStreamingProvider(const []);
      final controller = AgentChatController(
        conversation: _chat(auth, provider),
      );
      addTearDown(controller.dispose);
      await pumpEventQueue();

      auth.failNext = true;
      await expectLater(controller.refreshAuth(), throwsA(same(auth.error)));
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

/// A signed-in conversation on [provider] with `lookup`, which records each
/// run in [executed], and any [tools].
AgentConversation _chat(
  _Auth auth,
  AgentProvider provider, {
  List<AgentTool> tools = const [],
  List<String>? executed,
}) {
  return AgentConversation(
    provider: provider,
    tools: AgentToolRegistry()
      ..add(
        AgentTool(
          name: 'lookup',
          description: 'Looks something up.',
          params: const [],
          handler: (args, _) {
            executed?.add('lookup');
            return {'ok': true};
          },
        ),
      )
      ..addAll(tools),
    isAuthenticated: auth.check,
  );
}

/// A sign-in check the test controls.
///
/// Every check answers at once, except the one right after [holdNext] or
/// [failNext] is set: that one waits for [gate], or throws [error]. Setting
/// either just before a call picks out that call's own check, whatever
/// checks came before it.
class _Auth {
  /// Makes the next check wait for [gate].
  bool holdNext = false;

  /// Makes the next check throw [error].
  bool failNext = false;

  /// Lets the held check answer.
  Completer<bool> gate = Completer<bool>();

  /// What the failing check throws.
  final error = StateError('sign-in check failed');

  /// Whether the other checks answer signed in.
  bool signedIn = true;

  /// Checks made so far.
  var calls = 0;

  FutureOr<bool> check() {
    calls++;
    if (holdNext) {
      holdNext = false;
      return gate.future;
    }
    if (failNext) {
      failNext = false;
      throw error;
    }
    return signedIn;
  }
}

/// `gated`, an action whose availability check waits for its gate.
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
