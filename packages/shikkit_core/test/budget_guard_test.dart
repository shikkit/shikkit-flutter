import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

void main() {
  const pricing = Pricing(inputPerMillionTokens: 3, outputPerMillionTokens: 15);

  test('cost is tokens times the per-million price', () {
    expect(pricing.costOf(inputTokens: 1000000, outputTokens: 0), 3);
    expect(pricing.costOf(inputTokens: 0, outputTokens: 1000000), 15);
    expect(pricing.costOf(inputTokens: 500000, outputTokens: 200000), 1.5 + 3);

    final guard = ConversationBudgetGuard(100, pricing);
    guard.record(
      UsageReport(
        inputTokens: 1000000,
        outputTokens: 1000000,
        estimatedCostUsd: pricing.costOf(
          inputTokens: 1000000,
          outputTokens: 1000000,
        ),
        source: UsageSource.provider,
      ),
    );
    expect(guard.spentUsd, 18);
  });

  test('rejects a negative token price', () {
    expect(
      () => Pricing(inputPerMillionTokens: -1, outputPerMillionTokens: 0),
      throwsA(isA<AssertionError>()),
    );
    expect(
      () => Pricing(inputPerMillionTokens: 0, outputPerMillionTokens: -0.01),
      throwsA(isA<AssertionError>()),
    );
  });

  test('blocks when spend is already at the limit', () {
    final guard = ConversationBudgetGuard(3, pricing);
    guard.record(
      UsageReport(
        inputTokens: 1000000,
        outputTokens: 0,
        estimatedCostUsd: 3,
        source: UsageSource.provider,
      ),
    );

    expect(guard.spentUsd, greaterThanOrEqualTo(3));
    expect(guard.check(0), isFalse);
  });

  test(
    'blocks when spend plus the worst-case projection exceeds the limit',
    () {
      final guard = ConversationBudgetGuard(1, pricing);
      guard.record(
        UsageReport(
          inputTokens: 200000,
          outputTokens: 0,
          estimatedCostUsd: pricing.costOf(
            inputTokens: 200000,
            outputTokens: 0,
          ),
          source: UsageSource.provider,
        ),
      );

      const maxResponseTokens = 100000;
      final projection = guard.project(
        requestCharacters: 4,
        maxResponseTokens: maxResponseTokens,
      );
      expect(projection.inputTokens, 200000);
      expect(projection.outputTokens, maxResponseTokens);
      expect(
        projection.estimatedCostUsd,
        pricing.costOf(inputTokens: 200000, outputTokens: maxResponseTokens),
      );
      expect(guard.spentUsd + projection.estimatedCostUsd, greaterThan(1));
      expect(guard.check(projection.estimatedCostUsd), isFalse);
    },
  );

  test('the first call estimates prompt tokens as characters divided by 4', () {
    const outputFree = Pricing(
      inputPerMillionTokens: 1000000,
      outputPerMillionTokens: 0,
    );
    final guard = ConversationBudgetGuard(1, outputFree);
    final atLimit = guard.project(requestCharacters: 4, maxResponseTokens: 50);
    expect(atLimit.inputTokens, 1);
    expect(atLimit.estimatedCostUsd, 1);
    expect(guard.check(atLimit.estimatedCostUsd), isTrue);

    final over = ConversationBudgetGuard(
      1,
      outputFree,
    ).project(requestCharacters: 8, maxResponseTokens: 50);
    expect(over.inputTokens, 2);
    final blocked = ConversationBudgetGuard(1, outputFree);
    expect(blocked.check(over.estimatedCostUsd), isFalse);
  });

  test('a later projection uses the last observed prompt size', () {
    const priced = Pricing(
      inputPerMillionTokens: 1000000,
      outputPerMillionTokens: 1000000,
    );
    final guard = ConversationBudgetGuard(1000, priced);
    guard.record(
      UsageReport(
        inputTokens: 10,
        outputTokens: 1,
        estimatedCostUsd: 11,
        source: UsageSource.provider,
      ),
    );

    final projection = guard.project(
      requestCharacters: 4000,
      maxResponseTokens: 4,
    );
    expect(projection.inputTokens, 10);
    expect(projection.outputTokens, 4);
    expect(projection.estimatedCostUsd, 14);
    expect(projection.source, UsageSource.estimated);
  });

  test('an exact fit is allowed and one token over is blocked', () {
    const unit = Pricing(
      inputPerMillionTokens: 1000000,
      outputPerMillionTokens: 0,
    );
    final exact = ConversationBudgetGuard(1, unit);
    expect(exact.check(1), isTrue);

    final over = ConversationBudgetGuard(1, unit);
    expect(over.check(1.000001), isFalse);
  });

  test('stays blocked after exhaustion', () {
    final guard = ConversationBudgetGuard(3, pricing);
    guard.record(
      UsageReport(
        inputTokens: 1000000,
        outputTokens: 0,
        estimatedCostUsd: 3,
        source: UsageSource.provider,
      ),
    );

    expect(guard.check(0), isFalse);
    guard.record(
      UsageReport(
        inputTokens: 10,
        outputTokens: 10,
        estimatedCostUsd: 0.01,
        source: UsageSource.provider,
      ),
    );
    expect(guard.check(0), isFalse);
    expect(guard.spentUsd, greaterThanOrEqualTo(3));
  });

  test('the first block is permanent even if a later projection would fit', () {
    final guard = ConversationBudgetGuard(1, pricing);
    expect(guard.check(2), isFalse);
    expect(guard.check(0), isFalse);
  });

  test('inputTokensHint replaces the last observed prompt size', () {
    const priced = Pricing(
      inputPerMillionTokens: 1000000,
      outputPerMillionTokens: 1000000,
    );
    final guard = ConversationBudgetGuard(1000, priced);
    guard.record(
      UsageReport(
        inputTokens: 500,
        outputTokens: 1,
        estimatedCostUsd: 501,
        source: UsageSource.provider,
      ),
    );

    final projection = guard.project(
      requestCharacters: 4000,
      maxResponseTokens: 4,
      inputTokensHint: 40,
    );
    expect(projection.inputTokens, 40);
    expect(projection.outputTokens, 4);
    expect(projection.estimatedCostUsd, 44);
    expect(projection.source, UsageSource.estimated);

    final first = ConversationBudgetGuard(
      1000,
      priced,
    ).project(requestCharacters: 400, maxResponseTokens: 4, inputTokensHint: 7);
    expect(first.inputTokens, 7);
    expect(first.estimatedCostUsd, 11);
  });

  test('a null inputTokensHint leaves projection unchanged', () {
    const priced = Pricing(
      inputPerMillionTokens: 1000000,
      outputPerMillionTokens: 1000000,
    );
    final guard = ConversationBudgetGuard(1000, priced);
    guard.record(
      UsageReport(
        inputTokens: 10,
        outputTokens: 1,
        estimatedCostUsd: 11,
        source: UsageSource.provider,
      ),
    );

    final omitted = guard.project(
      requestCharacters: 4000,
      maxResponseTokens: 4,
    );
    final explicitNull = guard.project(
      requestCharacters: 4000,
      maxResponseTokens: 4,
      inputTokensHint: null,
    );
    expect(explicitNull.inputTokens, omitted.inputTokens);
    expect(explicitNull.outputTokens, omitted.outputTokens);
    expect(explicitNull.estimatedCostUsd, omitted.estimatedCostUsd);
    expect(explicitNull.source, omitted.source);
    expect(explicitNull.inputTokens, 10);

    final fresh = ConversationBudgetGuard(1000, priced);
    final fromChars = fresh.project(requestCharacters: 8, maxResponseTokens: 3);
    final fromCharsNull = fresh.project(
      requestCharacters: 8,
      maxResponseTokens: 3,
      inputTokensHint: null,
    );
    expect(fromCharsNull.inputTokens, fromChars.inputTokens);
    expect(fromChars.inputTokens, 2);
    expect(fromCharsNull.estimatedCostUsd, fromChars.estimatedCostUsd);
  });

  test('a hint does not lift a guard that is already blocked', () {
    final guard = ConversationBudgetGuard(3, pricing);
    guard.record(
      UsageReport(
        inputTokens: 1000000,
        outputTokens: 0,
        estimatedCostUsd: 3,
        source: UsageSource.provider,
      ),
    );

    expect(guard.check(0), isFalse);
    final projection = guard.project(
      requestCharacters: 4,
      maxResponseTokens: 1,
      inputTokensHint: 1,
    );
    expect(projection.inputTokens, 1);
    expect(guard.check(projection.estimatedCostUsd), isFalse);
    expect(guard.check(0), isFalse);
    expect(guard.spentUsd, greaterThanOrEqualTo(3));
  });

  test(
    'a recorded call with cached tokens consumes budget at the cached price',
    () {
      const pricing = Pricing(
        inputPerMillionTokens: 3,
        outputPerMillionTokens: 15,
        cachedInputPerMillionTokens: 0.3,
      );
      const inputTokens = 1000000;
      const outputTokens = 1000000;
      const cachedInputTokens = 500000;
      final discounted = pricing.costOf(
        inputTokens: inputTokens,
        outputTokens: outputTokens,
        cachedInputTokens: cachedInputTokens,
      );
      final full = pricing.costOf(
        inputTokens: inputTokens,
        outputTokens: outputTokens,
      );
      expect(discounted, lessThan(full));

      final guard = ConversationBudgetGuard(full, pricing);
      guard.record(
        UsageReport(
          inputTokens: inputTokens,
          outputTokens: outputTokens,
          estimatedCostUsd: discounted,
          source: UsageSource.provider,
          cachedInputTokens: cachedInputTokens,
        ),
      );

      expect(guard.spentUsd, discounted);
      expect(guard.limitUsd - guard.spentUsd, full - discounted);
      expect(guard.check(full - discounted), isTrue);
    },
  );

  test(
    'pre-call projection stays at the full input price when a cached price is set',
    () {
      const full = Pricing(
        inputPerMillionTokens: 3,
        outputPerMillionTokens: 15,
      );
      const withCached = Pricing(
        inputPerMillionTokens: 3,
        outputPerMillionTokens: 15,
        cachedInputPerMillionTokens: 0.3,
      );

      final plain = ConversationBudgetGuard(100, full);
      final cached = ConversationBudgetGuard(100, withCached);
      const observed = UsageReport(
        inputTokens: 200000,
        outputTokens: 10,
        estimatedCostUsd: 1,
        source: UsageSource.provider,
      );
      plain.record(observed);
      cached.record(observed);

      final fromPlain = plain.project(
        requestCharacters: 80,
        maxResponseTokens: 1000,
      );
      final fromCached = cached.project(
        requestCharacters: 80,
        maxResponseTokens: 1000,
      );
      expect(fromCached.inputTokens, fromPlain.inputTokens);
      expect(fromCached.outputTokens, fromPlain.outputTokens);
      expect(fromCached.estimatedCostUsd, fromPlain.estimatedCostUsd);
      expect(fromCached.source, fromPlain.source);
      expect(fromCached.cachedInputTokens, fromPlain.cachedInputTokens);
      expect(
        fromCached.estimatedCostUsd,
        full.costOf(inputTokens: fromPlain.inputTokens, outputTokens: 1000),
      );

      final firstPlain = ConversationBudgetGuard(
        100,
        full,
      ).project(requestCharacters: 80, maxResponseTokens: 1000);
      final firstCached = ConversationBudgetGuard(
        100,
        withCached,
      ).project(requestCharacters: 80, maxResponseTokens: 1000);
      expect(firstCached.inputTokens, firstPlain.inputTokens);
      expect(firstCached.outputTokens, firstPlain.outputTokens);
      expect(firstCached.estimatedCostUsd, firstPlain.estimatedCostUsd);
      expect(firstCached.source, firstPlain.source);
    },
  );
}
