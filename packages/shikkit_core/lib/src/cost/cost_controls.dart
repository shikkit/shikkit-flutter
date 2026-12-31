import 'history_policy.dart';

/// Receives a [CostDiagnostic]. A throw from this callback is ignored.
typedef DiagnosticCallback = void Function(CostDiagnostic diagnostic);

/// Optional controls that reduce what a conversation sends to the model.
///
/// Passing none still applies the standard history policy and the default
/// result ceiling; only their values stop being configurable.
class CostControls {
  /// Creates cost controls.
  const CostControls({
    this.history,
    this.defaultResultMaxChars = 8000,
    this.onDiagnostic,
    this.errorSerializer,
  }) : assert(defaultResultMaxChars >= 1, 'defaultResultMaxChars must be >= 1');

  /// How earlier turns are compacted. Null applies the package's standard
  /// policy: earlier conversation stays at or under 6000 estimated tokens,
  /// over that limit the oldest results are cleared first, and older turns are
  /// replaced by a summary written by one extra model call after a completed
  /// reply at 75% of the limit. Until a summary is ready, older turns are
  /// shortened and, when that is not enough, left out. A policy set here is
  /// applied as written: one that does not use [OlderTurns.summarize] makes no
  /// summary call. Set `HistoryPolicy.unlimited` to send every turn instead.
  final HistoryPolicy? history;

  /// Character ceiling for an action result when the action sets none.
  final int defaultResultMaxChars;

  /// Developer callback for shaping, availability, and history problems.
  final DiagnosticCallback? onDiagnostic;

  /// Builds the model-visible payload for a tool handler failure.
  ///
  /// The returned value is JSON-encoded into the tool message. It must
  /// contain nothing sensitive. When null, or when the serializer throws or
  /// returns a non-encodable value, the constant
  /// `{"error":"tool_execution_failed"}` is sent instead — exception text,
  /// type names, and stack details never reach the model.
  final Object? Function(Object error)? errorSerializer;
}

/// A problem found while applying cost controls. Not shown to the end user.
sealed class CostDiagnostic {
  const CostDiagnostic();
}

/// Shaping an action result threw.
final class ShapingFailed extends CostDiagnostic {
  /// Creates a shaping failure for [toolName].
  const ShapingFailed(this.toolName, this.error);

  /// Tool whose result could not be shaped.
  final String toolName;

  /// The error thrown while shaping.
  final Object error;
}

/// A result view did not match the shape of the result.
final class ViewMismatch extends CostDiagnostic {
  /// Creates a view mismatch for [toolName].
  const ViewMismatch(this.toolName, this.detail);

  /// Tool whose result did not match its view.
  final String toolName;

  /// What about the result did not match.
  final String detail;
}

/// An availability condition threw.
final class AvailabilityFailed extends CostDiagnostic {
  /// Creates an availability failure for [toolName].
  const AvailabilityFailed(this.toolName, this.error);

  /// Tool whose condition threw.
  final String toolName;

  /// The error thrown by the condition.
  final Object error;
}

/// Running a tool handler threw.
final class ToolExecutionFailed extends CostDiagnostic {
  /// Creates an execution failure for [toolName].
  const ToolExecutionFailed(this.toolName, this.error);

  /// Tool whose handler threw.
  final String toolName;

  /// The error thrown by the handler.
  final Object error;
}

/// Protected turns alone exceed the history token limit.
///
/// Also reported once when the provider refuses a request as too large
/// (HTTP 413) and the conversation retries it with a tighter, request-only
/// view: [estimatedTokens] is the refused history's estimate and [limit] is
/// the tighter retry bound. That retry never shortens the stored history.
final class HistoryLimitUnmet extends CostDiagnostic {
  /// Creates a notice that protected history exceeds [limit].
  const HistoryLimitUnmet(this.estimatedTokens, this.limit);

  /// Estimated tokens in the protected history.
  final int estimatedTokens;

  /// Configured history token limit.
  final int limit;
}

/// System text and tool definitions alone exceed the history token limit.
final class FixedPartsExceedLimit extends CostDiagnostic {
  /// Creates a notice that fixed request parts exceed [limit].
  const FixedPartsExceedLimit(this.estimatedTokens, this.limit);

  /// Estimated tokens in the system text and tool definitions.
  final int estimatedTokens;

  /// Configured history token limit.
  final int limit;
}

/// A commit ledger read or write failed.
///
/// The commit continues: a failed find is treated as "not recorded", and a
/// failed write does not undo a host result that already succeeded.
final class CommitLedgerFailed extends CostDiagnostic {
  /// Creates a ledger failure for [operation] (`find` or `put`).
  const CommitLedgerFailed(this.error, {this.operation});

  /// The error thrown by the ledger.
  final Object error;

  /// `find` or `put`, when the caller knows which call failed.
  final String? operation;
}

/// Computing a snapshot fingerprint failed.
///
/// The error is also rethrown. It is never treated as "no changes".
final class FingerprintFailed extends CostDiagnostic {
  /// Creates a fingerprint failure.
  const FingerprintFailed(this.error);

  /// The error thrown by the host fingerprint function.
  final Object error;
}

/// Delivers [diagnostic] to [controls].
///
/// A missing callback is a no-op. A throwing callback is swallowed so a
/// diagnostic never changes the conversation.
void emit(CostControls? controls, CostDiagnostic diagnostic) {
  final callback = controls?.onDiagnostic;
  if (callback == null) return;
  try {
    callback(diagnostic);
  } catch (_) {}
}
