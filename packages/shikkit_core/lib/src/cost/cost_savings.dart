/// Estimated tokens and USD kept out of a model request.
///
/// Every value is an estimate (characters ÷ 4), not a count reported by the
/// provider. [estimatedUsd] is null when no price table is available.
class CostSavings {
  /// Creates an estimate. Omitted counts are zero.
  const CostSavings({
    this.shapingTokens = 0,
    this.staleResultTokens = 0,
    this.historyTextTokens = 0,
    this.withheldActionTokens = 0,
    this.withheldActionCalls = 0,
    this.estimatedUsd,
  });

  /// No estimated savings.
  static const CostSavings none = CostSavings();

  /// Tokens avoided by sending a smaller action result.
  final int shapingTokens;

  /// Tokens avoided by clearing stale tool results.
  final int staleResultTokens;

  /// Tokens avoided by dropping or shortening older turns.
  final int historyTextTokens;

  /// Tokens avoided by withholding tool definitions.
  final int withheldActionTokens;

  /// Tool definitions withheld across the calls in this span.
  final int withheldActionCalls;

  /// Estimated USD of [totalTokens] at the input price, when pricing exists.
  final double? estimatedUsd;

  /// Sum of the four token fields.
  int get totalTokens =>
      shapingTokens +
      staleResultTokens +
      historyTextTokens +
      withheldActionTokens;

  /// Field-wise sum. A null [estimatedUsd] on both sides stays null.
  ///
  /// The sum of two zero estimates is [none].
  CostSavings operator +(CostSavings other) {
    final shaping = shapingTokens + other.shapingTokens;
    final stale = staleResultTokens + other.staleResultTokens;
    final history = historyTextTokens + other.historyTextTokens;
    final withheldTokens = withheldActionTokens + other.withheldActionTokens;
    final withheldCalls = withheldActionCalls + other.withheldActionCalls;
    final usd = _addUsd(estimatedUsd, other.estimatedUsd);
    if (shaping == 0 &&
        stale == 0 &&
        history == 0 &&
        withheldTokens == 0 &&
        withheldCalls == 0 &&
        usd == null) {
      return none;
    }
    return CostSavings(
      shapingTokens: shaping,
      staleResultTokens: stale,
      historyTextTokens: history,
      withheldActionTokens: withheldTokens,
      withheldActionCalls: withheldCalls,
      estimatedUsd: usd,
    );
  }

  static double? _addUsd(double? left, double? right) {
    if (left == null && right == null) return null;
    return (left ?? 0) + (right ?? 0);
  }
}

/// Accounting for one model call inside a turn.
class ModelCallInfo {
  /// Creates a per-call record.
  const ModelCallInfo({
    required this.step,
    required this.offeredActions,
    required this.withheldActions,
    required this.inputTokens,
    this.cachedInputTokens,
    required this.prefixReusedTokens,
    required this.savings,
    this.relayRequestId,
  });

  /// Zero-based index of this call within the turn.
  final int step;

  /// Tools sent to the model on this call.
  final int offeredActions;

  /// Registered tools left out of this call.
  final int withheldActions;

  /// Prompt tokens for this call.
  final int inputTokens;

  /// Prompt tokens served from the provider cache. Null when unavailable.
  final int? cachedInputTokens;

  /// Estimated tokens (characters ÷ 4) shared with the previous request.
  final int prefixReusedTokens;

  /// Estimated savings for this call. Every value is an estimate (characters ÷ 4).
  final CostSavings savings;

  /// The relay's `X-ShikKit-Request-Id` for this model call. Null when the
  /// relay sent none, or when the value was not a usable id.
  final String? relayRequestId;
}
