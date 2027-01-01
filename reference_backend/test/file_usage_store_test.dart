import 'dart:io';

import 'package:shikkit_reference_backend/src/limits/file_usage_store.dart';
import 'package:shikkit_reference_backend/src/limits/usage_store.dart';
import 'package:shikkit_reference_backend/testing/usage_reader_contract.dart';
import 'package:shikkit_reference_backend/testing/usage_store_contract.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  var sequence = 0;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('file_usage_');
  });

  tearDown(() async {
    if (dir.existsSync()) await dir.delete(recursive: true);
  });

  usageStoreContractTests(() async {
    sequence += 1;
    return FileUsageStore('${dir.path}/usage-$sequence.json');
  });

  usageReaderContractTests(() async {
    sequence += 1;
    return FileUsageStore('${dir.path}/usage-$sequence.json');
  });

  test('totals survive a new instance on the same path', () async {
    final path = '${dir.path}/survives.json';
    final now = DateTime.utc(2026, 10, 18, 8);
    const window = Duration(hours: 24);

    final first = FileUsageStore(path);
    await first.admit(
      'user',
      now,
      limitTokens: 10,
      window: window,
      maxConcurrent: 2,
    );
    await first.record('user', 6, now, window: window);

    final reopened = FileUsageStore(path);
    await reopened.admit(
      'user',
      now,
      limitTokens: 10,
      window: window,
      maxConcurrent: 2,
    );
    await reopened.record('user', 4, now, window: window);
    expect(
      await reopened.admit(
        'user',
        now,
        limitTokens: 10,
        window: window,
        maxConcurrent: 2,
      ),
      isA<RefusedLimit>(),
    );
  });

  test('a crash mid-write leaves the previous file intact', () async {
    final path = '${dir.path}/atomic.json';
    final now = DateTime.utc(2026, 10, 18, 8);
    const window = Duration(hours: 24);

    final created = FileUsageStore(path);
    await created.admit(
      'user',
      now,
      limitTokens: 20,
      window: window,
      maxConcurrent: 2,
    );
    await created.record('user', 6, now, window: window);

    var armed = false;
    late List<int> previous;
    final crashing = FileUsageStore(
      path,
      beforeRename: (File temporary) {
        if (!armed) return;
        expect(temporary.path, isNot(path));
        expect(temporary.existsSync(), isTrue);
        expect(File(path).readAsBytesSync(), previous);
        throw const FileSystemException('simulated crash before rename');
      },
    );
    await crashing.admit(
      'user',
      now,
      limitTokens: 20,
      window: window,
      maxConcurrent: 2,
    );
    previous = await File(path).readAsBytes();
    armed = true;
    await expectLater(
      crashing.record('user', 9, now, window: window),
      throwsA(isA<FileSystemException>()),
    );
    expect(await File(path).readAsBytes(), previous);

    // Used is still 6: a limit of 7 admits, and one more token fills it.
    // A crashed write of 9 more would already be over 7. A reset to 0 would
    // still be under 7 after recording 1.
    final reopened = FileUsageStore(path);
    expect(
      await reopened.admit(
        'user',
        now,
        limitTokens: 7,
        window: window,
        maxConcurrent: 2,
      ),
      isA<Admitted>(),
    );
    await reopened.record('user', 1, now, window: window);
    expect(
      await reopened.admit(
        'user',
        now,
        limitTokens: 7,
        window: window,
        maxConcurrent: 2,
      ),
      isA<RefusedLimit>(),
    );
  });

  test('a corrupt file throws a clear message and is not reset', () async {
    final file = File('${dir.path}/corrupt.json');
    await file.writeAsString('{');

    Object? error;
    try {
      FileUsageStore(file.path);
    } catch (caught) {
      error = caught;
    }

    expect(error, isNotNull);
    final message = error.toString().toLowerCase();
    expect(message, contains('corrupt.json'));
    expect(
      message,
      anyOf(
        contains('corrupt'),
        contains('invalid'),
        contains('malformed'),
        contains('not valid'),
      ),
    );
    expect(await file.readAsString(), '{');
  });

  test('an unwritable path throws at construction', () async {
    final blocker = File('${dir.path}/not-a-directory');
    await blocker.writeAsString('x');
    final path = '${blocker.path}/usage.json';

    Object? error;
    try {
      FileUsageStore(path);
    } catch (caught) {
      error = caught;
    }

    expect(error, isNotNull);
    expect(error.toString(), contains('usage.json'));
  });
}
