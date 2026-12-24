import '../events/agent_event.dart';
import '../provider/messages.dart';

/// One history message plus the sizes later savings accounting reads.
///
/// Not part of the public API. [fullChars] is the Baseline size of [message].
/// [shapedChars] is that size after shaping and before compaction. With no
/// shaping, the two are equal.
class HistoryEntry {
  /// Creates an entry for [message] in turn [turn].
  const HistoryEntry({
    required this.turn,
    required this.message,
    required this.fullChars,
    required this.shapedChars,
    this.cleared = false,
    this.partial = false,
    this.outcome,
  });

  /// Index of the conversation turn this message belongs to.
  final int turn;

  /// Message passed to the model, in history order.
  final Message message;

  /// Characters Baseline would send for [message].
  final int fullChars;

  /// Characters after shaping and before compaction.
  final int shapedChars;

  /// True when a stale-result placeholder has been applied.
  final bool cleared;

  /// True for assistant text kept after a cancelled run. It stays in the
  /// history the model sees, but an export for saving leaves it out.
  final bool partial;

  /// How the action of a tool result ended. Null for any other message, and
  /// for a result whose outcome is not known.
  final ActionStatus? outcome;
}

/// The word the model is told for [outcome]: in a cleared result, in the
/// action list of a summary and in a summary request.
///
/// `invalidArguments` reads `not run`: the action did not run. A null
/// outcome reads `unknown`.
String outcomeWord(ActionStatus? outcome) => switch (outcome) {
  ActionStatus.succeeded => 'succeeded',
  ActionStatus.failed => 'failed',
  ActionStatus.declined => 'declined by the user',
  ActionStatus.invalidArguments => 'not run',
  null => 'unknown',
};
