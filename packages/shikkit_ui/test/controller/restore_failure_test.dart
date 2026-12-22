import 'dart:async';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
// The restore clock is hidden from the package export on purpose.
// ignore: implementation_imports
import 'package:shikkit_ui/src/controller/agent_chat_controller.dart'
    as controller_src;
// The timeout test needs fakeAsync directly; it reaches the test through
// flutter_test's own dependency.
// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/fake_conversation_store.dart';

/// The D6 load-outcome table (CR-0025): what the controller does for every
/// way a load can answer, and that failing or hung store calls are reported
/// without breaking the chat.
void main() {
  var now = DateTime.utc(2026, 12, 21, 12);

  setUp(() {
    now = DateTime.utc(2026, 12, 21, 12);
    controller_src.chatRestoreClock = () => now;
  });

  tearDown(() {
    controller_src.chatRestoreClock = DateTime.now;
  });

  StoredConversation seedRecord({DateTime? lastActivityAt}) {
    final at = (lastActivityAt ?? DateTime.utc(2026, 12, 21, 11))
        .toUtc()
        .toIso8601String();
    return StoredConversation(
      savedAt: DateTime.parse(at),
      lastActivityAt: DateTime.parse(at),
      rows: [
        {'kind': 'user', 'text': 'Earlier', 'at': at},
      ],
    );
  }

  AgentChatController restoreController(
    FakeConversationStore store, {
    ConversationRestore mode = ConversationRestore.show,
    void Function(Object error, StackTrace stackTrace)? onDiagnostic,
    ChatFixture? fixture,
  }) {
    return AgentChatController(
      conversation: (fixture ?? ChatFixture()).conversation,
      onDiagnostic: onDiagnostic,
      persistence: ChatPersistence(store: store, key: 'u1', mode: mode),
    );
  }

  test('a null record starts fresh with no clear', () async {
    final store = FakeConversationStore();
    final diagnostics = <Object>[];
    final controller = restoreController(
      store,
      onDiagnostic: (error, _) => diagnostics.add(error),
    );
    addTearDown(controller.dispose);
    await pumpEventQueue();

    expect(store.calls, ['load u1']);
    expect(controller.entries, isEmpty);
    expect(diagnostics, isEmpty);
    expect(controller.canSend, isTrue);
  });

  test('an expired record is cleared and the chat starts fresh', () async {
    final store = FakeConversationStore(
      initial: {
        'u1': seedRecord(lastActivityAt: now.subtract(const Duration(days: 8))),
      },
    );
    final diagnostics = <Object>[];
    final controller = restoreController(
      store,
      onDiagnostic: (error, _) => diagnostics.add(error),
    );
    addTearDown(controller.dispose);
    await pumpEventQueue();

    expect(store.calls, ['load u1', 'clear u1']);
    expect(controller.entries, isEmpty);
    // Expiry is quiet: the record is gone, nothing is reported.
    expect(diagnostics, isEmpty);
  });

  test('a record exactly at retention is kept', () async {
    final store = FakeConversationStore(
      initial: {
        'u1': seedRecord(lastActivityAt: now.subtract(const Duration(days: 7))),
      },
    );
    final controller = restoreController(store);
    addTearDown(controller.dispose);
    await pumpEventQueue();

    expect(store.calls, ['load u1']);
    expect(controller.entries, hasLength(1));
  });

  test('another schema version is cleared without a report', () async {
    final record = seedRecord();
    final future = StoredConversation(
      schemaVersion: 2,
      savedAt: record.savedAt,
      lastActivityAt: record.lastActivityAt,
      rows: record.rows,
    );
    final store = FakeConversationStore(initial: {'u1': future});
    final diagnostics = <Object>[];
    final controller = restoreController(
      store,
      onDiagnostic: (error, _) => diagnostics.add(error),
    );
    addTearDown(controller.dispose);
    await pumpEventQueue();

    expect(store.calls, ['load u1', 'clear u1']);
    expect(controller.entries, isEmpty);
    expect(diagnostics, isEmpty);
  });

  test('a FormatException from load is cleared, reported and fresh', () async {
    final store = FakeConversationStore()
      ..loadError = const FormatException('damaged');
    final diagnostics = <Object>[];
    final controller = restoreController(
      store,
      onDiagnostic: (error, _) => diagnostics.add(error),
    );
    addTearDown(controller.dispose);
    await pumpEventQueue();

    expect(store.calls, ['load u1', 'clear u1']);
    expect(controller.entries, isEmpty);
    expect(diagnostics, hasLength(1));
    expect(diagnostics.single, isA<FormatException>());
  });

  test(
    'any other load error is reported and the record is left alone',
    () async {
      final store = FakeConversationStore(initial: {'u1': seedRecord()})
        ..loadError = 'store unreachable';
      final diagnostics = <Object>[];
      final controller = restoreController(
        store,
        onDiagnostic: (error, _) => diagnostics.add(error),
      );
      addTearDown(controller.dispose);
      await pumpEventQueue();

      // The store may only be unreachable: no clear.
      expect(store.calls, ['load u1']);
      expect(controller.entries, isEmpty);
      expect(diagnostics, hasLength(1));
      expect(store.records['u1'], isNotNull);
    },
  );

  test(
    'a record that fails its round trip is cleared, reported, not shown',
    () async {
      final broken = StoredConversation(
        savedAt: now,
        lastActivityAt: now,
        rows: [
          {'kind': 'user'},
        ],
      );
      final store = FakeConversationStore(initial: {'u1': broken});
      final diagnostics = <Object>[];
      final controller = restoreController(
        store,
        onDiagnostic: (error, _) => diagnostics.add(error),
      );
      addTearDown(controller.dispose);
      await pumpEventQueue();

      expect(store.calls, ['load u1', 'clear u1']);
      expect(controller.entries, isEmpty);
      expect(diagnostics, hasLength(1));
      expect(diagnostics.single, isA<FormatException>());
    },
  );

  test('a record whose toJson throws is cleared and reported', () async {
    final throwing = _ThrowingToJsonRecord(savedAt: now, lastActivityAt: now);
    final store = FakeConversationStore(initial: {'u1': throwing});
    final diagnostics = <Object>[];
    final controller = restoreController(
      store,
      onDiagnostic: (error, _) => diagnostics.add(error),
    );
    addTearDown(controller.dispose);
    await pumpEventQueue();

    expect(store.calls, ['load u1', 'clear u1']);
    expect(controller.entries, isEmpty);
    expect(diagnostics, hasLength(1));
  });

  test('a hung load times out, is reported and does not clear', () {
    fakeAsync((async) {
      final store = FakeConversationStore()..loadGate = Completer<void>();
      final diagnostics = <Object>[];
      final controller = restoreController(
        store,
        onDiagnostic: (error, _) => diagnostics.add(error),
      );
      async.elapse(const Duration(seconds: 11));
      async.flushMicrotasks();

      expect(store.calls, ['load u1']);
      expect(controller.entries, isEmpty);
      expect(diagnostics, hasLength(1));
      expect(diagnostics.single, isA<TimeoutException>());
      controller.dispose();
    });
  });

  test('a failing save is reported and blocks nothing', () async {
    final store = FakeConversationStore()..saveError = 'disk full';
    final diagnostics = <Object>[];
    final fixture = ChatFixture(
      responses: const [
        ScriptedStreamResponse(
          response: ModelResponse(content: 'one', finishReason: 'stop'),
        ),
        ScriptedStreamResponse(
          response: ModelResponse(content: 'two', finishReason: 'stop'),
        ),
      ],
    );
    final controller = restoreController(
      store,
      onDiagnostic: (error, _) => diagnostics.add(error),
      fixture: fixture,
    );
    addTearDown(controller.dispose);

    await controller.send('one');
    await pumpEventQueue();
    expect(diagnostics, hasLength(1));
    expect(diagnostics.single, 'disk full');
    expect(controller.phase, ChatPhase.idle);
    // The chat keeps working and keeps trying to save.
    await controller.send('two');
    await pumpEventQueue();
    expect(diagnostics, hasLength(2));
    expect(store.calls.where((call) => call.startsWith('save')), hasLength(2));
  });

  test('a failing clear is reported and the chat stays fresh', () async {
    final store = FakeConversationStore()
      ..loadError = const FormatException('damaged')
      ..clearError = 'read only';
    final diagnostics = <Object>[];
    final controller = restoreController(
      store,
      onDiagnostic: (error, _) => diagnostics.add(error),
    );
    addTearDown(controller.dispose);
    await pumpEventQueue();

    expect(store.calls, ['load u1', 'clear u1']);
    expect(diagnostics, hasLength(2));
    expect(controller.entries, isEmpty);
    expect(controller.phase, ChatPhase.idle);
    expect(controller.canSend, isTrue);
  });

  test(
    'a cleared load outcome still lets the next save replace the record',
    () async {
      final store = FakeConversationStore()
        ..loadError = const FormatException('damaged');
      final diagnostics = <Object>[];
      final fixture = ChatFixture(
        responses: const [
          ScriptedStreamResponse(
            response: ModelResponse(content: 'one', finishReason: 'stop'),
          ),
        ],
      );
      final controller = restoreController(
        store,
        onDiagnostic: (error, _) => diagnostics.add(error),
        fixture: fixture,
      );
      addTearDown(controller.dispose);
      await pumpEventQueue();
      expect(store.calls, ['load u1', 'clear u1']);

      store.loadError = null;
      await controller.send('after repair');
      await pumpEventQueue();
      expect(store.records['u1'], isNotNull);
      expect(
        store.records['u1']!.rows
            .where((row) => row['kind'] == 'user')
            .map((row) => row['text']),
        contains('after repair'),
      );
    },
  );
}

/// A record whose [StoredConversation.toJson] always throws.
class _ThrowingToJsonRecord extends StoredConversation {
  _ThrowingToJsonRecord({
    required super.savedAt,
    required super.lastActivityAt,
  });

  @override
  Map<String, Object?> toJson() => throw StateError('host record broke');
}
