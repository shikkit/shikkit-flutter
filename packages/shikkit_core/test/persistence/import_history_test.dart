import 'dart:async';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

import '../support/activity_relay.dart';
import '../support/scripted_streaming_provider.dart';

/// User story 3 (CR-0025): `importHistory` replaces the model history with a
/// restored one, validating it first, dropping unanswered calls, rebuilding
/// turns, moving the quick-reply counter and applying the history policy,
/// without touching usage totals or the budget guard.
void main() {
  ToolCall call(String id) {
    return ToolCall(id: id, name: 'get_status', argumentsJson: '{"id":"a"}');
  }

  ToolCall quickReplyCall(String id) {
    return ToolCall(
      id: id,
      name: 'submit_request',
      argumentsJson: '{"id":"a","note":"n"}',
    );
  }

  final restoredFrom = DateTime.utc(2026, 12, 20, 10);

  Message user(String text) => Message(role: MessageRole.user, content: text);

  Message assistant(String? text, {List<ToolCall>? calls}) {
    return Message(
      role: MessageRole.assistant,
      content: text,
      toolCalls: calls,
    );
  }

  Message toolMessage(String callId, String content) {
    return Message(
      role: MessageRole.tool,
      toolCallId: callId,
      content: content,
    );
  }

  ScriptedStreamingProvider oneReplyProvider(String text) {
    return ScriptedStreamingProvider([
      ScriptedStreamResponse(
        response: ModelResponse(content: text, finishReason: 'stop'),
      ),
    ]);
  }

  test('import replaces the history', () async {
    final provider = ScriptedStreamingProvider([
      const ScriptedStreamResponse(
        response: ModelResponse(content: 'old', finishReason: 'stop'),
      ),
      const ScriptedStreamResponse(
        response: ModelResponse(content: 'new', finishReason: 'stop'),
      ),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry(),
      isAuthenticated: () => true,
    );
    await conversation.sendStream('old').toList();
    expect(conversation.exportHistory().map((message) => message.content), [
      'old',
      'old',
    ]);
    conversation.importHistory([
      user('a1'),
      assistant('r1'),
      user('a2'),
    ], from: restoredFrom);
    expect(conversation.exportHistory().map((message) => message.content), [
      'a1',
      'r1',
      'a2',
    ]);

    await conversation.sendStream('next').toList();
    final history = provider.requests.last.history;
    expect(history.map((message) => message.content), [
      'a1',
      'r1',
      'a2',
      'next',
    ]);
  });

  test('rejects broken histories with FormatException, changing nothing', () {
    final broken = <String, List<Message>>{
      'a system role': [
        user('q'),
        const Message(role: MessageRole.system, content: 'rules'),
      ],
      'an orphan result': [
        assistant(null, calls: [call('call_1')]),
        toolMessage('call_9', 'late'),
      ],
      'a second result for one call': [
        assistant(null, calls: [call('call_1')]),
        toolMessage('call_1', 'one'),
        toolMessage('call_1', 'two'),
      ],
      'a tool message without a call id': [
        assistant(null, calls: [call('call_1')]),
        const Message(role: MessageRole.tool, content: 'loose'),
      ],
      'tool calls on a non-assistant message': [
        user('q'),
        Message(role: MessageRole.user, content: 'q2', toolCalls: [call('x')]),
      ],
    };
    broken.forEach((what, messages) {
      final provider = oneReplyProvider('seeded');
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry(),
        isAuthenticated: () => true,
      );
      conversation.importHistory([
        user('seed'),
        assistant('kept'),
      ], from: restoredFrom);
      expect(
        () => conversation.importHistory(messages, from: restoredFrom),
        throwsFormatException,
        reason: what,
      );
      expect(
        conversation.exportHistory().map((message) => message.content),
        ['seed', 'kept'],
        reason: '$what left the history unchanged',
      );
    });
  });

  test('drops unanswered calls, then an assistant message left empty', () {
    final provider = oneReplyProvider('unused');
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry(),
      isAuthenticated: () => true,
    );
    conversation.importHistory([
      user('q'),
      assistant(null, calls: [call('call_1'), call('call_2')]),
      toolMessage('call_1', 'ok'),
      assistant(null, calls: [call('gone')]),
      user('again'),
    ], from: restoredFrom);
    final exported = conversation.exportHistory();
    expect(exported.map((message) => message.role), [
      MessageRole.user,
      MessageRole.assistant,
      MessageRole.tool,
      MessageRole.user,
    ]);
    expect(exported[1].toolCalls?.map((c) => c.id), ['call_1']);
    expect(
      exported.any(
        (message) => message.toolCalls?.any((c) => c.id == 'gone') ?? false,
      ),
      isFalse,
    );
  });

  test('refuses while a streamed run is in progress', () async {
    final gate = Completer<void>();
    final provider = ScriptedStreamingProvider([
      ScriptedStreamResponse(
        chunks: const ['Hi'],
        gates: [gate],
        response: const ModelResponse(content: 'Hi', finishReason: 'stop'),
      ),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry(),
      isAuthenticated: () => true,
    );
    final subscription = conversation.sendStream('Hi').listen((_) {});
    await Future<void>.delayed(Duration.zero);

    expect(
      () => conversation.importHistory([
        user('a1'),
        assistant('r1'),
      ], from: restoredFrom),
      throwsStateError,
    );
    expect(conversation.exportHistory(), isNotEmpty);

    gate.complete();
    await subscription.asFuture<void>();
    conversation.importHistory([
      user('a1'),
      assistant('r1'),
    ], from: restoredFrom);
    expect(conversation.exportHistory().map((message) => message.content), [
      'a1',
      'r1',
    ]);
  });

  test(
    'rebuilds turns at user, quick-reply and plain-assistant boundaries',
    () async {
      final provider = oneReplyProvider('ok');
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry(),
        isAuthenticated: () => true,
        costControls: const CostControls(history: HistoryPolicy(maxTurns: 1)),
      );
      conversation.importHistory([
        user('u1'),
        assistant(null, calls: [call('call_1')]),
        toolMessage('call_1', 'ok'),
        assistant('a1'),
        user('u2'),
        assistant(null, calls: [quickReplyCall('quickreply-3')]),
        toolMessage('quickreply-3', 'done'),
      ], from: restoredFrom);
      await conversation.sendStream('next').toList();

      // One completed turn kept: the quick-reply run, not the user turns before
      // it, then the new message as the current turn.
      final history = provider.requests.last.history;
      expect(history, hasLength(3));
      expect(history[0].role, MessageRole.assistant);
      expect(history[0].toolCalls?.single.id, 'quickreply-3');
      expect(history[1].toolCallId, 'quickreply-3');
      expect(history[2].content, 'next');
    },
  );

  test('moves the quick-reply counter past the highest imported id', () async {
    final provider = ScriptedStreamingProvider(const []);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry()
        ..add(
          AgentTool(
            name: 'ping',
            description: 'Ping',
            params: const [],
            handler: (args, _) => 'pong',
          ),
        ),
      isAuthenticated: () => true,
    );
    conversation.importHistory([
      user('q'),
      assistant(null, calls: [quickReplyCall('quickreply-7')]),
      toolMessage('quickreply-7', 'done'),
    ], from: restoredFrom);

    final events = await conversation.runActionStream('ping', {}).toList();
    final finished = events.whereType<ActionFinished>().single;
    expect(finished.outcome.toolCallId, 'quickreply-8');
  });

  test('applies the history policy at once', () {
    final provider = oneReplyProvider('unused');
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry(),
      isAuthenticated: () => true,
    );
    final messages = <Message>[];
    for (var i = 0; i < 12; i++) {
      messages.add(user('turn $i ${'x' * 1500}'));
      messages.add(assistant('answer $i ${'y' * 1500}'));
    }
    conversation.importHistory(messages, from: restoredFrom);

    final exported = conversation.exportHistory();
    expect(exported.length, lessThanOrEqualTo(messages.length));
    var importedChars = 0;
    for (final message in messages) {
      importedChars += message.content?.length ?? 0;
    }
    var exportedChars = 0;
    for (final message in exported) {
      exportedChars += message.content?.length ?? 0;
    }
    expect(exportedChars, lessThan(importedChars));
    expect(exported.last.content, contains('answer 11'));
  });

  test('keeps usage totals across an import', () async {
    final reports = <UsageReport>[];
    final provider = ScriptedStreamingProvider([
      const ScriptedStreamResponse(
        response: ModelResponse(
          content: 'one',
          finishReason: 'stop',
          usage: ModelUsage(promptTokens: 20, completionTokens: 5),
        ),
      ),
      const ScriptedStreamResponse(
        response: ModelResponse(
          content: 'two',
          finishReason: 'stop',
          usage: ModelUsage(promptTokens: 10, completionTokens: 2),
        ),
      ),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry(),
      isAuthenticated: () => true,
      onUsage: (turn, conversationTotal) => reports.add(conversationTotal),
    );
    await conversation.sendStream('first').toList();
    expect(reports.last.inputTokens, 20);

    conversation.importHistory([
      user('a1'),
      assistant('r1'),
    ], from: restoredFrom);
    await conversation.sendStream('second').toList();
    expect(reports.last.inputTokens, 30);
  });

  test('leaves a spent budget guard blocking after an import', () async {
    const pricing = Pricing(
      inputPerMillionTokens: 3,
      outputPerMillionTokens: 15,
    );
    final guard = ConversationBudgetGuard(3, pricing);
    final provider = ScriptedStreamingProvider([
      const ScriptedStreamResponse(
        response: ModelResponse(
          content: 'one',
          finishReason: 'stop',
          usage: ModelUsage(promptTokens: 1000000, completionTokens: 0),
        ),
      ),
      const ScriptedStreamResponse(
        response: ModelResponse(content: 'two', finishReason: 'stop'),
      ),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry(),
      isAuthenticated: () => true,
      budget: guard,
    );
    final first = await conversation.send('first');
    expect(first.stopReason, TurnStopReason.completed);

    conversation.importHistory([
      user('a1'),
      assistant('r1'),
    ], from: restoredFrom);
    final second = await conversation.send('second');
    expect(second.stopReason, TurnStopReason.budgetExceeded);
  });

  // CR-0037 (US2): the import restores the conversation id of the saved chat
  // while activity reports are on, and ends the reports of the chat before.
  group('with a conversation id', () {
    final restored = [user('a1'), assistant('r1')];

    test('with reports on and a well-formed id, the id is restored', () async {
      final relay = ActivityRelay();
      final conversation = reportConversation(relay);

      conversation.importHistory(
        restored,
        from: restoredFrom,
        conversationId: 'Chat_restored-1',
      );

      expect(conversation.conversationId, 'Chat_restored-1');
      // A quick reply reports under the restored id, and the chat request
      // after it names the same conversation.
      await collectEvents(conversation.runActionStream('lookup', {'id': '7'}));
      await settleReports();
      await conversation.send('And the model?');
      expect(
        oneReport(relay).map((event) => event['conversation_id']).toSet(),
        {'Chat_restored-1'},
      );
      expect(
        headerOf(relay.chatRequests.single, 'x-shikkit-conversation-id'),
        'Chat_restored-1',
      );
    });

    test(
      'with a badly formed id, throws FormatException and changes nothing',
      () async {
        final relay = ActivityRelay();
        final conversation = reportConversation(relay);
        conversation.importHistory(
          [user('old'), assistant('reply')],
          from: restoredFrom,
          conversationId: 'Chat_old',
        );
        final idBefore = conversation.conversationId;

        for (final bad in ['', 'two words', 'x' * 65, 'a.b', 'line\nbreak']) {
          expect(
            () => conversation.importHistory(
              restored,
              from: restoredFrom,
              conversationId: bad,
            ),
            throwsFormatException,
            reason: '"$bad"',
          );
        }

        // The history is the one before, and so is the conversation. The reports
        // of that chat were not ended: its next run is still reported, under
        // the id it had.
        expect(conversation.exportHistory().map((m) => m.content), [
          'old',
          'reply',
        ]);
        expect(conversation.conversationId, idBefore);
        await collectEvents(
          conversation.runActionStream('lookup', {'id': '7'}),
        );
        await settleReports();
        expect(
          oneReport(relay).map((event) => event['conversation_id']).toSet(),
          {idBefore},
        );
      },
    );

    test('without an id gives a new one, and reports run under it', () async {
      final relay = ActivityRelay();
      final conversation = reportConversation(relay);
      final before = conversation.conversationId;

      conversation.importHistory(const [], from: restoredFrom);

      final after = conversation.conversationId;
      expect(after, isNot(before));
      expect(after, matches(RegExp(r'^[0-9a-f]{32}$')));
      await conversation.send('Hello');
      await settleReports();
      expect(
        oneReport(relay).map((event) => event['conversation_id']).toSet(),
        {after},
      );
      expect(
        headerOf(relay.chatRequests.single, 'x-shikkit-conversation-id'),
        after,
      );
    });

    test('with reports off the given id is not taken', () async {
      final relay = ActivityRelay();
      final conversation = reportConversation(relay, reports: null);
      final before = conversation.conversationId;

      conversation.importHistory(
        restored,
        from: restoredFrom,
        conversationId: 'Chat_restored-1',
      );

      // A new random id, as for any import; nothing is sent.
      expect(conversation.conversationId, isNot('Chat_restored-1'));
      expect(conversation.conversationId, isNot(before));
      expect(conversation.conversationId, matches(RegExp(r'^[0-9a-f]{32}$')));
      await conversation.send('Hello');
      expect(
        relay.chatRequests.single.headers.keys.map((k) => k.toLowerCase()),
        isNot(contains('x-shikkit-conversation-id')),
      );
      await settleReports();
      expect(relay.reportRequests, isEmpty);
    });
  });
}
