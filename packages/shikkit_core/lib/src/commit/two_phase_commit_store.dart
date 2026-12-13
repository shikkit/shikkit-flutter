import 'dart:async';
import 'dart:math';

import '../cost/cost_controls.dart';
import 'commit_ledger.dart';
import 'fingerprint.dart';

/// Where one draft sits in the prepare → commit lifecycle.
enum CommitPhase {
  /// Prepared, and the snapshot still matches.
  ready,

  /// The snapshot drifted. Submission is refused until a new prepare.
  changesDetected,

  /// A submission is in flight.
  submitting,

  /// Execution ended without a definitive result.
  outcomeUnknown,

  /// The host accepted this draft.
  committed,

  /// The host definitively rejected this draft.
  failed,
}

/// Result of [TwoPhaseCommitStore.submit].
class CommitOutcome {
  /// Creates an outcome. [status] is [CommitStatus.committed],
  /// [CommitStatus.failed], or [CommitStatus.unknown].
  const CommitOutcome({required this.status, this.resultReference});

  /// Definitive or unknown execution result.
  final CommitStatus status;

  /// Host reference when [status] is [CommitStatus.committed].
  final String? resultReference;
}

/// Prepare → commit lifecycle for one kind of confirmable action.
///
/// [TSnapshot] is whatever the host reads to detect drift. [TDraft] is the
/// value handed to the host executor. The string passed to [buildDraft] as
/// `idempotencyToken` is also the draft id accepted by [phaseOf], [peek],
/// and [submit].
///
/// One token is minted per draft and reused for every retry of that draft.
/// A committed record inside [duplicateWindow] short-circuits execution.
/// A thrown or non-definitive executor result becomes
/// [CommitPhase.outcomeUnknown], never [CommitPhase.failed].
class TwoPhaseCommitStore<TSnapshot, TDraft> {
  /// Creates a store.
  ///
  /// [ledger] defaults to a fresh [MemoryCommitLedger]. [duplicateWindow]
  /// defaults to 30 minutes. [onDiagnostic] receives ledger failures and
  /// fingerprint failures. A throwing [fingerprintOf] is reported and then
  /// rethrown.
  TwoPhaseCommitStore({
    required Future<TSnapshot> Function() readSnapshot,
    required String Function(TSnapshot snapshot) fingerprintOf,
    required TDraft Function(
      TSnapshot snapshot,
      String fingerprint,
      String idempotencyToken,
    )
    buildDraft,
    required DateTime Function() clock,
    required Duration ttl,
    Duration duplicateWindow = const Duration(minutes: 30),
    CommitLedger? ledger,
    this.onDiagnostic,
  }) : _readSnapshot = readSnapshot,
       _fingerprintOf = fingerprintOf,
       _buildDraft = buildDraft,
       _clock = clock,
       _ttl = ttl,
       _duplicateWindow = duplicateWindow,
       _ledger = ledger ?? MemoryCommitLedger();

  /// Called with ledger and fingerprint failures. A throw here is ignored.
  final void Function(CostDiagnostic diagnostic)? onDiagnostic;

  final Future<TSnapshot> Function() _readSnapshot;
  final String Function(TSnapshot snapshot) _fingerprintOf;
  final TDraft Function(
    TSnapshot snapshot,
    String fingerprint,
    String idempotencyToken,
  )
  _buildDraft;
  final DateTime Function() _clock;
  final Duration _ttl;
  final Duration _duplicateWindow;
  final CommitLedger _ledger;
  final Random _random = Random.secure();
  final Map<String, _Entry<TDraft>> _byId = {};
  final Map<String, String> _idByHash = {};

  /// Reads a snapshot, fingerprints it, and stores a draft.
  ///
  /// An in-flight or unknown draft for the same fingerprint is returned
  /// unchanged, token included. A committed record still inside
  /// [duplicateWindow] is returned in [CommitPhase.committed]. Otherwise a
  /// new token replaces any ready draft with the same fingerprint.
  Future<TDraft> prepare() async {
    final snapshot = await _readSnapshot();
    final fingerprint = _fingerprintOrThrow(snapshot);
    final hash = canonicalFingerprintHash(fingerprint);
    final now = _clock();
    final record = await _findLedger(hash);
    final live = _live(_idByHash[hash]);

    if (live != null &&
        (live.phase == CommitPhase.submitting ||
            live.phase == CommitPhase.outcomeUnknown)) {
      return live.draft;
    }
    if (live != null &&
        live.phase == CommitPhase.committed &&
        _inWindow(live.updatedAt, now)) {
      return live.draft;
    }
    if (record != null &&
        (record.status == CommitStatus.submitting ||
            record.status == CommitStatus.unknown) &&
        live == null) {
      return _remember(
        snapshot: snapshot,
        fingerprint: fingerprint,
        hash: hash,
        token: record.idempotencyKey,
        now: now,
        phase: record.status == CommitStatus.unknown
            ? CommitPhase.outcomeUnknown
            : CommitPhase.submitting,
        resultReference: record.resultReference,
      );
    }
    if (record != null &&
        record.status == CommitStatus.committed &&
        _inWindow(record.updatedAt, now) &&
        (live == null || live.phase != CommitPhase.committed)) {
      if (live != null && live.phase == CommitPhase.ready) {
        _byId.remove(live.draftId);
      }
      return _remember(
        snapshot: snapshot,
        fingerprint: fingerprint,
        hash: hash,
        token: record.idempotencyKey,
        now: now,
        phase: CommitPhase.committed,
        resultReference: record.resultReference,
        updatedAt: record.updatedAt,
      );
    }

    if (live != null && live.phase == CommitPhase.ready) {
      _byId.remove(live.draftId);
    }
    return _remember(
      snapshot: snapshot,
      fingerprint: fingerprint,
      hash: hash,
      token: _token(),
      now: now,
      phase: CommitPhase.ready,
    );
  }

  /// Phase of [draftId], or throws [StateError] when it is missing or expired.
  CommitPhase phaseOf(String draftId) {
    final entry = _live(draftId);
    if (entry == null) throw StateError('draft not found');
    return entry.phase;
  }

  /// The draft for [draftId], or null when it is missing or expired.
  TDraft? peek(String draftId) => _live(draftId)?.draft;

  /// Submits [draftId].
  ///
  /// Concurrent calls for one draft share a single in-flight future.
  /// [execute] receives the draft and the token minted at prepare. A throw
  /// from [execute], or a [CommitStatus.unknown] result, is stored as
  /// [CommitPhase.outcomeUnknown]. A snapshot drift throws [StateError] and
  /// leaves the draft in [CommitPhase.changesDetected] until a later
  /// [prepare]. Missing and expired drafts throw [StateError].
  Future<CommitOutcome> submit(
    String draftId,
    Future<CommitOutcome> Function(TDraft draft, String idempotencyToken)
    execute,
  ) {
    final entry = _byId[draftId];
    if (entry == null || _expired(entry)) {
      return Future<CommitOutcome>.error(StateError('draft not found'));
    }
    final pending = entry.inFlight;
    if (pending != null) return pending;
    final future = _submit(entry, execute);
    entry.inFlight = future;
    unawaited(
      future.then<void>(
        (_) => _clearInFlight(entry, future),
        onError: (Object _, StackTrace _) => _clearInFlight(entry, future),
      ),
    );
    return future;
  }

  void _clearInFlight(_Entry<TDraft> entry, Future<CommitOutcome> future) {
    if (identical(entry.inFlight, future)) entry.inFlight = null;
  }

  Future<CommitOutcome> _submit(
    _Entry<TDraft> entry,
    Future<CommitOutcome> Function(TDraft draft, String idempotencyToken)
    execute,
  ) async {
    if (_expired(entry)) throw StateError('draft not found');
    if (entry.phase == CommitPhase.changesDetected) {
      throw StateError('changes detected');
    }
    if (entry.phase == CommitPhase.failed) {
      return CommitOutcome(
        status: CommitStatus.failed,
        resultReference: entry.resultReference,
      );
    }
    if (entry.phase == CommitPhase.committed) {
      return CommitOutcome(
        status: CommitStatus.committed,
        resultReference: entry.resultReference,
      );
    }

    final record = await _findLedger(entry.fingerprintHash);
    if (record != null &&
        record.status == CommitStatus.committed &&
        (_sameAttempt(record, entry) ||
            _inWindow(record.updatedAt, _clock()))) {
      entry.phase = CommitPhase.committed;
      entry.resultReference = record.resultReference;
      entry.updatedAt = record.updatedAt;
      return CommitOutcome(
        status: CommitStatus.committed,
        resultReference: record.resultReference,
      );
    }

    final snapshot = await _readSnapshot();
    final fingerprint = _fingerprintOrThrow(snapshot);
    if (fingerprint != entry.fingerprint) {
      entry.phase = CommitPhase.changesDetected;
      throw StateError('changes detected');
    }

    entry.phase = CommitPhase.submitting;
    await _putLedger(entry, CommitStatus.submitting, null);

    try {
      final outcome = await execute(entry.draft, entry.idempotencyToken);
      switch (outcome.status) {
        case CommitStatus.committed:
          entry.phase = CommitPhase.committed;
          entry.resultReference = outcome.resultReference;
          await _putLedger(
            entry,
            CommitStatus.committed,
            outcome.resultReference,
          );
          return outcome;
        case CommitStatus.failed:
          entry.phase = CommitPhase.failed;
          entry.resultReference = outcome.resultReference;
          await _putLedger(entry, CommitStatus.failed, outcome.resultReference);
          return outcome;
        case CommitStatus.unknown:
        case CommitStatus.submitting:
          entry.phase = CommitPhase.outcomeUnknown;
          await _putLedger(entry, CommitStatus.unknown, null);
          return const CommitOutcome(status: CommitStatus.unknown);
      }
    } catch (_) {
      entry.phase = CommitPhase.outcomeUnknown;
      await _putLedger(entry, CommitStatus.unknown, null);
      return const CommitOutcome(status: CommitStatus.unknown);
    }
  }

  TDraft _remember({
    required TSnapshot snapshot,
    required String fingerprint,
    required String hash,
    required String token,
    required DateTime now,
    required CommitPhase phase,
    String? resultReference,
    DateTime? updatedAt,
  }) {
    final draft = _buildDraft(snapshot, fingerprint, token);
    final entry = _Entry<TDraft>(
      draftId: token,
      idempotencyToken: token,
      fingerprint: fingerprint,
      fingerprintHash: hash,
      draft: draft,
      createdAt: now,
      updatedAt: updatedAt ?? now,
      phase: phase,
      resultReference: resultReference,
    );
    _byId[token] = entry;
    _idByHash[hash] = token;
    return draft;
  }

  _Entry<TDraft>? _live(String? draftId) {
    if (draftId == null) return null;
    final entry = _byId[draftId];
    if (entry == null || _expired(entry)) return null;
    return entry;
  }

  bool _expired(_Entry<TDraft> entry) {
    return !_clock().isBefore(entry.createdAt.add(_ttl));
  }

  bool _inWindow(DateTime updatedAt, DateTime now) {
    return !now.isAfter(updatedAt.add(_duplicateWindow));
  }

  bool _sameAttempt(CommitRecord record, _Entry<TDraft> entry) {
    return record.idempotencyKey == entry.idempotencyToken ||
        record.draftId == entry.draftId;
  }

  String _fingerprintOrThrow(TSnapshot snapshot) {
    try {
      return _fingerprintOf(snapshot);
    } catch (error) {
      _report(FingerprintFailed(error));
      rethrow;
    }
  }

  Future<CommitRecord?> _findLedger(String hash) async {
    try {
      return await _ledger.find(hash);
    } catch (error) {
      _report(CommitLedgerFailed(error, operation: 'find'));
      return null;
    }
  }

  Future<void> _putLedger(
    _Entry<TDraft> entry,
    CommitStatus status,
    String? resultReference,
  ) async {
    final now = _clock();
    entry.updatedAt = now;
    try {
      await _ledger.put(
        CommitRecord(
          fingerprintHash: entry.fingerprintHash,
          idempotencyKey: entry.idempotencyToken,
          draftId: entry.draftId,
          status: status,
          resultReference: resultReference,
          updatedAt: now,
        ),
      );
    } catch (error) {
      _report(CommitLedgerFailed(error, operation: 'put'));
    }
  }

  void _report(CostDiagnostic diagnostic) {
    final callback = onDiagnostic;
    if (callback == null) return;
    try {
      callback(diagnostic);
    } catch (_) {}
  }

  String _token() {
    final buffer = StringBuffer();
    for (var i = 0; i < 16; i++) {
      buffer.write(_random.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }
}

class _Entry<TDraft> {
  _Entry({
    required this.draftId,
    required this.idempotencyToken,
    required this.fingerprint,
    required this.fingerprintHash,
    required this.draft,
    required this.createdAt,
    required this.updatedAt,
    required this.phase,
    this.resultReference,
  });

  final String draftId;
  final String idempotencyToken;
  final String fingerprint;
  final String fingerprintHash;
  final TDraft draft;
  final DateTime createdAt;
  DateTime updatedAt;
  CommitPhase phase;
  String? resultReference;
  Future<CommitOutcome>? inFlight;
}
