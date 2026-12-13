import 'dart:async';
import 'dart:io';

import 'package:shikkit_reference_backend/src/shutdown.dart';
import 'package:test/test.dart';

/// CR-0010 story 1: any number of stop signals close together stop the relay
/// once, exit normally and print no error.
///
/// The once-only stop is tested directly, without OS signals: two `request`
/// calls in the same turn must run the close action once and complete `done`
/// with no error reaching the zone.
void main() {
  test('two requests in the same turn close once and complete done', () async {
    final zoneErrors = <Object>[];
    await runZonedGuarded(() async {
      var closeCalls = 0;
      final gate = Completer<void>();
      final shutdown = OnceShutdown(() {
        closeCalls += 1;
        return gate.future;
      });
      final first = shutdown.request();
      final second = shutdown.request();
      expect(closeCalls, 1, reason: 'the second request must not close again');
      gate.complete();
      await first;
      await second;
      await shutdown.done;
      expect(closeCalls, 1);
    }, (error, stackTrace) => zoneErrors.add(error));
    expect(zoneErrors, isEmpty);
  });

  test(
    'a third request after done returns at once and closes nothing',
    () async {
      var closeCalls = 0;
      final shutdown = OnceShutdown(() async {
        closeCalls += 1;
      });
      await shutdown.request();
      await shutdown.done;
      await shutdown.request();
      expect(closeCalls, 1);
    },
  );

  test(
    'a throwing close completes done with that error, request never throws',
    () async {
      final zoneErrors = <Object>[];
      await runZonedGuarded(() async {
        var closeCalls = 0;
        final shutdown = OnceShutdown(() async {
          closeCalls += 1;
          throw const FileSystemException('close failed');
        });
        // The expectation is attached before the error completes `done`,
        // so the erroring future always has a listener.
        final doneThrows = expectLater(
          shutdown.done,
          throwsA(isA<FileSystemException>()),
        );
        await shutdown.request();
        await shutdown.request();
        expect(closeCalls, 1);
        await doneThrows;
      }, (error, stackTrace) => zoneErrors.add(error));
      expect(zoneErrors, isEmpty);
    },
  );
}
