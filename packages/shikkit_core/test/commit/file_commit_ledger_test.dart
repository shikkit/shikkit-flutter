import 'dart:convert';
import 'dart:io';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_core/src/commit/file_commit_ledger_stub.dart' as stub;
import 'package:test/test.dart';

void main() {
  group('FileCommitLedger', () {
    late Directory dir;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('file_commit_ledger_');
    });

    tearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    test('JSONL round-trip keeps every field', () async {
      final path = '${dir.path}/ledger.jsonl';
      final ledger = FileCommitLedger(path);
      final stored = _record(
        status: CommitStatus.committed,
        resultReference: 'ref-1',
      );

      await ledger.put(stored);

      final found = await ledger.find(stored.fingerprintHash);
      expect(found, stored);
      expect(found!.resultReference, 'ref-1');
      expect(await ledger.find('f' * 64), isNull);

      final text = File(path).readAsStringSync();
      expect(text, endsWith('\n'));
      for (final line in text.split('\n')) {
        if (line.isEmpty) continue;
        expect(() => _decodeLine(line), returnsNormally);
      }
    });

    test('a new instance on the same path sees prior records', () async {
      final path = '${dir.path}/ledger.jsonl';
      final stored = _record(status: CommitStatus.unknown);
      await FileCommitLedger(path).put(stored);

      final restarted = FileCommitLedger(path);
      expect(await restarted.find(stored.fingerprintHash), stored);
    });

    test('a truncated final line is dropped and prior lines win', () async {
      final path = '${dir.path}/ledger.jsonl';
      final ledger = FileCommitLedger(path);
      final kept = _record(status: CommitStatus.submitting);
      await ledger.put(kept);

      final good = File(path).readAsStringSync().trimRight();
      File(path).writeAsStringSync('$good\n{"fingerprintHash":"dead');

      final restarted = FileCommitLedger(path);
      expect(await restarted.find(kept.fingerprintHash), kept);
      expect(await restarted.find('dead'), isNull);
    });

    test('last write wins per fingerprint hash', () async {
      final path = '${dir.path}/ledger.jsonl';
      final ledger = FileCommitLedger(path);
      final first = _record(status: CommitStatus.submitting);
      await ledger.put(first);
      final line1 = File(path).readAsStringSync().trim();
      final second = _record(
        status: CommitStatus.committed,
        resultReference: 'ref-9',
        updatedAt: DateTime.utc(2026, 1, 1, 12, 5),
      );
      await ledger.put(second);
      final line2 = File(path).readAsStringSync().trim();
      final other = _record(
        fingerprintHash: 'b' * 64,
        idempotencyKey: 'other-key',
        draftId: 'd_other',
        status: CommitStatus.failed,
      );
      await ledger.put(other);

      expect(await ledger.find(first.fingerprintHash), second);
      expect(await ledger.find(other.fingerprintHash), other);

      File(path).writeAsStringSync('$line1\n$line2\n');
      final replayed = FileCommitLedger(path);
      expect(await replayed.find(first.fingerprintHash), second);
    });

    test('put leaves a complete file and no temp sibling', () async {
      final path = '${dir.path}/ledger.jsonl';
      final ledger = FileCommitLedger(path);
      await ledger.put(_record(status: CommitStatus.submitting));
      await ledger.put(
        _record(status: CommitStatus.committed, resultReference: 'ref-2'),
      );

      expect(File('$path.tmp').existsSync(), isFalse);
      final lines = File(
        path,
      ).readAsStringSync().split('\n').where((line) => line.isNotEmpty);
      expect(lines, isNotEmpty);
      for (final line in lines) {
        expect(() => _decodeLine(line), returnsNormally);
      }
      expect(
        await ledger.find('a' * 64),
        _record(status: CommitStatus.committed, resultReference: 'ref-2'),
      );
    });

    test(
      'an unwritable directory throws and does not fabricate success',
      () async {
        final path = '${dir.path}/missing/ledger.jsonl';

        expect(
          () => FileCommitLedger(path),
          throwsA(isA<FileSystemException>()),
        );
        expect(File(path).existsSync(), isFalse);

        final writable = '${dir.path}/ledger.jsonl';
        final ledger = FileCommitLedger(writable);
        await dir.delete(recursive: true);
        expect(
          ledger.put(_record(status: CommitStatus.committed)),
          throwsA(isA<FileSystemException>()),
        );
      },
    );
  });

  test('web stub constructor throws UnsupportedError', () {
    expect(
      () => stub.FileCommitLedger('/tmp/unused.jsonl'),
      throwsA(isA<UnsupportedError>()),
    );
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

void _decodeLine(String line) {
  final decoded = jsonDecode(line);
  if (decoded is! Map) {
    throw FormatException('not a JSON object');
  }
}
