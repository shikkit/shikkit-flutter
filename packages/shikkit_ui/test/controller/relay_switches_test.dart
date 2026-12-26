import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
// Risk is declared in shikkit_annotations and is not exported by
// shikkit_core. This package does not depend on annotations directly.
// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
// The allowance times and clock are internal test seams.
// ignore: implementation_imports
import 'package:shikkit_core/src/allowances/relay_allowances.dart'
    as allowances_src;
import 'package:shikkit_ui/shikkit_ui.dart';
// Hidden controller seams used by the view and tests.
// ignore: implementation_imports
import 'package:shikkit_ui/src/controller/agent_chat_controller.dart'
    as controller_src;
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_conversation_store.dart';
import '../support/fake_relay.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late DateTime now;
  final originalFresh = allowances_src.relayAllowancesFreshFor;
  final originalBudget = allowances_src.relayAllowancesReadBudget;
  final originalFailure = allowances_src.relayAllowancesFailureWait;
  final originalClock = allowances_src.relayAllowancesClock;
  final originalRestoreClock = controller_src.chatRestoreClock;

  setUp(() {
    now = DateTime.utc(2026, 12, 26, 12);
    allowances_src.relayAllowancesFreshFor = const Duration(minutes: 5);
    allowances_src.relayAllowancesReadBudget = const Duration(
      milliseconds: 150,
    );
    allowances_src.relayAllowancesFailureWait = const Duration(seconds: 30);
    allowances_src.relayAllowancesClock = () => now;
    controller_src.chatRestoreClock = () => now;
  });

  tearDown(() {
    allowances_src.relayAllowancesFreshFor = originalFresh;
    allowances_src.relayAllowancesReadBudget = originalBudget;
    allowances_src.relayAllowancesFailureWait = originalFailure;
    allowances_src.relayAllowancesClock = originalClock;
    controller_src.chatRestoreClock = originalRestoreClock;
  });

  test(
    'a listed action turns unavailable when the list arrives and notifies',
    () async {
      final relay = FakeRelay();
      final pending = Completer<http.Response>();
      relay.onAllowances = () => pending.future;
      final conversation = relayConversation(
        relay,
        tools: [_tool('lookup_status')],
        relaySwitchesActions: true,
      );
      final controller = AgentChatController(conversation: conversation);
      addTearDown(controller.dispose);
      await pumpEventQueue();

      var notifications = 0;
      controller.addListener(() => notifications++);
      controller_src.registerChatBarActions(controller, Object(), {
        'lookup_status',
      });
      await _waitFor(() => relay.allowanceReads == 1, 'bar registration read');
      expect(
        controller_src.chatBarActionAvailable(controller, 'lookup_status'),
        isTrue,
      );
      final before = notifications;

      pending.complete(_list(['lookup_status']));
      await _waitFor(
        () =>
            !controller_src.chatBarActionAvailable(controller, 'lookup_status'),
        'list arrival',
      );

      expect(notifications, greaterThan(before));
      expect(relay.chatRequests, isEmpty);
    },
  );

  test('no model request is made by opening the chat', () async {
    final relay = FakeRelay()..actionsOff = const ['lookup_status'];
    final conversation = relayConversation(
      relay,
      tools: [_tool('lookup_status')],
      relaySwitchesActions: true,
    );
    final controller = AgentChatController(conversation: conversation);
    addTearDown(controller.dispose);
    controller_src.registerChatBarActions(controller, Object(), {
      'lookup_status',
    });
    await _waitFor(() => relay.allowanceReads == 1, 'bar registration read');
    await pumpEventQueue();

    expect(relay.chatRequests, isEmpty);
    expect(
      controller_src.chatBarActionAvailable(controller, 'lookup_status'),
      isFalse,
    );
  });

  test('an own condition is respected while the relay hangs', () async {
    final relay = FakeRelay();
    final hanging = Completer<http.Response>();
    relay.onAllowances = () => hanging.future;
    final conversation = relayConversation(
      relay,
      tools: [
        _tool('open_action'),
        _tool('blocked_action', availableWhen: () => false),
      ],
      relaySwitchesActions: true,
    );
    final controller = AgentChatController(conversation: conversation);
    addTearDown(controller.dispose);
    await pumpEventQueue();
    controller_src.registerChatBarActions(controller, Object(), {
      'open_action',
      'blocked_action',
    });
    await _waitFor(() => relay.allowanceReads == 1, 'bar registration read');
    await pumpEventQueue();

    expect(
      controller_src.chatBarActionAvailable(controller, 'open_action'),
      isTrue,
    );
    expect(
      controller_src.chatBarActionAvailable(controller, 'blocked_action'),
      isFalse,
    );

    hanging.complete(_list([]));
    await pumpEventQueue();
  });

  test(
    'a read starts at bar registration, run end, new chat, restore, not forget',
    () async {
      final relay = FakeRelay();
      final started = Completer<void>();
      final release = Completer<void>();
      final conversation = relayConversation(
        relay,
        tools: [
          _tool(
            'lookup_status',
            onRun: () async {
              if (!started.isCompleted) started.complete();
              await release.future;
              return {'ok': true};
            },
          ),
        ],
        relaySwitchesActions: true,
      );
      final controller = AgentChatController(conversation: conversation);
      addTearDown(controller.dispose);
      await pumpEventQueue();

      controller_src.registerChatBarActions(controller, Object(), {
        'lookup_status',
      });
      await _waitFor(() => relay.allowanceReads == 1, 'bar registration read');

      final run = controller.runQuickReply(_reply('lookup_status'));
      await started.future;
      now = now.add(const Duration(minutes: 6));
      release.complete();
      await run;
      await _waitFor(() => relay.allowanceReads == 2, 'run end read');

      now = now.add(const Duration(minutes: 6));
      await controller.startNewChat();
      await _waitFor(() => relay.allowanceReads == 3, 'new chat read');

      now = now.add(const Duration(minutes: 6));
      await controller.forgetConversation();
      await pumpEventQueue();
      expect(relay.allowanceReads, 3);

      final restoreRelay = FakeRelay();
      final restarted = relayConversation(
        restoreRelay,
        tools: [_tool('lookup_status')],
        relaySwitchesActions: true,
      );
      final at = now;
      final store = FakeConversationStore(
        initial: {'u1': StoredConversation(savedAt: at, lastActivityAt: at)},
      );
      final loadGate = Completer<void>();
      store.loadGate = loadGate;
      final restored = AgentChatController(
        conversation: restarted,
        persistence: ChatPersistence(
          store: store,
          key: 'u1',
          mode: ConversationRestore.show,
        ),
      );
      addTearDown(restored.dispose);
      controller_src.registerChatBarActions(restored, Object(), {
        'lookup_status',
      });
      await _waitFor(
        () => restoreRelay.allowanceReads == 1,
        'restore bar read',
      );
      now = now.add(const Duration(minutes: 6));
      loadGate.complete();
      await _waitFor(() => restoreRelay.allowanceReads == 2, 'restore read');
    },
  );

  test(
    'stop during a waiting tap notifies and the action does not run',
    () async {
      final relay = FakeRelay();
      final condition = Completer<bool>();
      var runs = 0;
      final conversation = relayConversation(
        relay,
        tools: [
          _tool(
            'lookup_status',
            availableWhen: () => condition.future,
            onRun: () => {'runs': ++runs},
          ),
        ],
        relaySwitchesActions: true,
      );
      final controller = AgentChatController(conversation: conversation);
      addTearDown(controller.dispose);
      await pumpEventQueue();
      final reply = _reply('lookup_status');
      var notifications = 0;
      controller.addListener(() => notifications++);

      final pending = controller.runQuickReply(reply);
      await _waitFor(
        () => controller_src.chatWaitingQuickReply(controller) == reply,
        'waiting starts',
      );
      final before = notifications;
      controller.stop();

      expect(notifications, greaterThan(before));
      expect(controller_src.chatWaitingQuickReply(controller), isNull);
      condition.complete(true);
      await pending;
      await pumpEventQueue();
      expect(runs, 0);
    },
  );

  test(
    'leaving the chat during a waiting tap notifies and the action does not run',
    () async {
      final relay = FakeRelay();
      final condition = Completer<bool>();
      var runs = 0;
      final conversation = relayConversation(
        relay,
        tools: [
          _tool(
            'lookup_status',
            availableWhen: () => condition.future,
            onRun: () => {'runs': ++runs},
          ),
        ],
        relaySwitchesActions: true,
      );
      final controller = AgentChatController(conversation: conversation);
      addTearDown(controller.dispose);
      controller.attach();
      await pumpEventQueue();
      final reply = _reply('lookup_status');
      var notifications = 0;
      controller.addListener(() => notifications++);

      final pending = controller.runQuickReply(reply);
      await _waitFor(
        () => controller_src.chatWaitingQuickReply(controller) == reply,
        'waiting starts',
      );
      final before = notifications;
      controller.detach();
      await pumpEventQueue();

      expect(notifications, greaterThan(before));
      expect(controller_src.chatWaitingQuickReply(controller), isNull);
      condition.complete(true);
      await pending;
      await pumpEventQueue();
      expect(runs, 0);
    },
  );

  test(
    'starting a new chat during a waiting tap notifies and the action does not run',
    () async {
      final relay = FakeRelay();
      final condition = Completer<bool>();
      var runs = 0;
      final conversation = relayConversation(
        relay,
        tools: [
          _tool(
            'lookup_status',
            availableWhen: () => condition.future,
            onRun: () => {'runs': ++runs},
          ),
        ],
        relaySwitchesActions: true,
      );
      final controller = AgentChatController(conversation: conversation);
      addTearDown(controller.dispose);
      await pumpEventQueue();
      final reply = _reply('lookup_status');
      var notifications = 0;
      controller.addListener(() => notifications++);

      final pending = controller.runQuickReply(reply);
      await _waitFor(
        () => controller_src.chatWaitingQuickReply(controller) == reply,
        'waiting starts',
      );
      final before = notifications;
      final newChat = controller.startNewChat();

      expect(notifications, greaterThan(before));
      expect(controller_src.chatWaitingQuickReply(controller), isNull);
      condition.complete(true);
      await newChat;
      await pending;
      await pumpEventQueue();
      expect(runs, 0);
    },
  );

  test(
    'a refused quick reply leaves error, not retryable, with the flag set',
    () async {
      final relay = FakeRelay()..actionsOff = const ['lookup_status'];
      final conversation = relayConversation(
        relay,
        tools: [_tool('lookup_status')],
        relaySwitchesActions: true,
      );
      final diagnostics = <Object>[];
      final controller = AgentChatController(
        conversation: conversation,
        onDiagnostic: (error, stackTrace) => diagnostics.add(error),
      );
      addTearDown(controller.dispose);
      await pumpEventQueue();

      await controller.runQuickReply(_reply('lookup_status'));
      await pumpEventQueue();

      expect(controller.phase, ChatPhase.error);
      expect(controller.canRetry, isFalse);
      expect(controller_src.chatRefusedAsUnavailable(controller), isTrue);
      expect(diagnostics, isNotEmpty);
      expect(
        diagnostics.any(
          (error) => error.toString().contains('currently unavailable'),
        ),
        isTrue,
      );
      expect(relay.chatRequests, isEmpty);
    },
  );

  test(
    'the refused flag clears on the next accepted send, tap and new chat',
    () async {
      final relay = FakeRelay()..actionsOff = const ['lookup_status'];
      final conversation = relayConversation(
        relay,
        tools: [_tool('lookup_status'), _tool('other_status')],
        relaySwitchesActions: true,
      );
      final controller = AgentChatController(conversation: conversation);
      addTearDown(controller.dispose);
      await pumpEventQueue();
      final refused = _reply('lookup_status');
      final other = _reply('other_status');

      await controller.runQuickReply(refused);
      await pumpEventQueue();
      expect(controller_src.chatRefusedAsUnavailable(controller), isTrue);

      await controller.send('Hello');
      await pumpEventQueue();
      expect(controller_src.chatRefusedAsUnavailable(controller), isFalse);

      await controller.runQuickReply(refused);
      await pumpEventQueue();
      expect(controller_src.chatRefusedAsUnavailable(controller), isTrue);
      await controller.runQuickReply(other);
      await pumpEventQueue();
      expect(controller_src.chatRefusedAsUnavailable(controller), isFalse);

      await controller.runQuickReply(refused);
      await pumpEventQueue();
      expect(controller_src.chatRefusedAsUnavailable(controller), isTrue);
      await controller.startNewChat();
      await pumpEventQueue();
      expect(controller_src.chatRefusedAsUnavailable(controller), isFalse);
    },
  );

  test('a refused Refresh of an earlier result behaves the same', () async {
    final relay = FakeRelay()..actionsOff = const ['lookup_status'];
    var runs = 0;
    final conversation = relayConversation(
      relay,
      tools: [
        _tool(
          'lookup_status',
          onRun: () {
            runs++;
            return {'id': '42', 'status': 'ready'};
          },
        ),
      ],
      relaySwitchesActions: true,
    );
    final at = now;
    final store = FakeConversationStore(
      initial: {
        'u1': StoredConversation(
          savedAt: at,
          lastActivityAt: at,
          rows: [
            {
              'kind': 'action',
              'name': 'lookup_status',
              'label': 'Look up',
              'arguments': const {'id': '42'},
              'status': 'succeeded',
              'at': at.toIso8601String(),
            },
          ],
        ),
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
    await _waitFor(
      () => controller.entries.whereType<ActionEntry>().isNotEmpty,
      'restore rows',
    );
    final old = controller.entries.whereType<ActionEntry>().single;

    controller_src.chatRefreshPastAction(controller, old);
    await _waitFor(() => controller.phase == ChatPhase.error, 'refusal');

    expect(controller.canRetry, isFalse);
    expect(controller_src.chatRefusedAsUnavailable(controller), isTrue);
    expect(runs, 0);
    expect(relay.chatRequests, isEmpty);
  });

  test('startNewChat drops the list, reads again for the signed-in user and '
      'reconsiders a chip', () async {
    final relay = FakeRelay()..actionsOff = const ['lookup_status'];
    var signedInToken = 'token-a';
    relay.signIn = () async => signedInToken;
    final conversation = relayConversation(
      relay,
      tools: [_tool('lookup_status')],
      relaySwitchesActions: true,
    );
    final controller = AgentChatController(conversation: conversation);
    addTearDown(controller.dispose);
    await pumpEventQueue();

    controller_src.registerChatBarActions(controller, Object(), {
      'lookup_status',
    });
    await _waitFor(() => relay.allowanceReads == 1, 'initial read');
    await _waitFor(
      () => !controller_src.chatBarActionAvailable(controller, 'lookup_status'),
      'listed action hidden',
    );
    expect(_authHeader(relay.allowanceRequests.single), 'Bearer token-a');

    signedInToken = 'token-b';
    relay.actionsOff = const [];
    await controller.startNewChat();
    await _waitFor(() => relay.allowanceReads == 2, 'new chat read');
    expect(_authHeader(relay.allowanceRequests.last), 'Bearer token-b');
    await _waitFor(
      () => controller_src.chatBarActionAvailable(controller, 'lookup_status'),
      'previous user chip reconsidered',
    );
  });

  test('forgetConversation drops the list, starts no read, and the next read '
      'uses the token signed in then', () async {
    final relay = FakeRelay()..actionsOff = const ['lookup_status'];
    var signedInToken = 'token-a';
    relay.signIn = () async => signedInToken;
    final conversation = relayConversation(
      relay,
      tools: [_tool('lookup_status')],
      relaySwitchesActions: true,
    );
    final controller = AgentChatController(conversation: conversation);
    addTearDown(controller.dispose);
    await pumpEventQueue();

    controller_src.registerChatBarActions(controller, Object(), {
      'lookup_status',
    });
    await _waitFor(() => relay.allowanceReads == 1, 'initial read');
    await _waitFor(
      () => !controller_src.chatBarActionAvailable(controller, 'lookup_status'),
      'listed action hidden',
    );
    expect(_authHeader(relay.allowanceRequests.single), 'Bearer token-a');

    await controller.forgetConversation();
    await pumpEventQueue();
    expect(relay.allowanceReads, 1);

    signedInToken = 'token-b';
    relay.actionsOff = const [];
    controller_src.registerChatBarActions(controller, Object(), {
      'lookup_status',
    });
    await _waitFor(() => relay.allowanceReads == 2, 'next read after forget');
    expect(_authHeader(relay.allowanceRequests.last), 'Bearer token-b');
    await _waitFor(
      () => controller_src.chatBarActionAvailable(controller, 'lookup_status'),
      'previous user chip reconsidered',
    );
  });

  test(
    'setting off or a direct provider makes no /allowances request',
    () async {
      final offRelay = FakeRelay();
      final offConversation = relayConversation(
        offRelay,
        tools: [_tool('lookup_status')],
        relaySwitchesActions: false,
      );
      final offController = AgentChatController(conversation: offConversation);
      addTearDown(offController.dispose);
      controller_src.registerChatBarActions(offController, Object(), {
        'lookup_status',
      });
      await offController.runQuickReply(_reply('lookup_status'));
      await pumpEventQueue();
      expect(offRelay.allowanceReads, 0);

      final directRelay = FakeRelay();
      final directConversation = AgentConversation(
        provider: OpenAiCompatibleProvider(
          ProviderConfig.direct(
            baseUrl: Uri.parse('https://relay.example/v1'),
            model: 'demo-model',
            apiKey: 'sk-test',
          ),
          client: directRelay.client,
          warningSink: (_) {},
        ),
        tools: AgentToolRegistry()..add(_tool('lookup_status')),
        isAuthenticated: () => true,
        relaySwitchesActions: true,
      );
      final directController = AgentChatController(
        conversation: directConversation,
      );
      addTearDown(directController.dispose);
      controller_src.registerChatBarActions(directController, Object(), {
        'lookup_status',
      });
      await directController.runQuickReply(_reply('lookup_status'));
      await pumpEventQueue();
      expect(directRelay.allowanceReads, 0);
    },
  );
}

String? _authHeader(http.Request request) {
  for (final entry in request.headers.entries) {
    if (entry.key.toLowerCase() == 'authorization') return entry.value;
  }
  return null;
}

http.Response _list(List<String> off) => http.Response(
  jsonEncode({'actions_off': off}),
  200,
  headers: const {'content-type': 'application/json'},
);

AgentTool _tool(
  String name, {
  FutureOr<bool> Function()? availableWhen,
  FutureOr<Object?> Function()? onRun,
}) {
  return AgentTool(
    name: name,
    description: 'Runs $name.',
    params: const [],
    risk: Risk.read,
    availableWhen: availableWhen,
    handler: (args, _) => onRun == null ? {'ok': true} : onRun(),
  );
}

QuickReply _reply(String actionName, {String? label, String? id}) {
  final resolved = label ?? actionName;
  return QuickReply(
    id: id ?? actionName,
    label: resolved,
    actionName: actionName,
  );
}

Future<void> _waitFor(bool Function() predicate, String reason) async {
  for (var i = 0; i < 200 && !predicate(); i++) {
    await pumpEventQueue(times: 1);
  }
  expect(predicate(), isTrue, reason: reason);
}
