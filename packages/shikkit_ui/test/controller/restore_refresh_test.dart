import 'dart:async';

// Risk is declared in shikkit_annotations and is not exported by
// shikkit_core. This package does not depend on annotations directly.
// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
// The refresh entry point is hidden from the package export on purpose.
// ignore: implementation_imports
import 'package:shikkit_ui/src/controller/agent_chat_controller.dart'
    as controller_src;
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/fake_conversation_store.dart';

/// User story 4 (CR-0025): Refresh on a past row runs the same action with
/// the same arguments through the quick-reply path — availability,
/// validation and confirmation included — and leaves the old row alone; an
/// unavailable or removed action runs nothing.
///
/// CR-0028: only a registered read action can be refreshed. A write or
/// critical action — confirmation or not — and an unregistered name run
/// nothing at all.
void main() {
  var now = DateTime.utc(2026, 12, 21, 12);

  setUp(() {
    now = DateTime.utc(2026, 12, 21, 12);
    controller_src.chatRestoreClock = () => now;
  });

  tearDown(() {
    controller_src.chatRestoreClock = DateTime.now;
  });

  String iso(DateTime time) => time.toUtc().toIso8601String();

  StoredConversation recordWith(List<Map<String, Object?>> rows) {
    final at = iso(DateTime.utc(2026, 12, 20, 10));
    return StoredConversation(
      savedAt: DateTime.parse(at),
      lastActivityAt: DateTime.parse(at),
      rows: rows,
    );
  }

  Map<String, Object> actionRow(
    String name,
    Map<String, Object?> arguments,
    String status,
  ) {
    return {
      'kind': 'action',
      'name': name,
      'label': 'Stored label',
      'arguments': arguments,
      'status': status,
      'at': iso(DateTime.utc(2026, 12, 20, 10)),
    };
  }

  AgentChatController restoreAt(
    ChatFixture fixture,
    FakeConversationStore store,
  ) {
    final controller = AgentChatController(
      conversation: fixture.conversation,
      persistence: ChatPersistence(
        store: store,
        key: 'u1',
        mode: ConversationRestore.show,
      ),
    );
    addTearDown(controller.dispose);
    return controller;
  }

  ActionEntry restoredAction(AgentChatController controller, String name) {
    return controller.entries.whereType<ActionEntry>().singleWhere(
      (entry) => entry.actionName == name,
    );
  }

  test('Refresh runs the same action with the same arguments', () async {
    final store = FakeConversationStore(
      initial: {
        'u1': recordWith([
          actionRow('lookup_status', {'id': 'a'}, 'succeeded'),
        ]),
      },
    );
    // The direct action path never calls the provider, so an empty script
    // makes any model call fail loudly.
    final fixture = ChatFixture(responses: const []);
    final controller = restoreAt(fixture, store);
    await pumpEventQueue();

    final old = restoredAction(controller, 'lookup_status');
    expect(old.toolCallId, startsWith('restored-'));
    controller_src.chatRefreshPastAction(controller, old);
    await pumpEventQueue();

    final actions = controller.entries.whereType<ActionEntry>().toList();
    expect(actions, hasLength(2));
    final fresh = actions.last;
    expect(fresh, isNot(same(old)));
    expect(fresh.actionName, 'lookup_status');
    expect(fresh.arguments, {'id': 'a'});
    expect(fresh.status, ActionEntryStatus.succeeded);
    expect(fresh.toolCallId, startsWith('quickreply-'));
    // The handler really ran, with the stored arguments.
    expect((fresh.result as Map)['id'], 'a');
    // The restored row is untouched: same identity, same recorded state.
    final stillOld = controller.entries.whereType<ActionEntry>().firstWhere(
      (entry) => entry.id == old.id,
    );
    expect(identical(stillOld, old), isTrue);
    expect(old.status, ActionEntryStatus.succeeded);
    expect(old.toolCallId, startsWith('restored-'));
    expect(old.createdAt, DateTime.utc(2026, 12, 20, 10));
    expect(controller.phase, ChatPhase.idle);
    expect(fixture.provider.requests, isEmpty);
  });

  test('Refresh asks for confirmation again where required', () async {
    var runs = 0;
    // A read action may still ask for confirmation; that combination keeps
    // Refresh (CR-0028), so this is the shape the old submit_request test
    // covered, on a read action now.
    final conversation = AgentConversation(
      provider: ScriptedStreamingProvider(const []),
      tools: AgentToolRegistry()
        ..add(
          AgentTool(
            name: 'lookup_status',
            description: 'Look up the status of one item.',
            params: [ParamSpec.string('id', 'Item id.')],
            risk: Risk.read,
            requiresConfirmation: true,
            handler: (args, _) {
              runs++;
              return {'id': args['id'], 'status': 'ready'};
            },
          ),
        ),
      isAuthenticated: () => true,
    );
    final store = FakeConversationStore(
      initial: {
        'u1': recordWith([
          actionRow('lookup_status', {'id': 'b'}, 'declined'),
        ]),
      },
    );
    final controller = AgentChatController(
      conversation: conversation,
      persistence: ChatPersistence(
        store: store,
        key: 'u1',
        mode: ConversationRestore.show,
      ),
    );
    addTearDown(controller.dispose);
    await pumpEventQueue();

    controller_src.chatRefreshPastAction(
      controller,
      restoredAction(controller, 'lookup_status'),
    );
    for (
      var i = 0;
      controller.entries.whereType<ConfirmationEntry>().isEmpty && i < 30;
      i++
    ) {
      await Future<void>.delayed(Duration.zero);
    }
    final confirmation = controller.entries
        .whereType<ConfirmationEntry>()
        .single;
    expect(confirmation.status, ConfirmationStatus.pending);
    expect(runs, 0);

    controller.resolveConfirmation(confirmation.id, approve: true);
    await pumpEventQueue();

    expect(runs, 1);
    final fresh = controller.entries.whereType<ActionEntry>().last;
    expect(fresh.actionName, 'lookup_status');
    expect(fresh.arguments, {'id': 'b'});
    expect(fresh.status, ActionEntryStatus.succeeded);
    expect(controller.phase, ChatPhase.idle);
  });

  test('a write or critical action runs nothing from a past row', () async {
    var writeRuns = 0;
    final writeConversation = AgentConversation(
      provider: ScriptedStreamingProvider(const []),
      tools: AgentToolRegistry()
        ..add(
          AgentTool(
            name: 'update_note',
            description: 'Change the note of one item.',
            params: [
              ParamSpec.string('id', 'Item id.'),
              ParamSpec.string('note', 'New note.'),
            ],
            risk: Risk.write,
            handler: (args, _) {
              writeRuns++;
              return {'updated': true};
            },
          ),
        ),
      isAuthenticated: () => true,
    );
    final writeStore = FakeConversationStore(
      initial: {
        'u1': recordWith([
          actionRow('update_note', {'id': 'a', 'note': 'n'}, 'succeeded'),
        ]),
      },
    );
    final writeController = AgentChatController(
      conversation: writeConversation,
      persistence: ChatPersistence(
        store: writeStore,
        key: 'u1',
        mode: ConversationRestore.show,
      ),
    );
    addTearDown(writeController.dispose);
    await pumpEventQueue();

    controller_src.chatRefreshPastAction(
      writeController,
      restoredAction(writeController, 'update_note'),
    );
    await pumpEventQueue();

    expect(writeRuns, 0);
    expect(writeController.entries.whereType<ActionEntry>(), hasLength(1));
    expect(writeController.entries.whereType<ConfirmationEntry>(), isEmpty);

    // The critical action of the harness, with its confirmation asked for
    // by the run path, never gets that far.
    final store = FakeConversationStore(
      initial: {
        'u1': recordWith([
          actionRow('submit_request', {
            'id': 'b',
            'note': 'again',
          }, 'succeeded'),
        ]),
      },
    );
    final fixture = ChatFixture(responses: const []);
    final controller = restoreAt(fixture, store);
    await pumpEventQueue();

    controller_src.chatRefreshPastAction(
      controller,
      restoredAction(controller, 'submit_request'),
    );
    await pumpEventQueue();

    expect(fixture.submitExecutions, isEmpty);
    expect(controller.entries.whereType<ActionEntry>(), hasLength(1));
    expect(controller.entries.whereType<ConfirmationEntry>(), isEmpty);
  });

  test('an unavailable action runs nothing', () async {
    var runs = 0;
    final conversation = AgentConversation(
      provider: ScriptedStreamingProvider(const []),
      tools: AgentToolRegistry()
        ..add(
          AgentTool(
            name: 'lookup_status',
            description: 'Look up the status of one item.',
            params: [ParamSpec.string('id', 'Item id.')],
            handler: (args, _) {
              runs++;
              return {'id': args['id'], 'status': 'ready'};
            },
            availableWhen: () => false,
          ),
        ),
      isAuthenticated: () => true,
    );
    final store = FakeConversationStore(
      initial: {
        'u1': recordWith([
          actionRow('lookup_status', {'id': 'a'}, 'succeeded'),
        ]),
      },
    );
    final controller = AgentChatController(
      conversation: conversation,
      persistence: ChatPersistence(
        store: store,
        key: 'u1',
        mode: ConversationRestore.show,
      ),
    );
    addTearDown(controller.dispose);
    await pumpEventQueue();

    controller_src.chatRefreshPastAction(
      controller,
      restoredAction(controller, 'lookup_status'),
    );
    await pumpEventQueue();

    expect(runs, 0);
    // No new action row appeared and the old one is unchanged.
    expect(controller.entries.whereType<ActionEntry>(), hasLength(1));
    expect(
      restoredAction(controller, 'lookup_status').toolCallId,
      startsWith('restored-'),
    );
  });

  test('a removed action runs nothing', () async {
    final store = FakeConversationStore(
      initial: {
        'u1': recordWith([
          actionRow('ghost_action', {'id': 'a'}, 'succeeded'),
        ]),
      },
    );
    final fixture = ChatFixture(responses: const []);
    final controller = restoreAt(fixture, store);
    await pumpEventQueue();

    controller_src.chatRefreshPastAction(
      controller,
      restoredAction(controller, 'ghost_action'),
    );
    await pumpEventQueue();

    expect(fixture.provider.requests, isEmpty);
    expect(fixture.submitExecutions, isEmpty);
    expect(controller.entries.whereType<ActionEntry>(), hasLength(1));
    expect(
      restoredAction(controller, 'ghost_action').toolCallId,
      startsWith('restored-'),
    );
  });

  test('Refresh while a run is in progress starts no second run', () async {
    final gate = Completer<void>();
    final fixture = ChatFixture(
      responses: [
        ScriptedStreamResponse(
          chunks: const ['Half'],
          gates: [gate],
          response: const ModelResponse(content: 'Half', finishReason: 'stop'),
        ),
      ],
    );
    final store = FakeConversationStore();
    final controller = restoreAt(fixture, store);
    await pumpEventQueue();

    final pending = controller.send('hold');
    await pumpEventQueue();
    expect(controller.phase, ChatPhase.thinking);
    controller_src.chatRefreshPastAction(
      controller,
      ActionEntry(
        id: 'unused',
        toolCallId: 'restored-1',
        actionName: 'lookup_status',
        arguments: const {'id': 'a'},
        status: ActionEntryStatus.succeeded,
      ),
    );
    await pumpEventQueue();
    expect(fixture.provider.requests, hasLength(1));

    gate.complete();
    await pending;
    await pumpEventQueue();
    expect(controller.phase, ChatPhase.idle);
    expect(controller.entries.whereType<ActionEntry>(), isEmpty);
  });
}
