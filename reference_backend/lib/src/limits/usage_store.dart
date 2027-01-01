/// Result of asking to spend from a user's window.
sealed class Admission {
  const Admission();
}

/// A slot was reserved. The request must end in [UsageStore.record] or
/// [UsageStore.release].
final class Admitted extends Admission {
  /// An allowed admission.
  const Admitted();
}

/// The user is at or over [limit](UsageStore.admit) for this window.
final class RefusedLimit extends Admission {
  /// [resetAt] is the UTC end of the current window.
  RefusedLimit(this.resetAt);

  /// When the next window starts and usage returns to zero.
  final DateTime resetAt;
}

/// This user already has [maxConcurrent](UsageStore.admit) requests in flight.
final class RefusedConcurrent extends Admission {
  /// A concurrency refusal.
  const RefusedConcurrent();
}

/// Per-user token accounting.
///
/// [admit] allows when `used < limit` and `inFlight < maxConcurrent`.
/// Windows are UTC-aligned: `windowStart = floor(now / window) * window`.
/// [RefusedLimit.resetAt] is `windowStart + window`.
abstract interface class UsageStore {
  /// Reserves an in-flight slot, or refuses.
  Future<Admission> admit(
    String userId,
    DateTime now, {
    required int limitTokens,
    required Duration window,
    required int maxConcurrent,
  });

  /// Adds [tokens] to the window that contains [now] and frees one slot.
  Future<void> record(
    String userId,
    int tokens,
    DateTime now, {
    required Duration window,
  });

  /// Frees one slot without adding tokens.
  Future<void> release(String userId);
}

/// Reads the tokens a user has used in one window.
///
/// Stores that can tell what a user has used implement this beside
/// [UsageStore]. Stores written before it do not have to.
abstract interface class UsageReader {
  /// Tokens [userId] used in the window containing [now], or 0 when unknown.
  Future<int> usedTokens(
    String userId,
    DateTime now, {
    required Duration window,
  });
}

/// Tokens [userId] used in the UTC window containing [now], from [ledger].
///
/// Returns 0 for an unknown user or an empty window. Adds nothing to the
/// counters and takes no slot.
int usedTokensInLedger(
  UsageLedger ledger,
  String userId,
  DateTime now, {
  required Duration window,
}) {
  final user = ledger._users[userId];
  if (user == null) return 0;
  final start = windowStart(now, window);
  return user.used[_key(window, start)] ?? 0;
}

/// UTC window start. A timestamp exactly on a boundary belongs to the new
/// window.
DateTime windowStart(DateTime now, Duration window) {
  final utc = now.toUtc();
  final size = window.inMicroseconds;
  final start = (utc.microsecondsSinceEpoch ~/ size) * size;
  return DateTime.fromMicrosecondsSinceEpoch(start, isUtc: true);
}

/// In-memory counters shared by [MemoryUsageStore] and [FileUsageStore].
final class UsageLedger {
  /// Empty counters.
  UsageLedger();

  final Map<String, _UserUsage> _users = {};

  /// Synchronous admission. Safe to call without an interleaving await.
  Admission admit(
    String userId,
    DateTime now, {
    required int limitTokens,
    required Duration window,
    required int maxConcurrent,
  }) {
    final user = _users.putIfAbsent(userId, _UserUsage.new);
    final start = windowStart(now, window);
    final used = user.used[_key(window, start)] ?? 0;
    if (used >= limitTokens) {
      return RefusedLimit(start.add(window));
    }
    if (user.inFlight >= maxConcurrent) {
      return const RefusedConcurrent();
    }
    user.inFlight += 1;
    return const Admitted();
  }

  /// Adds tokens in the window containing [now] and frees one slot.
  void record(
    String userId,
    int tokens,
    DateTime now, {
    required Duration window,
  }) {
    final user = _users.putIfAbsent(userId, _UserUsage.new);
    final start = windowStart(now, window);
    final key = _key(window, start);
    user.used[key] = (user.used[key] ?? 0) + tokens;
    if (user.inFlight > 0) user.inFlight -= 1;
  }

  /// Frees one slot. Unknown users are ignored.
  void release(String userId) {
    final user = _users[userId];
    if (user == null) return;
    if (user.inFlight > 0) user.inFlight -= 1;
  }

  /// JSON snapshot. Contains counters only.
  Map<String, Object?> toJson() {
    return {
      'users': {
        for (final entry in _users.entries)
          entry.key: {
            'inFlight': entry.value.inFlight,
            'usage': entry.value.used,
          },
      },
    };
  }

  /// Restores [toJson]. `inFlight` is validated but not restored: a count in
  /// a file belongs to a process that no longer exists, so every user starts
  /// at zero in flight. Token usage is restored. Throws [FormatException]
  /// when the snapshot is not valid.
  factory UsageLedger.fromJson(Map<String, Object?> json) {
    final ledger = UsageLedger();
    final users = json['users'];
    if (users == null) return ledger;
    if (users is! Map) {
      throw const FormatException('usage snapshot is not valid');
    }
    for (final entry in users.entries) {
      final id = entry.key;
      final value = entry.value;
      if (id is! String || value is! Map) {
        throw const FormatException('usage snapshot is malformed');
      }
      final user = _UserUsage();
      final inFlight = value['inFlight'];
      if (inFlight is! int || inFlight < 0) {
        throw const FormatException('usage snapshot inFlight is invalid');
      }
      final usage = value['usage'];
      if (usage is! Map) {
        throw const FormatException('usage snapshot usage is invalid');
      }
      for (final used in usage.entries) {
        final tokens = used.value;
        if (used.key is! String || tokens is! int || tokens < 0) {
          throw const FormatException('usage snapshot window is corrupt');
        }
        user.used[used.key as String] = tokens;
      }
      ledger._users[id] = user;
    }
    return ledger;
  }
}

String _key(Duration window, DateTime start) {
  return '${window.inMicroseconds}:${start.microsecondsSinceEpoch}';
}

final class _UserUsage {
  int inFlight = 0;
  final Map<String, int> used = {};
}
