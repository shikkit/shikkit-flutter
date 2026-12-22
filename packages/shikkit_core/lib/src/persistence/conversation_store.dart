import 'stored_conversation.dart';

/// Where a host keeps one user's conversation between visits.
///
/// One ongoing conversation is stored per key, typically the user id the
/// host app assigns. Implementations are handed [StoredConversation] records
/// and treat everything in them as untrusted data: the ready-made file store
/// validates on load and discards what does not parse.
///
/// Calls may arrive from more than one controller; the host decides whether
/// to serialize them. [load] returns null when nothing is stored for [key].
abstract interface class ConversationStore {
  /// Returns the record stored for [key], or null when there is none.
  Future<StoredConversation?> load(String key);

  /// Replaces the record stored for [key] with [record].
  Future<void> save(String key, StoredConversation record);

  /// Removes the record stored for [key].
  Future<void> clear(String key);
}
