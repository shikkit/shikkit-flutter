import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:http/http.dart' as http;

import 'shikkit_dio_cause.dart';
import 'shikkit_dio_exception.dart';

/// An http.BaseClient that runs every request through a Dio instance the
/// caller supplies, for apps whose networking stack is Dio.
///
/// Pass it to OpenAiCompatibleProvider(client: ...) and keep your
/// interceptors, base options and certificate setup.
///
/// The adapter is transport only: it never classifies statuses, retries,
/// refreshes auth, or parses bodies — shikkit_core keeps owning all of
/// that. Requests go out exactly as the BaseRequest specifies (your Dio's
/// baseUrl and base headers do not apply), and responses arrive with status,
/// reason phrase, headers and body bytes untouched.
///
/// The Dio is yours: close() never closes it and there is no closeDio flag.
/// Core owns every timeout — leave your Dio's connect/send/receiveTimeout
/// unset; if you set them, whichever fires first wins and a Dio timeout
/// surfaces as a transport failure (ShikKitDioException, kind timeout).
///
/// Because every status passes validateStatus, onError interceptors never
/// see 401/429/5xx through this client.
final class ShikKitDioClient extends http.BaseClient {
  /// Adapts [dio]. The instance is used as-is (interceptors run) but is
  /// never closed by this client.
  ShikKitDioClient(this.dio);

  /// The caller-owned Dio this adapter forwards to.
  final Dio dio;

  /// Sends [request] through [dio] and returns the response untouched.
  ///
  /// Honouring http.AbortableRequest.abortTrigger: an abort before headers
  /// throws http.RequestAbortedException; an abort mid-body ends the body
  /// stream with it; a cancelled body subscription cancels the underlying
  /// request. Any other Dio failure — from send or from the body stream —
  /// throws ShikKitDioException; no DioException ever escapes.
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    var oursCancelled = false;
    final cancelToken = CancelToken();

    // Abort plumbing (D4): if request is Abortable with non-null abortTrigger,
    // listen and set the synchronous local oursCancelled bool BEFORE token.cancel().
    if (request case http.Abortable(:final abortTrigger?)) {
      unawaited(
        abortTrigger.then(
          (_) {
            oursCancelled = true;
            cancelToken.cancel();
          },
          onError: (Object _) {
            oursCancelled = true;
            cancelToken.cancel();
          },
        ),
      );
    }

    final Response<ResponseBody> response;
    try {
      final requestBytes = await request.finalize().toBytes();

      final options = RequestOptions(
        method: request.method,
        baseUrl: request.url.toString(),
        path: '',
        headers: Map<String, dynamic>.from(request.headers),
        data: requestBytes,
        followRedirects: request.followRedirects,
        maxRedirects: request.maxRedirects,
        persistentConnection: request.persistentConnection,
        responseType: ResponseType.stream,
        validateStatus: (_) => true,
        receiveDataWhenStatusError: false,
        connectTimeout: dio.options.connectTimeout,
        sendTimeout: dio.options.sendTimeout,
        receiveTimeout: dio.options.receiveTimeout,
        cancelToken: cancelToken,
      );

      response = await dio.fetch<ResponseBody>(options);
    } on Object catch (error, stackTrace) {
      if (oursCancelled) {
        throw http.RequestAbortedException(request.url);
      }
      ShikKitDioException.throwMapped(error, stackTrace, uri: request.url);
    }

    final responseBody = response.data!;

    // Response mapping per D9 (IOClient-identical)
    final headers = <String, String>{};
    responseBody.headers.forEach((key, values) {
      headers[key.toLowerCase()] = values
          .map((value) => value.trimRight())
          .join(',');
    });

    final parsedLength = int.tryParse(headers['content-length'] ?? '');
    final contentLength = (parsedLength == null || parsedLength < 0)
        ? null
        : parsedLength;
    final isRedirect = responseBody.isRedirect;
    final persistentConnection = headers['connection']?.toLowerCase() == 'close'
        ? false
        : true;
    final statusCode = response.statusCode ?? responseBody.statusCode;

    // Body-stream wrapper (D5/D6)
    var finished = false;
    StreamSubscription<Uint8List>? dioSub;
    late final StreamController<List<int>> controller;

    controller = StreamController<List<int>>(
      onListen: () {
        dioSub = responseBody.stream.listen(
          (chunk) {
            controller.add(chunk);
          },
          onError: (Object error, StackTrace stackTrace) {
            if (finished) return;
            finished = true;
            if (oursCancelled) {
              controller.addError(
                http.RequestAbortedException(request.url),
                stackTrace,
              );
            } else {
              final kind = ShikKitDioException.classifyError(error);
              controller.addError(
                ShikKitDioException(
                  ShikKitDioException.buildMessage(kind, request.url),
                  uri: request.url,
                  kind: kind,
                  cause: ShikKitDioCause.fromError(error, uri: request.url),
                ),
                stackTrace,
              );
            }
            controller.close();
          },
          onDone: () {
            if (finished) return;
            finished = true;
            controller.close();
          },
        );
      },
      onPause: () => dioSub?.pause(),
      onResume: () => dioSub?.resume(),
      onCancel: () async {
        if (finished) return;
        finished = true;
        oursCancelled = true;
        cancelToken.cancel();
        try {
          await dioSub?.cancel();
        } catch (_) {
          // Swallow follow-up error
        }
      },
    );

    return http.StreamedResponse(
      controller.stream,
      statusCode,
      contentLength: contentLength,
      request: request,
      headers: headers,
      isRedirect: isRedirect,
      persistentConnection: persistentConnection,
      reasonPhrase: responseBody.statusMessage,
    );
  }

  /// Releases only this adapter's resources. NEVER closes [dio].
  @override
  void close() {
    // Adapter releases only its own resources; caller's dio is untouched.
  }
}
