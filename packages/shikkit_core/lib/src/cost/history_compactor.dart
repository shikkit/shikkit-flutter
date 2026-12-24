import '../loop/history_entry.dart';
import '../provider/messages.dart';
import 'cost_controls.dart';
import 'history_policy.dart';

/// Result of one compaction pass.
class HistoryCompaction {
  /// Creates a compaction result.
  const HistoryCompaction({
    required this.entries,
    required this.droppedStaleChars,
    required this.droppedTextChars,
    this.diagnostics = const [],
  });

  /// History to send, oldest first.
  final List<HistoryEntry> entries;

  /// Tool-result characters removed by this pass.
  final int droppedStaleChars;

  /// User, assistant, and tool-call characters removed by this pass.
  final int droppedTextChars;

  /// Limit problems found while compacting. Empty when the pass fit.
  final List<CostDiagnostic> diagnostics;
}

/// Pure history compaction. Runs once at the start of a turn.
///
/// Does not mutate [entries]. A second pass over the returned history, with
/// no new messages, removes nothing.
class HistoryCompactor {
  /// Creates a compactor.
  const HistoryCompactor();

  /// Tool result text that replaces a cleared result.
  static const String placeholder = '[Earlier result omitted to save cost.]';

  /// Stop trimming once estimated tokens are at or under this fraction of
  /// [HistoryPolicy.maxTokens].
  static const double tokenHysteresis = 0.8;

  /// Compacts [entries] under [policy].
  ///
  /// A null [policy], or a policy with no limits, returns [entries] unchanged.
  /// A policy whose [HistoryPolicy.olderTurns] is [OlderTurns.summarize] always
  /// has a limit: [HistoryPolicy.maxTokens], else 6000 estimated tokens.
  /// [fixedChars] is the system text plus tool definitions. It is not part of
  /// the history estimate; when that size alone exceeds [HistoryPolicy.maxTokens]
  /// the result includes [FixedPartsExceedLimit]. When [dropWhenStillOver] is
  /// set and shortening cannot reach the trim target, the oldest unprotected
  /// turns are removed whole until it is met or none remain.
  ///
  /// [carriedChars] is the size of messages sent with the history that are not
  /// entries, such as the summary of earlier conversation. They count toward
  /// the limit, the trim target and [HistoryLimitUnmet], and are never reduced
  /// here.
  HistoryCompaction compact(
    List<HistoryEntry> entries, {
    HistoryPolicy? policy,
    int fixedChars = 0,
    bool dropWhenStillOver = false,
    int carriedChars = 0,
  }) {
    if (policy == null ||
        (policy.olderTurns != OlderTurns.summarize &&
            policy.maxTurns == null &&
            policy.maxTokens == null &&
            policy.staleResultAfterTurns == null)) {
      return HistoryCompaction(
        entries: entries,
        droppedStaleChars: 0,
        droppedTextChars: 0,
      );
    }

    final working = [for (final entry in entries) _Node(entry)];
    final current = _currentTurn(working);
    final protected = _protectedTurns(working, current, policy.keepRecentTurns);

    final staleAfter = policy.staleResultAfterTurns;
    if (staleAfter != null && current != null) {
      for (final node in working) {
        if (protected.contains(node.entry.turn)) continue;
        if (current - node.entry.turn < staleAfter) continue;
        _clearResult(node);
      }
    }

    final maxTurns = policy.maxTurns;
    if (maxTurns != null) {
      final completed = _completedTurns(working, current);
      final excess = completed.length - maxTurns;
      if (excess > 0) {
        final victims = completed
            .where((turn) => !protected.contains(turn))
            .take(excess);
        for (final turn in victims) {
          // Turns over the count leave whole under drop and summarize: a
          // shortened turn is half in and half out, and cannot be summarized.
          _applyOlder(
            working,
            turn,
            policy,
            whole: policy.olderTurns != OlderTurns.shorten,
          );
        }
      }
    }

    final maxTokens = policy.maxTokens ?? _summarizeLimit(policy);
    if (maxTokens != null && _overLimit(working, maxTokens, carriedChars)) {
      for (final node in working) {
        if (_atTarget(working, maxTokens, carriedChars)) break;
        if (node.removed || protected.contains(node.entry.turn)) continue;
        _clearResult(node);
      }
      final stalled = <int>{};
      while (!_atTarget(working, maxTokens, carriedChars)) {
        final turn = _oldestReducible(
          working,
          protected,
          current,
          policy,
          stalled,
        );
        if (turn == null) break;
        final before = _chars(working);
        _applyOlder(
          working,
          turn,
          policy,
          whole: policy.olderTurns == OlderTurns.drop,
        );
        if (_chars(working) >= before) stalled.add(turn);
      }
      if (dropWhenStillOver) {
        while (!_atTarget(working, maxTokens, carriedChars)) {
          final turn = _oldestUnprotected(working, protected, current);
          if (turn == null) break;
          for (final node in working) {
            if (node.entry.turn == turn) node.removed = true;
          }
        }
      }
    }

    final diagnostics = <CostDiagnostic>[];
    if (maxTokens != null) {
      final fixedTokens = fixedChars ~/ 4;
      if (fixedTokens > maxTokens) {
        diagnostics.add(FixedPartsExceedLimit(fixedTokens, maxTokens));
      }
      final protectedTokens =
          (_charsOf(working, protected) + carriedChars) ~/ 4;
      if (protectedTokens > maxTokens) {
        diagnostics.add(HistoryLimitUnmet(protectedTokens, maxTokens));
      }
    }

    final output = [
      for (final node in working)
        if (!node.removed) node.entry,
    ];
    return HistoryCompaction(
      entries: output,
      droppedStaleChars: _toolChars(entries) - _toolChars(output),
      droppedTextChars: _otherChars(entries) - _otherChars(output),
      diagnostics: diagnostics,
    );
  }
}

class _Node {
  _Node(this.entry);

  HistoryEntry entry;
  bool removed = false;
}

int? _currentTurn(List<_Node> nodes) {
  if (nodes.isEmpty) return null;
  var current = nodes.first.entry.turn;
  for (final node in nodes) {
    if (node.entry.turn > current) current = node.entry.turn;
  }
  return current;
}

Set<int> _protectedTurns(List<_Node> nodes, int? current, int keepRecent) {
  final completed = _turnOrder(nodes).where((turn) => turn != current).toList();
  final recent = completed.length <= keepRecent
      ? completed
      : completed.sublist(completed.length - keepRecent);
  return {?current, ...recent};
}

List<int> _completedTurns(List<_Node> nodes, int? current) {
  return [
    for (final turn in _turnOrder(nodes))
      if (turn != current &&
          nodes.any((node) => !node.removed && node.entry.turn == turn))
        turn,
  ];
}

List<int> _turnOrder(List<_Node> nodes) {
  final turns = <int>[];
  for (final node in nodes) {
    if (turns.isEmpty || turns.last != node.entry.turn) {
      turns.add(node.entry.turn);
    }
  }
  return turns;
}

/// Replaces the result of [node] by [HistoryCompactor.placeholder], followed
/// by the outcome when it is known.
///
/// A result that already starts with the placeholder is left as it is, so a
/// later pass does not state the outcome twice. A successful result is JSON
/// and cannot start with it.
void _clearResult(_Node node) {
  final message = node.entry.message;
  if (message.role != MessageRole.tool) return;
  if (message.content?.startsWith(HistoryCompactor.placeholder) ?? false) {
    return;
  }
  final outcome = node.entry.outcome;
  node.entry = HistoryEntry(
    turn: node.entry.turn,
    message: Message(
      role: MessageRole.tool,
      toolCallId: message.toolCallId,
      content:
          '${HistoryCompactor.placeholder}'
          '${outcome == null ? '' : ' Outcome: ${outcomeWord(outcome)}.'}',
    ),
    fullChars: node.entry.fullChars,
    shapedChars: node.entry.shapedChars,
    cleared: true,
    partial: node.entry.partial,
    outcome: outcome,
  );
}

/// Token limit of a policy that summarizes and names none.
int? _summarizeLimit(HistoryPolicy policy) {
  return policy.olderTurns == OlderTurns.summarize ? 6000 : null;
}

/// Reduces [turn]: removed whole, or shortened to a short user and assistant
/// pair under [HistoryPolicy.shortenToChars].
void _applyOlder(
  List<_Node> nodes,
  int turn,
  HistoryPolicy policy, {
  required bool whole,
}) {
  if (whole) {
    for (final node in nodes) {
      if (node.entry.turn == turn) node.removed = true;
    }
    return;
  }
  _shorten(nodes, turn, policy.shortenToChars);
}

void _shorten(List<_Node> nodes, int turn, int limit) {
  final turnNodes = nodes
      .where((node) => !node.removed && node.entry.turn == turn)
      .toList();
  if (turnNodes.isEmpty) return;
  _Node? user;
  _Node? finalAssistant;
  for (final node in turnNodes) {
    final role = node.entry.message.role;
    if (user == null && role == MessageRole.user) user = node;
    if (role == MessageRole.assistant) finalAssistant = node;
  }
  for (final node in turnNodes) {
    if (!identical(node, user) && !identical(node, finalAssistant)) {
      node.removed = true;
    }
  }
  if (user != null) {
    user.entry = _cutEntry(user.entry, limit, keepToolCalls: true);
  }
  if (finalAssistant != null) {
    finalAssistant.entry = _cutEntry(
      finalAssistant.entry,
      limit,
      keepToolCalls: false,
    );
    final message = finalAssistant.entry.message;
    final emptyText = (message.content ?? '').isEmpty;
    final noCalls = (message.toolCalls ?? const []).isEmpty;
    if (emptyText && noCalls) {
      // A turn that ended in a tool call would otherwise leave an assistant
      // message that carries nothing. Every policy drops it.
      finalAssistant.removed = true;
    }
  }
}

HistoryEntry _cutEntry(
  HistoryEntry entry,
  int limit, {
  required bool keepToolCalls,
}) {
  final message = entry.message;
  return HistoryEntry(
    turn: entry.turn,
    message: Message(
      role: message.role,
      content: _cut(message.content, limit),
      toolCalls: keepToolCalls ? message.toolCalls : null,
      toolCallId: message.toolCallId,
    ),
    fullChars: entry.fullChars,
    shapedChars: entry.shapedChars,
    cleared: entry.cleared,
    partial: entry.partial,
    outcome: entry.outcome,
  );
}

String? _cut(String? content, int limit) {
  if (content == null || content.length <= limit) return content;
  return content.substring(0, limit);
}

int? _oldestReducible(
  List<_Node> nodes,
  Set<int> protected,
  int? current,
  HistoryPolicy policy,
  Set<int> stalled,
) {
  for (final turn in _completedTurns(nodes, current)) {
    if (protected.contains(turn) || stalled.contains(turn)) continue;
    if (policy.olderTurns == OlderTurns.drop) return turn;
    if (_shortenWouldChange(nodes, turn, policy.shortenToChars)) return turn;
  }
  return null;
}

/// Oldest completed, unprotected turn with at least one live node, or null.
int? _oldestUnprotected(List<_Node> nodes, Set<int> protected, int? current) {
  for (final turn in _completedTurns(nodes, current)) {
    if (protected.contains(turn)) continue;
    return turn;
  }
  return null;
}

bool _shortenWouldChange(List<_Node> nodes, int turn, int limit) {
  final turnNodes = nodes
      .where((node) => !node.removed && node.entry.turn == turn)
      .toList();
  if (turnNodes.isEmpty) return false;
  _Node? user;
  _Node? finalAssistant;
  for (final node in turnNodes) {
    final role = node.entry.message.role;
    if (user == null && role == MessageRole.user) user = node;
    if (role == MessageRole.assistant) finalAssistant = node;
  }
  for (final node in turnNodes) {
    if (!identical(node, user) && !identical(node, finalAssistant)) return true;
  }
  if (user != null && (user.entry.message.content?.length ?? 0) > limit) {
    return true;
  }
  final assistant = finalAssistant?.entry.message;
  if (assistant == null) return false;
  if ((assistant.content?.length ?? 0) > limit) return true;
  final calls = assistant.toolCalls;
  return calls != null && calls.isNotEmpty;
}

bool _overLimit(List<_Node> nodes, int maxTokens, int carriedChars) {
  return (_chars(nodes) + carriedChars) / 4 > maxTokens;
}

bool _atTarget(List<_Node> nodes, int maxTokens, int carriedChars) {
  return (_chars(nodes) + carriedChars) / 4 <=
      maxTokens * HistoryCompactor.tokenHysteresis;
}

int _charsOf(List<_Node> nodes, Set<int> turns) {
  var chars = 0;
  for (final node in nodes) {
    if (node.removed || !turns.contains(node.entry.turn)) continue;
    chars += _entryChars(node.entry);
  }
  return chars;
}

int _chars(List<_Node> nodes) {
  var chars = 0;
  for (final node in nodes) {
    if (node.removed) continue;
    chars += _entryChars(node.entry);
  }
  return chars;
}

int _entryChars(HistoryEntry entry) {
  var chars = entry.message.content?.length ?? 0;
  final calls = entry.message.toolCalls;
  if (calls != null) {
    for (final call in calls) {
      chars += call.argumentsJson.length;
    }
  }
  return chars;
}

int _toolChars(List<HistoryEntry> entries) {
  var chars = 0;
  for (final entry in entries) {
    if (entry.message.role == MessageRole.tool) {
      chars += entry.message.content?.length ?? 0;
    }
  }
  return chars;
}

int _otherChars(List<HistoryEntry> entries) {
  var chars = 0;
  for (final entry in entries) {
    chars += _entryChars(entry);
    if (entry.message.role == MessageRole.tool) {
      chars -= entry.message.content?.length ?? 0;
    }
  }
  return chars;
}
