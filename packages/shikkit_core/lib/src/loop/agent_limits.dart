/// Hard caps for one conversation.
class AgentLimits {
  /// Creates limits.
  ///
  /// [maxSteps] and [maxResponseTokens] must each be at least 1.
  const AgentLimits({this.maxSteps = 5, this.maxResponseTokens = 1024})
    : assert(maxSteps >= 1, 'maxSteps must be at least 1'),
      assert(maxResponseTokens >= 1, 'maxResponseTokens must be at least 1');

  /// Most model calls allowed in one [send].
  final int maxSteps;

  /// Completion cap sent as `max_tokens` on every model request.
  final int maxResponseTokens;
}
