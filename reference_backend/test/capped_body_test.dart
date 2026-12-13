import 'dart:convert';

import 'package:shikkit_reference_backend/src/wire/capped_body.dart';
import 'package:test/test.dart';

import 'support/body_probe.dart';

void main() {
  group('readCapped', () {
    test('an empty stream returns BodyRead with no bytes', () async {
      final result = await readCapped(const Stream.empty(), 32);

      final read = switch (result) {
        BodyRead() => result,
        _ => fail('expected BodyRead, got $result'),
      };
      expect(read.bytes, isEmpty);
    });

    test('a body of exactly the limit returns all bytes (FR-009)', () async {
      final bytes = utf8.encode('a' * 32);
      final result = await readCapped(Stream.value(bytes), 32);

      final read = switch (result) {
        BodyRead() => result,
        _ => fail('expected BodyRead, got $result'),
      };
      expect(read.bytes, equals(bytes));
    });

    test('one byte over the limit is BodyTooLarge', () async {
      final result = await readCapped(Stream.value(utf8.encode('a' * 33)), 32);

      expect(result, isA<BodyTooLarge>());
    });

    test('an endless body over the limit cancels the source after the limit '
        'plus one chunk (FR-007)', () async {
      final probe = BodyProbe.endless(
        (index) => utf8.encode('${index % 10}' * 10),
      );

      final result = await readCapped(probe.stream, 25);

      expect(result, isA<BodyTooLarge>());
      expect(probe.chunksPulled, lessThanOrEqualTo(3));
      expect(probe.bytesPulled, lessThanOrEqualTo(25 + 10));

      // Reading stopped: the probe stops producing even after the event
      // queue drains (the reader paused its subscription; backpressure
      // keeps the generator from being pulled again).
      final pulled = probe.chunksPulled;
      await pumpEventQueue();
      expect(probe.chunksPulled, pulled);
    });

    test('a single chunk larger than the limit is BodyTooLarge', () async {
      final result = await readCapped(Stream.value(utf8.encode('a' * 100)), 32);

      expect(result, isA<BodyTooLarge>());
    });

    test('bytes are returned in order', () async {
      final probe = BodyProbe([
        utf8.encode('first,'),
        utf8.encode('second,'),
        utf8.encode('third'),
      ]);

      final result = await readCapped(probe.stream, 1024);

      final read = switch (result) {
        BodyRead() => result,
        _ => fail('expected BodyRead, got $result'),
      };
      expect(utf8.decode(read.bytes), 'first,second,third');
    });
  });
}
