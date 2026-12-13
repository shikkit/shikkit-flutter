import 'dart:io';

import 'package:shikkit_reference_backend/src/limits/file_usage_store.dart';

/// A real [FileUsageStore] whose writes can fail on demand (CR-0010 tests).
///
/// The store is real: the ledger changes and the temp file are written as
/// usual. The [FileUsageStore.beforeRename] hook throws while [failing] is
/// true, so the failure lands after the ledger change and the temp write,
/// exactly where a disk that stops working would break the write.
///
/// Nothing here prints or returns the exception or its text; tests assert on
/// types, files and slot state only.
final class FailingFileStore {
  FailingFileStore(Directory directory, {String name = 'usage.json'})
    : this._(_WriteFailures(), directory, name);

  FailingFileStore._(this._failures, Directory directory, String name)
    : store = FileUsageStore(
        '${directory.path}/$name',
        beforeRename: _failures.failIfArmed,
      );

  final _WriteFailures _failures;

  /// The real store under test; hand this to the relay.
  final FileUsageStore store;

  /// While true, every write fails after its temp file is written.
  bool get failing => _failures.failing;

  set failing(bool value) => _failures.failing = value;

  /// How many times the write hook ran, failed or not.
  int get hookCalls => _failures.hookCalls;
}

final class _WriteFailures {
  bool failing = false;
  int hookCalls = 0;

  void failIfArmed(File temporary) {
    hookCalls += 1;
    if (failing) throw const FileSystemException('simulated write failure');
  }
}
