import 'package:http/http.dart' as http;

import 'shikkit_dio_cause.dart';
import 'shikkit_dio_failure_kind.dart';
import 'classifier_stub.dart' if (dart.library.io) 'classifier_io.dart';
import 'redacted_uri.dart';

/// The failure shape for every Dio error that is not an abort — the only
/// non-abort error core ever sees from this adapter.
///
/// Extends http.ClientException, so shikkit_core classifies it as a
/// transport failure with no core change. [message], [toString()], [uri] and
/// [cause] never contain request headers or the body; Authorization can
/// never leak into logs. The URI carried by this exception (and used in its
/// message) is redacted: userinfo is stripped and secret query parameters
/// are replaced with a placeholder (see [redactUri]). The original stack
/// trace is preserved when rethrown but is not a field.
final class ShikKitDioException extends http.ClientException {
  /// Creates an [ShikKitDioException].
  ///
  /// [uri] is stored and rendered redacted (never with userinfo or secret
  /// query values), regardless of what is passed in.
  ShikKitDioException(
    String message, {
    Uri? uri,
    required this.kind,
    this.cause,
  }) : super(message, uri == null ? null : redactUri(uri));

  /// Which class of Dio failure occurred.
  final ShikKitDioFailureKind kind;

  /// A sanitized summary of the underlying failure, or `null` when the
  /// adapter had no underlying error to summarize.
  ///
  /// This is NEVER the raw `DioException`, its `RequestOptions`, or a
  /// `Response`: it is an immutable [ShikKitDioCause] holding only the
  /// `DioExceptionType`, the HTTP status code if any, and the underlying
  /// non-Dio error's runtime type and message (with the raw request URI
  /// scrubbed out). See [ShikKitDioCause] for why the originals must not
  /// be retained.
  final ShikKitDioCause? cause;

  /// Returns [uri] with userinfo removed and secret query-parameter values
  /// replaced with `<redacted>`.
  ///
  /// Redaction rule: any query parameter whose name is one of `api_key`,
  /// `key`, `token`, `access_token`, `secret`, `password`, `sig` or
  /// `signature` (case-insensitive) has its entire value replaced with the
  /// literal placeholder `<redacted>`; a `scheme://user:pass@host` authority
  /// keeps host and port but loses `user:pass`. Non-secret query parameters
  /// are preserved so the redacted URI stays useful for debugging.
  static Uri redactUri(Uri uri) => redactUriImpl(uri);

  /// Builds a sanitized error message from [kind] and a redacted [uri] only.
  ///
  /// Request headers and bodies are NEVER included to prevent leaking
  /// secrets; the URI is redacted per [redactUri].
  static String buildMessage(ShikKitDioFailureKind kind, Uri? uri) {
    if (uri != null) {
      return 'Dio request failed (${kind.name}): ${redactUriImpl(uri)}';
    }
    return 'Dio request failed (${kind.name})';
  }

  /// Internal helper that classifies [error], constructs an [ShikKitDioException],
  /// and rethrows it via [Error.throwWithStackTrace] preserving the original stack trace.
  static Never throwMapped(Object error, StackTrace stackTrace, {Uri? uri}) {
    if (error is ShikKitDioException) {
      Error.throwWithStackTrace(error, stackTrace);
    }
    final kind = classifyError(error);
    final message = buildMessage(kind, uri);
    Error.throwWithStackTrace(
      ShikKitDioException(
        message,
        uri: uri,
        kind: kind,
        cause: ShikKitDioCause.fromError(error, uri: uri),
      ),
      stackTrace,
    );
  }

  /// Classifies [error] into an [ShikKitDioFailureKind] per research.md D7.
  ///
  /// Delegates to a platform-resolved classifier: the `dart:io` variant on
  /// VM/desktop/mobile, the `DioException`-only variant on web, so this
  /// library never imports `dart:io` unconditionally.
  static ShikKitDioFailureKind classifyError(Object error) =>
      classifyTransportError(error);
}
