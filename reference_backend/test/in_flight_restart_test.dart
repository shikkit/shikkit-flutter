import 'dart:convert';
import 'dart:io';

import 'package:shikkit_reference_backend/src/limits/file_usage_store.dart';
import 'package:shikkit_reference_backend/src/limits/memory_usage_store.dart';
import 'package:shikkit_reference_backend/src/limits/usage_store.dart';
import 'package:test/test.dart';

import 'support/fake_upstream.dart';
import 'support/relay_session.dart';

/// CR-0011: a restarted relay must not keep a user's in-flight slot from the
/// earlier run.
///
/// One file per user story (`US1` to `US4`). Files are built either by hand
/// (`writeUsageFile`) or by the real writer (`FileUsageStore.admit` without a
/// release), then reopened the way a restarted process would. The relay-level
/// test observes status codes only: no exception text or path is expected or
/// printed here.
void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('in_flight_restart_');
  });

  tearDown(() async {
    if (dir.existsSync()) await dir.delete(recursive: true);
  });

  group('US1', () {
    test('a slot left in the file by an earlier run is not restored', () async {
      final path = '${dir.path}/usage.json';
      // The real writer: the earlier process admitted and never released.
      final earlier = FileUsageStore(path);
      await earlier.admit(
        'user',
        now,
        limitTokens: 10,
        window: window,
        maxConcurrent: 1,
      );

      // A restarted process opens the same file.
      final restarted = FileUsageStore(path);
      final result = await restarted.admit(
        'user',
        now,
        limitTokens: 10,
        window: window,
        maxConcurrent: 1,
      );
      expect(result, isA<Admitted>());
    });

    test(
      'every user with an in-flight count in the file starts at zero',
      () async {
        final path = '${dir.path}/usage.json';
        await writeUsageFile(path, {
          'alice': {'inFlight': 1, 'usage': <String, Object?>{}},
          'bob': {'inFlight': 5, 'usage': <String, Object?>{}},
          'carol': {'inFlight': 1, 'usage': <String, Object?>{}},
        });
        final store = FileUsageStore(path);
        for (final id in ['alice', 'bob', 'carol']) {
          final first = await store.admit(
            id,
            now,
            limitTokens: 10,
            window: window,
            maxConcurrent: 1,
          );
          expect(first, isA<Admitted>(), reason: id);
          final second = await store.admit(
            id,
            now,
            limitTokens: 10,
            window: window,
            maxConcurrent: 1,
          );
          expect(second, isA<RefusedConcurrent>(), reason: id);
        }
      },
    );

    test('the relay admits the user the earlier run left in flight', () async {
      final path = '${dir.path}/usage.json';
      // The real writer, under the id the static token `good` verifies to.
      final earlier = FileUsageStore(path);
      await earlier.admit(
        'user-a',
        now,
        limitTokens: 100000,
        window: window,
        maxConcurrent: 1,
      );

      final session = await RelaySession.start(
        store: FileUsageStore(path),
        maxConcurrent: 1,
        script: [_ok],
      );
      addTearDown(session.close);

      final response = await session.post(
        '/chat/completions',
        body: chat,
        token: 'good',
      );
      expect(response.statusCode, 200, reason: response.body);
    });
  });
  group('US2', () {
    test('usage in the file still refuses a user at the token limit', () async {
      final path = '${dir.path}/usage.json';
      final key =
          '${window.inMicroseconds}:${windowStart(now, window).microsecondsSinceEpoch}';
      await writeUsageFile(path, {
        'user': {
          'inFlight': 1,
          'usage': {key: 10},
        },
      });
      final withInFlight = FileUsageStore(path);
      final result = await withInFlight.admit(
        'user',
        now,
        limitTokens: 10,
        window: window,
        maxConcurrent: 1,
      );
      expect(result, isA<RefusedLimit>());

      // The same usage with nothing in flight: still refused.
      await writeUsageFile(path, {
        'user': {
          'inFlight': 0,
          'usage': {key: 10},
        },
      });
      final withoutInFlight = FileUsageStore(path);
      final other = await withoutInFlight.admit(
        'user',
        now,
        limitTokens: 10,
        window: window,
        maxConcurrent: 1,
      );
      expect(other, isA<RefusedLimit>());
    });

    test('new usage adds to the restored figure, not to zero', () async {
      final path = '${dir.path}/usage.json';
      final key =
          '${window.inMicroseconds}:${windowStart(now, window).microsecondsSinceEpoch}';
      await writeUsageFile(path, {
        'user': {
          'inFlight': 1,
          'usage': {key: 6},
        },
      });
      final store = FileUsageStore(path);
      final admitted = await store.admit(
        'user',
        now,
        limitTokens: 10,
        window: window,
        maxConcurrent: 1,
      );
      expect(admitted, isA<Admitted>());
      await store.record('user', 4, now, window: window);
      final next = await store.admit(
        'user',
        now,
        limitTokens: 10,
        window: window,
        maxConcurrent: 1,
      );
      // 6 restored + 4 recorded = 10, the limit.
      expect(next, isA<RefusedLimit>());
    });
  });
  group('US3', () {
    test('a file in the earlier format loads without error', () async {
      final path = '${dir.path}/earlier-format.json';
      final key =
          '${window.inMicroseconds}:${windowStart(now, window).microsecondsSinceEpoch}';
      await writeUsageFile(path, {
        'user': {
          'inFlight': 1,
          'usage': {key: 4},
        },
      });

      final store = FileUsageStore(path);
      expect(
        await store.admit(
          'user',
          now,
          limitTokens: 10,
          window: window,
          maxConcurrent: 1,
        ),
        isA<Admitted>(),
      );
    });

    test('no users in the file and no file yet both load and admit', () async {
      final emptyPath = '${dir.path}/no-users.json';
      await writeUsageFile(emptyPath, <String, Object?>{});
      final empty = FileUsageStore(emptyPath);
      expect(
        await empty.admit(
          'user',
          now,
          limitTokens: 10,
          window: window,
          maxConcurrent: 1,
        ),
        isA<Admitted>(),
      );

      // The parent directory exists; the file itself does not yet.
      final missing = FileUsageStore('${dir.path}/not-created-yet.json');
      expect(
        await missing.admit(
          'user',
          now,
          limitTokens: 10,
          window: window,
          maxConcurrent: 1,
        ),
        isA<Admitted>(),
      );
    });

    test(
      'an in-flight value that is not a whole number stops the relay',
      () async {
        const cases = <String, Object>{
          'minus-one': -1,
          'a-string': 'x',
          'a-fraction': 1.5,
        };
        for (final entry in cases.entries) {
          final path = '${dir.path}/${entry.key}.json';
          await writeUsageFile(path, {
            'user': {'inFlight': entry.value, 'usage': <String, Object?>{}},
          });

          Object? error;
          try {
            FileUsageStore(path);
          } catch (caught) {
            error = caught;
          }

          // The same thrown type and message text the corrupt-file test
          // asserts (file_usage_store_test.dart).
          expect(error, isA<FormatException>(), reason: entry.key);
          final message = error.toString().toLowerCase();
          expect(message, contains('${entry.key}.json'), reason: entry.key);
          expect(
            message,
            anyOf(
              contains('corrupt'),
              contains('invalid'),
              contains('malformed'),
              contains('not valid'),
            ),
            reason: entry.key,
          );
        }
      },
    );

    test('a broken JSON file stops the relay and is not reset', () async {
      final path = '${dir.path}/broken.json';
      await File(path).writeAsString('{');

      Object? error;
      try {
        FileUsageStore(path);
      } catch (caught) {
        error = caught;
      }

      // The same thrown type and message text the corrupt-file test
      // asserts (file_usage_store_test.dart).
      expect(error, isA<FormatException>());
      final message = error.toString().toLowerCase();
      expect(message, contains('broken.json'));
      expect(
        message,
        anyOf(
          contains('corrupt'),
          contains('invalid'),
          contains('malformed'),
          contains('not valid'),
        ),
      );
      expect(await File(path).readAsString(), '{');
    });
  });
  group('US4', () {
    test(
      'a file store still refuses a second slot in one process life',
      () async {
        await expectOneSlotAtATime(FileUsageStore('${dir.path}/usage.json'));
      },
    );

    test(
      'a memory store still refuses a second slot in one process life',
      () async {
        await expectOneSlotAtATime(MemoryUsageStore());
      },
    );

    test(
      'the written file still carries inFlight for the earlier version',
      () async {
        final path = '${dir.path}/on-disk.json';
        final store = FileUsageStore(path);
        await store.admit(
          'user',
          now,
          limitTokens: 10,
          window: window,
          maxConcurrent: 1,
        );

        final onDisk =
            jsonDecode(await File(path).readAsString()) as Map<String, Object?>;
        final users = onDisk['users'] as Map<String, Object?>;
        final user = users['user'] as Map<String, Object?>;
        expect(user['inFlight'], 1);
      },
    );
  });
}

/// A fixed instant, so window keys are stable across stores and tests.
final now = DateTime.utc(2026, 12, 11, 8);

/// The window the tests align their usage keys to.
const window = Duration(hours: 24);

/// Writes a usage snapshot the way [FileUsageStore] lays it out on disk.
Future<void> writeUsageFile(String path, Map<String, Object?> users) async {
  await File(path).writeAsString(jsonEncode({'users': users}), flush: true);
}

/// One process life: the first admit takes the only slot, a second admit
/// for the same user is refused, and a release gives the slot back.
Future<void> expectOneSlotAtATime(UsageStore store) async {
  Future<Admission> ask() => store.admit(
    'user',
    now,
    limitTokens: 10,
    window: window,
    maxConcurrent: 1,
  );

  expect(await ask(), isA<Admitted>());
  expect(await ask(), isA<RefusedConcurrent>());
  await store.release('user');
  expect(await ask(), isA<Admitted>());
}

/// A small valid non-streaming chat body (as in `store_failure_test.dart`).
const chat =
    '{"model":"client-model","stream":false,'
    '"messages":[{"role":"user","content":"hello"}]}';

/// One scripted successful upstream round trip (as in `store_failure_test.dart`).
UpstreamBehavior get _ok =>
    UpstreamBehavior.json(text: 'ok', promptTokens: 5, completionTokens: 3);
