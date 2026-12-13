/// Latest known outcome of one commit attempt.
enum CommitStatus {
  /// Execution has started and has not returned.
  submitting,

  /// The host may have accepted the attempt, but the response was lost.
  unknown,

  /// The host accepted the attempt.
  committed,

  /// The host definitively rejected the attempt.
  failed,
}

/// One ledger row, keyed by [fingerprintHash].
///
/// The raw fingerprint is never stored. [resultReference] is the host's
/// reference after [CommitStatus.committed].
class CommitRecord {
  /// Creates a row for [fingerprintHash].
  const CommitRecord({
    required this.fingerprintHash,
    required this.idempotencyKey,
    required this.draftId,
    required this.status,
    this.resultReference,
    required this.updatedAt,
  });

  /// SHA-256 hex of the canonical fingerprint. Not the raw fingerprint.
  final String fingerprintHash;

  /// Token sent to the host. Stable across retries of one draft.
  final String idempotencyKey;

  /// Draft this attempt belongs to.
  final String draftId;

  /// Latest known outcome.
  final CommitStatus status;

  /// Host reference after [CommitStatus.committed].
  final String? resultReference;

  /// When [status] was last written. Compared with the duplicate window.
  final DateTime updatedAt;

  @override
  bool operator ==(Object other) {
    return other is CommitRecord &&
        other.fingerprintHash == fingerprintHash &&
        other.idempotencyKey == idempotencyKey &&
        other.draftId == draftId &&
        other.status == status &&
        other.resultReference == resultReference &&
        other.updatedAt == updatedAt;
  }

  @override
  int get hashCode => Object.hash(
    fingerprintHash,
    idempotencyKey,
    draftId,
    status,
    resultReference,
    updatedAt,
  );
}

/// Index of commit attempts keyed by fingerprint hash.
///
/// [find] and [put] may throw. Callers report that through their diagnostic
/// callback and treat a failed [find] as "not recorded".
abstract interface class CommitLedger {
  /// The row for [fingerprintHash], or null when this fingerprint is new.
  Future<CommitRecord?> find(String fingerprintHash);

  /// Inserts or replaces the row for [CommitRecord.fingerprintHash].
  Future<void> put(CommitRecord record);
}

/// Process-local [CommitLedger].
class MemoryCommitLedger implements CommitLedger {
  final Map<String, CommitRecord> _records = {};

  @override
  Future<CommitRecord?> find(String fingerprintHash) async {
    return _records[fingerprintHash];
  }

  @override
  Future<void> put(CommitRecord record) async {
    _records[record.fingerprintHash] = record;
  }
}
