import '../budget/usage.dart';
import '../cost/cost_savings.dart';
import '../provider/provider_failure.dart';

/// Why [TurnResult] stopped.
enum TurnStopReason {
  /// The model returned a final answer.
  completed,

  /// The step limit stopped the turn.
  maxSteps,

  /// The spending budget stopped the turn.
  budgetExceeded,

  /// The model provider failed.
  providerError,

  /// The user is not signed in.
  unauthenticated,

  /// The signed-in user is at or over their usage limit.
  limitReached,

  /// A streamed run was cancelled.
  ///
  /// Only stream entry points produce this. `send` never returns it.
  cancelled,
}

/// Outcome of one [AgentConversation.send] call.
class TurnResult {
  /// Creates a turn outcome.
  const TurnResult({
    this.finalText,
    required this.stopReason,
    required this.steps,
    required this.usage,
    this.userMessage,
    this.calls = const [],
    this.failure,
  });

  /// Assistant text when [stopReason] is [TurnStopReason.completed].
  final String? finalText;

  /// Why the turn ended.
  final TurnStopReason stopReason;

  /// Model responses in this turn that requested tool calls.
  final int steps;

  /// Token and cost totals for this turn.
  final UsageReport usage;

  /// Plain-language text for the end user when the turn did not complete.
  final String? userMessage;

  /// One entry per model call that returned in this turn.
  final List<ModelCallInfo> calls;

  /// Classified provider failure when this turn stopped because of one.
  ///
  /// Null when the stop did not come from a provider failure.
  final ProviderFailure? failure;
}
