import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'src/persistence/conversation_store.dart';
import 'src/persistence/stored_conversation.dart';

/// ENOENT on POSIX (2) and ERROR_FILE_NOT_FOUND on Windows (2), plus
/// ERROR_PATH_NOT_FOUND on Windows (3): the only read errors that mean
/// "there is no record".
const _enoentLinux = 2;
const _enoentWindows = 3;

/// [ConversationStore] that keeps one JSON file per key in a directory the
/// host picks, for example `getApplicationSupportDirectory()` in the app.
///
/// Not available on the web, so this library is separate from
/// `shikkit_core.dart` and never exported from it. A record file is named
/// by the SHA-256 hex of the UTF-8 key plus `.json`, so keys never turn into
/// paths. Writes go to a uniquely suffixed temporary file in the same
/// folder, which is renamed over the record only after it is complete.
///
/// Every load treats the file as untrusted data: a file that is not valid
/// UTF-8, JSON, or a stored record is deleted and reads as null. Other
/// I/O errors are surfaced to the caller. Calls on one instance run in
/// order; instances are cheap, and one per directory is enough.
class FileConversationStore implements ConversationStore {
  /// Creates a store rooted at [directory], created when missing.
  FileConversationStore(String directory) : _directory = Directory(directory);

  final Directory _directory;
  Future<void> _tail = Future<void>.value();
  int _tempCounter = 0;

  @override
  Future<StoredConversation?> load(String key) {
    return _ordered(() => _load(key));
  }

  @override
  Future<void> save(String key, StoredConversation record) {
    return _ordered(() => _save(key, record));
  }

  @override
  Future<void> clear(String key) {
    return _ordered(() => _clear(key));
  }

  /// Runs [call] after every earlier call on this instance.
  Future<T> _ordered<T>(Future<T> Function() call) {
    final pending = _tail.then<T>((_) => call());
    _tail = pending.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return pending;
  }

  File _fileFor(String key) {
    final name = sha256.convert(utf8.encode(key)).toString();
    return File('${_directory.path}/$name.json');
  }

  Future<StoredConversation?> _load(String key) async {
    final file = _fileFor(key);
    final List<int> bytes;
    try {
      bytes = await file.readAsBytes();
    } on FileSystemException catch (error) {
      // A missing (or vanishing) record reads as null. Everything else —
      // an unreadable folder, a path that is a directory — is a real I/O
      // problem and is surfaced.
      final code = error.osError?.errorCode ?? -1;
      if (code == _enoentLinux || code == _enoentWindows) return null;
      rethrow;
    }
    final StoredConversation? record;
    try {
      final json = jsonDecode(utf8.decode(bytes));
      record = StoredConversation.fromJson(json);
    } on FormatException {
      // Damaged data is discarded, not surfaced: the chat starts fresh.
      await _delete(file);
      return null;
    }
    return record;
  }

  Future<void> _save(String key, StoredConversation record) async {
    await _directory.create(recursive: true);
    final file = _fileFor(key);
    final payload = jsonEncode(record.toJson());
    final temp = File(
      '${file.path}.tmp-${DateTime.now().microsecondsSinceEpoch}'
      '-${_tempCounter++}',
    );
    try {
      await temp.writeAsString(payload, flush: true);
      try {
        await temp.rename(file.path);
      } on FileSystemException {
        // Windows refuses to replace an existing file by rename.
        if (file.existsSync()) {
          await file.delete();
        }
        await temp.rename(file.path);
      }
    } on FileSystemException {
      // A failed save leaves no copy of the chat behind.
      if (temp.existsSync()) await temp.delete();
      rethrow;
    }
  }

  Future<void> _clear(String key) async {
    final file = _fileFor(key);
    await _delete(file);
    // A save the app closed in the middle of leaves a temporary file.
    if (!await _directory.exists()) return;
    final prefix = '${file.uri.pathSegments.last}.tmp-';
    await for (final entry in _directory.list()) {
      if (entry is File && entry.uri.pathSegments.last.startsWith(prefix)) {
        await _delete(entry);
      }
    }
  }

  Future<void> _delete(File file) async {
    try {
      await file.delete();
    } on FileSystemException catch (error) {
      // Already gone: clearing an absent record is a no-op. Anything else
      // means the chat is still there and the caller must hear of it.
      final code = error.osError?.errorCode ?? -1;
      if (code != _enoentLinux && code != _enoentWindows) rethrow;
    }
  }
}
