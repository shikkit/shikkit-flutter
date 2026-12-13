import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

void main() {
  test('ProviderFailureKind has exactly the three proxy failure values', () {
    expect(ProviderFailureKind.values, [
      ProviderFailureKind.limitReached,
      ProviderFailureKind.unauthenticated,
      ProviderFailureKind.unavailable,
    ]);
  });

  test('ProviderFailure defaults detail to empty and carries the fields', () {
    const failure = ProviderFailure(ProviderFailureKind.limitReached);
    expect(failure.kind, ProviderFailureKind.limitReached);
    expect(failure.detail, '');
    expect(failure.resetAt, isNull);
    expect(failure.statusCode, isNull);

    final resetAt = DateTime.utc(2026, 10, 18);
    final full = ProviderFailure(
      ProviderFailureKind.unauthenticated,
      resetAt: resetAt,
      statusCode: 401,
      detail: 'developer note',
    );
    expect(full.kind, ProviderFailureKind.unauthenticated);
    expect(full.resetAt, resetAt);
    expect(full.resetAt!.isUtc, isTrue);
    expect(full.statusCode, 401);
    expect(full.detail, 'developer note');
  });

  test('ProviderException defaults failure to unavailable', () {
    expect(
      ProviderException('x').failure.kind,
      ProviderFailureKind.unavailable,
    );
  });

  test('existing ProviderException call shape and toString stay unchanged', () {
    final error = ProviderException('msg', statusCode: 500, cause: 'boom');
    expect(error.message, 'msg');
    expect(error.statusCode, 500);
    expect(error.cause, 'boom');
    expect(error.failure.kind, ProviderFailureKind.unavailable);
    expect(error.toString(), 'ProviderException (HTTP 500): msg');
  });
}
