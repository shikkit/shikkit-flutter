import 'dart:convert';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
// The past row is internal to the view layer.
// ignore: implementation_imports
import 'package:shikkit_ui/src/view/past_action_row.dart' show PastActionRow;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';
import '../support/fake_conversation_store.dart';

/// User story 4 (CR-0025): per-action result codecs. A finished result is
/// encoded once, checked to be JSON, and stored; a throw or a non-JSON value
/// leaves it out and is reported once. On load the stored value is decoded
/// when a codec is registered, and a decoded non-null result plus a result
/// card shows the full card; anything else shows the past row. The original
/// encoded value survives a visit without the codec, and a controller with
/// no view stores no result at all.
void main() {
  const actionTurn = ScriptedStreamResponse(
    response: ModelResponse(
      toolCalls: [
        ToolCall(
          id: 'call_1',
          name: 'lookup_status',
          argumentsJson: '{"id":"a"}',
        ),
      ],
      finishReason: 'tool_calls',
    ),
  );
  const plainTurn = ScriptedStreamResponse(
    response: ModelResponse(content: 'Done.', finishReason: 'stop'),
  );

  StoredConversation recordWithResult({
    String status = 'succeeded',
    bool withResult = true,
  }) {
    // Recent, so the default retention never drops the record.
    final at = DateTime.now().toUtc().toIso8601String();
    return StoredConversation(
      savedAt: DateTime.parse(at),
      lastActivityAt: DateTime.parse(at),
      rows: [
        {'kind': 'user', 'text': 'Where is my order?', 'at': at},
        {
          'kind': 'action',
          'name': 'lookup_status',
          'label': 'Stored label',
          'arguments': {'id': 'a'},
          'status': status,
          'at': at,
          if (withResult) 'result': {'id': 'a', 'status': 'ready'},
        },
      ],
    );
  }

  ResultCodec countingCodec({
    Object? Function(Object? result)? toJson,
    Object? Function(Object? json)? fromJson,
  }) {
    return ResultCodec(
      toJson: toJson ?? (result) => result,
      fromJson: fromJson ?? (json) => json,
    );
  }

  AgentChatController controllerFor(
    ChatFixture fixture,
    FakeConversationStore store, {
    void Function(Object error, StackTrace stackTrace)? onDiagnostic,
  }) {
    final controller = AgentChatController(
      conversation: fixture.conversation,
      onDiagnostic: onDiagnostic,
      persistence: ChatPersistence(
        store: store,
        key: 'u1',
        mode: ConversationRestore.show,
      ),
    );
    addTearDown(controller.dispose);
    return controller;
  }

  Map<String, Object?> actionRowOf(FakeConversationStore store) {
    return store.records['u1']!.rows.singleWhere(
      (row) => row['kind'] == 'action',
    );
  }

  Future<void> settle(WidgetTester tester, {int rounds = 6}) async {
    for (var i = 0; i < rounds; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> waitIdle(
    WidgetTester tester,
    AgentChatController controller,
  ) async {
    for (var i = 0; i < 60 && controller.phase != ChatPhase.idle; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(controller.phase, ChatPhase.idle);
  }

  Future<void> waitRestored(
    WidgetTester tester,
    AgentChatController controller,
  ) async {
    for (var i = 0; i < 60 && controller.entries.isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(controller.entries, isNotEmpty);
  }

  testWidgets('a result is encoded once and stored as JSON', (tester) async {
    var encodes = 0;
    final codec = countingCodec(
      toJson: (result) {
        encodes++;
        return result;
      },
    );
    final store = FakeConversationStore();
    final fixture = ChatFixture(
      responses: const [actionTurn, plainTurn, plainTurn],
    );
    final controller = controllerFor(fixture, store);
    await pumpChat(
      tester,
      fixture: fixture,
      controller: controller,
      actions: {'lookup_status': ActionPresentation(resultCodec: codec)},
    );

    await controller.send('check');
    await waitIdle(tester, controller);
    await settle(tester);
    expect(encodes, 1);
    expect(actionRowOf(store)['result'], {'id': 'a', 'status': 'ready'});

    // The second turn saves again; the encoded value comes from the cache.
    await controller.send('more');
    await waitIdle(tester, controller);
    await settle(tester);
    expect(encodes, 1);
    expect(actionRowOf(store)['result'], {'id': 'a', 'status': 'ready'});
  });

  testWidgets('a throwing encode leaves the result out, reported once', (
    tester,
  ) async {
    final diagnostics = <Object>[];
    var encodes = 0;
    final codec = countingCodec(
      toJson: (result) {
        encodes++;
        throw StateError('cannot encode');
      },
    );
    final store = FakeConversationStore();
    final fixture = ChatFixture(
      responses: const [actionTurn, plainTurn, plainTurn],
    );
    final controller = controllerFor(
      fixture,
      store,
      onDiagnostic: (error, stackTrace) => diagnostics.add(error),
    );
    await pumpChat(
      tester,
      fixture: fixture,
      controller: controller,
      actions: {'lookup_status': ActionPresentation(resultCodec: codec)},
    );

    await controller.send('check');
    await waitIdle(tester, controller);
    await settle(tester);
    await controller.send('more');
    await waitIdle(tester, controller);
    await settle(tester);

    expect(encodes, 1);
    expect(diagnostics.whereType<StateError>(), hasLength(1));
    expect(actionRowOf(store).containsKey('result'), isFalse);
  });

  testWidgets('a non-JSON encode leaves the result out, reported once', (
    tester,
  ) async {
    final diagnostics = <Object>[];
    final codec = countingCodec(toJson: (result) => Object());
    final store = FakeConversationStore();
    final fixture = ChatFixture(
      responses: const [actionTurn, plainTurn, plainTurn],
    );
    final controller = controllerFor(
      fixture,
      store,
      onDiagnostic: (error, stackTrace) => diagnostics.add(error),
    );
    await pumpChat(
      tester,
      fixture: fixture,
      controller: controller,
      actions: {'lookup_status': ActionPresentation(resultCodec: codec)},
    );

    await controller.send('check');
    await waitIdle(tester, controller);
    await settle(tester);
    await controller.send('more');
    await waitIdle(tester, controller);
    await settle(tester);

    expect(diagnostics.whereType<JsonUnsupportedObjectError>(), hasLength(1));
    expect(actionRowOf(store).containsKey('result'), isFalse);
  });

  testWidgets('a stored result decodes on load and shows the card', (
    tester,
  ) async {
    var decodes = 0;
    final codec = countingCodec(
      fromJson: (json) {
        decodes++;
        return json;
      },
    );
    final store = FakeConversationStore(initial: {'u1': recordWithResult()});
    final fixture = ChatFixture();
    final controller = controllerFor(fixture, store);
    await pumpChat(
      tester,
      fixture: fixture,
      controller: controller,
      actions: {
        'lookup_status': ActionPresentation(
          resultCodec: codec,
          resultCard: (_, view) =>
              Text('CARD ${(view.result as Map)['status']}'),
        ),
      },
    );
    await waitRestored(tester, controller);
    await settle(tester);

    expect(decodes, 1);
    expect(find.text('CARD ready'), findsOneWidget);
    expect(find.byType(PastActionRow), findsNothing);
    // The caption keeps the past-row line, above the card.
    final caption = tester
        .getTopLeft(find.textContaining('Lookup status · '))
        .dy;
    final card = tester.getTopLeft(find.text('CARD ready')).dy;
    expect(caption, lessThan(card));
  });

  testWidgets('without a codec the row is shown', (tester) async {
    final store = FakeConversationStore(initial: {'u1': recordWithResult()});
    final fixture = ChatFixture();
    final controller = controllerFor(fixture, store);
    await pumpChat(tester, fixture: fixture, controller: controller);
    await waitRestored(tester, controller);
    await settle(tester);

    expect(find.byType(PastActionRow), findsOneWidget);
    expect(find.textContaining('CARD'), findsNothing);
  });

  testWidgets('a null decode shows the row', (tester) async {
    final codec = countingCodec(fromJson: (json) => null);
    final store = FakeConversationStore(initial: {'u1': recordWithResult()});
    final fixture = ChatFixture();
    final controller = controllerFor(fixture, store);
    await pumpChat(
      tester,
      fixture: fixture,
      controller: controller,
      actions: {
        'lookup_status': ActionPresentation(
          resultCodec: codec,
          resultCard: (_, view) => const Text('CARD'),
        ),
      },
    );
    await waitRestored(tester, controller);
    await settle(tester);

    expect(find.byType(PastActionRow), findsOneWidget);
    expect(find.text('CARD'), findsNothing);
  });

  testWidgets('a throwing decode reports and keeps the rest of the chat', (
    tester,
  ) async {
    final diagnostics = <Object>[];
    final codec = countingCodec(
      fromJson: (json) => throw const FormatException('unreadable'),
    );
    final store = FakeConversationStore(initial: {'u1': recordWithResult()});
    final fixture = ChatFixture();
    final controller = controllerFor(
      fixture,
      store,
      onDiagnostic: (error, stackTrace) => diagnostics.add(error),
    );
    await pumpChat(
      tester,
      fixture: fixture,
      controller: controller,
      actions: {
        'lookup_status': ActionPresentation(
          resultCodec: codec,
          resultCard: (_, view) => const Text('CARD'),
        ),
      },
    );
    await waitRestored(tester, controller);
    await settle(tester);

    expect(diagnostics.whereType<FormatException>(), hasLength(1));
    expect(find.byType(PastActionRow), findsOneWidget);
    // The rest of the restored chat is untouched.
    expect(find.text('Where is my order?'), findsOneWidget);
  });

  testWidgets('a decoded result without a result card shows the row', (
    tester,
  ) async {
    final codec = countingCodec();
    final store = FakeConversationStore(initial: {'u1': recordWithResult()});
    final fixture = ChatFixture();
    final controller = controllerFor(fixture, store);
    await pumpChat(
      tester,
      fixture: fixture,
      controller: controller,
      actions: {'lookup_status': ActionPresentation(resultCodec: codec)},
    );
    await waitRestored(tester, controller);
    await settle(tester);

    expect(find.byType(PastActionRow), findsOneWidget);
    expect(find.textContaining('CARD'), findsNothing);
  });

  testWidgets('a declined action shows the row even with a codec and card', (
    tester,
  ) async {
    final codec = countingCodec();
    final store = FakeConversationStore(
      initial: {'u1': recordWithResult(status: 'declined')},
    );
    final fixture = ChatFixture();
    final controller = controllerFor(fixture, store);
    await pumpChat(
      tester,
      fixture: fixture,
      controller: controller,
      actions: {
        'lookup_status': ActionPresentation(
          resultCodec: codec,
          resultCard: (_, view) => const Text('CARD'),
        ),
      },
    );
    await waitRestored(tester, controller);
    await settle(tester);

    expect(find.byType(PastActionRow), findsOneWidget);
    expect(find.text('CARD'), findsNothing);
  });

  testWidgets('a visit with no codec writes the original value back', (
    tester,
  ) async {
    // Visit A stores the result through a codec.
    final store = FakeConversationStore();
    final firstFixture = ChatFixture(responses: const [actionTurn, plainTurn]);
    final first = controllerFor(firstFixture, store);
    await pumpChat(
      tester,
      fixture: firstFixture,
      controller: first,
      actions: {
        'lookup_status': ActionPresentation(resultCodec: countingCodec()),
      },
    );
    await first.send('check');
    await waitIdle(tester, first);
    await settle(tester);
    final encoded = actionRowOf(store)['result'];
    expect(encoded, {'id': 'a', 'status': 'ready'});

    // Visit B has no codec: the row is shown and later saves keep the
    // stored value unchanged.
    final secondFixture = ChatFixture(responses: const [plainTurn]);
    final second = controllerFor(secondFixture, store);
    await pumpChat(tester, fixture: secondFixture, controller: second);
    await waitRestored(tester, second);
    await settle(tester);
    expect(find.byType(PastActionRow), findsOneWidget);

    await second.send('again');
    await waitIdle(tester, second);
    await settle(tester);

    expect(actionRowOf(store)['result'], encoded);
  });

  test('a controller without a view stores no result', () async {
    final store = FakeConversationStore();
    final fixture = ChatFixture(responses: const [actionTurn, plainTurn]);
    final controller = AgentChatController(
      conversation: fixture.conversation,
      persistence: ChatPersistence(
        store: store,
        key: 'u1',
        mode: ConversationRestore.show,
      ),
    );
    addTearDown(controller.dispose);
    await pumpEventQueue();

    await controller.send('check');
    await pumpEventQueue();

    expect(actionRowOf(store).containsKey('result'), isFalse);
  });
}
