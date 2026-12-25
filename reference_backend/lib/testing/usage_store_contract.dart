import 'package:shikkit_reference_backend/src/limits/usage_store.dart';
import 'package:test/test.dart';

/// Contract tests for any [UsageStore].
///
/// [create] must return a new empty store on every call. Windows are
/// UTC-aligned: `windowStart = floor(now / window) * window`, and
/// [RefusedLimit.resetAt] is `windowStart + window`. No test schedules a
/// timer; a new window is visible on the next [UsageStore.admit].
void usageStoreContractTests(Future<UsageStore> Function() create) {
  const day = Duration(hours: 24);
  const hour = Duration(hours: 1);

  group('UsageStore contract', () {
    test('isolates usage by user id', () async {
      final store = await create();
      final now = DateTime.utc(2026, 10, 18, 12);

      await store.admit(
        'a',
        now,
        limitTokens: 4,
        window: day,
        maxConcurrent: 2,
      );
      await store.record('a', 4, now, window: day);

      expect(
        await store.admit(
          'a',
          now,
          limitTokens: 4,
          window: day,
          maxConcurrent: 2,
        ),
        isA<RefusedLimit>(),
      );
      expect(
        await store.admit(
          'b',
          now,
          limitTokens: 4,
          window: day,
          maxConcurrent: 2,
        ),
        isA<Admitted>(),
      );
      await store.record('b', 1, now, window: day);
      expect(
        await store.admit(
          'a',
          now,
          limitTokens: 4,
          window: day,
          maxConcurrent: 2,
        ),
        isA<RefusedLimit>(),
      );
    });

    test('admits while used < limit and refuses when used >= limit', () async {
      final store = await create();
      final now = DateTime.utc(2026, 10, 18, 12);

      expect(
        await store.admit(
          'user',
          now,
          limitTokens: 5,
          window: day,
          maxConcurrent: 2,
        ),
        isA<Admitted>(),
      );
      await store.record('user', 4, now, window: day);
      expect(
        await store.admit(
          'user',
          now,
          limitTokens: 5,
          window: day,
          maxConcurrent: 2,
        ),
        isA<Admitted>(),
      );
      await store.record('user', 1, now, window: day);
      expect(
        await store.admit(
          'user',
          now,
          limitTokens: 5,
          window: day,
          maxConcurrent: 2,
        ),
        isA<RefusedLimit>(),
      );
    });

    test('RefusedLimit.resetAt is the end of a 24 hour UTC window', () async {
      final store = await create();
      final now = DateTime.utc(2026, 10, 18, 15, 4, 5);

      await _expectResetAt(store, now, day, DateTime.utc(2026, 10, 19));
    });

    test('RefusedLimit.resetAt is the end of a 1 hour UTC window', () async {
      final store = await create();
      final now = DateTime.utc(2026, 10, 18, 15, 4, 5);

      await _expectResetAt(store, now, hour, DateTime.utc(2026, 10, 18, 16));
    });

    test(
      'a timestamp exactly on a boundary belongs to the new window',
      () async {
        final store = await create();
        final now = DateTime.utc(2026, 10, 18);

        await _expectResetAt(store, now, day, DateTime.utc(2026, 10, 19));
      },
    );

    test('a new window starts at zero without a background job', () async {
      final store = await create();
      final start = DateTime.utc(2026, 10, 18);

      await store.admit(
        'user',
        start,
        limitTokens: 5,
        window: day,
        maxConcurrent: 2,
      );
      await store.record('user', 5, start, window: day);
      expect(
        await store.admit(
          'user',
          start,
          limitTokens: 5,
          window: day,
          maxConcurrent: 2,
        ),
        isA<RefusedLimit>(),
      );

      final nextWindow = start.add(day);
      expect(
        await store.admit(
          'user',
          nextWindow,
          limitTokens: 5,
          window: day,
          maxConcurrent: 2,
        ),
        isA<Admitted>(),
      );
    });

    test(
      'refuses with RefusedConcurrent when inFlight == maxConcurrent',
      () async {
        final store = await create();
        final now = DateTime.utc(2026, 10, 18, 12);

        expect(
          await store.admit(
            'user',
            now,
            limitTokens: 100,
            window: hour,
            maxConcurrent: 2,
          ),
          isA<Admitted>(),
        );
        expect(
          await store.admit(
            'user',
            now,
            limitTokens: 100,
            window: hour,
            maxConcurrent: 2,
          ),
          isA<Admitted>(),
        );
        expect(
          await store.admit(
            'user',
            now,
            limitTokens: 100,
            window: hour,
            maxConcurrent: 2,
          ),
          isA<RefusedConcurrent>(),
        );
      },
    );

    test('50 concurrent admits with maxConcurrent 2 admit exactly 2', () async {
      final store = await create();
      final now = DateTime.utc(2026, 10, 18, 12);

      final results = await Future.wait<Admission>([
        for (var i = 0; i < 50; i++)
          store.admit(
            'user',
            now,
            limitTokens: 100000,
            window: hour,
            maxConcurrent: 2,
          ),
      ]);

      expect(results.whereType<Admitted>().length, 2);
      expect(results.whereType<RefusedConcurrent>().length, 48);
      expect(results.whereType<RefusedLimit>(), isEmpty);
    });

    test('record adds tokens and frees the slot', () async {
      final store = await create();
      final now = DateTime.utc(2026, 10, 18, 12);

      expect(
        await store.admit(
          'user',
          now,
          limitTokens: 10,
          window: hour,
          maxConcurrent: 1,
        ),
        isA<Admitted>(),
      );
      expect(
        await store.admit(
          'user',
          now,
          limitTokens: 10,
          window: hour,
          maxConcurrent: 1,
        ),
        isA<RefusedConcurrent>(),
      );

      await store.record('user', 4, now, window: hour);

      expect(
        await store.admit(
          'user',
          now,
          limitTokens: 10,
          window: hour,
          maxConcurrent: 1,
        ),
        isA<Admitted>(),
      );
      await store.record('user', 6, now, window: hour);
      expect(
        await store.admit(
          'user',
          now,
          limitTokens: 10,
          window: hour,
          maxConcurrent: 1,
        ),
        isA<RefusedLimit>(),
      );
    });

    test('release frees the slot without adding tokens', () async {
      final store = await create();
      final now = DateTime.utc(2026, 10, 18, 12);

      expect(
        await store.admit(
          'user',
          now,
          limitTokens: 1,
          window: hour,
          maxConcurrent: 1,
        ),
        isA<Admitted>(),
      );
      expect(
        await store.admit(
          'user',
          now,
          limitTokens: 1,
          window: hour,
          maxConcurrent: 1,
        ),
        isA<RefusedConcurrent>(),
      );

      await store.release('user');

      expect(
        await store.admit(
          'user',
          now,
          limitTokens: 1,
          window: hour,
          maxConcurrent: 1,
        ),
        isA<Admitted>(),
      );
    });

    test(
      'an overshooting request can finish and the next admit is refused',
      () async {
        final store = await create();
        final now = DateTime.utc(2026, 1, 2, 3, 4, 5);

        expect(
          await store.admit(
            'user',
            now,
            limitTokens: 10,
            window: hour,
            maxConcurrent: 2,
          ),
          isA<Admitted>(),
        );
        await store.record('user', 25, now, window: hour);
        expect(
          await store.admit(
            'user',
            now,
            limitTokens: 10,
            window: hour,
            maxConcurrent: 2,
          ),
          isA<RefusedLimit>(),
        );
      },
    );

    test('a very large limit admits a user past usage and still counts '
        'concurrency', () async {
      // The relay passes this limit for a follow-up that is allowed past
      // the per-user limit. It is an ordinary limit, not a special value.
      const huge = 9007199254740991;
      final store = await create();
      final now = DateTime.utc(2026, 10, 18, 12);

      await store.admit(
        'user',
        now,
        limitTokens: 5,
        window: hour,
        maxConcurrent: 1,
      );
      await store.record('user', 25, now, window: hour);
      expect(
        await store.admit(
          'user',
          now,
          limitTokens: 5,
          window: hour,
          maxConcurrent: 1,
        ),
        isA<RefusedLimit>(),
      );

      expect(
        await store.admit(
          'user',
          now,
          limitTokens: huge,
          window: hour,
          maxConcurrent: 1,
        ),
        isA<Admitted>(),
      );
      expect(
        await store.admit(
          'user',
          now,
          limitTokens: huge,
          window: hour,
          maxConcurrent: 1,
        ),
        isA<RefusedConcurrent>(),
      );
    });

    test('record is attributed to the window containing its now', () async {
      final store = await create();
      final earlier = DateTime.utc(2026, 5, 1, 4, 30);
      final later = DateTime.utc(2026, 5, 1, 5, 10);

      await store.admit(
        'user',
        later,
        limitTokens: 8,
        window: hour,
        maxConcurrent: 1,
      );
      await store.record('user', 8, later, window: hour);
      expect(
        await store.admit(
          'user',
          earlier,
          limitTokens: 8,
          window: hour,
          maxConcurrent: 1,
        ),
        isA<Admitted>(),
      );
      expect(
        await store.admit(
          'user',
          later,
          limitTokens: 8,
          window: hour,
          maxConcurrent: 1,
        ),
        isA<RefusedLimit>(),
      );

      await store.admit(
        'other',
        earlier,
        limitTokens: 8,
        window: hour,
        maxConcurrent: 1,
      );
      await store.record('other', 8, earlier, window: hour);
      expect(
        await store.admit(
          'other',
          later,
          limitTokens: 8,
          window: hour,
          maxConcurrent: 1,
        ),
        isA<Admitted>(),
      );
    });
  });
}

DateTime _windowStart(DateTime now, Duration window) {
  final utc = now.toUtc();
  final size = window.inMicroseconds;
  final start = (utc.microsecondsSinceEpoch ~/ size) * size;
  return DateTime.fromMicrosecondsSinceEpoch(start, isUtc: true);
}

Future<void> _expectResetAt(
  UsageStore store,
  DateTime now,
  Duration window,
  DateTime expectedEnd,
) async {
  expect(_windowStart(now, window).add(window), expectedEnd);
  await store.admit(
    'user',
    now,
    limitTokens: 1,
    window: window,
    maxConcurrent: 1,
  );
  await store.record('user', 1, now, window: window);
  final refused = await store.admit(
    'user',
    now,
    limitTokens: 1,
    window: window,
    maxConcurrent: 1,
  );
  expect(refused, isA<RefusedLimit>());
  expect((refused as RefusedLimit).resetAt.toUtc(), expectedEnd);
}
