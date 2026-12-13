import 'commit_ledger.dart';

/// Web stand-in for [FileCommitLedger].
///
/// Selected when `dart:io` is unavailable. Construction always throws so a
/// host cannot mistake a missing file for an empty ledger.
class FileCommitLedger implements CommitLedger {
  /// Throws [UnsupportedError]. [path] is included in the message.
  FileCommitLedger(String path) {
    throw UnsupportedError(
      'FileCommitLedger is not available on this platform ($path).',
    );
  }

  @override
  Future<CommitRecord?> find(String fingerprintHash) async {
    throw UnsupportedError(
      'FileCommitLedger is not available on this platform.',
    );
  }

  @override
  Future<void> put(CommitRecord record) async {
    throw UnsupportedError(
      'FileCommitLedger is not available on this platform.',
    );
  }
}
