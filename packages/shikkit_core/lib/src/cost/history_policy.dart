import 'package:meta/meta.dart';

/// What happens to turns that fall outside the protected window.
enum OlderTurns {
  /// Remove the turn from the request.
  drop,

  /// Keep a short user and assistant pair.
  shorten,
}

/// Limits on how much earlier conversation is sent again.
///
/// Every limit is optional. With none set, the policy changes nothing.
/// [maxTokens] is an estimate (characters ÷ 4) of history only.
class HistoryPolicy {
  /// Creates a history policy.
  const HistoryPolicy({
    this.maxTurns,
    this.maxTokens,
    this.staleResultAfterTurns,
    this.olderTurns = OlderTurns.drop,
    this.shortenToChars = 200,
    this.keepRecentTurns = 1,
  }) : assert(maxTurns == null || maxTurns >= 1, 'maxTurns must be >= 1'),
       assert(maxTokens == null || maxTokens >= 1, 'maxTokens must be >= 1'),
       assert(
         staleResultAfterTurns == null || staleResultAfterTurns >= 1,
         'staleResultAfterTurns must be >= 1',
       ),
       assert(shortenToChars >= 20, 'shortenToChars must be >= 20'),
       assert(keepRecentTurns >= 0, 'keepRecentTurns must be >= 0');

  /// Sends everything: no turn limit, no token bound, no stale clearing.
  ///
  /// This is the policy conversations used before history limits existed.
  /// A result larger than the result-size ceiling is still cut; that
  /// ceiling is set by the action's result view or the cost controls.
  static const HistoryPolicy unlimited = HistoryPolicy();

  /// Completed turns to keep, oldest first beyond this count are compacted.
  final int? maxTurns;

  /// Estimated history-token ceiling.
  final int? maxTokens;

  /// Clear tool results older than this many completed turns.
  final int? staleResultAfterTurns;

  /// How unprotected turns are reduced after stale results are cleared.
  final OlderTurns olderTurns;

  /// Character cap for a shortened turn.
  final int shortenToChars;

  /// Completed turns, besides the current one, that compaction never changes.
  final int keepRecentTurns;
}

/// The history policy a conversation uses when the developer sets none.
///
/// Earlier conversation stays at or under 6000 estimated tokens, results
/// older than two turns are cleared, older turns are shortened to a short
/// user and assistant pair, and the oldest turns are left out when
/// shortening is not enough. The current turn and the most recent
/// completed turn are always sent in full. Hidden from the package export:
/// hosts that want every turn sent should use [HistoryPolicy.unlimited].
@internal
const standardHistoryPolicy = HistoryPolicy(
  maxTokens: 6000,
  staleResultAfterTurns: 2,
  olderTurns: OlderTurns.shorten,
  shortenToChars: 200,
  keepRecentTurns: 1,
);
