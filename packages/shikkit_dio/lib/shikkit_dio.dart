/// An opt-in Dio transport adapter for shikkit_core.
///
/// Provides [ShikKitDioClient], an `http.BaseClient` adapter over a caller-supplied
/// [Dio] instance for apps whose networking stack is Dio.
///
/// Pass it to `OpenAiCompatibleProvider(client: ...)` and keep your interceptors,
/// base options, and certificate setup.
///
/// Example wiring:
/// ```dart
/// final provider = OpenAiCompatibleProvider(
///   config,
///   client: ShikKitDioClient(myDio), // myDio keeps interceptors, certs, options
/// );
/// ```
library;

export 'src/shikkit_dio_cause.dart';
export 'src/shikkit_dio_client.dart';
export 'src/shikkit_dio_exception.dart';
export 'src/shikkit_dio_failure_kind.dart';
