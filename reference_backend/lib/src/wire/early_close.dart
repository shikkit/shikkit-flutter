import 'dart:async';
import 'dart:convert';

import 'package:shelf/shelf.dart';

/// Parses the body size a caller declared in [headers].
///
/// Reads `content-length` case-insensitively and parses it with
/// `int.tryParse`. A missing, non-numeric or negative value returns `null`
/// ("not declared") and is left to the capped body read; this function never
/// throws, so a junk header cannot take the place of a security check.
int? declaredBodySize(Map<String, String> headers) {
  String? value;
  for (final entry in headers.entries) {
    if (entry.key.toLowerCase() == 'content-length') {
      value = entry.value;
      break;
    }
  }
  if (value == null) return null;
  final parsed = int.tryParse(value.trim());
  if (parsed == null || parsed < 0) return null;
  return parsed;
}

/// Whether [request] may still be carrying a body nobody has read.
///
/// True when the caller declared a positive `content-length`, framed the
/// body with `transfer-encoding: chunked`, or sent no `content-length` at
/// all: `dart:io` decodes chunked bodies and strips the `transfer-encoding`
/// header, so a missing `content-length` on a real server means "size
/// unknown" and is treated as a possible body. Only a declared
/// `content-length: 0` says there is nothing to drain.
bool mayHaveBody(Request request) {
  final declared = declaredBodySize(request.headers);
  if (declared != null) return declared > 0;
  return true;
}

/// Answers [response] on [request]'s connection and closes it early.
///
/// Used after a refusal that was decided without reading the request body:
/// the response is written by hand (status line, its headers, `content-length`
/// of the body, `connection: close`, the body), then at most [drainLimit]
/// bytes of the remaining request body are taken in and dropped — counted,
/// never stored or parsed — before the connection is closed. The drain has a
/// byte bound and no timer, and the connection is never reused.
///
/// This function never completes normally: [Request.hijack] throws shelf's
/// `HijackException`, which surfaces as the returned future's error and is
/// handled by `shelf_io`. Callers must `await` it and must not catch that
/// exception.
Future<void> hijackRefusal(
  Request request,
  Response response, {
  required int drainLimit,
}) async {
  final body = <int>[];
  await for (final chunk in response.read()) {
    body.addAll(chunk);
  }

  request.hijack((channel) {
    final status = response.statusCode;
    final head = StringBuffer()
      ..write('HTTP/1.1 $status ${_reasonPhrase(status)}\r\n');
    for (final entry in response.headers.entries) {
      final name = entry.key.toLowerCase();
      if (name == 'content-length' || name == 'transfer-encoding') continue;
      head.write('$name: ${entry.value}\r\n');
    }
    head
      ..write('content-length: ${body.length}\r\n')
      ..write('connection: close\r\n')
      ..write('\r\n');
    channel.sink.add(utf8.encode(head.toString()));
    if (body.isNotEmpty) channel.sink.add(body);

    var drained = 0;
    StreamSubscription<List<int>>? drain;
    Future<void> stop() async {
      await drain?.cancel();
      await channel.sink.close();
    }

    drain = channel.stream.listen(
      (chunk) {
        drained += chunk.length;
        if (drained >= drainLimit) unawaited(stop());
      },
      onError: (Object _, StackTrace _) => unawaited(stop()),
      onDone: () => unawaited(channel.sink.close()),
      cancelOnError: true,
    );
  });
}

/// Reason phrases for the statuses a refusal can carry.
String _reasonPhrase(int status) {
  return switch (status) {
    400 => 'Bad Request',
    401 => 'Unauthorized',
    413 => 'Payload Too Large',
    429 => 'Too Many Requests',
    503 => 'Service Unavailable',
    _ => 'Error',
  };
}
