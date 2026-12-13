import '../cost/cost_savings.dart';

/// Where the token counts in a [UsageReport] came from.
enum UsageSource {
  /// The provider reported prompt and completion tokens.
  provider,

  /// Tokens were estimated because the provider omitted usage.
  estimated,
}

/// Token counts and estimated USD cost for one turn or a whole conversation.
class UsageReport {
  /// Creates a usage report.
  const UsageReport({
    required this.inputTokens,
    required this.outputTokens,
    required this.estimatedCostUsd,
    required this.source,
    this.cachedInputTokens,
    this.savings = CostSavings.none,
  });

  /// Prompt tokens for this span.
  final int inputTokens;

  /// Completion tokens for this span.
  final int outputTokens;

  /// Estimated USD cost of [inputTokens] and [outputTokens].
  final double estimatedCostUsd;

  /// Whether the token counts were reported or estimated.
  final UsageSource source;

  /// Prompt tokens served from the provider cache. Null when unavailable.
  final int? cachedInputTokens;

  /// Estimated tokens and USD kept out of the request.
  ///
  /// This never changes [inputTokens], [outputTokens], or [estimatedCostUsd].
  final CostSavings savings;
}

/// Invoked once per signed-in send with the turn and the conversation total.
typedef UsageCallback =
    void Function(UsageReport turn, UsageReport conversationTotal);
