import '../loop/confirmation.dart';
import '../loop/turn_result.dart';
import '../tools/agent_tool.dart';
import 'confirmation_decision.dart';

/// One signal from a streamed conversation run.
sealed class AgentEvent {
  /// Creates an event.
  const AgentEvent();
}

/// A model call is about to start.
final class ThinkingStarted extends AgentEvent {
  /// Creates an event for model call [step] in this run. The first call is 0.
  const ThinkingStarted(this.step);

  /// Zero-based index of the model call inside this run.
  final int step;
}

/// A piece of assistant text arrived.
final class TextDelta extends AgentEvent {
  /// Creates an event carrying [text].
  const TextDelta(this.text);

  /// The newly arrived text. This is not the full reply.
  final String text;
}

/// The text of one model response is complete.
final class TextCompleted extends AgentEvent {
  /// Creates an event for the full [text] of one model response.
  const TextCompleted(this.text, {required this.truncated});

  /// Assistant text for this model response, without the truncation note.
  final String text;

  /// True when the provider finish reason is `length`.
  final bool truncated;
}

/// An action is about to run.
final class ActionStarted extends AgentEvent {
  /// Creates an event for a validated, approved action.
  const ActionStarted({
    required this.toolCallId,
    required this.actionName,
    required this.arguments,
    required this.origin,
  });

  /// Model tool-call id, or the quick-reply id.
  final String toolCallId;

  /// Registered action name.
  final String actionName;

  /// Arguments that passed validation.
  final Map<String, Object?> arguments;

  /// Whether the assistant or a quick reply started this action.
  final ActionOrigin origin;
}

/// A confirmation-required action is waiting for [decision].
final class ConfirmationRequested extends AgentEvent {
  /// Creates an event that waits on [decision].
  const ConfirmationRequested({required this.request, required this.decision});

  /// The call the host is being asked to approve.
  final ConfirmationRequest request;

  /// Handle the host uses to approve or reject [request].
  final ConfirmationDecision decision;
}

/// An action ended.
final class ActionFinished extends AgentEvent {
  /// Creates an event for [outcome].
  const ActionFinished(this.outcome);

  /// How the action ended.
  final ActionOutcome outcome;
}

/// The streamed run ended.
final class TurnFinished extends AgentEvent {
  /// Creates an event for [result].
  const TurnFinished(this.result);

  /// Outcome of the run.
  final TurnResult result;
}

/// Who started an action.
enum ActionOrigin {
  /// The model requested the action.
  assistant,

  /// A quick reply requested the action.
  quickReply,
}

/// How an action ended.
enum ActionStatus {
  /// The handler returned.
  succeeded,

  /// The handler threw.
  failed,

  /// The user did not approve the action.
  declined,

  /// The arguments or the action name did not pass validation.
  invalidArguments,
}

/// Result of one action, for the event stream and host refresh.
class ActionOutcome {
  /// Creates an outcome.
  ///
  /// [returned] is what the action's outcome function said of [result]. The
  /// kit sets it; it is null when nothing was returned, when the action has
  /// no outcome function, and [ReturnedOutcome.unknown] when that function
  /// threw.
  const ActionOutcome({
    required this.toolCallId,
    required this.actionName,
    required this.arguments,
    required this.status,
    required this.origin,
    this.result,
    this.error,
    this.returned,
  });

  /// Model tool-call id, or the quick-reply id.
  final String toolCallId;

  /// Registered action name.
  final String actionName;

  /// Validated arguments, or the decoded object when validation failed.
  final Map<String, Object?> arguments;

  /// How the action ended.
  final ActionStatus status;

  /// Whether the assistant or a quick reply started this action.
  final ActionOrigin origin;

  /// Handler return value. Set only when [status] is [ActionStatus.succeeded].
  final Object? result;

  /// Developer-facing failure text. Not for end users.
  ///
  /// Set when [status] is [ActionStatus.failed] or
  /// [ActionStatus.invalidArguments].
  final String? error;

  /// What the action's own rule said of the returned [result].
  ///
  /// Set only when a result was returned: [ReturnedOutcome.unknown] when the
  /// action has an outcome function that threw, and null when it has none.
  /// The rule runs once per result, as before; it changes neither [status]
  /// nor what the model is told.
  final ReturnedOutcome? returned;
}
