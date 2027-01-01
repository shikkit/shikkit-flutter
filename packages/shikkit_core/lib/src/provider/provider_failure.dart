import 'dart:convert';

import 'provider_config.dart';

/// How a proxy-mode provider call failed, as the host should treat it.
enum ProviderFailureKind {
  /// The signed-in user is at or over their usage limit.
  limitReached,

  /// The user token is missing, expired, or rejected.
  unauthenticated,

  /// The backend or provider cannot complete the request.
  unavailable,
}

/// Why a turn that ended on an empty reply ended empty.
enum EmptyReplyReason {
  /// The reply ended by the length limit.
  cut,

  /// The reply was blocked by the provider.
  filtered,

  /// Any other end, or none given.
  other,
}

/// Classified provider failure. Safe fields for the host; [detail] is not.
final class ProviderFailure {
  /// Creates a classified failure.
  ///
  /// [resetAt] is a UTC [DateTime] and is only meaningful for
  /// [ProviderFailureKind.limitReached], when the backend supplied a reset
  /// time. [detail] is developer-only and is never shown to an end user.
  /// [relayRequestId] is set by the kit's own provider, on a failure that
  /// came after the relay had begun to answer. [noAnswer] is set by the
  /// kit's own provider when the call failed before any answer began.
  /// [emptyReply] is set by the kit on a turn that ended on an empty reply.
  const ProviderFailure(
    this.kind, {
    this.resetAt,
    this.statusCode,
    this.detail = '',
    this.relayRequestId,
    this.noAnswer = false,
    this.emptyReply,
  });

  /// Which failure the host should handle.
  final ProviderFailureKind kind;

  /// UTC reset time. Only meaningful for [ProviderFailureKind.limitReached].
  final DateTime? resetAt;

  /// HTTP status that produced this failure, when there was one.
  final int? statusCode;

  /// Developer-only text. Never shown to an end user.
  final String detail;

  /// The relay's `X-ShikKit-Request-Id` of the answer this failure came
  /// from, when it sent a usable one.
  ///
  /// Null when the call failed before any answer began, and for a provider
  /// other than the kit's own. The client sends nothing because of it.
  final String? relayRequestId;

  /// Whether the call failed before any answer began.
  ///
  /// True for a transport failure or timeout before the response headers
  /// arrived from the kit's own provider. False for an HTTP error, an
  /// unreadable answer, a failure while reading the body or stream, and
  /// for any other provider.
  final bool noAnswer;

  /// Why the turn ended on an empty reply.
  ///
  /// Set only by the kit on a turn that ended on an empty reply, with no
  /// action call and no content. Null otherwise, including every other
  /// failure.
  final EmptyReplyReason? emptyReply;
}

/// Maps an HTTP error to a [ProviderFailure].
///
/// Unknown outcomes are [ProviderFailureKind.unavailable]. Direct-mode `401`
/// and `403` are [ProviderFailureKind.unavailable] because they mean a bad
/// provider key. [detail] is at most 200 characters of [body].
///
/// [now] is the clock for a `Retry-After` fallback when `error.reset_at` is
/// absent. It is called only in that case.
ProviderFailure classifyHttpFailure({
  required int statusCode,
  required String body,
  required Map<String, String> headers,
  required ProviderMode mode,
  DateTime Function()? now,
}) {
  final detail = _excerpt(body);
  if (mode == ProviderMode.direct && (statusCode == 401 || statusCode == 403)) {
    return ProviderFailure(
      ProviderFailureKind.unavailable,
      statusCode: statusCode,
      detail: detail,
    );
  }
  if (statusCode == 401) {
    return ProviderFailure(
      ProviderFailureKind.unauthenticated,
      statusCode: statusCode,
      detail: detail,
    );
  }
  if (statusCode == 429) {
    final error = _errorObject(body);
    if (error != null && error['code'] == 'usage_limit_reached') {
      return ProviderFailure(
        ProviderFailureKind.limitReached,
        resetAt: _resetAt(error, headers, now),
        statusCode: statusCode,
        detail: detail,
      );
    }
  }
  return ProviderFailure(
    ProviderFailureKind.unavailable,
    statusCode: statusCode,
    detail: detail,
  );
}

/// Maps a decoded SSE error frame to a [ProviderFailure].
///
/// [decodedFrame] is the JSON object of a `data:` payload. Only
/// `error.code == "usage_limit_reached"` is [ProviderFailureKind.limitReached].
ProviderFailure classifyErrorFrame(Object? decodedFrame) {
  if (decodedFrame is Map) {
    final error = decodedFrame['error'];
    if (error is Map && error['code'] == 'usage_limit_reached') {
      return ProviderFailure(
        ProviderFailureKind.limitReached,
        resetAt: _parseResetAt(error['reset_at']),
        detail: _excerpt('$decodedFrame'),
      );
    }
  }
  return ProviderFailure(
    ProviderFailureKind.unavailable,
    detail: decodedFrame == null ? '' : _excerpt('$decodedFrame'),
  );
}

/// Maps a decoded SSE error frame to a [ProviderFailure], adding the
/// response's `Retry-After` fallback for a limit reset time.
///
/// The base classification is [classifyErrorFrame]; when that is
/// [ProviderFailureKind.limitReached] without a `reset_at`, the reset time is
/// read again from [headers] (`error.reset_at` first, then `Retry-After`
/// seconds after [receivedAt], the time the response headers arrived). This
/// helper is internal to the streaming provider and deliberately unexported;
/// [classifyErrorFrame]'s public signature stays unchanged.
ProviderFailure classifyErrorFrameWithFallback(
  Object? decodedFrame, {
  required Map<String, String> headers,
  required DateTime receivedAt,
}) {
  final failure = classifyErrorFrame(decodedFrame);
  if (failure.kind != ProviderFailureKind.limitReached ||
      failure.resetAt != null) {
    return failure;
  }
  if (decodedFrame is! Map) return failure;
  final error = decodedFrame['error'];
  if (error is! Map) return failure;
  return ProviderFailure(
    ProviderFailureKind.limitReached,
    resetAt: _resetAt(error, headers, () => receivedAt),
    detail: failure.detail,
  );
}

Map<Object?, Object?>? _errorObject(String body) {
  final Object? decoded;
  try {
    decoded = jsonDecode(body);
  } on FormatException {
    return null;
  }
  if (decoded is! Map) return null;
  final error = decoded['error'];
  if (error is! Map) return null;
  return error;
}

DateTime? _resetAt(
  Map<Object?, Object?> error,
  Map<String, String> headers,
  DateTime Function()? now,
) {
  final parsed = _parseResetAt(error['reset_at']);
  if (parsed != null) return parsed;
  final retryAfter = int.tryParse(
    _header(headers, 'retry-after')?.trim() ?? '',
  );
  if (retryAfter == null || retryAfter < 0) return null;
  final clock = (now ?? DateTime.now)().toUtc();
  return clock.add(Duration(seconds: retryAfter));
}

DateTime? _parseResetAt(Object? raw) {
  if (raw is! String || raw.isEmpty) return null;
  try {
    return DateTime.parse(raw).toUtc();
  } on FormatException {
    return null;
  }
}

String? _header(Map<String, String> headers, String name) {
  for (final entry in headers.entries) {
    if (entry.key.toLowerCase() == name) return entry.value;
  }
  return null;
}

String _excerpt(String text) {
  if (text.length <= 200) return text;
  return text.substring(0, 200);
}
