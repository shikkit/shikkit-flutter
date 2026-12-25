/// One call taken from a user's allowance. [giveBack] returns it when the
/// request that took it is not accepted.
final class GraceReservation {
  GraceReservation._(this._allowance);

  final _Allowance _allowance;
  bool _returned = false;

  /// Puts the call back on the allowance it came from, once. That is the
  /// same allowance even when the user has been given a newer one since, so
  /// a returned call never refills the newer one.
  void giveBack() {
    if (_returned) return;
    _returned = true;
    _allowance.callsLeft += 1;
  }
}

/// Turn grace: the follow-up requests a user may send after one accepted
/// user message, even once the user is over the limit.
///
/// There is at most one allowance per user. It starts when a user message
/// is accepted and lasts [window]; it holds [calls] follow-ups. A new
/// accepted user message replaces it, never adds to it. Everything is in
/// memory: a restart loses it.
final class TurnGrace {
  TurnGrace({required this.calls, required this.window});

  /// Follow-ups one allowance holds. `0` turns turn grace off.
  final int calls;

  /// How long an allowance lasts.
  final Duration window;

  /// Live allowances, oldest first.
  final Map<String, _Allowance> _allowances = {};

  /// Gives [userId] a new allowance that starts at [now], replacing any
  /// earlier one. Does nothing when [calls] is `0`.
  void start(String userId, DateTime now) {
    if (calls == 0) return;
    _allowances.remove(userId);
    // Allowances are inserted in start order, so the expired ones are at
    // the front: drop them and stop at the first that is still live.
    while (_allowances.isNotEmpty && _expired(_allowances.values.first, now)) {
      _allowances.remove(_allowances.keys.first);
    }
    _allowances[userId] = _Allowance(now, calls);
  }

  /// Takes one call of the user's allowance at [now], or returns null when
  /// the user has none that is still valid with a call left. An allowance
  /// is valid up to exactly [window] after it started.
  GraceReservation? reserve(String userId, DateTime now) {
    final allowance = _allowances[userId];
    if (allowance == null) return null;
    if (_expired(allowance, now)) {
      _allowances.remove(userId);
      return null;
    }
    if (allowance.callsLeft == 0) return null;
    allowance.callsLeft -= 1;
    return GraceReservation._(allowance);
  }

  bool _expired(_Allowance allowance, DateTime now) =>
      now.difference(allowance.startedAt) > window;
}

final class _Allowance {
  _Allowance(this.startedAt, this.callsLeft);

  /// When the user message that started this allowance was admitted (UTC).
  final DateTime startedAt;

  /// Follow-ups still accepted on it.
  int callsLeft;
}
