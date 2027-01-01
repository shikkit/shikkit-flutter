import 'package:shikkit_core/shikkit_core.dart';

/// Why the last turn stopped, with its classified provider failure.
///
/// [AgentChatController.lastStop] exposes one of these after every ended
/// turn, after a user cancel with a turn in flight, and after a sign-in
/// check that reports signed out. A relay rejection and a local sign-out are
/// distinguishable: only the relay case carries a [failure].
///
/// Immutable value type: fields are final and equality is structural.
final class ChatStopDetails {
  /// Creates stop details.
  ///
  /// Constructed from a turn result or the controller's explicit failure and
  /// cancel paths; message strings are never parsed into one.
  const ChatStopDetails({required this.reason, this.failure});

  /// Why the turn stopped.
  final TurnStopReason reason;

  /// Classified provider failure, when the stop came from one.
  ///
  /// Null for a completed turn, a step or budget limit, a user cancel, and a
  /// local sign-out. [ProviderFailure.detail] is developer-only text and is
  /// never shown to an end user.
  final ProviderFailure? failure;

  /// When the usage limit resets. Derived from [failure].
  ///
  /// UTC; meaningful only for [TurnStopReason.limitReached].
  DateTime? get resetAt => failure?.resetAt;

  @override
  bool operator ==(Object other) {
    return other is ChatStopDetails &&
        other.reason == reason &&
        other.failure?.kind == failure?.kind &&
        other.failure?.resetAt == failure?.resetAt &&
        other.failure?.statusCode == failure?.statusCode &&
        other.failure?.detail == failure?.detail &&
        other.failure?.noAnswer == failure?.noAnswer &&
        other.failure?.emptyReply == failure?.emptyReply;
  }

  @override
  int get hashCode => Object.hash(
    reason,
    failure?.kind,
    failure?.resetAt,
    failure?.statusCode,
    failure?.detail,
    failure?.noAnswer,
    failure?.emptyReply,
  );
}
