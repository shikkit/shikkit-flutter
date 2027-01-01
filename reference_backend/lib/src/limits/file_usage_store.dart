import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'usage_store.dart';

/// JSON [UsageStore] written to a temp file and renamed into place.
final class FileUsageStore implements UsageStore, UsageReader {
  /// Loads [path] when it exists.
  ///
  /// Throws when the file is corrupt or the parent directory cannot be written.
  /// [beforeRename] runs after the temp file is written and before [File.rename].
  FileUsageStore(String path, {void Function(File temporary)? beforeRename})
    : _path = path,
      _beforeRename = beforeRename {
    final file = File(path);
    final parent = file.parent;
    final name = file.uri.pathSegments.last;
    if (!parent.existsSync() ||
        FileSystemEntity.typeSync(parent.path) !=
            FileSystemEntityType.directory) {
      throw FileSystemException('Usage store $name is not writable.', path);
    }
    if (!file.existsSync()) {
      _ledger = UsageLedger();
      return;
    }
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! Map) {
        throw const FormatException('usage file is not valid JSON object');
      }
      _ledger = UsageLedger.fromJson(Map<String, Object?>.from(decoded));
    } catch (error) {
      throw FormatException(
        'Usage file $name is corrupt and not valid: $error',
      );
    }
  }

  final String _path;
  final void Function(File temporary)? _beforeRename;
  late final UsageLedger _ledger;
  Future<void> _queue = Future<void>.value();
  var _sequence = 0;

  @override
  Future<Admission> admit(
    String userId,
    DateTime now, {
    required int limitTokens,
    required Duration window,
    required int maxConcurrent,
  }) {
    return _serialized(() async {
      final result = _ledger.admit(
        userId,
        now,
        limitTokens: limitTokens,
        window: window,
        maxConcurrent: maxConcurrent,
      );
      if (result is Admitted) {
        try {
          await _persist();
        } catch (_) {
          // The reservation must not survive a write that failed: undo it
          // in memory, the exact inverse of the reservation, and let the
          // caller hear the failure.
          _ledger.release(userId);
          rethrow;
        }
      }
      return result;
    });
  }

  @override
  Future<void> record(
    String userId,
    int tokens,
    DateTime now, {
    required Duration window,
  }) {
    return _serialized(() async {
      _ledger.record(userId, tokens, now, window: window);
      await _persist();
    });
  }

  @override
  Future<void> release(String userId) {
    return _serialized(() async {
      _ledger.release(userId);
      await _persist();
    });
  }

  @override
  Future<int> usedTokens(
    String userId,
    DateTime now, {
    required Duration window,
  }) {
    return _serialized(
      () async => usedTokensInLedger(_ledger, userId, now, window: window),
    );
  }

  Future<T> _serialized<T>(Future<T> Function() action) {
    final previous = _queue;
    final gate = Completer<void>();
    _queue = gate.future;
    return previous.then((_) async {
      try {
        return await action();
      } finally {
        gate.complete();
      }
    });
  }

  Future<void> _persist() async {
    final target = File(_path);
    final name = target.uri.pathSegments.last;
    _sequence += 1;
    final temporary = File('${target.parent.path}/.$name.$pid.$_sequence.tmp');
    try {
      await temporary.writeAsString(jsonEncode(_ledger.toJson()), flush: true);
      _beforeRename?.call(temporary);
      await temporary.rename(_path);
    } catch (error) {
      if (temporary.existsSync()) {
        try {
          temporary.deleteSync();
        } on FileSystemException {
          // The failed write must not replace the previous snapshot.
        }
      }
      rethrow;
    }
  }
}
