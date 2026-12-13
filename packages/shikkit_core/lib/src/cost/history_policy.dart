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
