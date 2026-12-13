import 'package:b2c_commerce_starter/b2c_commerce_starter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('toString returns exactly userMessage', () {
    const error = CommerceException(
      CommerceFailure.declined,
      'The bank declined this payment.',
    );
    expect(error.toString(), 'The bank declined this payment.');
    expect(error.kind, CommerceFailure.declined);
  });

  test('isDefinitive matches the failure kind', () {
    expect(_definitive(CommerceFailure.outOfStock), isTrue);
    expect(_definitive(CommerceFailure.invalid), isTrue);
    expect(_definitive(CommerceFailure.declined), isTrue);
    expect(_definitive(CommerceFailure.rejected), isTrue);
    expect(_definitive(CommerceFailure.unavailable), isFalse);
    expect(_definitive(CommerceFailure.unknownOutcome), isFalse);
  });
}

bool _definitive(CommerceFailure kind) {
  return CommerceException(kind, 'message').isDefinitive;
}
