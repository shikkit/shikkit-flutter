import 'dart:io';

import 'package:shikkit_reference_backend/src/limits/file_usage_store.dart';
import 'package:shikkit_reference_backend/src/limits/usage_store.dart';
import 'package:test/test.dart';

import 'support/failing_file_store.dart';

/// CR-0010: what the file usage store does when its write fails.
///
/// `FailingFileStore` builds a real `FileUsageStore` in a temp directory
/// whose write hook throws while [FailingFileStore.failing] is true. The
/// ledger change happens before the write, exactly where a disk that stops
/// working breaks it. Nothing here prints or asserts on the exception
/// text: a failed write is observed through the types it returns, the slot
/// state seen by the next call, the file bytes and the files left behind.
void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('file_store_failure_');
  });

  tearDown(() async {
    if (dir.existsSync()) await dir.delete(recursive: true);
  });

  const window = Duration(hours: 24);
  final now = DateTime.utc(2026, 12, 11, 9);

  /// One admission attempt for [userId] with the given concurrency limit.
  Future<Admission> admit(
    FileUsageStore store,
    String userId,
    int maxConcurrent, {
    int limitTokens = 100,
  }) {
    return store.admit(
      userId,
      now,
      limitTokens: limitTokens,
      window: window,
      maxConcurrent: maxConcurrent,
    );
  }

  group('a failed write at admission', () {
    test('throws, and the next admit for the user is Admitted', () async {
      final failing = FailingFileStore(dir);
      failing.failing = true;

      await expectLater(
        admit(failing.store, 'a', 1),
        throwsA(isA<FileSystemException>()),
      );

      failing.failing = false;
      expect(await admit(failing.store, 'a', 1), isA<Admitted>());
    });

    test('three failed admits in a row do not add up', () async {
      final failing = FailingFileStore(dir);
      failing.failing = true;

      for (var i = 0; i < 3; i++) {
        await expectLater(
          admit(failing.store, 'a', 1),
          throwsA(isA<FileSystemException>()),
        );
      }

      failing.failing = false;
      expect(await admit(failing.store, 'a', 1), isA<Admitted>());
    });

    test(
      'neither frees early nor loses the slot of a request in flight',
      () async {
        final failing = FailingFileStore(dir);

        // One admitted request in flight, written to the file.
        expect(await admit(failing.store, 'a', 2), isA<Admitted>());

        // A second admission for the same user fails its write.
        failing.failing = true;
        await expectLater(
          admit(failing.store, 'a', 2),
          throwsA(isA<FileSystemException>()),
        );

        // The first request ends normally.
        failing.failing = false;
        await failing.store.release('a');

        // With the in-flight slot freed, a concurrency limit of 1 admits:
        // the failed admission neither freed that slot early nor lost it.
        expect(await admit(failing.store, 'a', 1), isA<Admitted>());
      },
    );

    test('leaves another user untouched', () async {
      final failing = FailingFileStore(dir);

      expect(await admit(failing.store, 'b', 1), isA<Admitted>());

      failing.failing = true;
      await expectLater(
        admit(failing.store, 'a', 1),
        throwsA(isA<FileSystemException>()),
      );

      // The other user's slot is untouched, and the store keeps serving it:
      // the failed write did not stall or poison later operations.
      failing.failing = false;
      await failing.store.release('b');
      expect(await admit(failing.store, 'b', 1), isA<Admitted>());
    });

    test('writes nothing and leaves no temp file', () async {
      final failing = FailingFileStore(dir);

      // One successful write first, so the file holds a real snapshot.
      expect(await admit(failing.store, 'a', 1), isA<Admitted>());
      await failing.store.release('a');
      final before = await File('${dir.path}/usage.json').readAsBytes();

      failing.failing = true;
      await expectLater(
        admit(failing.store, 'a', 1),
        throwsA(isA<FileSystemException>()),
      );

      expect(await File('${dir.path}/usage.json').readAsBytes(), before);
      final names = dir
          .listSync()
          .map((entry) => entry.uri.pathSegments.last)
          .toList();
      expect(names.where((name) => name.endsWith('.tmp')), isEmpty);
      expect(names, ['usage.json']);
    });
  });

  group('a refused admission while the write is failing', () {
    test('is refused on the limit as before, and writes nothing', () async {
      final failing = FailingFileStore(dir);

      // Fill the window first, with working writes.
      expect(
        await admit(failing.store, 'a', 1, limitTokens: 5),
        isA<Admitted>(),
      );
      await failing.store.record('a', 5, now, window: window);

      // The user is over the limit: the refusal answers as before, no
      // write happens, and nothing throws.
      final hookCalls = failing.hookCalls;
      failing.failing = true;
      expect(
        await admit(failing.store, 'a', 1, limitTokens: 5),
        isA<RefusedLimit>(),
      );
      expect(failing.hookCalls, hookCalls);
    });

    test(
      'is refused on the concurrency limit as before, and writes nothing',
      () async {
        final failing = FailingFileStore(dir);

        expect(await admit(failing.store, 'a', 1), isA<Admitted>());

        final hookCalls = failing.hookCalls;
        failing.failing = true;
        expect(await admit(failing.store, 'a', 1), isA<RefusedConcurrent>());
        expect(failing.hookCalls, hookCalls);
      },
    );
  });

  group('a failed write at record or release', () {
    test(
      'a failed record still counts the tokens and frees the slot',
      () async {
        final failing = FailingFileStore(dir);

        expect(await admit(failing.store, 'a', 1), isA<Admitted>());

        failing.failing = true;
        await expectLater(
          failing.store.record('a', 7, now, window: window),
          throwsA(isA<FileSystemException>()),
        );

        // The slot is free: the next admission with a limit of 1 is Admitted.
        failing.failing = false;
        expect(await admit(failing.store, 'a', 1), isA<Admitted>());

        // The tokens were counted in memory: a limit equal to the recorded
        // tokens now refuses for that window.
        expect(
          await admit(failing.store, 'a', 1, limitTokens: 7),
          isA<RefusedLimit>(),
        );
      },
    );

    test('a failed release still frees the slot', () async {
      final failing = FailingFileStore(dir);

      expect(await admit(failing.store, 'a', 1), isA<Admitted>());

      failing.failing = true;
      await expectLater(
        failing.store.release('a'),
        throwsA(isA<FileSystemException>()),
      );

      failing.failing = false;
      expect(await admit(failing.store, 'a', 1), isA<Admitted>());
    });

    test('leaves the file untouched and no temp file', () async {
      final failing = FailingFileStore(dir);

      expect(await admit(failing.store, 'a', 1), isA<Admitted>());
      final before = await File('${dir.path}/usage.json').readAsBytes();

      failing.failing = true;
      await expectLater(
        failing.store.release('a'),
        throwsA(isA<FileSystemException>()),
      );
      await expectLater(
        failing.store.record('a', 3, now, window: window),
        throwsA(isA<FileSystemException>()),
      );

      expect(await File('${dir.path}/usage.json').readAsBytes(), before);
      final names = dir
          .listSync()
          .map((entry) => entry.uri.pathSegments.last)
          .toList();
      expect(names.where((name) => name.endsWith('.tmp')), isEmpty);
      expect(names, ['usage.json']);
    });
  });
}
