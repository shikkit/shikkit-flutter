import 'dart:convert';
import 'dart:io';

import 'commit_ledger.dart';

/// JSONL [CommitLedger] stored at [path].
///
/// Each [put] rewrites the file through a temp file in the same directory
/// and then renames it over [path], so readers never see a partial record.
/// A truncated final line is ignored on read; earlier lines still apply.
/// The newest line for a [CommitRecord.fingerprintHash] wins.
class FileCommitLedger implements CommitLedger {
  /// Opens the ledger at [path].
  ///
  /// The parent directory must already exist. A missing file is an empty
  /// ledger. An unwritable or missing directory throws [FileSystemException]
  /// and does not create a file.
  FileCommitLedger(this.path) {
    _requireDirectory();
  }

  /// Absolute or relative file path of the JSONL ledger.
  final String path;

  @override
  Future<CommitRecord?> find(String fingerprintHash) async {
    final records = await _read();
    return records[fingerprintHash];
  }

  @override
  Future<void> put(CommitRecord record) async {
    _requireDirectory();
    final records = await _read();
    records[record.fingerprintHash] = record;
    final payload = StringBuffer();
    for (final stored in records.values) {
      payload
        ..write(jsonEncode(_encode(stored)))
        ..write('\n');
    }
    final tmp = File('$path.tmp');
    await tmp.writeAsString(payload.toString(), flush: true);
    await tmp.rename(path);
  }

  void _requireDirectory() {
    final parent = File(path).parent;
    if (!parent.existsSync() ||
        !FileSystemEntity.isDirectorySync(parent.path)) {
      throw FileSystemException(
        'commit ledger directory is not writable',
        parent.path,
      );
    }
  }

  Future<Map<String, CommitRecord>> _read() async {
    final file = File(path);
    if (!file.existsSync()) return {};
    final text = await file.readAsString();
    if (text.isEmpty) return {};
    final lines = text.split('\n');
    if (lines.isNotEmpty && lines.last.isEmpty) {
      lines.removeLast();
    }
    final records = <String, CommitRecord>{};
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.isEmpty) continue;
      final isLast = i == lines.length - 1;
      try {
        final record = _decode(line);
        records[record.fingerprintHash] = record;
      } catch (_) {
        if (isLast) continue;
        rethrow;
      }
    }
    return records;
  }
}

Map<String, Object?> _encode(CommitRecord record) {
  return {
    'fingerprintHash': record.fingerprintHash,
    'idempotencyKey': record.idempotencyKey,
    'draftId': record.draftId,
    'status': record.status.name,
    'resultReference': record.resultReference,
    'updatedAt': record.updatedAt.toUtc().toIso8601String(),
  };
}

CommitRecord _decode(String line) {
  final json = jsonDecode(line);
  if (json is! Map) {
    throw FormatException('commit ledger line is not an object');
  }
  final statusName = json['status'];
  if (statusName is! String) {
    throw FormatException('commit ledger line is missing status');
  }
  final updatedAt = json['updatedAt'];
  if (updatedAt is! String) {
    throw FormatException('commit ledger line is missing updatedAt');
  }
  return CommitRecord(
    fingerprintHash: json['fingerprintHash'] as String,
    idempotencyKey: json['idempotencyKey'] as String,
    draftId: json['draftId'] as String,
    status: CommitStatus.values.byName(statusName),
    resultReference: json['resultReference'] as String?,
    updatedAt: DateTime.parse(updatedAt),
  );
}
