import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

void main() {
  group('CostSavings', () {
    test('none is all zeros with a null estimated USD', () {
      expect(CostSavings.none.shapingTokens, 0);
      expect(CostSavings.none.staleResultTokens, 0);
      expect(CostSavings.none.historyTextTokens, 0);
      expect(CostSavings.none.withheldActionTokens, 0);
      expect(CostSavings.none.withheldActionCalls, 0);
      expect(CostSavings.none.estimatedUsd, isNull);
      expect(CostSavings.none.totalTokens, 0);
    });

    test('totalTokens sums the four token fields', () {
      const savings = CostSavings(
        shapingTokens: 1,
        staleResultTokens: 2,
        historyTextTokens: 4,
        withheldActionTokens: 8,
        withheldActionCalls: 16,
      );
      expect(savings.totalTokens, 15);
    });

    test('addition is field-wise', () {
      const left = CostSavings(
        shapingTokens: 1,
        staleResultTokens: 2,
        historyTextTokens: 3,
        withheldActionTokens: 4,
        withheldActionCalls: 5,
        estimatedUsd: 1.5,
      );
      const right = CostSavings(
        shapingTokens: 10,
        staleResultTokens: 20,
        historyTextTokens: 30,
        withheldActionTokens: 40,
        withheldActionCalls: 50,
        estimatedUsd: 2.25,
      );
      final sum = left + right;
      expect(sum.shapingTokens, 11);
      expect(sum.staleResultTokens, 22);
      expect(sum.historyTextTokens, 33);
      expect(sum.withheldActionTokens, 44);
      expect(sum.withheldActionCalls, 55);
      expect(sum.estimatedUsd, 3.75);
      expect(sum.totalTokens, 11 + 22 + 33 + 44);

      final withNone = left + CostSavings.none;
      expect(withNone.shapingTokens, 1);
      expect(withNone.estimatedUsd, 1.5);
      expect((CostSavings.none + CostSavings.none).estimatedUsd, isNull);
    });
  });

  group('HistoryPolicy', () {
    test('uses the documented defaults', () {
      const policy = HistoryPolicy();
      expect(policy.olderTurns, OlderTurns.drop);
      expect(policy.shortenToChars, 200);
      expect(policy.keepRecentTurns, 1);
      expect(policy.maxTurns, isNull);
      expect(policy.maxTokens, isNull);
      expect(policy.staleResultAfterTurns, isNull);
    });

    test('asserts the documented bounds', () {
      expect(() => HistoryPolicy(maxTurns: 0), throwsA(isA<AssertionError>()));
      expect(() => HistoryPolicy(maxTurns: 1), returnsNormally);
      expect(() => HistoryPolicy(maxTokens: 0), throwsA(isA<AssertionError>()));
      expect(() => HistoryPolicy(maxTokens: 1), returnsNormally);
      expect(
        () => HistoryPolicy(staleResultAfterTurns: 0),
        throwsA(isA<AssertionError>()),
      );
      expect(() => HistoryPolicy(staleResultAfterTurns: 1), returnsNormally);
      expect(
        () => HistoryPolicy(shortenToChars: 19),
        throwsA(isA<AssertionError>()),
      );
      expect(() => HistoryPolicy(shortenToChars: 20), returnsNormally);
      expect(
        () => HistoryPolicy(keepRecentTurns: -1),
        throwsA(isA<AssertionError>()),
      );
      expect(() => HistoryPolicy(keepRecentTurns: 0), returnsNormally);
    });
  });

  group('CostControls', () {
    test('defaults defaultResultMaxChars to 8000', () {
      expect(const CostControls().defaultResultMaxChars, 8000);
    });

    test('requires defaultResultMaxChars to be at least 1', () {
      expect(
        () => CostControls(defaultResultMaxChars: 0),
        throwsA(isA<AssertionError>()),
      );
      expect(() => CostControls(defaultResultMaxChars: 1), returnsNormally);
    });

    test('a throwing onDiagnostic never propagates', () {
      final controls = CostControls(
        onDiagnostic: (diagnostic) => throw StateError('$diagnostic'),
      );
      expect(
        () => emit(controls, const ViewMismatch('lookup', 'not a map')),
        returnsNormally,
      );
      expect(
        () => emit(controls, ShapingFailed('lookup', StateError('mapper'))),
        returnsNormally,
      );
    });
  });

  group('UsageReport', () {
    test('defaults cachedInputTokens to null and savings to none', () {
      const report = UsageReport(
        inputTokens: 1,
        outputTokens: 2,
        estimatedCostUsd: 0,
        source: UsageSource.estimated,
      );
      expect(report.cachedInputTokens, isNull);
      expect(report.savings.shapingTokens, 0);
      expect(report.savings.estimatedUsd, isNull);
      expect(report.savings.totalTokens, CostSavings.none.totalTokens);
    });
  });

  group('TurnResult', () {
    test('defaults calls to an empty list', () {
      const result = TurnResult(
        stopReason: TurnStopReason.completed,
        steps: 0,
        usage: UsageReport(
          inputTokens: 0,
          outputTokens: 0,
          estimatedCostUsd: 0,
          source: UsageSource.estimated,
        ),
      );
      expect(result.calls, isEmpty);
    });
  });
}
