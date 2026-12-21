import 'dart:async';

// Risk is declared in shikkit_annotations and is not exported by
// shikkit_core. This package does not depend on annotations directly.
// ignore: depend_on_referenced_packages
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';

void main() {
  final strings = ShikKitStrings.en;

  group('hide mode (default)', () {
    testWidgets('an unavailable chip is hidden before the first answer', (
      tester,
    ) async {
      final chat = _Chat([_tool('gated_action', availableWhen: _held)]);
      await _pump(
        tester,
        chat,
        quickReplies: [_reply('Gated', 'gated_action')],
      );
      await _idle(chat);

      // Pending counts as unavailable, so the chip never appears first.
      expect(find.text('Gated'), findsNothing);
      expect(find.byType(ActionChip), findsNothing);
    });

    testWidgets('a chip appears when the condition answers true', (
      tester,
    ) async {
      final gate = Completer<bool>();
      final chat = _Chat([
        _tool('gated_action', availableWhen: () => gate.future),
      ]);
      await _pump(
        tester,
        chat,
        quickReplies: [_reply('Gated', 'gated_action')],
      );
      await _idle(chat);
      expect(find.text('Gated'), findsNothing);

      gate.complete(true);
      await _settle(tester);
      expect(find.text('Gated'), findsOneWidget);
      expect(_chip(tester, 'Gated').onPressed, isNotNull);
    });

    testWidgets('a chip answered unavailable stays hidden', (tester) async {
      final chat = _Chat([_tool('gated_action', availableWhen: () => false)]);
      await _pump(
        tester,
        chat,
        quickReplies: [_reply('Gated', 'gated_action')],
      );
      await _settle(tester);

      expect(find.text('Gated'), findsNothing);
      expect(find.bySemanticsLabel(strings.quickRepliesHeading), findsNothing);
    });

    testWidgets('a bar with every chip hidden takes no space', (tester) async {
      final chat = _Chat([
        _tool('gated_action', availableWhen: () => false),
        _tool('other_gated', availableWhen: () => false),
      ]);
      await _pump(tester, chat, quickReplies: const []);
      await _idle(chat);
      final composerTop = tester.getTopLeft(find.byType(TextField)).dy;

      await _pump(
        tester,
        chat,
        quickReplies: [
          _reply('Gated', 'gated_action'),
          _reply('Other', 'other_gated'),
        ],
      );
      await _settle(tester);

      expect(find.byType(ActionChip), findsNothing);
      expect(find.bySemanticsLabel(strings.quickRepliesHeading), findsNothing);
      expect(tester.getTopLeft(find.byType(TextField)).dy, composerTop);
    });

    testWidgets('one pending condition does not hold back other chips', (
      tester,
    ) async {
      final chat = _Chat([
        _tool('gated_action', availableWhen: _held),
        _tool('plain_action'),
      ]);
      await _pump(
        tester,
        chat,
        quickReplies: [
          _reply('Gated', 'gated_action'),
          _reply('Plain', 'plain_action'),
        ],
      );
      await _idle(chat);

      expect(find.text('Gated'), findsNothing);
      expect(find.text('Plain'), findsOneWidget);
      expect(_chip(tester, 'Plain').onPressed, isNotNull);
    });

    testWidgets(
      'a stale available chip is refused on tap, reported, and refreshed',
      (tester) async {
        final executed = <String>[];
        final diagnostics = <Object>[];
        final allowed = _Flag(true);
        final chat = _Chat([
          _tool(
            'gated_action',
            availableWhen: () => allowed.value,
            executed: executed,
          ),
        ]);
        chat.controller = AgentChatController(
          conversation: chat.conversation,
          onDiagnostic: (error, stackTrace) => diagnostics.add(error),
        );
        addTearDown(chat.controller!.dispose);
        await _pump(
          tester,
          chat,
          quickReplies: [_reply('Gated', 'gated_action')],
        );
        await _idle(chat);
        await _settle(tester);
        expect(_chip(tester, 'Gated').onPressed, isNotNull);

        allowed.value = false;
        await tester.tap(find.widgetWithText(ActionChip, 'Gated'));
        await _untilPhase(chat, ChatPhase.error);
        await _settle(tester);

        expect(executed, isEmpty);
        expect(chat.provider.requests, isEmpty);
        expect(_noticeKinds(chat), contains(NoticeKind.error));
        expect(diagnostics, hasLength(1));
        expect(
          diagnostics.single.toString(),
          contains('The action is currently unavailable.'),
        );
        expect(find.text('Gated'), findsNothing);
      },
    );

    testWidgets(
      'conditions run when shown, after a run, and for new names only',
      (tester) async {
        final executed = <String>[];
        final gatedReads = _Counter();
        final otherReads = _Counter();
        final chat = _Chat([
          _tool(
            'gated_action',
            availableWhen: () {
              gatedReads.count++;
              return true;
            },
            executed: executed,
          ),
          _tool('plain_action', executed: executed),
          _tool(
            'other_gated',
            availableWhen: () {
              otherReads.count++;
              return true;
            },
          ),
        ]);
        await _pump(
          tester,
          chat,
          quickReplies: [
            _reply('Gated', 'gated_action'),
            _reply('Plain', 'plain_action'),
          ],
        );
        await _idle(chat);
        await _settle(tester);
        expect(gatedReads.count, 1);
        expect(otherReads.count, 0);

        // An equal new chip list rebuilds without reading again.
        await _pump(
          tester,
          chat,
          quickReplies: [
            _reply('Gated', 'gated_action'),
            _reply('Plain', 'plain_action'),
          ],
        );
        await _settle(tester);
        expect(gatedReads.count, 1);

        // A plain run ends with a re-read of the registered names.
        await tester.tap(find.widgetWithText(ActionChip, 'Plain'));
        await tester.pump();
        await _untilPhase(chat, ChatPhase.idle);
        await _settle(tester);
        expect(executed, ['plain_action']);
        expect(gatedReads.count, 2);

        // An extra rebuild alone does not read.
        await tester.pump();
        expect(gatedReads.count, 2);

        // A newly added chip name is read; the known one is not.
        await _pump(
          tester,
          chat,
          quickReplies: [
            _reply('Gated', 'gated_action'),
            _reply('Plain', 'plain_action'),
            _reply('Other', 'other_gated'),
          ],
        );
        await _settle(tester);
        expect(gatedReads.count, 2);
        expect(otherReads.count, 1);
        expect(find.text('Other'), findsOneWidget);
      },
    );

    testWidgets(
      'a per-chip callback still disables; action unavailability still hides',
      (tester) async {
        final chat = _Chat([
          _tool('plain_action'),
          _tool('gated_action', availableWhen: () => false),
        ]);
        await _pump(
          tester,
          chat,
          quickReplies: [
            _reply('Self off', 'plain_action', isAvailable: () => false),
            _reply('Gated on', 'gated_action', isAvailable: () => true),
          ],
        );
        await _settle(tester);

        expect(find.text('Self off'), findsOneWidget);
        expect(_chip(tester, 'Self off').onPressed, isNull);
        expect(find.text('Gated on'), findsNothing);
      },
    );

    testWidgets(
      'unknown names and actions without a condition show on the first pump',
      (tester) async {
        final chat = _Chat([_tool('plain_action')]);
        await _pump(
          tester,
          chat,
          quickReplies: [
            _reply('Plain', 'plain_action'),
            _reply('Mystery', 'missing'),
          ],
        );

        expect(find.text('Plain'), findsOneWidget);
        expect(find.text('Mystery'), findsOneWidget);
        expect(_chip(tester, 'Plain').onPressed, isNotNull);
        expect(_chip(tester, 'Mystery').onPressed, isNotNull);
      },
    );

    testWidgets('a late answer from an older read is ignored', (tester) async {
      final reads = <Completer<bool>>[];
      final chat = _Chat([
        _tool(
          'gated_action',
          availableWhen: () {
            final read = Completer<bool>();
            reads.add(read);
            return read.future;
          },
        ),
        _tool('plain_action'),
      ]);
      await _pump(
        tester,
        chat,
        quickReplies: [
          _reply('Gated', 'gated_action'),
          _reply('Plain', 'plain_action'),
        ],
      );
      await _idle(chat);
      expect(reads, hasLength(1));

      await tester.tap(find.widgetWithText(ActionChip, 'Plain'));
      await tester.pump();
      await _untilPhase(chat, ChatPhase.idle);
      await _settle(tester);
      expect(reads, hasLength(2));

      reads[1].complete(true);
      await _settle(tester);
      expect(find.text('Gated'), findsOneWidget);

      // The stale first read answers last and must not win.
      reads[0].complete(false);
      await _settle(tester);
      expect(find.text('Gated'), findsOneWidget);
    });

    testWidgets('an answer after dispose notifies nothing', (tester) async {
      final reads = <Completer<bool>>[];
      final chat = _Chat([
        _tool(
          'gated_action',
          availableWhen: () {
            final read = Completer<bool>();
            reads.add(read);
            return read.future;
          },
        ),
      ]);
      await _pump(
        tester,
        chat,
        quickReplies: [_reply('Gated', 'gated_action')],
        disposeOnTearDown: false,
      );
      await _idle(chat);
      await _settle(tester);
      expect(reads, hasLength(1));

      var notifications = 0;
      chat.controller!.addListener(() => notifications++);
      final before = notifications;
      chat.controller!.dispose();
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));

      reads.single.complete(true);
      await _settle(tester);
      expect(notifications, before);
    });

    testWidgets(
      'a chip added to the same list instance follows the same rules',
      (tester) async {
        final gate = Completer<bool>();
        final chat = _Chat([
          _tool('plain_action'),
          _tool('gated_action', availableWhen: () => gate.future),
        ]);
        final replies = <QuickReply>[_reply('Plain', 'plain_action')];
        await _pump(tester, chat, quickReplies: replies);
        await _idle(chat);
        expect(find.text('Plain'), findsOneWidget);

        replies
          ..add(_reply('Plain two', 'plain_action'))
          ..add(_reply('Gated', 'gated_action'));
        await _pump(tester, chat, quickReplies: replies);
        await _settle(tester);

        expect(find.text('Plain two'), findsOneWidget);
        expect(find.text('Gated'), findsNothing);

        gate.complete(true);
        await _settle(tester);
        expect(find.text('Gated'), findsOneWidget);
      },
    );
  });

  group('showing the chat again', () {
    testWidgets('re-reads availability and never offers the old answer', (
      tester,
    ) async {
      final reads = <Completer<bool>>[];
      final chat = _Chat([
        _tool(
          'gated_action',
          availableWhen: () {
            final read = Completer<bool>();
            reads.add(read);
            return read.future;
          },
        ),
      ]);
      final replies = [_reply('Gated', 'gated_action')];
      await _pump(tester, chat, quickReplies: replies);
      await _idle(chat);
      reads.single.complete(true);
      await _settle(tester);
      expect(find.text('Gated'), findsOneWidget);

      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      await _pump(tester, chat, quickReplies: replies);
      await _settle(tester);
      expect(reads, hasLength(2));
      expect(find.text('Gated'), findsNothing);

      reads.last.complete(false);
      await _settle(tester);
      expect(find.text('Gated'), findsNothing);
    });
  });

  group('disable mode', () {
    testWidgets(
      'an unavailable chip is shown disabled, pending included, and a tap runs nothing',
      (tester) async {
        final executed = <String>[];
        final gate = Completer<bool>();
        final chat = _Chat([
          _tool(
            'gated_action',
            availableWhen: () => gate.future,
            executed: executed,
          ),
          _tool('plain_action', executed: executed),
        ]);
        await _pump(
          tester,
          chat,
          quickReplies: [
            _reply('Gated', 'gated_action'),
            _reply('Plain', 'plain_action'),
          ],
          unavailable: UnavailableQuickReply.disable,
        );
        await _idle(chat);

        // Pending answers count as unavailable but stay visible.
        expect(find.text('Gated'), findsOneWidget);
        expect(_chip(tester, 'Gated').onPressed, isNull);
        expect(_chip(tester, 'Plain').onPressed, isNotNull);

        await tester.tap(find.widgetWithText(ActionChip, 'Gated'));
        await _settle(tester);
        expect(executed, isEmpty);

        gate.complete(false);
        await _settle(tester);
        expect(find.text('Gated'), findsOneWidget);
        expect(_chip(tester, 'Gated').onPressed, isNull);
      },
    );

    testWidgets('AgentChatScreen passes the mode through', (tester) async {
      final chat = _Chat([_tool('gated_action', availableWhen: () => false)]);
      final controller = AgentChatController(conversation: chat.conversation);
      chat.controller = controller;
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AgentChatScreen(
            controller: controller,
            quickReplies: [_reply('Gated', 'gated_action')],
            unavailableQuickReplies: UnavailableQuickReply.disable,
          ),
        ),
      );
      await _idle(chat);

      expect(find.text('Gated'), findsOneWidget);
      expect(_chip(tester, 'Gated').onPressed, isNull);
    });
  });

  group('a slow condition on a tapped chip', () {
    testWidgets('a run stopped while it is pending shows no confirmation', (
      tester,
    ) async {
      final executed = <String>[];
      final gate = Completer<bool>();
      var calls = 0;
      final chat = _Chat([
        _tool(
          'gated_action',
          availableWhen: () => ++calls == 1 ? true : gate.future,
          executed: executed,
          risk: Risk.critical,
        ),
      ]);
      await _pump(
        tester,
        chat,
        quickReplies: [_reply('Gated', 'gated_action')],
      );
      await _idle(chat);
      await _settle(tester);

      await tester.tap(find.widgetWithText(ActionChip, 'Gated'));
      await tester.pump();
      chat.controller!.stop();
      gate.complete(true);
      await _settle(tester);
      await _untilPhase(chat, ChatPhase.idle);

      expect(chat.controller!.entries.whereType<ConfirmationEntry>(), isEmpty);
      expect(executed, isEmpty);
    });

    testWidgets('send, retry and a second tap are ignored until it answers', (
      tester,
    ) async {
      final executed = <String>[];
      final gate = Completer<bool>();
      var calls = 0;
      FutureOr<bool> condition() {
        calls++;
        // First answer is the chip snapshot read; the tap re-checks and hangs.
        return calls == 1 ? true : gate.future;
      }

      final chat = _Chat(
        [
          _tool('gated_action', availableWhen: condition, executed: executed),
          _tool('plain_action', executed: executed),
        ],
        responses: const [
          ScriptedStreamResponse(
            chunks: ['Ok'],
            response: ModelResponse(content: 'Ok', finishReason: 'stop'),
          ),
        ],
      );
      await _pump(
        tester,
        chat,
        quickReplies: [
          _reply('Gated', 'gated_action'),
          _reply('Plain', 'plain_action'),
        ],
      );
      await _idle(chat);
      await _settle(tester);
      expect(find.text('Gated'), findsOneWidget);

      await tester.tap(find.widgetWithText(ActionChip, 'Gated'));
      await tester.pump();
      expect(chat.controller!.canSend, isFalse);
      expect(chat.controller!.canRetry, isFalse);

      // Typing and pressing send adds nothing and keeps the draft.
      await tester.enterText(find.byType(TextField), 'draft message');
      await tester.tap(find.text(strings.sendLabel));
      await tester.pump();
      expect(find.text('draft message'), findsOneWidget);
      expect(chat.controller!.entries.whereType<UserMessageEntry>(), isEmpty);

      // Retry and a second chip tap do nothing.
      final entriesBefore = chat.controller!.entries.length;
      await chat.controller!.retry();
      await tester.tap(find.widgetWithText(ActionChip, 'Gated'));
      await tester.pump();
      expect(chat.controller!.entries, hasLength(entriesBefore));
      expect(executed, isEmpty);

      gate.complete(true);
      await tester.pump();
      await _untilPhase(chat, ChatPhase.idle);
      await _settle(tester);
      expect(executed, ['gated_action']);
      expect(chat.controller!.canSend, isTrue);

      // The draft survives and send works again.
      await tester.tap(find.text(strings.sendLabel));
      await tester.pump();
      await _untilPhase(chat, ChatPhase.idle);
      await _settle(tester);
      expect(
        chat.controller!.entries.whereType<UserMessageEntry>(),
        hasLength(1),
      );
      expect(find.text('draft message'), findsOneWidget);
    });
  });
}

ActionChip _chip(WidgetTester tester, String label) {
  return tester.widget<ActionChip>(find.widgetWithText(ActionChip, label));
}

QuickReply _reply(
  String label,
  String actionName, {
  bool Function()? isAvailable,
}) {
  return QuickReply(
    id: label,
    label: label,
    actionName: actionName,
    isAvailable: isAvailable,
  );
}

AgentTool _tool(
  String name, {
  FutureOr<bool> Function()? availableWhen,
  List<String>? executed,
  Risk risk = Risk.read,
}) {
  return AgentTool(
    name: name,
    description: 'Runs $name.',
    params: const [],
    risk: risk,
    availableWhen: availableWhen,
    handler: (args, _) {
      executed?.add(name);
      return <String, Object?>{'ok': true};
    },
  );
}

/// A condition that never answers.
FutureOr<bool> _held() {
  return Completer<bool>().future;
}

class _Flag {
  _Flag(this.value);

  bool value;
}

class _Counter {
  var count = 0;
}

class _Chat {
  _Chat(
    List<AgentTool> tools, {
    List<ScriptedStreamResponse> responses = const [],
  }) : provider = ScriptedStreamingProvider(responses) {
    conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry()..addAll(tools),
      isAuthenticated: () => true,
    );
  }

  final ScriptedStreamingProvider provider;

  /// Conversation under test. Its provider is [provider].
  late final AgentConversation conversation;

  /// Controller the pumped view uses, created on the first [_pump].
  AgentChatController? controller;
}

Future<_Chat> _pump(
  WidgetTester tester,
  _Chat chat, {
  List<QuickReply> quickReplies = const [],
  UnavailableQuickReply unavailable = UnavailableQuickReply.hide,
  bool disposeOnTearDown = true,
}) async {
  final created = chat.controller == null;
  final controller = chat.controller ??= AgentChatController(
    conversation: chat.conversation,
  );
  if (created && disposeOnTearDown) {
    addTearDown(controller.dispose);
  }
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      home: AgentChatView(
        controller: controller,
        quickReplies: quickReplies,
        unavailableQuickReplies: unavailable,
      ),
    ),
  );
  return chat;
}

List<NoticeKind> _noticeKinds(_Chat chat) {
  return [
    for (final entry in chat.controller!.entries)
      if (entry is NoticeEntry) entry.kind,
  ];
}

Future<void> _idle(_Chat chat) async {
  await _untilPhase(chat, ChatPhase.idle);
}

Future<void> _untilPhase(_Chat chat, ChatPhase phase) async {
  final controller = chat.controller!;
  for (var i = 0; i < 40 && controller.phase != phase; i++) {
    await testerPump();
  }
  expect(controller.phase, phase);
}

/// Lets pending condition answers arrive and rebuilds for them.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

Future<void> testerPump() async {
  final binding = WidgetsBinding.instance;
  if (binding is TestWidgetsFlutterBinding && binding.inTest) {
    await binding.pump(Duration.zero);
    return;
  }
  await Future<void>.delayed(Duration.zero);
}
