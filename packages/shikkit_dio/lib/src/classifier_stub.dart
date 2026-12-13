import 'package:dio/dio.dart';

import 'shikkit_dio_failure_kind.dart';

/// Web (no `dart:io`) classification of transport errors (spec 013,
/// research.md D7).
///
/// On web, Dio's browser adapter surfaces failures as [DioException]; raw
/// `dart:io` exception types never occur, so classification relies on
/// `DioException.type` alone.
ShikKitDioFailureKind classifyTransportError(Object error) {
  if (error is DioException) {
    return _classifyDioException(error);
  }
  return ShikKitDioFailureKind.unknown;
}

ShikKitDioFailureKind _classifyDioException(DioException exception) {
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
  return ShikKitDioFailureKind.unknown;
}
