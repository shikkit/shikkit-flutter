import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

void main() {
  const detail = 'detail host=proxy.example.test token=sekret-token';
  final resetAt = DateTime.utc(2026, 10, 19);

  test('limitReached carries the failure and a plain reset time', () async {
    final result = await _send(
      ProviderException(
        'raw',
        failure: ProviderFailure(
          ProviderFailureKind.limitReached,
          resetAt: resetAt,
          statusCode: 429,
          detail: detail,
        ),
      ),
    );

    expect(result.stopReason, TurnStopReason.limitReached);
    expect(result.failure, isNotNull);
    expect(result.failure!.kind, ProviderFailureKind.limitReached);
    expect(result.failure!.resetAt, resetAt);
    expect(result.userMessage, isNotNull);
    expect(result.userMessage!.toLowerCase(), contains('limit'));
    expect(result.userMessage, contains('2026-10-19T00:00:00Z'));
    expect(result.userMessage, isNot(contains(detail)));
    expect(result.userMessage, isNot(contains('proxy.example.test')));
    expect(result.userMessage, isNot(contains('sekret-token')));
  });

  test('limitReached without resetAt still mentions the limit', () async {
    final result = await _send(
      ProviderException(
        'raw',
        failure: ProviderFailure(
          ProviderFailureKind.limitReached,
          detail: detail,
        ),
      ),
    );

    expect(result.stopReason, TurnStopReason.limitReached);
    expect(result.failure!.kind, ProviderFailureKind.limitReached);
    expect(result.userMessage!.toLowerCase(), contains('limit'));
    expect(result.userMessage, isNot(contains('2026-')));
    expect(result.userMessage, isNot(contains(detail)));
  });

  test('unauthenticated is returned with the failure set', () async {
    final result = await _send(
      ProviderException(
        'raw',
        statusCode: 401,
        failure: ProviderFailure(
          ProviderFailureKind.unauthenticated,
          statusCode: 401,
          detail: detail,
        ),
      ),
    );

    expect(result.stopReason, TurnStopReason.unauthenticated);
    expect(result.failure!.kind, ProviderFailureKind.unauthenticated);
    expect(result.userMessage!.toLowerCase(), contains('sign in'));
    expect(result.userMessage, isNot(contains(detail)));
    expect(result.userMessage, isNot(contains('sekret-token')));
  });

  test(
    'unavailable keeps the existing provider message and the failure',
    () async {
      final result = await _send(
        ProviderException(
          'timeout at 10.1.2.3 token=secret',
          failure: ProviderFailure(
            ProviderFailureKind.unavailable,
            detail: detail,
          ),
        ),
      );

      expect(result.stopReason, TurnStopReason.providerError);
      expect(result.failure!.kind, ProviderFailureKind.unavailable);
      expect(
        result.userMessage,
        'The assistant service is unavailable right now. Please try again later.',
      );
      expect(result.userMessage, isNot(contains(detail)));
      expect(result.userMessage, isNot(contains('secret')));
    },
  );

  test('a non-ProviderException stays providerError without a failure', () async {
    final result = await _send(StateError('boom token=secret'));

    expect(result.stopReason, TurnStopReason.providerError);
    expect(result.failure, isNull);
    expect(
      result.userMessage,
      'The assistant service is unavailable right now. Please try again later.',
    );
    expect(result.userMessage, isNot(contains('secret')));
  });

  test(
    'a failure after one tool call keeps steps and usage and does not record again',
    () async {
      var usageCalls = 0;
      final guard = _CountingGuard(
        ConversationBudgetGuard(
          100,
          const Pricing(inputPerMillionTokens: 3, outputPerMillionTokens: 15),
        ),
      );
      final provider = _ScriptedProvider([
        () async => const ModelResponse(
          toolCalls: [
            ToolCall(
              id: 'call_1',
              name: 'get_status',
              argumentsJson: '{"id":"abc"}',
            ),
          ],
          usage: ModelUsage(promptTokens: 20, completionTokens: 5),
        ),
        () async => throw ProviderException(
          'down',
          failure: ProviderFailure(
            ProviderFailureKind.unavailable,
            detail: detail,
          ),
        ),
      ]);
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry()
          ..add(
            AgentTool(
              name: 'get_status',
              description: 'Look up a status',
              params: [ParamSpec.string('id', 'Identifier')],
              handler: (args, _) async => args['id'],
            ),
          ),
        isAuthenticated: () => true,
        budget: guard,
        onUsage: (turn, total) => usageCalls++,
      );

      final result = await conversation.send('Look up abc');

      expect(result.stopReason, TurnStopReason.providerError);
      expect(result.steps, 1);
      expect(result.usage.inputTokens, 20);
      expect(result.usage.outputTokens, 5);
      expect(guard.records, 1);
      expect(usageCalls, 1);
    },
  );

  test('the same conversation completes after the provider recovers', () async {
    final provider = _ScriptedProvider([
      () async => throw ProviderException(
        'down',
        failure: const ProviderFailure(ProviderFailureKind.unavailable),
      ),
      () async => const ModelResponse(content: 'Recovered.'),
    ]);
    final conversation = AgentConversation(
      provider: provider,
      tools: AgentToolRegistry(),
      isAuthenticated: () => true,
    );

    final failed = await conversation.send('Hello');
    expect(failed.stopReason, TurnStopReason.providerError);

    final recovered = await conversation.send('Hello again');
    expect(recovered.stopReason, TurnStopReason.completed);
    expect(recovered.finalText, 'Recovered.');
    expect(recovered.failure, isNull);
  });
}

Future<TurnResult> _send(Object error) {
  final conversation = AgentConversation(
    provider: _ScriptedProvider([() async => throw error]),
    tools: AgentToolRegistry(),
    isAuthenticated: () => true,
  );
  return conversation.send('Hello');
}

class _ScriptedProvider implements AgentProvider {
  _ScriptedProvider(this._steps);

  final List<Future<ModelResponse> Function()> _steps;

  @override
  Future<ModelResponse> complete(ModelRequest request) {
    return _steps.removeAt(0)();
  }
}

class _CountingGuard implements BudgetGuard {
  _CountingGuard(this._inner);

  final BudgetGuard _inner;
  int records = 0;

  @override
  bool check(double projectedCostUsd) => _inner.check(projectedCostUsd);

  @override
  void record(UsageReport usage) {
    records += 1;
    _inner.record(usage);
  }

  @override
  double get spentUsd => _inner.spentUsd;
}
