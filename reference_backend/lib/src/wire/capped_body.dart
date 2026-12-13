import 'dart:async';

/// The result of reading a request body under a byte cap.
///
/// The reader either collected the whole body (at most the cap) or refused
/// it as soon as the running total passed the cap and stopped reading it.
sealed class CappedBody {
  const CappedBody();
}

/// The body fit under the cap. [bytes] holds at most `maxRequestBytes`.
final class BodyRead extends CappedBody {
  const BodyRead(this.bytes);

  /// The collected body bytes, in arrival order.
  final List<int> bytes;
}

/// The body passed the cap. No bytes are kept from it.
final class BodyTooLarge extends CappedBody {
  const BodyTooLarge();

  @override
  String toString() => 'BodyTooLarge';
}

/// Reads [source] chunk by chunk and refuses it as soon as the running
/// total is above [limit].
///
/// While the total is at or below [limit] the bytes are kept in arrival
/// order; a body of exactly [limit] bytes is accepted. As soon as the total
/// passes [limit] the subscription is paused (backpressure, not
/// cancellation: `dart:io` destroys the whole connection when a request
/// body subscription is cancelled, which would make the early close after
/// the refusal impossible) and [BodyTooLarge] is returned, so the reader
/// never holds more than [limit] plus the last chunk received, and a
/// producer that keeps writing is blocked by backpressure.
Future<CappedBody> readCapped(Stream<List<int>> source, int limit) {
  final completer = Completer<CappedBody>();
  final bytes = <int>[];
  StreamSubscription<List<int>>? subscription;
  subscription = source.listen(
    (chunk) {
      bytes.addAll(chunk);
      if (bytes.length > limit) {
        final pending = subscription;
        subscription = null;
        pending?.pause();
        if (!completer.isCompleted) completer.complete(const BodyTooLarge());
      }
    },
    onError: (Object error, StackTrace stackTrace) {
      if (!completer.isCompleted) completer.completeError(error, stackTrace);
    },
    onDone: () {
      if (!completer.isCompleted) completer.complete(BodyRead(bytes));
    },
  );
  return completer.future;
}
