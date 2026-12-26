import 'dart:convert';

import 'package:shelf/shelf.dart';

/// Seconds a client should wait before retrying a concurrency refusal.
///
/// Short on purpose: this is not the usage-window reset (often 24 hours).
const int _shortRetryAfterSeconds = 1;

/// Missing, malformed, expired, or invalid token. `401 unauthenticated`.
Response unauthenticated() {
  return _failure(
    status: 401,
    code: 'unauthenticated',
    type: 'authentication',
    message: 'Authentication required.',
  );
}

/// User is at or over their limit. `429 usage_limit_reached`.
///
/// [resetAt] is written as ISO 8601 UTC in `error.reset_at`. `Retry-After`
/// is the whole number of seconds until that instant.
Response usageLimitReached(DateTime resetAt) {
  final utc = resetAt.toUtc();
  final seconds = utc.difference(DateTime.now().toUtc()).inSeconds;
  return _failure(
    status: 429,
    code: 'usage_limit_reached',
    type: 'usage_limit',
    message: 'Daily limit reached.',
    resetAt: utc.toIso8601String(),
    retryAfterSeconds: seconds < 0 ? 0 : seconds,
  );
}

/// Too many simultaneous requests from this user. `429 too_many_requests`.
Response tooManyRequests() {
  return _failure(
    status: 429,
    code: 'too_many_requests',
    type: 'rate_limit',
    message: 'Too many simultaneous requests.',
    retryAfterSeconds: _shortRetryAfterSeconds,
  );
}

/// Operator kill switch is active. `503 assistant_disabled`.
Response assistantDisabled() {
  return _failure(
    status: 503,
    code: 'assistant_disabled',
    type: 'assistant_disabled',
    message: 'Assistant is disabled.',
  );
}

/// Provider failed, rate-limited the backend, or timed out.
/// `503 upstream_unavailable`.
Response upstreamUnavailable() {
  return _failure(
    status: 503,
    code: 'upstream_unavailable',
    type: 'upstream',
    message: 'Upstream provider is unavailable.',
  );
}

/// Body is too large. `413 request_too_large`.
Response requestTooLarge() {
  return _failure(
    status: 413,
    code: 'request_too_large',
    type: 'request_too_large',
    message: 'Request is too large.',
  );
}

/// Malformed body. `400 invalid_request`.
Response invalidRequest() {
  return _failure(
    status: 400,
    code: 'invalid_request',
    type: 'invalid_request',
    message: 'Request is invalid.',
  );
}

/// Token verifier itself failed. `503 auth_unavailable`.
Response authUnavailable() {
  return _failure(
    status: 503,
    code: 'auth_unavailable',
    type: 'auth',
    message: 'Authentication service is unavailable.',
  );
}

/// Key of the error code in a failure answer's [Response.context].
///
/// Context never reaches the wire. The handler reads the code from it to log
/// what the app was answered, so no code is written twice.
const _codeKey = 'shikkit_reference_backend.error_code';

/// The `error.code` of an answer built in this library, or null for any
/// other [response].
String? errorCodeOf(Response response) {
  return response.context[_codeKey] as String?;
}

/// OpenAI error body. Callers cannot pass a key, token, or upstream text.
Response _failure({
  required int status,
  required String code,
  required String type,
  required String message,
  String? resetAt,
  int? retryAfterSeconds,
}) {
  final error = <String, Object?>{
    'code': code,
    'type': type,
    'message': message,
    'reset_at': ?resetAt,
  };
  return Response(
    status,
    body: utf8.encode(jsonEncode({'error': error})),
    headers: {
      'content-type': 'application/json',
      if (retryAfterSeconds != null) 'retry-after': '$retryAfterSeconds',
    },
    context: {_codeKey: code},
  );
}
