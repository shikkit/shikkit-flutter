import 'dart:convert';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_core/src/cost/history_compactor.dart';
import 'package:test/test.dart';

import 'support/scripted_provider.dart';
import 'support/summary_failing_provider.dart';

/// A result cleared under the default policy: the placeholder and, since
/// the action succeeded, its outcome.
const _cleared = '${HistoryCompactor.placeholder} Outcome: succeeded.';

/// The default history policy: with no history settings, earlier
/// conversation stays bounded and stale results stop being resent.
///
/// The provider of a long chat is wrapped in [SummaryFailingProvider]: the
/// default policy asks for a summary of older turns once the history is at
/// 75% of the bound, and that call must not take a scripted reply. A summary
/// that fails leaves the chat on the shorten and drop rules, which these
/// tests bound.
void main() {
  test(
    '50 turns of ceiling-size results stay within the default bound',
    () async {
      final scripted = ScriptedProvider(_turnScript(51));
      final provider = SummaryFailingProvider(scripted);
      var resultIndex = 0;
      final conversation = _conversation(
        provider,
        handler: (args, ctx) => _resultText(resultIndex++),
      );

      for (var i = 0; i < 50; i++) {
        await conversation.send('u$i');
      }
      await conversation.send('final');

      // Summaries were asked for, and none was written.
      expect(provider.summaryRequests, isNotEmpty);
      final request = scripted.requests[100];
      expect(request.history.last.content, 'final');
      final earlierChars = _chars(request.history) - 'final'.length;
      expect(earlierChars ~/ 4, lessThanOrEqualTo(6000));
      // Results are cleared oldest first over the limit: the most recent
      // results that fit stay unshortened.
      expect(_toolTexts(request).where((text) => text != _cleared), [
        _shapedResult(48),
        _shapedResult(49),
      ]);
    },
  );

  test('300 turns keep the same bound', () async {
    final scripted = ScriptedProvider(_turnScript(301));
    final provider = SummaryFailingProvider(scripted);
    var resultIndex = 0;
    final conversation = _conversation(
      provider,
      handler: (args, ctx) => _resultText(resultIndex++),
    );

    for (var i = 0; i < 300; i++) {
      await conversation.send('u$i');
    }
    await conversation.send('final');

    expect(provider.summaryRequests, isNotEmpty);
    final request = scripted.requests[600];
    final earlierChars = _chars(request.history) - 'final'.length;
    expect(earlierChars ~/ 4, lessThanOrEqualTo(6000));
    expect(_toolTexts(request).where((text) => text != _cleared), [
      _shapedResult(299),
    ]);
  });

  test('CostControls() without history uses the same default', () async {
    Future<ModelRequest> run(CostControls? controls) async {
      final provider = ScriptedProvider(_turnScript(9));
      var resultIndex = 0;
      final conversation = _conversation(
        provider,
        costControls: controls,
        handler: (args, ctx) => _resultText(resultIndex++),
      );
      for (var i = 0; i < 8; i++) {
        await conversation.send('u$i');
      }
      await conversation.send('final');
      return provider.requests[16];
    }

    final bare = await run(null);
    final empty = await run(const CostControls());

    expect(_snapshot(empty), _snapshot(bare));
    final earlierChars = _chars(bare.history) - 'final'.length;
    expect(earlierChars ~/ 4, lessThanOrEqualTo(6000));
  });

  test('HistoryPolicy.unlimited sends the full history', () async {
    final provider = ScriptedProvider(_turnScript(51));
    var resultIndex = 0;
    final conversation = _conversation(
      provider,
      costControls: const CostControls(history: HistoryPolicy.unlimited),
      handler: (args, ctx) => _resultText(resultIndex++),
    );

    for (var i = 0; i < 50; i++) {
      await conversation.send('u$i');
    }
    await conversation.send('final');

    final request = provider.requests[100];
    final toolTexts = _toolTexts(request);
    expect(toolTexts, hasLength(50));
    expect(toolTexts.first, _shapedResult(0));
    // No result is cleared, with or without an outcome.
    expect(
      toolTexts.any((text) => text.startsWith(HistoryCompactor.placeholder)),
      isFalse,
    );
    expect(_chars(request.history) ~/ 4, greaterThan(45000));
  });

  test("a developer's own shorten policy never drops whole turns", () async {
    final provider = ScriptedProvider(_plainScript(7));
    final conversation = _conversation(
      provider,
      costControls: const CostControls(
        history: HistoryPolicy(
          maxTokens: 150,
          staleResultAfterTurns: 1,
          olderTurns: OlderTurns.shorten,
          shortenToChars: 200,
          keepRecentTurns: 1,
        ),
      ),
    );

    for (var i = 0; i < 7; i++) {
      await conversation.send('U$i${'p' * 596}');
    }

    final request = provider.requests.last;
    for (var i = 0; i < 7; i++) {
      expect(
        request.history
            .where((message) => message.content?.startsWith('U$i') ?? false)
            .length,
        1,
        reason: 'turn $i user message',
      );
    }
  });

  test(
    'the current and last completed turn are sent in full over the bound',
    () async {
      final provider = ScriptedProvider(_turnScript(2));
      final diagnostics = <CostDiagnostic>[];
      final big = 'B' * 30000;
      final conversation = _conversation(
        provider,
        costControls: CostControls(onDiagnostic: diagnostics.add),
        handler: (args, ctx) => _resultText(0),
      );

      await conversation.send(big);
      await conversation.send(big);

      final request = provider.requests[2];
      expect(
        request.history.where((message) => message.content == big),
        hasLength(2),
      );
      expect(_toolTexts(request), [_shapedResult(0)]);
      expect(diagnostics.whereType<HistoryLimitUnmet>(), isNotEmpty);
    },
  );

  test(
    'a shortened turn that ended in a tool call leaves no empty assistant',
    () async {
      final provider = ScriptedProvider([
        for (var i = 0; i < 3; i++) _callResponse(i),
        const ModelResponse(content: 'done'),
      ]);
      var resultIndex = 0;
      final conversation = _conversation(
        provider,
        limits: const AgentLimits(maxSteps: 1),
        handler: (args, ctx) => _resultText(resultIndex++),
      );

      for (var i = 0; i < 3; i++) {
        await conversation.send('U$i${'p' * 396}');
      }
      await conversation.send('next');

      final request = provider.requests[3];
      for (final message in request.history) {
        if (message.role != MessageRole.assistant) continue;
        final hasText = (message.content ?? '').isNotEmpty;
        final hasCalls = (message.toolCalls ?? const []).isNotEmpty;
        expect(hasText || hasCalls, isTrue, reason: '$message');
      }
      // The oldest turn was shortened: only its cut user message remains.
      expect(
        request.history
            .where((message) => message.content?.startsWith('U0') ?? false)
            .length,
        1,
      );
    },
  );

  test('continueTurn after screen-started actions keeps the bound', () async {
    final provider = ScriptedProvider(const [ModelResponse(content: 'done')]);
    var resultIndex = 0;
    final conversation = _conversation(
      provider,
      handler: (args, ctx) => _resultText(resultIndex++),
    );

    for (var i = 0; i < 20; i++) {
      await conversation.runActionStream('lookup_record', const {}).toList();
    }
    await conversation.continueTurn().toList();

    final request = provider.requests.single;
    // The current turn is the last action: its call and result.
    final currentChars = _shapedResult(19).length + '{}'.length;
    final earlierChars = _chars(request.history) - currentChars;
    expect(earlierChars ~/ 4, lessThanOrEqualTo(6000));
    expect(_toolTexts(request).where((text) => text != _cleared), [
      _shapedResult(18),
      _shapedResult(19),
    ]);
  });

  test('a runActionStream run counts as a turn of its own', () async {
    final provider = ScriptedProvider(_turnScript(3));
    var calls = 0;
    final quickReplyResult = 'QR${'q' * 7900}';
    final conversation = _conversation(
      provider,
      handler: (args, ctx) => ++calls == 3 ? quickReplyResult : _resultText(0),
    );

    await conversation.send('u0');
    await conversation.send('u1');
    final run = await conversation
        .runActionStream('lookup_record', const {})
        .toList();
    expect(run.last, isA<TurnFinished>());
    await conversation.send('after');

    final request = provider.requests[4];
    expect(_toolTexts(request), [
      _shapedResult(0),
      _shapedResult(0),
      jsonEncode(quickReplyResult),
    ]);
  });

  test(
    'results stay unshortened through ten turns under the summary threshold',
    () async {
      final provider = ScriptedProvider([
        const ModelResponse(
          toolCalls: [
            ToolCall(id: 'call_0', name: 'lookup_record', argumentsJson: '{}'),
            ToolCall(id: 'call_1', name: 'lookup_record', argumentsJson: '{}'),
            ToolCall(id: 'call_2', name: 'lookup_record', argumentsJson: '{}'),
          ],
        ),
        const ModelResponse(content: 'a0'),
        for (var turn = 1; turn < 10; turn++) ModelResponse(content: 'a$turn'),
      ]);
      var resultIndex = 0;
      const resultChars = 5000;
      final conversation = _conversation(
        provider,
        handler: (args, ctx) => _resultText(resultIndex++, chars: resultChars),
      );

      await conversation.send('u0');
      for (var i = 1; i < 10; i++) {
        await conversation.send('u$i');
      }

      final request = provider.requests.last;
      expect(_chars(request.history) ~/ 4, lessThan(4500));
      expect(_toolTexts(request), [
        jsonEncode(_resultText(0, chars: resultChars)),
        jsonEncode(_resultText(1, chars: resultChars)),
        jsonEncode(_resultText(2, chars: resultChars)),
      ]);
      // No summary call was started.
      expect(provider.requests, hasLength(11));
    },
  );

  test('over the limit the oldest results are cleared first', () async {
    final scripted = ScriptedProvider(_turnScript(5));
    final provider = SummaryFailingProvider(scripted);
    var resultIndex = 0;
    final conversation = _conversation(
      provider,
      handler: (args, ctx) => _resultText(resultIndex++),
    );

    for (var i = 0; i < 5; i++) {
      await conversation.send('u$i');
    }

    final request = scripted.requests[9];
    expect(_toolTexts(request), [
      _cleared,
      _cleared,
      _shapedResult(2),
      _shapedResult(3),
      _shapedResult(4),
    ]);
  });

  test(
    'a developer policy with staleResultAfterTurns still clears by age',
    () async {
      final scripted = ScriptedProvider(_turnScript(5));
      var resultIndex = 0;
      final conversation = _conversation(
        scripted,
        costControls: const CostControls(
          history: HistoryPolicy(staleResultAfterTurns: 2),
        ),
        handler: (args, ctx) => _resultText(resultIndex++),
      );

      for (var i = 0; i < 5; i++) {
        await conversation.send('u$i');
      }

      final request = scripted.requests[9];
      expect(_toolTexts(request), [
        _cleared,
        _cleared,
        _cleared,
        _shapedResult(3),
        _shapedResult(4),
      ]);
    },
  );
}

List<ModelResponse> _turnScript(int turns) {
  return [
    for (var i = 0; i < turns; i++) ...[
      _callResponse(i),
      ModelResponse(content: 'a$i'),
    ],
  ];
}

List<ModelResponse> _plainScript(int turns) {
  return [for (var i = 0; i < turns; i++) ModelResponse(content: 'a$i')];
}

ModelResponse _callResponse(int i) {
  return ModelResponse(
    toolCalls: [
      ToolCall(id: 'call_$i', name: 'lookup_record', argumentsJson: '{}'),
    ],
  );
}

/// Result whose JSON encoding stays just under the 8000-character ceiling.
String _resultText(int turn, {int chars = 7900}) {
  final marker = 'R${turn.toString().padLeft(4, '0')}-';
  return '$marker${'x' * (chars - marker.length)}';
}

/// The tool-message content the loop stores for [_resultText].
String _shapedResult(int turn) => jsonEncode(_resultText(turn));

AgentConversation _conversation(
  AgentProvider provider, {
  CostControls? costControls,
  AgentLimits limits = const AgentLimits(),
  Object? Function(Map<String, Object?> args, Object ctx)? handler,
}) {
  return AgentConversation(
    provider: provider,
    tools: AgentToolRegistry()
      ..add(
        AgentTool(
          name: 'lookup_record',
          description: 'Look up a record',
          params: const [],
          handler: (args, ctx) => handler?.call(args, ctx) ?? 'ok',
        ),
      ),
    isAuthenticated: () => true,
    limits: limits,
    costControls: costControls,
  );
}

List<String> _toolTexts(ModelRequest request) {
  return [
    for (final message in request.history)
      if (message.role == MessageRole.tool) message.content!,
  ];
}

int _chars(Iterable<Message> messages) {
  var chars = 0;
  for (final message in messages) {
    chars += message.content?.length ?? 0;
    final calls = message.toolCalls;
    if (calls != null) {
      for (final call in calls) {
        chars += call.argumentsJson.length;
      }
    }
  }
  return chars;
}

String _snapshot(ModelRequest request) {
  String line(Message message) {
    final calls = message.toolCalls
        ?.map((call) => '${call.id}:${call.argumentsJson}')
        .join('|');
    return '${message.role.name}|${message.content}|${message.toolCallId}|$calls';
  }

  return [for (final message in request.history) line(message)].join('\n');
}
