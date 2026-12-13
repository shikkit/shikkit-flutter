import 'package:shikkit_core/src/events/confirmation_decision.dart';
import 'package:shikkit_core/src/events/turn_cancellation.dart';
import 'package:test/test.dart';

void main() {
  group('ConfirmationDecision', () {
    test('first call wins and later calls are ignored', () async {
      final approved = ConfirmationDecision();
      approved.approve();
      approved.approve();
      approved.reject();
      expect(approved.isDecided, isTrue);
      expect(await approved.future, isTrue);

      final rejected = ConfirmationDecision();
      rejected.reject();
      rejected.approve();
      expect(rejected.isDecided, isTrue);
      expect(await rejected.future, isFalse);
    });

    test('isDecided flips once and future completes once', () async {
      final decision = ConfirmationDecision();
      expect(decision.isDecided, isFalse);

      final values = <bool>[];
      final first = decision.future.then(values.add);
      final second = decision.future.then(values.add);
      decision.approve();
      decision.reject();
      await Future.wait([first, second]);

      expect(decision.isDecided, isTrue);
      expect(values, [true, true]);
    });
  });

  group('TurnCancellation', () {
    test('cancel is idempotent and whenCancelled completes once', () async {
      final token = TurnCancellation();
      expect(token.isCancelled, isFalse);

      final signals = <int>[];
      final first = token.whenCancelled.then((_) => signals.add(1));
      final second = token.whenCancelled.then((_) => signals.add(1));
      token.cancel();
      token.cancel();
      await Future.wait([first, second]);

      expect(token.isCancelled, isTrue);
      expect(signals, [1, 1]);
    });
  });
}
