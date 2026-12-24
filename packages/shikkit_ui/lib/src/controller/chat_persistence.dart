import 'dart:async';

import 'package:shikkit_core/shikkit_core.dart';

/// How a controller treats a conversation saved on an earlier visit.
enum ConversationRestore {
  /// Stores nothing; the chat behaves exactly as without this feature.
  /// The default.
  off,

  /// Shows the earlier transcript while the assistant starts fresh.
  show,

  /// Shows the earlier transcript and the assistant continues from it.
  resume,
}

/// Settings that keep one user's chat between visits.
///
/// One ongoing conversation is stored per [key], typically the signed-in
/// user's id, in [store]. [mode] picks how a returning visit treats the
/// saved chat, and [retention] is how long after its last activity a record
/// stays readable.
class ChatPersistence {
  /// Creates restore settings.
  const ChatPersistence({
    required this.store,
    required this.key,
    this.mode = ConversationRestore.off,
    this.retention = const Duration(days: 7),
  });

  /// Where records are read, written and removed.
  final ConversationStore store;

  /// The user this conversation belongs to.
  final String key;

  /// How a returning visit treats the saved chat.
  final ConversationRestore mode;

  /// How long after its last activity a record stays readable.
  final Duration retention;
}

/// Ceiling for one store call before the chat moves on without it.
///
/// Internal queue machinery; hidden from the package export. A call that
/// outlives the limit keeps running, and a late write can still land.
const Duration chatStoreCallLimit = Duration(seconds: 10);

/// One queue per (store, key) pair, held on the store so every controller
/// working on the same pair shares it.
final Expando<Map<String, _RecordQueue>> _recordQueues = Expando();

_RecordQueue _queueFor(ChatPersistence persistence) {
  final byKey = _recordQueues[persistence.store] ??= <String, _RecordQueue>{};
  return byKey.putIfAbsent(persistence.key, _RecordQueue.new);
}

/// Serial access to one stored record.
///
/// Runs load, save and clear in order across every controller of the pair,
/// with [chatStoreCallLimit] on each call so a hung store cannot block the
/// ones behind it. The epoch advances on a new chat and on forget; a
/// controller notes it, and a save whose noted value is behind is skipped,
/// so a cleared chat never comes back.
class _RecordQueue {
  Future<void> _tail = Future<void>.value();
  int _epoch = 0;

  /// The limit of each call starts when the call does, not when it was
  /// queued, so a slow earlier call never lets two later ones overlap.
  Future<T> _enqueue<T>(Future<T> Function() call) {
    final pending = _tail.then((_) => call().timeout(chatStoreCallLimit));
    _tail = pending.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return pending;
  }
}

/// The pair's current epoch, which a controller notes when it is created.
int chatRestoreEpoch(ChatPersistence persistence) {
  return _queueFor(persistence)._epoch;
}

/// Whether [noted] is still the pair's current epoch.
bool chatRestoreEpochCurrent(ChatPersistence persistence, int noted) {
  return _queueFor(persistence)._epoch == noted;
}

/// Saves a controller of the pair still has to make after its chat was left,
/// by key and held on the store like [_recordQueues].
///
/// A visit that ends while a run is active saves once that run has ended. The
/// next visit of the same pair reads the record after that save, so the chat
/// it restores holds what the last one finished.
final Expando<Map<String, Future<void>>> _leaveSaves = Expando();

/// The leave-save still pending for the pair, or null when there is none.
Future<void>? _pendingLeaveSave(ChatPersistence persistence) {
  final byKey =
      _leaveSaves[persistence.store] ?? const <String, Future<void>>{};
  return byKey[persistence.key];
}

/// Tracks [save], the save a controller of the pair makes after its chat was
/// left.
///
/// A load of the same pair waits for it (see [chatLoadStoredConversation]).
/// Each save is combined with the one tracked before it, so a load always
/// waits for all of them. The tracked future never fails: a save reports its
/// own error. The entry is dropped once that future completes, unless a
/// newer save was tracked meanwhile.
void chatTrackLeaveSave(ChatPersistence persistence, Future<void> save) {
  Future<void> quietly(Future<void> future) =>
      future.then<void>((_) {}, onError: (Object _, StackTrace _) {});
  final byKey = _leaveSaves[persistence.store] ??= <String, Future<void>>{};
  final pending = byKey[persistence.key];
  final tracked = pending == null
      ? quietly(save)
      : Future.wait<void>([pending, quietly(save)]);
  byKey[persistence.key] = tracked;
  unawaited(
    tracked.then((_) {
      if (identical(byKey[persistence.key], tracked)) {
        byKey.remove(persistence.key);
      }
    }),
  );
}

/// Queues the read through the pair's queue, bounded like every store call.
Future<StoredConversation?> _readStored(ChatPersistence persistence) {
  return _queueFor(persistence)
      ._enqueue(() => persistence.store.load(persistence.key))
      .timeout(chatStoreCallLimit);
}

/// Loads the stored record through the pair's queue.
///
/// A save a controller of the pair still has to make after its chat was left
/// is awaited first, for at most [chatStoreCallLimit]: past that the record
/// is read as it is. The wait sits outside the queue, so a clear or a new
/// chat never waits behind it. With no such save nothing is awaited.
///
/// Completes with the record, null when nothing is stored, the store's
/// error, or a `TimeoutException` when the store does not answer within
/// [chatStoreCallLimit] of the read being queued. The caller decides what
/// each outcome means.
Future<StoredConversation?> chatLoadStoredConversation(
  ChatPersistence persistence,
) {
  final leaveSave = _pendingLeaveSave(persistence);
  if (leaveSave == null) return _readStored(persistence);
  return () async {
    try {
      await leaveSave.timeout(chatStoreCallLimit);
    } on TimeoutException {
      // The chat just left is still being saved: read what is stored now.
    }
    return _readStored(persistence);
  }();
}

/// Queues a save through the pair's queue.
///
/// The save is skipped when [notedEpoch] is behind the pair's current epoch
/// (another controller's new chat, or any forget cleared it). Completes with
/// the store's error or a `TimeoutException`; the caller reports failures.
Future<void> chatSaveStoredConversation(
  ChatPersistence persistence,
  StoredConversation record, {
  required int notedEpoch,
}) {
  if (!chatRestoreEpochCurrent(persistence, notedEpoch)) {
    return Future<void>.value();
  }
  return _queueFor(
    persistence,
  )._enqueue(() => persistence.store.save(persistence.key, record));
}

/// Clears the stored record and advances the pair's epoch.
///
/// The advance is immediate: saves requested later by a controller that
/// noted an earlier value are skipped. The clear itself waits for calls
/// queued before it. Completes with the store's error or a
/// `TimeoutException`; the caller reports failures.
Future<void> chatClearStoredConversation(ChatPersistence persistence) {
  final queue = _queueFor(persistence);
  queue._epoch++;
  return queue._enqueue(() => persistence.store.clear(persistence.key));
}
