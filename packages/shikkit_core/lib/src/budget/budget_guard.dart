import 'pricing.dart';
import 'usage.dart';

/// Decides whether another model call is allowed and records what it cost.
///
/// [check] asks whether a call with worst-case cost [projectedCostUsd] may
/// run. A `false` result is terminal: later checks stay blocked.
/// [record] adds the cost of a call that did run. [spentUsd] is the total
/// recorded so far.
abstract interface class BudgetGuard {
  /// Whether a model call costing about [projectedCostUsd] may run.
  ///
  /// Returning false exhausts the guard. Later checks return false.
  bool check(double projectedCostUsd);

  /// Adds the cost of one model call that already ran.
  void record(UsageReport usage);

  /// USD recorded so far.
  double get spentUsd;
}

/// Per-conversation ceiling. Once it blocks, it stays blocked.
///
/// Before a call, block when [spentUsd] is already at [limitUsd], or when
/// [spentUsd] plus [project] is over [limitUsd]. [project] uses an input-token
/// hint when the caller passes one, otherwise the last recorded prompt size
/// when there is one. The first call estimates prompt tokens as the serialized
/// request length divided by 4, and always assumes the completion will use
/// the full response cap.
class ConversationBudgetGuard implements BudgetGuard {
  /// Creates a guard that stops once estimated spend reaches [limitUsd].
  ConversationBudgetGuard(this.limitUsd, this.pricing);

  /// USD this conversation may spend.
  final double limitUsd;

  /// Prices used to turn token counts into USD.
  final Pricing pricing;

  double _spentUsd = 0;
  var _exhausted = false;
  int? _lastPromptTokens;

  @override
  double get spentUsd => _spentUsd;

  /// Worst-case usage for the next model call. Does not change the guard.
  ///
  /// [inputTokensHint] replaces the last observed prompt size. Null leaves
  /// the estimate unchanged: the last observed prompt size, or
  /// [requestCharacters] ÷ 4 when no call has been recorded.
  UsageReport project({
    required int requestCharacters,
    required int maxResponseTokens,
    int? inputTokensHint,
  }) {
    final inputTokens =
        inputTokensHint ?? _lastPromptTokens ?? requestCharacters ~/ 4;
    return UsageReport(
      inputTokens: inputTokens,
      outputTokens: maxResponseTokens,
      estimatedCostUsd: pricing.costOf(
        inputTokens: inputTokens,
        outputTokens: maxResponseTokens,
      ),
      source: UsageSource.estimated,
    );
  }

  @override
  bool check(double projectedCostUsd) {
    if (_exhausted ||
        _spentUsd >= limitUsd ||
        _spentUsd + projectedCostUsd > limitUsd) {
      _exhausted = true;
      return false;
    }
    return true;
  }

  @override
  void record(UsageReport usage) {
    _spentUsd += usage.estimatedCostUsd;
    _lastPromptTokens = usage.inputTokens;
    if (_spentUsd >= limitUsd) {
      _exhausted = true;
    }
  }
}
