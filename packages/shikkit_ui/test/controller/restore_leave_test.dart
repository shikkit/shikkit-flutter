import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
// The restore clock is hidden from the package export on purpose.
// ignore: implementation_imports
import 'package:shikkit_ui/src/controller/agent_chat_controller.dart'
    as controller_src;
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/fake_conversation_store.dart';

/// The saved chat when the user leaves during an action.
///
/// A visit that ends while an action runs saves that action once the run has
/// ended. The next visit waits for that save before it reads the record, for
/// at most the store call limit, so the action is restored once instead of
/// being overwritten. Forgetting the chat and starting a new one never wait.
void main() {
  var now = DateTime.utc(2026, 12, 21, 12);

  setUp(() {
    controller_src.chatRestoreClock = () => now;
  });

  tearDown(() {
    controller_src.chatRestoreClock = DateTime.now;
  });

  for (final mode in const [
    ConversationRestore.show,
    ConversationRestore.resume,
  ]) {
    test(
      'leaving during an action and returning keeps it once in the saved chat '
      '(${mode.name})',
      () async {
        final chat = _Chat();
        await chat.leaveDuringAction(mode: mode);

        // The user comes back before the action has ended, and sends.
        final second = chat.open(mode: mode);
        addTearDown(second.dispose);
        await second.send('and now?');
        await _until(
          () => _userTexts(second).contains('and now?'),
          'the message was not shown at once',
        );
        expect(second.phase, ChatPhase.thinking);
        expect(second.canStop, isTrue);
        // This visit reads the record only once the chat just left is saved.
        expect(chat.store.calls, ['load u1']);

        chat.release.complete();
        await chat.firstRun;
        await _until(
          () => second.phase == ChatPhase.idle,
          'the run never ended',
        );
        await pumpEventQueue();

        // The action ran once, and is in the saved chat exactly once.
        expect(chat.runs, ['1']);
        final record = chat.store.records['u1']!;
        expect(_actionRows(record), hasLength(1));
        expect(_actionRows(record).single['status'], 'succeeded');
        expect(_rowTexts(record), ['Look up 1', 'and now?']);
        expect(
          record.history.where((message) => message.role == MessageRole.tool),
          hasLength(mode == ConversationRestore.resume ? 1 : 0),
        );
        // The second visit shows it once, as an earlier row, above its message.
        expect(second.entries.whereType<ActionEntry>(), hasLength(1));
        expect(
          controller_src.chatRestoredEntryIds(second),
          contains(second.entries.whereType<ActionEntry>().single.id),
        );
        expect(_userTexts(second), ['Look up 1', 'and now?']);
        expect(_replyTexts(second), ['Answer']);
        expect(chat.fixture.provider.requests, hasLength(2));
        expect(second.phase, ChatPhase.idle);
        expect(second.lastStop?.reason, TurnStopReason.completed);
      },
    );
  }

  test(
    'leaving again before the action ends: the third visit still finds it once',
    () async {
      final chat = _Chat();
      await chat.leaveDuringAction();

      final second = chat.open();
      unawaited(second.send('and now?'));
      await _until(
        () => _userTexts(second).contains('and now?'),
        'the message was not shown at once',
      );
      // The user leaves once more; that message never runs.
      second.dispose();

      final third = chat.open();
      addTearDown(third.dispose);
      await third.send('really?');
      await _until(
        () => _userTexts(third).contains('really?'),
        'the message was not shown at once',
      );

      chat.release.complete();
      await chat.firstRun;
      await _until(() => third.phase == ChatPhase.idle, 'the run never ended');
      await pumpEventQueue();

      expect(chat.runs, ['1']);
      final record = chat.store.records['u1']!;
      expect(_actionRows(record), hasLength(1));
      expect(_actionRows(record).single['status'], 'succeeded');
      expect(_rowTexts(record), ['Look up 1', 'really?']);
      expect(_userTexts(third), ['Look up 1', 'really?']);
      expect(_replyTexts(third), ['Answer']);
      expect(chat.fixture.provider.requests, hasLength(2));
    },
  );

  test('an action that outlasts the store call limit: the load proceeds after '
      'the limit', () {
    fakeAsync((async) {
      void pump() => async.flushMicrotasks();
      final chat = _Chat();
      final store = chat.store;

      final first = chat.open();
      pump();
      // The send of a visit that left mid-run finishes outside the fake
      // clock, so it is not awaited here.
      unawaited(first.send('Look up 1'));
      pump();
      expect(chat.runs, ['1']);
      first.dispose();

      final second = chat.open();
      unawaited(second.send('and now?'));
      pump();
      expect(_userTexts(second), ['and now?']);
      // The visit waits for the save of the chat just left.
      expect(store.calls, ['load u1']);

      async.elapse(const Duration(seconds: 9));
      pump();
      expect(store.calls, ['load u1']);

      // One second past the limit the visit reads the store anyway.
      async.elapse(const Duration(seconds: 2));
      pump();
      expect(store.calls, ['load u1', 'load u1']);
      // The message itself still waits for the action to end, as before.
      expect(chat.fixture.provider.requests, hasLength(1));
      expect(second.phase, ChatPhase.thinking);

      chat.release.complete();
      pump();
      // The visit that left still saves the action once it has ended, and
      // the message is answered.
      expect(store.saved, hasLength(2));
      expect(_actionRows(store.saved.first.$2), hasLength(1));
      expect(chat.runs, ['1']);
      expect(chat.fixture.provider.requests, hasLength(2));
      expect(_replyTexts(second), ['Answer']);
      expect(second.phase, ChatPhase.idle);

      second.dispose();
    });
  });

  test(
    'forgetting the chat does not wait for the save of the chat just left',
    () async {
      final chat = _Chat();
      await chat.leaveDuringAction();

      final second = chat.open();
      addTearDown(second.dispose);
      await pumpEventQueue();
      expect(chat.store.calls, ['load u1']);

      // Answered at once, although the action still runs and the visit's load
      // is still waiting.
      await second.forgetConversation();
      expect(chat.store.calls, ['load u1', 'clear u1']);

      chat.release.complete();
      await chat.firstRun;
      await pumpEventQueue();
      // The removed chat does not come back through the save of the visit that
      // left.
      expect(chat.store.records.containsKey('u1'), isFalse);
      expect(chat.store.calls, ['load u1', 'clear u1', 'load u1']);
    },
  );

  test('a new chat does not wait for the save of the chat just left', () async {
    final chat = _Chat();
    await chat.leaveDuringAction();

    final second = chat.open();
    addTearDown(second.dispose);
    await pumpEventQueue();

    var newChatDone = false;
    final newChat = second.startNewChat().then((_) => newChatDone = true);
    await pumpEventQueue();
    // Its store calls went through at once, although the action still runs
    // and the visit's load is still waiting.
    expect(chat.store.calls, ['load u1', 'clear u1', 'save u1']);
    // Only the history clear waits for the run itself, as before.
    expect(newChatDone, isFalse);

    chat.release.complete();
    await chat.firstRun;
    await newChat;
    await pumpEventQueue();
    // None of the old chat comes back.
    expect(chat.store.records['u1']!.rows, isEmpty);
    expect(chat.store.records['u1']!.history, isEmpty);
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

List<Map<String, Object?>> _actionRows(StoredConversation record) {
  return [
    for (final row in record.rows)
      if (row['kind'] == 'action') row,
  ];
}

/// Texts of the message rows, in order.
List<String> _rowTexts(StoredConversation record) {
  return [
    for (final row in record.rows)
      if (row['kind'] == 'user') row['text']! as String,
  ];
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

const _answer = ScriptedStreamResponse(
  chunks: ['Answer'],
  response: ModelResponse(content: 'Answer', finishReason: 'stop'),
);

/// One chat on one store, with an action that runs until [release] completes.
class _Chat {
  /// Lets the action end.
  final release = Completer<void>();

  /// Item id of each handler run of the action, in order.
  final runs = <String>[];

  /// The store every visit of this chat reads and writes.
  final store = _RecordingStore();

  /// Provider of the conversation: the action, then a complete answer.
  late final fixture = ChatFixture(responses: const [_callLookup, _answer]);

  /// The send of the visit that left, which completes when its run has ended.
  late Future<void> firstRun;

  /// The conversation every visit shares.
  late final conversation = AgentConversation(
    provider: fixture.provider,
    tools: AgentToolRegistry()..add(_slowLookup(release, runs)),
    isAuthenticated: () => true,
  );

  /// Opens the chat: a controller that restores from [store].
  AgentChatController open({
    ConversationRestore mode = ConversationRestore.show,
  }) {
    return AgentChatController(
      conversation: conversation,
      persistence: ChatPersistence(store: store, key: 'u1', mode: mode),
    );
  }

  /// One visit that sends a message, waits for its action to start, and ends.
  ///
  /// [firstRun] is that visit's send, kept for the test to await later.
  Future<void> leaveDuringAction({
    ConversationRestore mode = ConversationRestore.show,
  }) async {
    final visit = open(mode: mode);
    await pumpEventQueue();
    firstRun = visit.send('Look up 1');
    await _until(() => runs.isNotEmpty, 'the action never started');
    expect(runs, hasLength(1));
    visit.dispose();
  }
}

/// `lookup_status`, which records each run and ends when [release] completes.
AgentTool _slowLookup(Completer<void> release, List<String> runs) {
  return AgentTool(
    name: 'lookup_status',
    description: 'Look up the status of one item.',
    params: [ParamSpec.string('id', 'Item id.')],
    handler: (args, _) async {
      runs.add(args['id']! as String);
      await release.future;
      return {'id': args['id'], 'status': 'ready'};
    },
  );
}

/// The test store, which also keeps the records that later saves replaced.
class _RecordingStore extends FakeConversationStore {
  /// Every record a save landed, in order, as `(key, record)`.
  final List<(String, StoredConversation)> saved = [];

  @override
  Future<void> save(String key, StoredConversation record) async {
    await super.save(key, record);
    saved.add((key, record));
  }
}
