import 'dart:convert';

import 'package:shikkit_reference_backend/src/wire/errors.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

/// `error.type` follows the contract example (`usage_limit` for
/// `usage_limit_reached`): one short snake_case category per row.
///
/// - unauthenticated → authentication
/// - usage_limit_reached → usage_limit (shown in contracts/proxy-wire.md)
/// - too_many_requests → rate_limit
/// - assistant_disabled → assistant_disabled
/// - upstream_unavailable → upstream
/// - request_too_large → request_too_large
/// - invalid_request → invalid_request
/// - auth_unavailable → auth
void main() {
  // Present in this test while responses are built. Builders take none of
  // these, and no body or header may echo them.
  const providerKey = 'sk-test-SECRET-1234';
  const upstreamText = 'upstream said quota exceeded at api.openai.internal';
  const callerToken = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.caller-token';

  // Must be in the future relative to the run: the retry-after assertion
  // compares against DateTime.now(), and a past instant makes the server
  // clamp retry-after to 0 (a fixed date here failed the test starting
  // 2026-10-19).
  final resetAt = DateTime.now().toUtc().add(const Duration(hours: 1));

  final cases = <_FailureCase>[
    _FailureCase(
      status: 401,
      code: 'unauthenticated',
      type: 'authentication',
      build: unauthenticated,
    ),
    _FailureCase(
      status: 429,
      code: 'usage_limit_reached',
      type: 'usage_limit',
      build: () => usageLimitReached(resetAt),
      expectResetAt: true,
    ),
    _FailureCase(
      status: 429,
      code: 'too_many_requests',
      type: 'rate_limit',
      build: tooManyRequests,
      expectShortRetryAfter: true,
    ),
    _FailureCase(
      status: 503,
      code: 'assistant_disabled',
      type: 'assistant_disabled',
      build: assistantDisabled,
    ),
    _FailureCase(
      status: 503,
      code: 'upstream_unavailable',
      type: 'upstream',
      build: upstreamUnavailable,
    ),
    _FailureCase(
      status: 413,
      code: 'request_too_large',
      type: 'request_too_large',
      build: requestTooLarge,
    ),
    _FailureCase(
      status: 400,
      code: 'invalid_request',
      type: 'invalid_request',
      build: invalidRequest,
    ),
    _FailureCase(
      status: 503,
      code: 'auth_unavailable',
      type: 'auth',
      build: authUnavailable,
    ),
  ];

  for (final failure in cases) {
    test('${failure.code} matches the wire failure row', () async {
      final response = failure.build();
      expect(response.statusCode, failure.status);

      final contentType = response.headers['content-type'];
      expect(contentType, isNotNull);
      expect(contentType!.split(';').first.trim(), 'application/json');

      final raw = await response.readAsString();
      final decoded = jsonDecode(raw);
      expect(decoded, isA<Map>());
      final body = Map<String, Object?>.from(decoded as Map);
      expect(body.keys, ['error']);
      expect(body['error'], isA<Map>());
      final error = Map<String, Object?>.from(body['error']! as Map);

      expect(error['code'], failure.code);
      expect(error['type'], failure.type);
      expect(error['message'], isA<String>());
      expect((error['message']! as String).isNotEmpty, isTrue);

      if (failure.expectResetAt) {
        expect(
          error.keys,
          containsAll(['code', 'type', 'message', 'reset_at']),
        );
        expect(error.keys, hasLength(4));
        final reset = error['reset_at']! as String;
        final parsed = DateTime.parse(reset);
        expect(parsed.isUtc, isTrue);
        expect(parsed, resetAt);
        expect(reset.endsWith('Z'), isTrue);

        final retryAfter = response.headers['retry-after'];
        expect(retryAfter, isNotNull);
        final seconds = int.parse(retryAfter!);
        final expected = resetAt.difference(DateTime.now().toUtc()).inSeconds;
        expect((seconds - expected).abs(), lessThanOrEqualTo(2));
      } else {
        expect(error.containsKey('reset_at'), isFalse);
        expect(error.keys, ['code', 'type', 'message']);
      }

      if (failure.expectShortRetryAfter) {
        final retryAfter = response.headers['retry-after'];
        expect(retryAfter, isNotNull);
        final seconds = int.parse(retryAfter!);
        expect(seconds, inInclusiveRange(1, 30));
      } else if (!failure.expectResetAt) {
        expect(response.headers.containsKey('retry-after'), isFalse);
      }

      final haystack = '$raw ${response.headers}';
      expect(haystack.contains(providerKey), isFalse);
      expect(haystack.contains(upstreamText), isFalse);
      expect(haystack.contains(callerToken), isFalse);
    });

    test('${failure.code} can be read off the response it was built for', () {
      final response = failure.build();

      expect(errorCodeOf(response), failure.code);
      // Only the code: the context is not a second place for anything else.
      expect(response.context.values.single, failure.code);
      expect(
        errorCodeOf(response.change(headers: const {'x-other': 'y'})),
        failure.code,
      );
    });
  }

  test('an answer built elsewhere carries no error code', () {
    expect(errorCodeOf(Response(404)), isNull);
    expect(errorCodeOf(Response.ok('{}')), isNull);
  });
}

final class _FailureCase {
  _FailureCase({
    required this.status,
    required this.code,
    required this.type,
    required this.build,
    this.expectResetAt = false,
    this.expectShortRetryAfter = false,
  });

  final int status;
  final String code;
  final String type;
  final Response Function() build;
  final bool expectResetAt;
  final bool expectShortRetryAfter;
}
