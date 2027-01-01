import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';
import 'package:shikkit_ui/src/view/status_banner.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_harness.dart';

/// CR-0023 (US3): the error strip explains a reached usage limit — the local
/// continue time when the relay supplied one, the bare notice otherwise — and
/// never offers Retry for it. Sending afterwards still works.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final strings = ShikKitStrings.en;

  Finder retryControl() => find.bySemanticsLabel(strings.errorRetryLabel);

  /// A turn that stops on the usage limit with [resetAt] (null: no reset time).
  ScriptedStreamResponse limitTurn(DateTime? resetAt) {
    return ScriptedStreamResponse(
      chunks: const ['Some'],
      response: const ModelResponse(content: 'Some', finishReason: 'stop'),
      failure: ProviderFailure(
        ProviderFailureKind.limitReached,
        resetAt: resetAt,
      ),
    );
  }

  /// The exact time text the strip should show for [resetUtc]: the local time
  /// of day, prefixed with the medium date on a later local calendar day.
  String expectedResetText(WidgetTester tester, DateTime resetUtc) {
    final context = tester.element(find.byType(AgentChatView));
    final local = resetUtc.toLocal();
    final material = Localizations.of<MaterialLocalizations>(
      context,
      MaterialLocalizations,
    )!;
    final time = material.formatTimeOfDay(
      TimeOfDay.fromDateTime(local),
      alwaysUse24HourFormat: MediaQuery.of(context).alwaysUse24HourFormat,
    );
    final now = DateTime.now();
    final sameDay =
        local.year == now.year &&
        local.month == now.month &&
        local.day == now.day;
    if (sameDay) return time;
    return '${material.formatMediumDate(local)} $time';
  }

  testWidgets('a future reset today shows the continue time, no Retry', (
    tester,
  ) async {
    final reset = DateTime.now().toUtc().add(const Duration(hours: 1));
    final chat = await pumpChat(
      tester,
      fixture: ChatFixture(responses: [limitTurn(reset)]),
    );
    addTearDown(chat.controller!.dispose);
    await typeAndSend(tester, 'Hi');
    await untilPhase(chat.controller!, ChatPhase.error);
    await tester.pump();

    final expected = strings.limitReachedUntil(
      expectedResetText(tester, reset),
    );
    expect(
      find.descendant(
        of: find.byType(StatusBanner),
        matching: find.text(expected),
      ),
      findsOneWidget,
      reason: 'the strip carries the local continue time',
    );
    expect(find.text(strings.errorGeneric), findsNothing);
    expect(retryControl(), findsNothing);
    expect(chat.controller!.canSend, isTrue);
  });

  testWidgets('a reset on a later local day also shows the date', (
    tester,
  ) async {
    final reset = DateTime.now().toUtc().add(const Duration(days: 2));
    final chat = await pumpChat(
      tester,
      fixture: ChatFixture(responses: [limitTurn(reset)]),
    );
    addTearDown(chat.controller!.dispose);
    await typeAndSend(tester, 'Hi');
    await untilPhase(chat.controller!, ChatPhase.error);
    await tester.pump();

    final expected = strings.limitReachedUntil(
      expectedResetText(tester, reset),
    );
    expect(
      find.descendant(
        of: find.byType(StatusBanner),
        matching: find.text(expected),
      ),
      findsOneWidget,
      reason: 'a later day prefixes the medium date',
    );
    expect(retryControl(), findsNothing);
  });

  testWidgets('no reset time, or a past one, shows the bare notice', (
    tester,
  ) async {
    final noTime = await pumpChat(
      tester,
      fixture: ChatFixture(responses: [limitTurn(null)]),
    );
    addTearDown(noTime.controller!.dispose);
    await typeAndSend(tester, 'Hi');
    await untilPhase(noTime.controller!, ChatPhase.error);
    await tester.pump();

    expect(
      find.descendant(
        of: find.byType(StatusBanner),
        matching: find.text(strings.limitReached),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('continue after'), findsNothing);
    expect(retryControl(), findsNothing);

    final past = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: [
          limitTurn(
            DateTime.now().toUtc().subtract(const Duration(minutes: 5)),
          ),
        ],
      ),
    );
    addTearDown(past.controller!.dispose);
    await typeAndSend(tester, 'Again');
    await untilPhase(past.controller!, ChatPhase.error);
    await tester.pump();

    expect(
      find.descendant(
        of: find.byType(StatusBanner),
        matching: find.text(strings.limitReached),
      ),
      findsOneWidget,
      reason: 'a past reset time counts as unknown',
    );
    expect(find.textContaining('continue after'), findsNothing);
    expect(retryControl(), findsNothing);
  });

  testWidgets('a limit after a succeeded action keeps the card done', (
    tester,
  ) async {
    final reset = DateTime.now().toUtc().add(const Duration(hours: 1));
    final chat = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: [
          const ScriptedStreamResponse(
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
          ),
          limitTurn(reset),
        ],
      ),
    );
    addTearDown(chat.controller!.dispose);
    await typeAndSend(tester, 'Look it up');
    await untilPhase(chat.controller!, ChatPhase.error);
    await tester.pump();

    expect(
      find.descendant(
        of: find.byType(StatusBanner),
        matching: find.text(
          strings.limitReachedUntil(expectedResetText(tester, reset)),
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.text(strings.actionDone('Lookup status')),
      findsOneWidget,
      reason: 'the succeeded action card stays done under the limit notice',
    );
    expect(retryControl(), findsNothing);
  });

  testWidgets('sending after the limit notice is accepted', (tester) async {
    final reset = DateTime.now().toUtc().add(const Duration(hours: 1));
    final chat = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: [
          limitTurn(reset),
          const ScriptedStreamResponse(
            chunks: ['Back'],
            response: ModelResponse(content: 'Back', finishReason: 'stop'),
          ),
        ],
      ),
    );
    addTearDown(chat.controller!.dispose);
    await typeAndSend(tester, 'Hi');
    await untilPhase(chat.controller!, ChatPhase.error);
    await tester.pump();
    expect(retryControl(), findsNothing);
    expect(chat.controller!.canSend, isTrue);

    await typeAndSend(tester, 'Still here?');
    await untilPhase(chat.controller!, ChatPhase.idle);
    await tester.pump();

    expect(chat.provider.requests, hasLength(2));
    expect(find.text('Back'), findsOneWidget);
    expect(retryControl(), findsNothing);
    expect(find.textContaining(strings.limitReached), findsNothing);
  });

  testWidgets('Arabic renders the limit texts RTL', (tester) async {
    final reset = DateTime.now().toUtc().add(const Duration(hours: 1));
    final ar = ShikKitStrings.ar;
    final fixture = ChatFixture(responses: [limitTurn(reset)]);
    final controller = AgentChatController(conversation: fixture.conversation);
    fixture.controller = controller;
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: const [
          _PermissiveMaterialDelegate(),
          _PermissiveCupertinoDelegate(),
        ],
        debugShowCheckedModeBanner: false,
        home: Builder(
          builder: (context) => Directionality(
            textDirection: TextDirection.rtl,
            child: AgentChatView(controller: controller),
          ),
        ),
      ),
    );
    await typeAndSendArabic(tester);
    await untilPhase(controller, ChatPhase.error);
    await tester.pump();

    // Both Arabic limit messages open with the same first sentence.
    final sharedPrefix = '${ar.limitReached.split('.').first}.';
    expect(
      find.descendant(
        of: find.byType(StatusBanner),
        matching: find.textContaining(sharedPrefix),
      ),
      findsOneWidget,
      reason: 'the Arabic limit notice renders',
    );
    expect(
      Directionality.of(tester.element(find.byType(AgentChatView))),
      TextDirection.rtl,
    );
    expect(find.bySemanticsLabel(ar.errorRetryLabel), findsNothing);
  });

  testWidgets('the limit notice carries the status-prefix semantics label', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final reset = DateTime.now().toUtc().add(const Duration(hours: 1));
    final chat = await pumpChat(
      tester,
      fixture: ChatFixture(responses: [limitTurn(reset)]),
    );
    addTearDown(chat.controller!.dispose);
    await typeAndSend(tester, 'Hi');
    await untilPhase(chat.controller!, ChatPhase.error);
    await tester.pump();

    final expected = strings.limitReachedUntil(
      expectedResetText(tester, reset),
    );
    expect(
      find.bySemanticsLabel(strings.semanticsStatusChanged(expected)),
      findsOneWidget,
      reason: 'the live region announces the prefixed status',
    );
    handle.dispose();
  });

  testWidgets('a succeeded action with a failed reply is named, with Retry', (
    tester,
  ) async {
    final chat = await pumpChat(
      tester,
      fixture: ChatFixture(
        responses: [
          const ScriptedStreamResponse(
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
          ),
          const ScriptedStreamResponse(
            chunks: ['Partial'],
            response: ModelResponse(content: 'Partial', finishReason: 'stop'),
            failure: ProviderFailure(ProviderFailureKind.unavailable),
          ),
        ],
      ),
    );
    addTearDown(chat.controller!.dispose);
    await typeAndSend(tester, 'Look it up');
    await untilPhase(chat.controller!, ChatPhase.error);
    await tester.pump();

    final notice = strings.actionDoneNoReply('Lookup status');
    expect(
      find.descendant(
        of: find.byType(StatusBanner),
        matching: find.text(notice),
      ),
      findsOneWidget,
      reason: 'the strip names the action that finished',
    );
    expect(find.text(strings.errorGeneric), findsNothing);
    expect(find.text(strings.actionDone('Lookup status')), findsOneWidget);
    expect(retryControl(), findsOneWidget);
  });

  group('noAnswer banner', () {
    ScriptedStreamResponse failingTurn(ProviderFailure failure) {
      return ScriptedStreamResponse(
        response: const ModelResponse(finishReason: 'stop'),
        failure: failure,
      );
    }

    testWidgets('shows the connection message with Retry', (tester) async {
      final chat = await pumpChat(
        tester,
        fixture: ChatFixture(
          responses: [
            failingTurn(
              const ProviderFailure(
                ProviderFailureKind.unavailable,
                noAnswer: true,
              ),
            ),
          ],
        ),
      );
      addTearDown(chat.controller!.dispose);
      await typeAndSend(tester, 'Hi');
      await untilPhase(chat.controller!, ChatPhase.error);
      await tester.pump();

      expect(
        find.descendant(
          of: find.byType(StatusBanner),
          matching: find.text(strings.connectionFailed),
        ),
        findsOneWidget,
      );
      expect(find.text(strings.errorGeneric), findsNothing);
      expect(retryControl(), findsOneWidget);
      expect(chat.controller!.canRetry, isTrue);
    });

    testWidgets('host override replaces the connection message', (
      tester,
    ) async {
      final fixture = ChatFixture(
        responses: [
          failingTurn(
            const ProviderFailure(
              ProviderFailureKind.unavailable,
              noAnswer: true,
            ),
          ),
        ],
      );
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      fixture.controller = controller;
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => AgentChatView(
              controller: controller,
              strings: ShikKitStrings.en.copyWith(
                connectionFailed: 'Custom connection text',
              ),
            ),
          ),
        ),
      );
      await typeAndSend(tester, 'Hi');
      await untilPhase(controller, ChatPhase.error);
      await tester.pump();

      expect(find.text('Custom connection text'), findsOneWidget);
      expect(find.text(strings.connectionFailed), findsNothing);
      expect(retryControl(), findsOneWidget);
    });

    testWidgets('Arabic shows the Arabic connection message with Retry', (
      tester,
    ) async {
      final ar = ShikKitStrings.ar;
      final fixture = ChatFixture(
        responses: [
          failingTurn(
            const ProviderFailure(
              ProviderFailureKind.unavailable,
              noAnswer: true,
            ),
          ),
        ],
      );
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      fixture.controller = controller;
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar')],
          localizationsDelegates: const [
            _PermissiveMaterialDelegate(),
            _PermissiveCupertinoDelegate(),
          ],
          debugShowCheckedModeBanner: false,
          home: Builder(
            builder: (context) => Directionality(
              textDirection: TextDirection.rtl,
              child: AgentChatView(controller: controller),
            ),
          ),
        ),
      );
      await typeAndSendArabic(tester);
      await untilPhase(controller, ChatPhase.error);
      await tester.pump();

      expect(find.text(ar.connectionFailed), findsOneWidget);
      expect(find.text(ar.errorGeneric), findsNothing);
      expect(find.bySemanticsLabel(ar.errorRetryLabel), findsOneWidget);
    });

    testWidgets('other failures show the general message', (tester) async {
      final chat = await pumpChat(
        tester,
        fixture: ChatFixture(
          responses: [
            failingTurn(const ProviderFailure(ProviderFailureKind.unavailable)),
          ],
        ),
      );
      addTearDown(chat.controller!.dispose);
      await typeAndSend(tester, 'Hi');
      await untilPhase(chat.controller!, ChatPhase.error);
      await tester.pump();

      expect(
        find.descendant(
          of: find.byType(StatusBanner),
          matching: find.text(strings.errorGeneric),
        ),
        findsOneWidget,
      );
      expect(find.text(strings.connectionFailed), findsNothing);
      expect(retryControl(), findsOneWidget);
    });

    testWidgets('limit reached keeps precedence over the connection message', (
      tester,
    ) async {
      final chat = await pumpChat(
        tester,
        fixture: ChatFixture(
          responses: [
            failingTurn(
              const ProviderFailure(
                ProviderFailureKind.limitReached,
                noAnswer: true,
              ),
            ),
          ],
        ),
      );
      addTearDown(chat.controller!.dispose);
      await typeAndSend(tester, 'Hi');
      await untilPhase(chat.controller!, ChatPhase.error);
      await tester.pump();

      expect(
        find.descendant(
          of: find.byType(StatusBanner),
          matching: find.text(strings.limitReached),
        ),
        findsOneWidget,
      );
      expect(find.text(strings.connectionFailed), findsNothing);
      expect(retryControl(), findsNothing);
    });

    testWidgets(
      'unavailable action keeps precedence over the connection message',
      (tester) async {
        var allowed = true;
        final conversation = AgentConversation(
          provider: ScriptedStreamingProvider(const []),
          tools: AgentToolRegistry()
            ..add(
              AgentTool(
                name: 'lookup_status',
                description: 'Look up the status of one item.',
                params: const [],
                availableWhen: () => allowed,
                handler: (args, _) => {'status': 'ready'},
              ),
            ),
          isAuthenticated: () => true,
        );
        final controller = AgentChatController(conversation: conversation);
        addTearDown(controller.dispose);
        await pumpChat(
          tester,
          controller: controller,
          quickReplies: const [
            QuickReply(
              id: 'status',
              label: 'Check status',
              actionName: 'lookup_status',
            ),
          ],
        );
        for (
          var i = 0;
          i < 40 && find.text('Check status').evaluate().isEmpty;
          i++
        ) {
          await tester.pump();
        }
        allowed = false;
        await tester.tap(find.text('Check status'));
        for (var i = 0; i < 40 && controller.phase != ChatPhase.error; i++) {
          await tester.pump();
        }
        await tester.pump();

        expect(controller.phase, ChatPhase.error);
        expect(find.text(strings.actionUnavailable), findsOneWidget);
        expect(find.text(strings.connectionFailed), findsNothing);
        expect(retryControl(), findsNothing);
      },
    );

    testWidgets(
      'finished action keeps precedence over the connection message',
      (tester) async {
        final chat = await pumpChat(
          tester,
          fixture: ChatFixture(
            responses: [
              const ScriptedStreamResponse(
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
              ),
              failingTurn(
                const ProviderFailure(
                  ProviderFailureKind.unavailable,
                  noAnswer: true,
                ),
              ),
            ],
          ),
        );
        addTearDown(chat.controller!.dispose);
        await typeAndSend(tester, 'Look it up');
        await untilPhase(chat.controller!, ChatPhase.error);
        await tester.pump();

        expect(
          find.descendant(
            of: find.byType(StatusBanner),
            matching: find.text(strings.actionDoneNoReply('Lookup status')),
          ),
          findsOneWidget,
        );
        expect(find.text(strings.connectionFailed), findsNothing);
        expect(retryControl(), findsOneWidget);
      },
    );

    test('ChatStopDetails differs when only noAnswer differs', () {
      const base = ChatStopDetails(
        reason: TurnStopReason.providerError,
        failure: ProviderFailure(ProviderFailureKind.unavailable),
      );
      const flagged = ChatStopDetails(
        reason: TurnStopReason.providerError,
        failure: ProviderFailure(
          ProviderFailureKind.unavailable,
          noAnswer: true,
        ),
      );
      expect(base, isNot(flagged));
    });
  });

  group('empty reply banner', () {
    ScriptedStreamResponse emptyReplyTurn([String? finishReason]) {
      return ScriptedStreamResponse(
        response: ModelResponse(content: '', finishReason: finishReason),
      );
    }

    const lookupCall = ScriptedStreamResponse(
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

    Future<ChatFixture> pumpEmptyReply(
      WidgetTester tester,
      String? finishReason,
    ) async {
      final chat = await pumpChat(
        tester,
        fixture: ChatFixture(responses: [emptyReplyTurn(finishReason)]),
      );
      addTearDown(chat.controller!.dispose);
      await typeAndSend(tester, 'Hi');
      await untilPhase(chat.controller!, ChatPhase.error);
      await tester.pump();
      return chat;
    }

    Future<AgentChatController> pumpEmptyReplyWithStrings(
      WidgetTester tester,
      String? finishReason,
      ShikKitStrings custom,
    ) async {
      final fixture = ChatFixture(responses: [emptyReplyTurn(finishReason)]);
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      fixture.controller = controller;
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) =>
                AgentChatView(controller: controller, strings: custom),
          ),
        ),
      );
      await typeAndSend(tester, 'Hi');
      await untilPhase(controller, ChatPhase.error);
      await tester.pump();
      return controller;
    }

    Future<AgentChatController> pumpArabicEmptyReply(
      WidgetTester tester,
      String? finishReason,
    ) async {
      final fixture = ChatFixture(responses: [emptyReplyTurn(finishReason)]);
      final controller = AgentChatController(
        conversation: fixture.conversation,
      );
      fixture.controller = controller;
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar')],
          localizationsDelegates: const [
            _PermissiveMaterialDelegate(),
            _PermissiveCupertinoDelegate(),
          ],
          debugShowCheckedModeBanner: false,
          home: Builder(
            builder: (context) => Directionality(
              textDirection: TextDirection.rtl,
              child: AgentChatView(controller: controller),
            ),
          ),
        ),
      );
      await typeAndSendArabic(tester);
      await untilPhase(controller, ChatPhase.error);
      await tester.pump();
      return controller;
    }

    testWidgets('cut and other show the unfinished message with Retry', (
      tester,
    ) async {
      for (final finishReason in ['length', 'stop', null]) {
        final chat = await pumpEmptyReply(tester, finishReason);

        expect(
          find.descendant(
            of: find.byType(StatusBanner),
            matching: find.text(strings.replyUnfinished),
          ),
          findsOneWidget,
          reason: 'finish reason $finishReason',
        );
        expect(find.text(strings.errorGeneric), findsNothing);
        expect(retryControl(), findsOneWidget);
        expect(chat.controller!.canRetry, isTrue);
      }
    });

    testWidgets('filtered shows the cannot-answer message with Retry', (
      tester,
    ) async {
      final chat = await pumpEmptyReply(tester, 'content_filter');

      expect(
        find.descendant(
          of: find.byType(StatusBanner),
          matching: find.text(strings.replyFiltered),
        ),
        findsOneWidget,
      );
      expect(find.text(strings.errorGeneric), findsNothing);
      expect(retryControl(), findsOneWidget);
      expect(chat.controller!.canRetry, isTrue);
    });

    testWidgets('Arabic shows the new messages with Retry', (tester) async {
      final ar = ShikKitStrings.ar;
      await pumpArabicEmptyReply(tester, 'length');
      expect(find.text(ar.replyUnfinished), findsOneWidget);
      expect(find.text(ar.errorGeneric), findsNothing);
      expect(find.bySemanticsLabel(ar.errorRetryLabel), findsOneWidget);

      await pumpArabicEmptyReply(tester, 'content_filter');
      expect(find.text(ar.replyFiltered), findsOneWidget);
      expect(find.text(ar.errorGeneric), findsNothing);
      expect(find.bySemanticsLabel(ar.errorRetryLabel), findsOneWidget);
    });

    testWidgets('replacing errorGeneric alone still shows the new text', (
      tester,
    ) async {
      await pumpEmptyReplyWithStrings(
        tester,
        'length',
        ShikKitStrings.en.copyWith(errorGeneric: 'Custom general error'),
      );

      expect(find.text('Custom general error'), findsNothing);
      expect(find.text(strings.replyUnfinished), findsOneWidget);
      expect(retryControl(), findsOneWidget);
    });

    testWidgets('the app can replace both new messages', (tester) async {
      final custom = ShikKitStrings.en.copyWith(
        replyUnfinished: 'Custom unfinished',
        replyFiltered: 'Custom filtered',
      );

      await pumpEmptyReplyWithStrings(tester, 'length', custom);
      expect(find.text('Custom unfinished'), findsOneWidget);
      expect(find.text(strings.replyUnfinished), findsNothing);

      await pumpEmptyReplyWithStrings(tester, 'content_filter', custom);
      expect(find.text('Custom filtered'), findsOneWidget);
      expect(find.text(strings.replyFiltered), findsNothing);
    });

    testWidgets(
      'an empty reply after a succeeded action keeps the done message and '
      'Retry does not run the action again',
      (tester) async {
        final chat = await pumpChat(
          tester,
          fixture: ChatFixture(
            responses: [
              lookupCall,
              emptyReplyTurn('length'),
              const ScriptedStreamResponse(
                chunks: ['Recovered'],
                response: ModelResponse(
                  content: 'Recovered',
                  finishReason: 'stop',
                ),
              ),
            ],
          ),
        );
        addTearDown(chat.controller!.dispose);
        await typeAndSend(tester, 'Look it up');
        await untilPhase(chat.controller!, ChatPhase.error);
        await tester.pump();

        final notice = strings.actionDoneNoReply('Lookup status');
        expect(
          find.descendant(
            of: find.byType(StatusBanner),
            matching: find.text(notice),
          ),
          findsOneWidget,
        );
        expect(find.text(strings.replyUnfinished), findsNothing);
        expect(find.text(strings.errorGeneric), findsNothing);
        expect(retryControl(), findsOneWidget);

        await tester.tap(retryControl());
        await tester.pump();
        await untilPhase(chat.controller!, ChatPhase.idle);
        await tester.pump();

        expect(chat.controller!.entries.whereType<ActionEntry>(), hasLength(1));
        expect(chat.provider.requests, hasLength(3));
        expect(find.text('Recovered'), findsOneWidget);
      },
    );

    testWidgets('the new messages carry no status-prefix semantics label', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpEmptyReply(tester, 'length');

      expect(find.bySemanticsLabel(strings.replyUnfinished), findsOneWidget);
      expect(
        find.bySemanticsLabel(
          strings.semanticsStatusChanged(strings.replyUnfinished),
        ),
        findsNothing,
      );
      handle.dispose();
    });
  });
}

Future<void> typeAndSend(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
  await tester.tap(find.bySemanticsLabel(ShikKitStrings.en.sendLabel));
  await tester.pump();
}

Future<void> typeAndSendArabic(WidgetTester tester) async {
  await tester.enterText(find.byType(TextField), 'مرحبا');
  await tester.pump();
  await tester.tap(find.bySemanticsLabel(ShikKitStrings.ar.sendLabel));
  await tester.pump();
}

Future<void> untilPhase(AgentChatController controller, ChatPhase phase) async {
  for (var i = 0; i < 40 && controller.phase != phase; i++) {
    await (WidgetsBinding.instance as TestWidgetsFlutterBinding).pump(
      Duration.zero,
    );
  }
  expect(controller.phase, phase);
}

/// Material delegate that answers every locale with the default (English)
/// copy, so the Arabic test tree keeps its Material widgets while the chat's
/// own strings come from the built-in Arabic table.
class _PermissiveMaterialDelegate
    extends LocalizationsDelegate<MaterialLocalizations> {
  const _PermissiveMaterialDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<MaterialLocalizations> load(Locale locale) {
    return SynchronousFuture<MaterialLocalizations>(
      DefaultMaterialLocalizations(),
    );
  }

  @override
  bool shouldReload(_PermissiveMaterialDelegate oldDelegate) => false;
}

/// Cupertino twin of [_PermissiveMaterialDelegate].
class _PermissiveCupertinoDelegate
    extends LocalizationsDelegate<CupertinoLocalizations> {
  const _PermissiveCupertinoDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<CupertinoLocalizations> load(Locale locale) {
    return SynchronousFuture<CupertinoLocalizations>(
      DefaultCupertinoLocalizations(),
    );
  }

  @override
  bool shouldReload(_PermissiveCupertinoDelegate oldDelegate) => false;
}
