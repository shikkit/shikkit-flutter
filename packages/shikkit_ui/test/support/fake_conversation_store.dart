import 'dart:async';

import 'package:shikkit_core/shikkit_core.dart';

/// In-memory [ConversationStore] for restore tests.
///
/// [records] is the stored state: a save replaces the entry for its key, a
/// clear removes it. Every call is appended to [calls] as
/// `load <key>` / `save <key>` / `clear <key>` in order. Each operation can
/// be told to throw ([loadError], [saveError], [clearError]), to wait on a
/// gate before answering ([loadGate], [saveGate], [clearGate]), and [load]
/// can be pointed at [loadAnswer] to return a given record, or null,
/// instead of the stored one.
class FakeConversationStore implements ConversationStore {
  /// Creates a store holding [initial] by key.
  FakeConversationStore({Map<String, StoredConversation> initial = const {}})
    : records = Map<String, StoredConversation>.of(initial);

  /// Stored records by key.
  final Map<String, StoredConversation> records;

  /// Every call so far, in order.
  final List<String> calls = [];

  /// When set, the next load waits for this completer before answering.
  Completer<void>? loadGate;

  /// When set, the next save waits for this completer before answering.
  Completer<void>? saveGate;

  /// When set, the next clear waits for this completer before answering.
  Completer<void>? clearGate;

  /// Thrown by load, if set.
  Object? loadError;

  /// Thrown by save, if set.
  Object? saveError;

  /// Thrown by clear, if set.
  Object? clearError;

  /// When set, load returns this instead of the stored record. Returning
  /// null means "nothing stored".
  StoredConversation? Function(String key)? loadAnswer;

  @override
  Future<StoredConversation?> load(String key) async {
    calls.add('load $key');
    final error = loadError;
    if (error != null) throw error;
    final gate = loadGate;
    if (gate != null) await gate.future;
    final answer = loadAnswer;
    if (answer != null) return answer(key);
    return records[key];
  }

  @override
  Future<void> save(String key, StoredConversation record) async {
    calls.add('save $key');
    final error = saveError;
    if (error != null) throw error;
    final gate = saveGate;
    if (gate != null) await gate.future;
    records[key] = record;
  }

  @override
  Future<void> clear(String key) async {
    calls.add('clear $key');
    final error = clearError;
    if (error != null) throw error;
    final gate = clearGate;
    if (gate != null) await gate.future;
    records.remove(key);
  }
}
