import 'dart:async';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'support/proxy_fixtures.dart';

/// CR-0023 (US5): a model request refused as too large (HTTP 413) is retried
/// exactly once with a shorter, request-only view of the history. The stored
/// history never changes, the refused call leaves no usage or call record,
/// and a second refusal ends the turn with the provider error.
void main() {
  ProviderFailure refusal() {
    return const ProviderFailure(
      ProviderFailureKind.unavailable,
      statusCode: 413,
    );
  }

  ModelResponse okRead(String text) {
    return ModelResponse(
      content: text,
      finishReason: 'stop',
      usage: const ModelUsage(promptTokens: 11, completionTokens: 4),
    );
  }

  ModelResponse toolCallRead(String id) {
    return ModelResponse(
      toolCalls: [ToolCall(id: id, name: 'get_status', argumentsJson: '{}')],
      finishReason: 'tool_calls',
    );
  }

  /// Completed turns whose user messages put earlier conversation between
  /// the tight retry bound (3000 estimated tokens) and the standard bound
  /// (6000), so the normal policy sends everything and only the tight retry
  /// view shrinks.
  List<String> bigTurns() => [
    for (var i = 0; i < 6; i++) 'Question $i ${'q' * 2300}',
  ];

  AgentConversation conversation(
    AgentProvider provider, {
    CostControls? costControls,
    int Function()? handlerRuns,
  }) {
    return AgentConversation(
      provider: provider,
      tools: AgentToolRegistry()
        ..add(
          AgentTool(
            name: 'get_status',
            description: 'Look up a status',
            params: const [],
            handler: (args, _) {
              handlerRuns?.call();
              return {'status': 'ready'};
            },
          ),
        ),
      isAuthenticated: () => true,
      costControls: costControls,
    );
  }

  int chars(Iterable<Message> messages) {
    var total = 0;
    for (final message in messages) {
      total += message.content?.length ?? 0;
      final calls = message.toolCalls;
      if (calls != null) {
        for (final call in calls) {
          total += call.argumentsJson.length;
        }
      }
    }
    return total;
  }

  Future<void> until(bool Function() condition) async {
    for (var i = 0; i < 300 && !condition(); i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  test('413 then success retries once with a smaller request (send)', () async {
    final provider = _RefusingProvider([
      for (final _ in bigTurns()) _Read.ok(okRead('earlier')),
      _Read.refused(refusal()),
      _Read.ok(okRead('recovered')),
    ]);
    final diagnostics = <CostDiagnostic>[];
    final conversation_ = conversation(
      provider,
      costControls: CostControls(onDiagnostic: diagnostics.add),
    );

    for (final text in bigTurns()) {
      await conversation_.send(text);
    }
    final turn = await conversation_.send('measured');

    expect(turn.stopReason, TurnStopReason.completed);
    expect(turn.finalText, 'recovered');
    expect(provider.requests, hasLength(8));
    expect(
      chars(provider.requests[6].history),
      greaterThan(chars(provider.requests[7].history)),
      reason: 'the retry sends a shorter history',
    );
    // The refused call left no usage and no call record.
    expect(turn.steps, 0);
    expect(turn.calls, hasLength(1));
    expect(turn.calls.single.step, 0);
    expect(turn.usage.inputTokens, 11);
    // Exactly one notice, sized by the refused history and the tight limit.
    final notices = diagnostics.whereType<HistoryLimitUnmet>().toList();
    expect(notices, hasLength(1));
    expect(
      notices.single.estimatedTokens,
      chars(provider.requests[6].history) ~/ 4,
    );
    expect(notices.single.limit, 3000);
  });

  test(
    '413 then success retries once with a smaller request (sendStream)',
    () async {
      final provider = _RefusingProvider([
        for (final _ in bigTurns()) _Read.ok(okRead('earlier')),
        _Read.refused(refusal()),
        _Read.ok(okRead('recovered')),
      ]);
      final diagnostics = <CostDiagnostic>[];
      final conversation_ = conversation(
        provider,
        costControls: CostControls(onDiagnostic: diagnostics.add),
      );

      for (final text in bigTurns()) {
        await conversation_.send(text);
      }
      final events = await conversation_.sendStream('measured').toList();
      final turn = events.whereType<TurnFinished>().single.result;

      expect(turn.stopReason, TurnStopReason.completed);
      expect(turn.finalText, 'recovered');
      expect(provider.requests, hasLength(8));
      expect(
        chars(provider.requests[6].history),
        greaterThan(chars(provider.requests[7].history)),
      );
      expect(turn.steps, 0);
      expect(turn.calls, hasLength(1));
      expect(turn.usage.inputTokens, 11);
      expect(diagnostics.whereType<HistoryLimitUnmet>(), hasLength(1));
    },
  );

  test(
    '413 then success works after continueTurn, action not re-run',
    () async {
      final provider = _RefusingProvider([
        for (final _ in bigTurns()) _Read.ok(okRead('earlier')),
        _Read.refused(refusal()),
        _Read.ok(okRead('recovered')),
      ]);
      var handlerRuns = 0;
      final diagnostics = <CostDiagnostic>[];
      final conversation_ = conversation(
        provider,
        costControls: CostControls(onDiagnostic: diagnostics.add),
        handlerRuns: () => handlerRuns++,
      );

      for (final text in bigTurns()) {
        await conversation_.send(text);
      }
      final run = await conversation_
          .runActionStream('get_status', const {})
          .toList();
      expect(
        run.whereType<TurnFinished>().single.result.stopReason,
        TurnStopReason.completed,
      );
      final events = await conversation_.continueTurn().toList();
      final turn = events.whereType<TurnFinished>().single.result;

      expect(turn.stopReason, TurnStopReason.completed);
      expect(handlerRuns, 1, reason: 'the quick-reply handler never re-ran');
      expect(provider.requests, hasLength(8));
      // The retry still sends the current turn's quick-reply result.
      final retryHistory = provider.requests[7].history;
      expect(
        retryHistory.any(
          (message) =>
              message.role == MessageRole.tool && message.content != null
              ? message.content!.contains('ready')
              : false,
        ),
        isTrue,
        reason: 'the current action result survives the tight view',
      );
      expect(
        chars(provider.requests[6].history),
        greaterThan(chars(retryHistory)),
      );
      expect(diagnostics.whereType<HistoryLimitUnmet>(), hasLength(1));
    },
  );

  test(
    '413 after a model-called action keeps the result, one handler run',
    () async {
      final provider = _RefusingProvider([
        for (final _ in bigTurns()) _Read.ok(okRead('earlier')),
        _Read.ok(toolCallRead('call_1')),
        _Read.refused(refusal()),
        _Read.ok(okRead('recovered')),
      ]);
      var handlerRuns = 0;
      final diagnostics = <CostDiagnostic>[];
      final conversation_ = conversation(
        provider,
        costControls: CostControls(onDiagnostic: diagnostics.add),
        handlerRuns: () => handlerRuns++,
      );

      for (final text in bigTurns()) {
        await conversation_.send(text);
      }
      final turn = await conversation_.send('Check it');

      expect(turn.stopReason, TurnStopReason.completed);
      expect(handlerRuns, 1);
      expect(turn.steps, 1, reason: 'the retry is not an extra step');
      expect(provider.requests, hasLength(9));
      expect(
        provider.requests[8].history.any(
          (message) =>
              message.role == MessageRole.tool &&
              (message.content ?? '').contains('ready'),
        ),
        isTrue,
        reason: 'the current turn result is still sent on the retry',
      );
      expect(
        chars(provider.requests[7].history),
        greaterThan(chars(provider.requests[8].history)),
      );
      expect(diagnostics.whereType<HistoryLimitUnmet>(), hasLength(1));
    },
  );

  test('a second 413 ends the turn with the provider error', () async {
    final provider = _RefusingProvider([
      for (final _ in bigTurns()) _Read.ok(okRead('earlier')),
      _Read.refused(refusal()),
      _Read.refused(refusal()),
    ]);
    final diagnostics = <CostDiagnostic>[];
    final conversation_ = conversation(
      provider,
      costControls: CostControls(onDiagnostic: diagnostics.add),
    );

    for (final text in bigTurns()) {
      await conversation_.send(text);
    }
    final turn = await conversation_.send('measured');

    expect(turn.stopReason, TurnStopReason.providerError);
    expect(turn.failure?.statusCode, 413);
    expect(provider.requests, hasLength(8), reason: 'exactly one retry');
    expect(turn.calls, isEmpty);
    expect(turn.usage.inputTokens, 0);
    expect(diagnostics.whereType<HistoryLimitUnmet>(), hasLength(1));
  });

  test('nothing to shorten sends no second request', () async {
    final provider = _RefusingProvider([_Read.refused(refusal())]);
    final diagnostics = <CostDiagnostic>[];
    final conversation_ = conversation(
      provider,
      costControls: CostControls(onDiagnostic: diagnostics.add),
    );

    final turn = await conversation_.send('only turn');

    expect(turn.stopReason, TurnStopReason.providerError);
    expect(provider.requests, hasLength(1));
    expect(diagnostics.whereType<HistoryLimitUnmet>(), isEmpty);
  });

  test('under unlimited the next turn sends the full history again', () async {
    final provider = _RefusingProvider([
      for (final _ in bigTurns()) _Read.ok(okRead('earlier')),
      _Read.refused(refusal()),
      _Read.ok(okRead('recovered')),
      _Read.ok(okRead('later')),
    ]);
    final conversation_ = conversation(
      provider,
      costControls: const CostControls(history: HistoryPolicy.unlimited),
    );

    for (final text in bigTurns()) {
      await conversation_.send(text);
    }
    final refused = await conversation_.send('measured');
    expect(refused.stopReason, TurnStopReason.completed);
    expect(
      chars(provider.requests[6].history),
      greaterThan(chars(provider.requests[7].history)),
      reason: 'the one retry is still shorter',
    );

    final after = await conversation_.send('next');
    expect(after.stopReason, TurnStopReason.completed);
    final full = provider.requests[8].history;
    for (final text in bigTurns()) {
      expect(
        full.any((message) => message.content == text),
        isTrue,
        reason: 'the stored history was never shortened',
      );
    }
    expect(full.any((message) => message.content == 'measured'), isTrue);
  });

  test('Stop between the refusal and the retry ends cancelled', () async {
    final provider = _RefusingProvider([
      for (final _ in bigTurns()) _Read.ok(okRead('earlier')),
      _Read.refused(refusal()),
      _Read.ok(okRead('never sent')),
    ]);
    final gate = Completer<void>();
    provider.holdReadIndex = 7;
    provider.holdGate = gate;
    final diagnostics = <CostDiagnostic>[];
    final conversation_ = conversation(
      provider,
      costControls: CostControls(onDiagnostic: diagnostics.add),
    );

    for (final text in bigTurns()) {
      await conversation_.send(text);
    }
    final token = TurnCancellation();
    final done = conversation_
        .sendStream('measured', cancellation: token)
        .toList();
    await until(() => provider.isHolding);
    // Stop while the retry read is still holding: the abort must win without
    // the gate ever being completed, so no retry request is sent.
    token.cancel();
    final events = await done;
    final turn = events.whereType<TurnFinished>().single.result;

    expect(turn.stopReason, TurnStopReason.cancelled);
    expect(provider.requests, hasLength(7), reason: 'the retry never went out');
  });

  test('a wire-level 413 from the provider triggers the retry', () async {
    final wireQueue = <http.Response>[
      for (var i = 0; i < 6; i++)
        okCompletion(text: 'a$i', promptTokens: 5, completionTokens: 1),
      proxyError(
        status: 413,
        code: 'request_too_large',
        message: 'The request is too large.',
      ),
      okCompletion(text: 'done', promptTokens: 7, completionTokens: 1),
    ];
    final client = RecordingClient.handler((_) async => wireQueue.removeAt(0));
    final provider = OpenAiCompatibleProvider(
      ProviderConfig.proxy(
        baseUrl: Uri.parse('https://relay.example.test/v1'),
        model: 'demo-model',
        tokenProvider: () async => 'token',
      ),
      client: client,
      warningSink: (_) {},
    );
    final conversation_ = conversation(provider);

    for (final text in bigTurns()) {
      await conversation_.send(text);
    }
    final turn = await conversation_.send('measured');

    expect(turn.stopReason, TurnStopReason.completed);
    expect(turn.finalText, 'done');
    expect(client.requests, hasLength(8));
    expect(
      client.requests[6].body.length,
      greaterThan(client.requests[7].body.length),
      reason: 'the retry request is smaller on the wire',
    );
  });
}

/// One scripted read: a response, or a failure thrown as a [ProviderException].
class _Read {
  const _Read.ok(this.response) : failure = null;
  const _Read.refused(this.failure) : response = null;

  final ModelResponse? response;
  final ProviderFailure? failure;
}

/// Provider scripting whole reads for both provider interfaces.
///
/// Requests are recorded in call order. A read whose index equals
/// [holdReadIndex] waits on [holdGate] before it records or sends anything,
/// racing the caller's abort, so a test can stop the conversation between a
/// refusal and its retry.
class _RefusingProvider implements AgentProvider, StreamingAgentProvider {
  _RefusingProvider(Iterable<_Read> reads) : _left = List<_Read>.of(reads);

  final List<_Read> _left;

  /// Requests in call order, from both [complete] and [completeStream].
  final List<ModelRequest> requests = [];

  /// When set, the read at this index (by [requests] length) holds first.
  int? holdReadIndex;

  /// The gate a held read waits on.
  Completer<void>? holdGate;

  /// True while a read is holding.
  bool get isHolding => _holding;

  var _holding = false;

  @override
  Future<ModelResponse> complete(ModelRequest request) async {
    if (await _hold(null)) return throw StateError('aborted before send');
    requests.add(request);
    return _serve();
  }

  @override
  Stream<ModelStreamEvent> completeStream(
    ModelRequest request, {
    Future<void>? abort,
  }) async* {
    if (await _hold(abort)) return;
    requests.add(request);
    final read = _take();
    final failure = read.failure;
    if (failure != null) {
      throw ProviderException('scripted refusal', failure: failure);
    }
    yield ModelCompleted(read.response!);
  }

  Future<ModelResponse> _serve() {
    final read = _take();
    final failure = read.failure;
    if (failure != null) {
      throw ProviderException('scripted refusal', failure: failure);
    }
    return Future<ModelResponse>.value(read.response!);
  }

  _Read _take() {
    if (_left.isEmpty) {
      throw StateError('Scripted read queue is empty.');
    }
    return _left.removeAt(0);
  }

  /// Waits on the hold gate when this read is the held one.
  ///
  /// Returns true when the caller's abort won, so no request is sent.
  Future<bool> _hold(Future<void>? abort) async {
    if (requests.length != holdReadIndex) return _abortAlreadyDone(abort);
    final gate = holdGate;
    if (gate == null) return _abortAlreadyDone(abort);
    _holding = true;
    try {
      if (abort == null) {
        await gate.future;
        return false;
      }
      final abortedNow = await Future.any<bool>([
        gate.future.then((_) => false),
        abort.then((_) => true, onError: (Object _, StackTrace _) => true),
      ]);
      return abortedNow;
    } finally {
      _holding = false;
    }
  }

  Future<bool> _abortAlreadyDone(Future<void>? abort) async {
    if (abort == null) return false;
    var done = false;
    unawaited(
      abort.then(
        (_) {
          done = true;
        },
        onError: (Object _, StackTrace _) {
          done = true;
        },
      ),
    );
    await Future<void>.value();
    return done;
  }
}
