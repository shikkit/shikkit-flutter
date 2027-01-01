import 'package:shikkit_reference_backend/src/limits/usage_store.dart';
import 'package:test/test.dart';

/// Contract tests for a store that implements both [UsageStore] and
/// [UsageReader].
///
/// [create] returns a new empty store on every call. Reads report the tokens
/// recorded in the UTC window that contains `now`, and add nothing to the
/// counters or to the in-flight slots.
void usageReaderContractTests(Future<UsageStore> Function() create) {
  const day = Duration(hours: 24);
  const hour = Duration(hours: 1);

  Future<UsageReader> readerFrom(Future<UsageStore> Function() create) async {
    final store = await create();
    expect(store, isA<UsageReader>());
    return store as UsageReader;
  }

  group('UsageReader contract', () {
    test('an unknown user reads 0', () async {
      final reader = await readerFrom(create);
      final now = DateTime.utc(2026, 10, 18, 12);

      expect(await reader.usedTokens('nobody', now, window: day), 0);
      expect(await reader.usedTokens('nobody', now, window: hour), 0);
    });

    test('counts the tokens recorded for the user', () async {
      final store = await create();
      final reader = store as UsageReader;
      final now = DateTime.utc(2026, 10, 18, 12);

      await store.record('user', 5, now, window: day);
      expect(await reader.usedTokens('user', now, window: day), 5);

      await store.record('user', 3, now, window: day);
      expect(await reader.usedTokens('user', now, window: day), 8);
      expect(await reader.usedTokens('other', now, window: day), 0);
    });

    test('reads only the window that contains now', () async {
      final store = await create();
      final reader = store as UsageReader;
      final earlier = DateTime.utc(2026, 5, 1, 4, 30);
      final sameDay = DateTime.utc(2026, 5, 1, 5, 10);
      final nextDay = DateTime.utc(2026, 5, 2, 1);

      await store.record('daily', 7, earlier, window: day);

      expect(await reader.usedTokens('daily', earlier, window: day), 7);
      expect(await reader.usedTokens('daily', sameDay, window: day), 7);
      expect(await reader.usedTokens('daily', nextDay, window: day), 0);

      await store.record('hourly', 4, earlier, window: hour);
      expect(await reader.usedTokens('hourly', earlier, window: hour), 4);
      expect(await reader.usedTokens('hourly', sameDay, window: hour), 0);

      final laterHour = DateTime.utc(2026, 5, 1, 5, 30);
      await store.record('hourly', 2, laterHour, window: hour);
      expect(await reader.usedTokens('hourly', laterHour, window: hour), 2);
      expect(await reader.usedTokens('hourly', earlier, window: hour), 4);
    });

    test('admit and reads add nothing and take no slot', () async {
      final store = await create();
      final reader = store as UsageReader;
      final now = DateTime.utc(2026, 10, 18, 12);

      expect(
        await store.admit(
          'user',
          now,
          limitTokens: 10,
          window: day,
          maxConcurrent: 1,
        ),
        isA<Admitted>(),
      );
      expect(await reader.usedTokens('user', now, window: day), 0);
      expect(await reader.usedTokens('user', now, window: day), 0);

      // The read added no tokens and did not free or take the in-flight slot.
      expect(
        await store.admit(
          'user',
          now,
          limitTokens: 10,
          window: day,
          maxConcurrent: 1,
        ),
        isA<RefusedConcurrent>(),
      );
      await store.record('user', 10, now, window: day);
      expect(await reader.usedTokens('user', now, window: day), 10);
      expect(await reader.usedTokens('user', now, window: day), 10);
      expect(
        await store.admit(
          'user',
          now,
          limitTokens: 10,
          window: day,
          maxConcurrent: 2,
        ),
        isA<RefusedLimit>(),
      );
    });
  });
}
