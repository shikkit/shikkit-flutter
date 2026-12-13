import 'package:dio/dio.dart';

import 'redacted_uri.dart';

/// A sanitized, immutable summary of the error an [ShikKitDioException] was
/// mapped from.
///
/// This is what `ShikKitDioException.cause` holds: NEVER the raw
/// `DioException`, its `RequestOptions`, or a `Response` — those carry
/// request headers (including `Authorization`), the request body, and the
/// full URI with credentials, so retaining them would let secrets leak into
/// crash reports and logs long after the redacted message did its job.
///
/// It carries only:
/// - the [DioExceptionType] (`null` when the failure was not a
///   `DioException`),
/// - the HTTP status code, when a response with one was attached,
/// - the underlying non-Dio error's runtime type and message (for example
///   `SocketException` and its OS message) — enough to debug transport
///   failures without retaining any request material.
///
/// The underlying message is scrubbed of the raw request URI: transport
/// errors such as `HttpException` can embed the full URI (userinfo and
/// secret query values included) in their text, and those are replaced with
/// the redacted URI before the message is retained. [toString] is safe to
/// log for the same reasons.
final class ShikKitDioCause {
  /// Creates a sanitized cause summary.
  const ShikKitDioCause({
    this.type,
    this.statusCode,
    this.underlyingErrorType,
    this.underlyingErrorMessage,
  });

  /// Builds the sanitized summary of [error] without retaining it.
  ///
  /// A `DioException` contributes its type and response status code; its
  /// `error` (when not itself a `DioException`) contributes the underlying
  /// type and message. Any other object contributes only its own runtime
  /// type and message. `DioException.message` is deliberately NOT used: it
  /// can embed the full request URI including credentials and query
  /// secrets.
  ///
  /// When [uri] (the raw request URI) is given, any occurrence of it inside
  /// the underlying error's message is replaced with its redacted form.
  factory ShikKitDioCause.fromError(Object error, {Uri? uri}) {
    if (error is DioException) {
      return ShikKitDioCause(
        type: error.type,
        statusCode: error.response?.statusCode,
        underlyingErrorType: error.error?.runtimeType.toString(),
        underlyingErrorMessage: _scrub(error.error, uri),
      );
    }
    return ShikKitDioCause(
      underlyingErrorType: error.runtimeType.toString(),
      underlyingErrorMessage: _scrub(error, uri),
    );
  }

  static String? _scrub(Object? error, Uri? uri) =>
      error == null ? null : scrubUri(error.toString(), uri);

  /// The `DioExceptionType` of the mapped failure, or `null` when the
  /// original error was not a `DioException`.
  final DioExceptionType? type;

  /// The HTTP status code attached to the failure, if any.
  final int? statusCode;

  /// `runtimeType` of the underlying non-Dio error (for example
  /// `SocketException`), if any.
  final String? underlyingErrorType;

  /// The message of the underlying non-Dio error, if any, with the raw
  /// request URI (if it appeared) replaced by its redacted form.
  final String? underlyingErrorMessage;

  @override
  String toString() {
    final parts = <String>[
      if (type != null) 'type: ${type!.name}',
      if (statusCode != null) 'statusCode: $statusCode',
      if (underlyingErrorType != null)
        'underlying: $underlyingErrorType'
            '${underlyingErrorMessage == null || underlyingErrorMessage!.isEmpty ? '' : ': $underlyingErrorMessage'}',
    ];
    return 'ShikKitDioCause(${parts.join(', ')})';
  }
}
