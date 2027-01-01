import 'usage_store.dart';

/// Process-local [UsageStore]. One isolate; admissions update synchronously
/// before the returned future completes.
final class MemoryUsageStore implements UsageStore, UsageReader {
  /// Empty counters.
  MemoryUsageStore();

  final UsageLedger _ledger = UsageLedger();

  @override
  Future<Admission> admit(
    String userId,
    DateTime now, {
    required int limitTokens,
    required Duration window,
    required int maxConcurrent,
  }) {
    return Future<Admission>.value(
      _ledger.admit(
        userId,
        now,
        limitTokens: limitTokens,
        window: window,
        maxConcurrent: maxConcurrent,
      ),
    );
  }

  @override
  Future<void> record(
    String userId,
    int tokens,
    DateTime now, {
    required Duration window,
  }) {
    _ledger.record(userId, tokens, now, window: window);
    return Future<void>.value();
  }

  @override
  Future<void> release(String userId) {
    _ledger.release(userId);
    return Future<void>.value();
  }

  @override
  Future<int> usedTokens(
    String userId,
    DateTime now, {
    required Duration window,
  }) {
    return Future<int>.value(
      usedTokensInLedger(_ledger, userId, now, window: window),
    );
  }
}
