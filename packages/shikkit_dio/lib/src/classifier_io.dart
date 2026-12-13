import 'dart:io';

import 'package:dio/dio.dart';

import 'shikkit_dio_failure_kind.dart';

/// VM/IO classification of transport errors (spec 013, research.md D7).
///
/// Recognizes raw `dart:io` exception types in addition to `DioException`
/// shapes; these types only occur on platforms where `dart:io` exists.
ShikKitDioFailureKind classifyTransportError(Object error) {
  if (error is DioException) {
    return _classifyDioException(error);
  }
  if (error is TlsException || error is HandshakeException) {
    return ShikKitDioFailureKind.badCertificate;
  }
  if (error is SocketException || error is HttpException) {
    return ShikKitDioFailureKind.connection;
  }
  return ShikKitDioFailureKind.unknown;
}

ShikKitDioFailureKind _classifyDioException(DioException exception) {
  final cause = exception.error;
  if (cause is TlsException || cause is HandshakeException) {
    return ShikKitDioFailureKind.badCertificate;
  }
  if (exception.type == DioExceptionType.badCertificate) {
    return ShikKitDioFailureKind.badCertificate;
  }
  if (exception.type == DioExceptionType.cancel) {
    return ShikKitDioFailureKind.cancelledByDio;
  }
  if (exception.type == DioExceptionType.connectionTimeout ||
      exception.type == DioExceptionType.sendTimeout ||
      exception.type == DioExceptionType.receiveTimeout) {
    return ShikKitDioFailureKind.timeout;
  }
  if (exception.type == DioExceptionType.connectionError) {
    return ShikKitDioFailureKind.connection;
  }
  if (cause is SocketException || cause is HttpException) {
    return ShikKitDioFailureKind.connection;
  }
  return ShikKitDioFailureKind.unknown;
}
