import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

void main() {
  group('canonicalFingerprintHash', () {
    test('is the lowercase sha256 hex of the UTF-8 bytes', () {
      expect(
        canonicalFingerprintHash('abc'),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
      expect(canonicalFingerprintHash(''), matches(RegExp(r'^[0-9a-f]{64}$')));
    });
  });

  group('CommitRecord', () {
    test('value equality covers every field', () {
      final updatedAt = DateTime.utc(2026, 1, 1, 12);
      final record = CommitRecord(
        fingerprintHash: 'a' * 64,
        idempotencyKey: 'idem-1',
        draftId: 'd_1',
        status: CommitStatus.committed,
        resultReference: 'ref-1',
        updatedAt: updatedAt,
      );
      final copy = CommitRecord(
        fingerprintHash: record.fingerprintHash,
        idempotencyKey: record.idempotencyKey,
        draftId: record.draftId,
        status: record.status,
        resultReference: record.resultReference,
        updatedAt: record.updatedAt,
      );

      expect(copy, record);
      expect(copy.hashCode, record.hashCode);
      expect(
        CommitRecord(
          fingerprintHash: record.fingerprintHash,
          idempotencyKey: record.idempotencyKey,
          draftId: record.draftId,
          status: CommitStatus.failed,
          resultReference: record.resultReference,
          updatedAt: record.updatedAt,
        ),
        isNot(record),
      );
      expect(
        CommitRecord(
          fingerprintHash: record.fingerprintHash,
          idempotencyKey: 'other-key',
          draftId: record.draftId,
          status: record.status,
          resultReference: record.resultReference,
          updatedAt: record.updatedAt,
        ),
        isNot(record),
      );
      expect(
        CommitRecord(
          fingerprintHash: record.fingerprintHash,
          idempotencyKey: record.idempotencyKey,
          draftId: record.draftId,
          status: record.status,
          updatedAt: record.updatedAt,
        ),
        isNot(record),
      );
    });
  });

  group('MemoryCommitLedger', () {
    test('find returns null until put, then the stored record', () async {
      final ledger = MemoryCommitLedger();
      final stored = _record(status: CommitStatus.submitting);

      expect(await ledger.find(stored.fingerprintHash), isNull);
      await ledger.put(stored);

      final found = await ledger.find(stored.fingerprintHash);
      expect(found, stored);
      expect(found!.fingerprintHash, stored.fingerprintHash);
      expect(found.idempotencyKey, stored.idempotencyKey);
      expect(found.draftId, stored.draftId);
      expect(found.status, CommitStatus.submitting);
      expect(found.resultReference, isNull);
      expect(found.updatedAt, stored.updatedAt);
    });

    test('put replaces the record for the same fingerprintHash', () async {
      final ledger = MemoryCommitLedger();
      final first = _record(status: CommitStatus.unknown);
      final replaced = _record(
        status: CommitStatus.committed,
        resultReference: 'ref-9',
        updatedAt: DateTime.utc(2026, 1, 1, 12, 5),
      );
      final other = _record(
        fingerprintHash: 'b' * 64,
        idempotencyKey: 'other-key',
        draftId: 'd_other',
        status: CommitStatus.failed,
      );

      await ledger.put(first);
      await ledger.put(replaced);
      await ledger.put(other);

      final found = await ledger.find(first.fingerprintHash);
      expect(found, replaced);
      expect(found!.status, CommitStatus.committed);
      expect(found.resultReference, 'ref-9');
      expect(found.updatedAt, replaced.updatedAt);
      expect(found.idempotencyKey, replaced.idempotencyKey);
      expect(await ledger.find(other.fingerprintHash), other);
    });

    test('status transitions are stored as written', () async {
      expect(CommitStatus.values.map((status) => status.name), [
        'submitting',
        'unknown',
        'committed',
        'failed',
      ]);

      final ledger = MemoryCommitLedger();
      final hash = 'c' * 64;
      final steps = [
        CommitStatus.submitting,
        CommitStatus.unknown,
        CommitStatus.committed,
        CommitStatus.failed,
      ];

      for (final status in steps) {
        await ledger.put(_record(fingerprintHash: hash, status: status));
        expect((await ledger.find(hash))!.status, status);
      }
    });
  });
}

CommitRecord _record({
  String fingerprintHash =
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  String idempotencyKey = 'idem-1',
  String draftId = 'd_1',
  required CommitStatus status,
  String? resultReference,
  DateTime? updatedAt,
}) {
  return CommitRecord(
    fingerprintHash: fingerprintHash,
    idempotencyKey: idempotencyKey,
    draftId: draftId,
    status: status,
    resultReference: resultReference,
    updatedAt: updatedAt ?? DateTime.utc(2026, 1, 1, 12),
  );
}
