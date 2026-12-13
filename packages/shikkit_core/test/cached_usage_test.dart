import 'dart:convert';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import 'support/scripted_provider.dart';

void main() {
  const base = 'https://example.test/v1';

  Future<ModelUsage?> parseUsage(Map<String, Object?>? usage) async {
    final provider = OpenAiCompatibleProvider(
      ProviderConfig(baseUrl: Uri.parse(base), model: 'demo-model'),
      client: MockClient((_) async {
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'finish_reason': 'stop',
                'message': {'content': 'ok'},
              },
            ],
            'usage': ?usage,
          }),
          200,
        );
      }),
    );
    final response = await provider.complete(const ModelRequest(maxTokens: 8));
    return response.usage;
  }

  test('reads cached_tokens from prompt_tokens_details', () async {
    final usage = await parseUsage({
      'prompt_tokens': 100,
      'completion_tokens': 5,
      'prompt_tokens_details': {'cached_tokens': 40},
      'prompt_cache_hit_tokens': 7,
    });

    expect(usage?.promptTokens, 100);
    expect(usage?.completionTokens, 5);
    expect(usage?.cachedPromptTokens, 40);
  });

  test('falls back to prompt_cache_hit_tokens', () async {
    final usage = await parseUsage({
      'prompt_tokens': 80,
      'completion_tokens': 3,
      'prompt_cache_hit_tokens': 12,
    });

    expect(usage?.cachedPromptTokens, 12);
  });

  test('falls back when prompt_tokens_details omits cached_tokens', () async {
    final usage = await parseUsage({
      'prompt_tokens': 80,
      'completion_tokens': 3,
      'prompt_tokens_details': {'audio_tokens': 0},
      'prompt_cache_hit_tokens': 9,
    });

    expect(usage?.cachedPromptTokens, 9);
  });

  test('absent cached fields are null, not zero', () async {
    final usage = await parseUsage({
      'prompt_tokens': 11,
      'completion_tokens': 4,
    });

    expect(usage, isNotNull);
    expect(usage!.cachedPromptTokens, isNull);
  });

  test('a reported zero stays zero', () async {
    final usage = await parseUsage({
      'prompt_tokens': 11,
      'completion_tokens': 4,
      'prompt_tokens_details': {'cached_tokens': 0},
    });

    expect(usage?.cachedPromptTokens, 0);
  });

  test('cached tokens greater than prompt_tokens are null', () async {
    final fromDetails = await parseUsage({
      'prompt_tokens': 100,
      'completion_tokens': 1,
      'prompt_tokens_details': {'cached_tokens': 101},
      'prompt_cache_hit_tokens': 4,
    });
    final fromFallback = await parseUsage({
      'prompt_tokens': 100,
      'completion_tokens': 1,
      'prompt_cache_hit_tokens': 250,
    });

    expect(fromDetails?.cachedPromptTokens, isNull);
    expect(fromFallback?.cachedPromptTokens, isNull);
  });

  test('cached tokens equal to prompt_tokens are kept', () async {
    final usage = await parseUsage({
      'prompt_tokens': 100,
      'completion_tokens': 1,
      'prompt_tokens_details': {'cached_tokens': 100},
    });

    expect(usage?.cachedPromptTokens, 100);
  });

  test('cost splits cached and uncached input', () {
    const pricing = Pricing(
      inputPerMillionTokens: 2,
      outputPerMillionTokens: 10,
      cachedInputPerMillionTokens: 0.5,
    );

    expect(
      pricing.costOf(
        inputTokens: 1000000,
        outputTokens: 1000000,
        cachedInputTokens: 250000,
      ),
      (1000000 - 250000) * 2 / 1000000 +
          250000 * 0.5 / 1000000 +
          1000000 * 10 / 1000000,
    );
  });

  test('with no cached price all input is priced at the input price', () {
    const pricing = Pricing(
      inputPerMillionTokens: 2,
      outputPerMillionTokens: 10,
    );

    expect(
      pricing.costOf(
        inputTokens: 1000000,
        outputTokens: 200000,
        cachedInputTokens: 400000,
      ),
      pricing.costOf(inputTokens: 1000000, outputTokens: 200000),
    );
  });

  test('a null cached count is priced entirely at the input price', () {
    const pricing = Pricing(
      inputPerMillionTokens: 3,
      outputPerMillionTokens: 15,
      cachedInputPerMillionTokens: 0.25,
    );

    expect(
      pricing.costOf(inputTokens: 800000, outputTokens: 100000),
      pricing.costOf(
        inputTokens: 800000,
        outputTokens: 100000,
        cachedInputTokens: 0,
      ),
    );
  });

  test('rejects a negative cached input price', () {
    expect(
      () => Pricing(
        inputPerMillionTokens: 1,
        outputPerMillionTokens: 1,
        cachedInputPerMillionTokens: -0.01,
      ),
      throwsA(isA<AssertionError>()),
    );
  });

  group('conversation cached aggregation', () {
    const pricing = Pricing(
      inputPerMillionTokens: 2,
      outputPerMillionTokens: 10,
      cachedInputPerMillionTokens: 0.5,
    );

    test(
      'sums cached tokens when every usage-reporting call reported them',
      () async {
        final reports = <(UsageReport, UsageReport)>[];
        final guard = ConversationBudgetGuard(100, pricing);
        final provider = ScriptedProvider([
          _toolResponse(
            'call_1',
            usage: _usage(prompt: 1000, completion: 10, cached: 400),
          ),
          _answer(
            'Noted.',
            usage: _usage(prompt: 1500, completion: 20, cached: 900),
          ),
          _answer(
            'Done.',
            usage: _usage(prompt: 800, completion: 5, cached: 100),
          ),
        ]);
        final conversation = _conversation(
          provider,
          pricing: pricing,
          guard: guard,
          onUsage: (turn, total) => reports.add((turn, total)),
        );

        final first = await conversation.send('Note this');
        final second = await conversation.send('And this');

        const expectedTurn = 400 + 900;
        const expectedTotal = expectedTurn + 100;
        expect(first.usage.cachedInputTokens, expectedTurn);
        expect(first.usage.source, UsageSource.provider);
        expect(first.calls.map((call) => call.cachedInputTokens), [400, 900]);
        expect(second.usage.cachedInputTokens, 100);
        expect(reports, hasLength(2));
        expect(reports[0].$1.cachedInputTokens, expectedTurn);
        expect(reports[0].$2.cachedInputTokens, expectedTurn);
        expect(reports[1].$1.cachedInputTokens, 100);
        expect(reports[1].$2.cachedInputTokens, expectedTotal);
        expect(
          first.usage.estimatedCostUsd,
          pricing.costOf(
                inputTokens: 1000,
                outputTokens: 10,
                cachedInputTokens: 400,
              ) +
              pricing.costOf(
                inputTokens: 1500,
                outputTokens: 20,
                cachedInputTokens: 900,
              ),
        );
        expect(
          guard.spentUsd,
          first.usage.estimatedCostUsd + second.usage.estimatedCostUsd,
        );

        final tracker = PrefixTracker();
        expect(
          first.calls[0].prefixReusedTokens,
          tracker.reusedTokens(provider.requests[0]),
        );
        expect(
          first.calls[1].prefixReusedTokens,
          tracker.reusedTokens(provider.requests[1]),
        );
        expect(
          second.calls.single.prefixReusedTokens,
          tracker.reusedTokens(provider.requests[2]),
        );
        expect(first.calls[0].prefixReusedTokens, 0);
        expect(first.calls[1].prefixReusedTokens, isPositive);
      },
    );

    test(
      'is null when one usage-reporting call omits a cached figure',
      () async {
        final reports = <(UsageReport, UsageReport)>[];
        final provider = ScriptedProvider([
          _toolResponse(
            'call_1',
            usage: _usage(prompt: 1000, completion: 10, cached: 400),
          ),
          _answer('Noted.', usage: _usage(prompt: 1500, completion: 20)),
        ]);
        final conversation = _conversation(
          provider,
          pricing: pricing,
          onUsage: (turn, total) => reports.add((turn, total)),
        );

        final result = await conversation.send('Note this');

        expect(result.usage.cachedInputTokens, isNull);
        expect(result.usage.source, UsageSource.provider);
        expect(result.calls.map((call) => call.cachedInputTokens), [
          400,
          isNull,
        ]);
        expect(reports.single.$1.cachedInputTokens, isNull);
        expect(reports.single.$2.cachedInputTokens, isNull);
        expect(result.usage.cachedInputTokens, isNot(0));
      },
    );

    test(
      'a call without usage neither adds nor nullifies the cached total',
      () async {
        final reports = <(UsageReport, UsageReport)>[];
        final provider = ScriptedProvider([
          _toolResponse(
            'call_1',
            usage: _usage(prompt: 1000, completion: 8, cached: 100),
          ),
          _toolResponse('call_2'),
          _answer(
            'Noted.',
            usage: _usage(prompt: 500, completion: 4, cached: 40),
          ),
          _answer('Still here.'),
        ]);
        final conversation = _conversation(
          provider,
          pricing: pricing,
          onUsage: (turn, total) => reports.add((turn, total)),
        );

        final mixed = await conversation.send('Note this');
        final projectionOnly = await conversation.send('Again');

        expect(mixed.usage.cachedInputTokens, 140);
        expect(mixed.usage.source, UsageSource.estimated);
        expect(mixed.calls.map((call) => call.cachedInputTokens), [
          100,
          isNull,
          40,
        ]);
        expect(mixed.usage.inputTokens, greaterThan(1000 + 500));
        expect(reports[0].$1.cachedInputTokens, 140);
        expect(reports[0].$2.cachedInputTokens, 140);
        expect(projectionOnly.usage.cachedInputTokens, isNull);
        expect(projectionOnly.usage.source, UsageSource.estimated);
        expect(reports[1].$1.cachedInputTokens, isNull);
        expect(reports[1].$2.cachedInputTokens, 140);
      },
    );

    test(
      'a missing cached figure stays missing after a later no-usage call',
      () async {
        final provider = ScriptedProvider([
          _toolResponse('call_1', usage: _usage(prompt: 800, completion: 6)),
          _toolResponse('call_2'),
          _answer(
            'Noted.',
            usage: _usage(prompt: 500, completion: 4, cached: 40),
          ),
        ]);
        final conversation = _conversation(provider, pricing: pricing);

        final result = await conversation.send('Note this');

        expect(result.usage.cachedInputTokens, isNull);
        expect(result.usage.source, UsageSource.estimated);
        expect(result.calls.map((call) => call.cachedInputTokens), [
          isNull,
          isNull,
          40,
        ]);
      },
    );

    test(
      'is null, not zero, when the provider never reports cached tokens',
      () async {
        final reports = <(UsageReport, UsageReport)>[];
        final provider = ScriptedProvider([
          _toolResponse('call_1', usage: _usage(prompt: 1000, completion: 10)),
          _answer('Noted.', usage: _usage(prompt: 1500, completion: 20)),
        ]);
        final conversation = _conversation(
          provider,
          pricing: pricing,
          onUsage: (turn, total) => reports.add((turn, total)),
        );

        final result = await conversation.send('Note this');

        expect(result.usage.cachedInputTokens, isNull);
        expect(result.usage.cachedInputTokens, isNot(0));
        expect(result.calls.map((call) => call.cachedInputTokens), [
          isNull,
          isNull,
        ]);
        expect(reports.single.$1.cachedInputTokens, isNull);
        expect(reports.single.$2.cachedInputTokens, isNull);
        expect(
          result.usage.estimatedCostUsd,
          pricing.costOf(inputTokens: 1000, outputTokens: 10) +
              pricing.costOf(inputTokens: 1500, outputTokens: 20),
        );
      },
    );

    test('a reported cached zero stays zero in the aggregate', () async {
      final provider = ScriptedProvider([
        _answer(
          'None cached.',
          usage: _usage(prompt: 200, completion: 5, cached: 0),
        ),
        _answer(
          'Still none.',
          usage: _usage(prompt: 220, completion: 5, cached: 0),
        ),
      ]);
      final reports = <(UsageReport, UsageReport)>[];
      final conversation = _conversation(
        provider,
        pricing: pricing,
        onUsage: (turn, total) => reports.add((turn, total)),
      );

      final first = await conversation.send('One');
      await conversation.send('Two');

      expect(first.usage.cachedInputTokens, 0);
      expect(reports[1].$2.cachedInputTokens, 0);
    });
  });
}

ModelUsage _usage({required int prompt, required int completion, int? cached}) {
  return ModelUsage(
    promptTokens: prompt,
    completionTokens: completion,
    cachedPromptTokens: cached,
  );
}

ModelResponse _toolResponse(String id, {ModelUsage? usage}) {
  return ModelResponse(
    toolCalls: [ToolCall(id: id, name: 'note', argumentsJson: '{}')],
    usage: usage,
  );
}

ModelResponse _answer(String content, {ModelUsage? usage}) {
  return ModelResponse(content: content, usage: usage);
}

AgentConversation _conversation(
  ScriptedProvider provider, {
  required Pricing pricing,
  ConversationBudgetGuard? guard,
  UsageCallback? onUsage,
}) {
  return AgentConversation(
    provider: provider,
    tools: AgentToolRegistry()
      ..add(
        AgentTool(
          name: 'note',
          description: 'Save a note',
          params: const [],
          handler: (args, _) async => {'ok': true},
        ),
      ),
    isAuthenticated: () => true,
    systemPrompt: 'Be brief.',
    budget: guard ?? ConversationBudgetGuard(100, pricing),
    onUsage: onUsage,
  );
}
