import 'dart:async';
import 'dart:convert';

import '../cost/cost_controls.dart';
import '../provider/openai_compatible_provider.dart';
import 'relay_usage.dart';

/// How long one usable allowance answer stays fresh: 5 minutes.
Duration relayAllowancesFreshFor = const Duration(minutes: 5);

/// The one budget of one read, retry included: 3 seconds.
Duration relayAllowancesReadBudget = const Duration(seconds: 3);

/// How long the kit waits after an unusable or disabled answer: 30 seconds.
Duration relayAllowancesFailureWait = const Duration(seconds: 30);

/// Wall clock used for the due rule and answer ages.
DateTime Function() relayAllowancesClock = DateTime.now;

/// State of one conversation's allowance list.
///
/// A drop replaces the whole object, so a read already in flight writes only
/// into the object it started with. Once replaced, nobody reads it again.
class RelayAllowanceState {
  /// Action names the relay says are switched off.
  Set<String> off = <String>{};

  /// The relay answered that the whole assistant is disabled.
  bool allOff = false;

  /// Time of the last usable answer.
  DateTime? readAt;

  /// Time of the last unusable or disabled answer.
  DateTime? failedAt;

  /// The relay answered 404; no more reads in this conversation.
  bool notOffered = false;

  /// The one read in progress, or null.
  Future<void>? inFlight;

  /// Diagnostic causes already reported for this state.
  final Set<String> reported = <String>{};

  int _lastAppliedSeq = 0;

  /// Whether [name] is allowed by the cached list.
  bool allows(String name) => !allOff && !off.contains(name);
}

/// Reads and caches the relay's switched-off action list for one conversation.
class RelayAllowances {
  /// Creates a reader over [provider], reporting causes to [onDiagnostic].
  ///
  /// [switchesActions] controls whether an answer also updates the
  /// switched-off action list and reports diagnostics for it.
  RelayAllowances({
    required this.provider,
    this.onDiagnostic,
    this.switchesActions = true,
  });

  /// Provider that sends the request.
  final OpenAiCompatibleProvider provider;

  /// Diagnostics sink, taken from [CostControls.onDiagnostic].
  final void Function(CostDiagnostic diagnostic)? onDiagnostic;

  /// Whether an answer updates the switched-off action list.
  final bool switchesActions;

  RelayAllowanceState _state = RelayAllowanceState();

  final StreamController<void> _changes = StreamController<void>.broadcast();

  var _nextSeq = 0;

  /// The current chat state.
  RelayAllowanceState get state => _state;

  /// Tells listeners that a usable answer, a disabled answer, a 404 or a drop
  /// changed what is off.
  Stream<void> get changes => _changes.stream;

  /// Whether [name] is allowed by the cached list.
  bool allows(String name) => _state.allows(name);

  /// Reads the list if it is due, returning the shared in-flight future or
  /// starting one. Null when nothing is due (no asynchronous step).
  Future<void>? readIfDue() {
    final state = _state;
    if (state.notOffered) return null;
    final inFlight = state.inFlight;
    if (inFlight != null) return inFlight;
    if (!_isDue(state)) return null;
    final completer = Completer<void>();
    state.inFlight = completer.future;
    unawaited(_readList(state, completer));
    return completer.future;
  }

  bool _isDue(RelayAllowanceState state) {
    final now = relayAllowancesClock();
    final failedAt = state.failedAt;
    if (failedAt != null) {
      if (!_reached(now, failedAt, relayAllowancesFailureWait)) return false;
    } else {
      final readAt = state.readAt;
      if (readAt != null && !_reached(now, readAt, relayAllowancesFreshFor)) {
        return false;
      }
    }
    return true;
  }

  /// Reads the relay's usage share with one new request.
  ///
  /// Null for every answer that is not usable. Never throws.
  Future<RelayUsage?> readUsage() async {
    final state = _state;
    if (state.notOffered) return null;
    final seq = ++_nextSeq;
    Completer<void>? completer;
    if (state.inFlight == null && _isDue(state)) {
      completer = Completer<void>();
      state.inFlight = completer.future;
    }
    try {
      final outcome = await _fetch();
      if (!identical(state, _state)) return null;
      if (switchesActions) {
        _applyOutcome(state, outcome, seq);
      } else if (outcome.kind == _ReadKind.notOffered) {
        state.notOffered = true;
      }
      if (outcome.kind != _ReadKind.usable || state.notOffered) return null;
      return outcome.usage;
    } catch (_) {
      return null;
    } finally {
      if (completer != null) {
        if (identical(state.inFlight, completer.future)) {
          state.inFlight = null;
        }
        if (!completer.isCompleted) completer.complete();
      }
    }
  }

  /// Replaces the chat state and tells listeners.
  void drop() {
    _state = RelayAllowanceState();
    _notify();
  }

  /// Closes the changes stream.
  void dispose() {
    if (!_changes.isClosed) _changes.close();
  }

  Future<void> _readList(
    RelayAllowanceState state,
    Completer<void> completer,
  ) async {
    final seq = ++_nextSeq;
    final outcome = await _fetch();
    _applyOutcome(state, outcome, seq);
    if (identical(state.inFlight, completer.future)) state.inFlight = null;
    if (!completer.isCompleted) completer.complete();
  }

  Future<_ReadOutcome> _fetch() async {
    final abort = Completer<void>();
    final deadline = Completer<void>();
    final timer = Timer(relayAllowancesReadBudget, () {
      if (!abort.isCompleted) abort.complete();
      if (!deadline.isCompleted) deadline.complete();
    });
    _ReadOutcome outcome;
    try {
      final perform = _performRead(
        abort.future,
      ).catchError((Object _) => const _ReadOutcome.noAnswer());
      final result = await Future.any<Object?>([
        perform,
        deadline.future.then((_) => _deadline),
      ]);
      outcome = identical(result, _deadline)
          ? const _ReadOutcome.noAnswer()
          : result as _ReadOutcome;
    } catch (_) {
      outcome = const _ReadOutcome.noAnswer();
    } finally {
      timer.cancel();
      if (!abort.isCompleted) abort.complete();
    }
    return outcome;
  }

  void _applyOutcome(RelayAllowanceState state, _ReadOutcome outcome, int seq) {
    if (state.notOffered) return;
    if (outcome.kind == _ReadKind.notOffered) {
      state._lastAppliedSeq = seq;
      _apply(state, outcome);
      return;
    }
    if (seq <= state._lastAppliedSeq) return;
    state._lastAppliedSeq = seq;
    _apply(state, outcome);
  }

  Future<_ReadOutcome> _performRead(Future<void> abort) async {
    var answer = await getAllowances(provider, refresh: false, abort: abort);
    if (answer is AllowanceListAnswered && answer.statusCode == 401) {
      answer = await getAllowances(provider, refresh: true, abort: abort);
    }
    switch (answer) {
      case AllowanceListNoToken():
        return const _ReadOutcome.unusable(
          'no_sign_in',
          'No sign-in for allowances.',
        );
      case AllowanceListNoAnswer():
        return const _ReadOutcome.unusable(
          'no_answer',
          'No answer for allowances.',
        );
      case AllowanceListTooLarge():
        return const _ReadOutcome.unusable(
          'too_large',
          'Allowances answer is too large.',
        );
      case AllowanceListAnswered(:final statusCode, :final body):
        if (statusCode == 200) return _parseAllowances(body);
        if (statusCode == 503 && _isAssistantDisabled(body)) {
          return const _ReadOutcome.disabled();
        }
        if (statusCode == 404) return const _ReadOutcome.notOffered();
        return _ReadOutcome.unusable(
          'http_$statusCode',
          'Allowances request failed with HTTP $statusCode.',
        );
    }
  }

  _ReadOutcome _parseAllowances(String body) {
    Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      return const _ReadOutcome.unusable(
        'shape',
        'Allowances answer has another shape.',
      );
    }
    if (decoded is! Map) {
      return const _ReadOutcome.unusable(
        'shape',
        'Allowances answer has another shape.',
      );
    }
    final list = decoded['actions_off'];
    if (list is! List) {
      return const _ReadOutcome.unusable(
        'shape',
        'Allowances answer has another shape.',
      );
    }
    final names = <String>{};
    for (final item in list) {
      if (item is! String) {
        return const _ReadOutcome.unusable(
          'shape',
          'Allowances answer has another shape.',
        );
      }
      names.add(item);
    }
    return _ReadOutcome.usable(names, usage: _parseUsage(decoded['usage']));
  }

  RelayUsage? _parseUsage(Object? raw) {
    if (raw is! Map) return null;
    final percent = raw['used_percent'];
    final int usedPercent;
    if (percent is int) {
      usedPercent = percent;
    } else if (percent is double) {
      if (!percent.isFinite || percent != percent.truncateToDouble()) {
        return null;
      }
      usedPercent = percent.toInt();
    } else {
      return null;
    }
    if (usedPercent < 0 || usedPercent > 100) return null;
    final resetsRaw = raw['resets_at'];
    if (resetsRaw is! String) return null;
    final resetsAt = DateTime.tryParse(resetsRaw);
    if (resetsAt == null || !resetsAt.isUtc) return null;
    if (!resetsAt.isAfter(relayAllowancesClock())) return null;
    return RelayUsage(usedPercent: usedPercent, resetsAt: resetsAt);
  }

  bool _isAssistantDisabled(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map) return false;
      final error = decoded['error'];
      return error is Map && error['code'] == 'assistant_disabled';
    } catch (_) {
      return false;
    }
  }

  void _apply(RelayAllowanceState state, _ReadOutcome outcome) {
    final now = relayAllowancesClock();
    switch (outcome.kind) {
      case _ReadKind.usable:
        final oldOff = Set<String>.of(state.off);
        final oldAllOff = state.allOff;
        state
          ..off = Set<String>.from(outcome.off!)
          ..allOff = false
          ..readAt = now
          ..failedAt = null;
        if (oldAllOff || !_sameSet(oldOff, state.off)) _notifyIfCurrent(state);
      case _ReadKind.disabled:
        final oldAllOff = state.allOff;
        state
          ..allOff = true
          ..failedAt = now;
        if (!oldAllOff) _notifyIfCurrent(state);
      case _ReadKind.notOffered:
        state
          ..off = <String>{}
          ..allOff = false
          ..readAt = null
          ..failedAt = now
          ..notOffered = true;
        _report(
          state,
          'not_offered',
          'Allowances are not offered by this relay.',
        );
        _notifyIfCurrent(state);
      case _ReadKind.unusable:
        state.failedAt = now;
        _report(state, outcome.cause!, outcome.message!);
    }
  }

  void _report(RelayAllowanceState state, String cause, String message) {
    if (!state.reported.add(cause)) return;
    final callback = onDiagnostic;
    if (callback == null) return;
    try {
      callback(AvailabilityFailed('allowances', StateError(message)));
    } catch (_) {
      // A host listener must not break the chat.
    }
  }

  void _notifyIfCurrent(RelayAllowanceState state) {
    if (!identical(_state, state)) return;
    _notify();
  }

  void _notify() {
    if (!_changes.isClosed) _changes.add(null);
  }
}

const Object _deadline = Object();

bool _sameSet(Set<String> a, Set<String> b) {
  if (a.length != b.length) return false;
  for (final item in a) {
    if (!b.contains(item)) return false;
  }
  return true;
}

bool _reached(DateTime now, DateTime at, Duration wait) {
  final age = now.difference(at);
  return age.isNegative || age >= wait;
}

enum _ReadKind { usable, disabled, notOffered, unusable }

class _ReadOutcome {
  const _ReadOutcome._(
    this.kind, {
    this.off,
    this.usage,
    this.cause,
    this.message,
  });

  const _ReadOutcome.usable(Set<String> off, {RelayUsage? usage})
    : this._(_ReadKind.usable, off: off, usage: usage);

  const _ReadOutcome.disabled() : this._(_ReadKind.disabled);

  const _ReadOutcome.notOffered() : this._(_ReadKind.notOffered);

  const _ReadOutcome.unusable(String cause, String message)
    : this._(_ReadKind.unusable, cause: cause, message: message);

  const _ReadOutcome.noAnswer()
    : this._(
        _ReadKind.unusable,
        cause: 'no_answer',
        message: 'No answer for allowances.',
      );

  final _ReadKind kind;
  final Set<String>? off;
  final RelayUsage? usage;
  final String? cause;
  final String? message;
}
