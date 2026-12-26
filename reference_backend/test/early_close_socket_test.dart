import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'package:shikkit_reference_backend/src/wire/errors.dart' as errors;
import 'package:shelf/shelf.dart' show Response;

import 'support/relay_session.dart';
import 'support/request_end.dart';

/// CR-0005 FR-012 over a raw socket: a refusal made before the body is read
/// answers first, then the relay takes in and drops at most the size limit of
/// the rest of the body and closes the connection. The answer is written by
/// hand after the hijack, so this file also pins its raw shape (FR-014): the
/// full error body, `x-shikkit-request-id`, the CORS header for an allowed
/// origin, `content-length`, `connection: close`, and exactly one log line.
void main() {
  test(
    'case 1: a chunked token-less upload is answered 401 and closed early',
    () async {
      final session = await RelaySession.start(
        maxRequestBytes: 65536,
        extraEnv: const {'CORS_ALLOWED_ORIGINS': 'https://app.example'},
      );
      try {
        final exchange = await _exchange(
          session,
          extraHeaders: const [
            'transfer-encoding: chunked',
            'content-type: application/json',
            'origin: https://app.example',
          ],
          chunked: true,
          chunkSize: 65536,
        );

        expect(exchange.response, isNotNull, reason: 'no answer arrived');
        final response = exchange.response!;
        expect(response.status, 401);
        final body = utf8.decode(response.body);
        expect(
          (jsonDecode(body) as Map<String, Object?>)['error']
              as Map<String, Object?>,
          containsPair('code', 'unauthenticated'),
        );
        expect(
          response.body,
          await _bodyOf(errors.unauthenticated()),
          reason: 'raw body must equal unauthenticated() in full',
        );
        _expectHandWrittenHeaders(response, 'https://app.example');
        _expectOneLogLine(session, response);
        expect(exchange.serverClosed, isTrue, reason: 'connection stayed open');
        expect(
          exchange.bytesWritten,
          lessThan(2 * 1024 * 1024),
          reason: 'client wrote ${exchange.bytesWritten} bytes',
        );
      } finally {
        await session.close();
      }
    },
  );

  test(
    'case 2: a declared 50 MiB body with a valid token is answered 413 and closed early',
    () async {
      final session = await RelaySession.start(
        maxRequestBytes: 1024,
        extraEnv: const {'CORS_ALLOWED_ORIGINS': 'https://app.example'},
      );
      try {
        final exchange = await _exchange(
          session,
          extraHeaders: const [
            'content-length: 52428800',
            'content-type: application/json',
            'origin: https://app.example',
            'authorization: Bearer good',
          ],
          chunked: false,
          chunkSize: 65536,
        );

        expect(exchange.response, isNotNull, reason: 'no answer arrived');
        final response = exchange.response!;
        expect(response.status, 413);
        expect(
          (jsonDecode(utf8.decode(response.body))
                  as Map<String, Object?>)['error']
              as Map<String, Object?>,
          containsPair('code', 'request_too_large'),
        );
        expect(
          response.body,
          await _bodyOf(errors.requestTooLarge()),
          reason: 'raw body must equal requestTooLarge() in full',
        );
        _expectHandWrittenHeaders(response, 'https://app.example');
        _expectOneLogLine(session, response);
        expect(exchange.serverClosed, isTrue, reason: 'connection stayed open');
        expect(
          exchange.bytesWritten,
          lessThan(2 * 1024 * 1024),
          reason: 'client wrote ${exchange.bytesWritten} bytes',
        );
      } finally {
        await session.close();
      }
    },
  );

  test(
    'case 4: a verified chunked upload over the cap is answered 413 and closed early',
    () async {
      final session = await RelaySession.start(maxRequestBytes: 1024);
      try {
        final exchange = await _exchange(
          session,
          extraHeaders: const [
            'transfer-encoding: chunked',
            'content-type: application/json',
            'authorization: Bearer good',
          ],
          chunked: true,
          chunkSize: 1024,
        );

        expect(exchange.response, isNotNull, reason: 'no answer arrived');
        final response = exchange.response!;
        expect(response.status, 413);
        expect(
          (jsonDecode(utf8.decode(response.body))
                  as Map<String, Object?>)['error']
              as Map<String, Object?>,
          containsPair('code', 'request_too_large'),
        );
        expect(exchange.serverClosed, isTrue, reason: 'connection stayed open');
        expect(
          exchange.bytesWritten,
          lessThan(1024 * 1024),
          reason: 'client wrote ${exchange.bytesWritten} bytes',
        );

        final second = await session.post(
          '/chat/completions',
          body: jsonEncode({
            'model': 'client-model',
            'stream': false,
            'messages': [
              {'role': 'user', 'content': 'hello'},
            ],
          }),
          token: 'good',
        );
        expect(second.statusCode, 200);
      } finally {
        await session.close();
      }
    },
  );

  test('case 3: after a refusal a new connection gets a normal answer', () async {
    final session = await RelaySession.start();
    try {
      final refused = await session.post('/chat/completions', body: '{}');
      expect(refused.statusCode, 401);

      final socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        session.server.baseUrl.port,
      );
      try {
        socket.add(
          utf8.encode(
            'GET /healthz HTTP/1.1\r\nhost: relay.test\r\nconnection: close\r\n\r\n',
          ),
        );
        final raw = await _readUntilClosed(socket);
        final response = _tryParse(raw);
        expect(response, isNotNull, reason: 'no healthz answer arrived');
        expect(response!.status, 200);
      } finally {
        socket.destroy();
      }
    } finally {
      await session.close();
    }
  });
}

/// One request/response exchange over a raw socket: the client keeps writing
/// [chunkSize] chunks every 5 ms until the deadline, a write error, or the
/// server closing the connection, while the answer and the close are
/// recorded.
Future<_Exchange> _exchange(
  RelaySession session, {
  required List<String> extraHeaders,
  required bool chunked,
  required int chunkSize,
}) async {
  final socket = await Socket.connect(
    InternetAddress.loopbackIPv4,
    session.server.baseUrl.port,
  );
  final received = <int>[];
  final closedByServer = Completer<void>();
  final responded = Completer<_RawResponse>();
  final exchange = _Exchange(
    bytesWritten: 0,
    serverClosed: false,
    response: null,
  );

  final subscription = socket.listen(
    (data) {
      received.addAll(data);
      if (!responded.isCompleted) {
        final parsed = _tryParse(received);
        if (parsed != null) responded.complete(parsed);
      }
    },
    onError: (Object _) {
      if (!closedByServer.isCompleted) closedByServer.complete();
    },
    onDone: () {
      if (!closedByServer.isCompleted) closedByServer.complete();
    },
  );

  final head = StringBuffer()
    ..write('POST /chat/completions HTTP/1.1\r\n')
    ..write('host: relay.test\r\n');
  for (final header in extraHeaders) {
    head.write('$header\r\n');
  }
  head.write('\r\n');
  final headBytes = utf8.encode(head.toString());
  socket.add(headBytes);
  exchange.bytesWritten += headBytes.length;

  final chunk = List.filled(chunkSize, 97);
  final deadline = DateTime.now().add(const Duration(seconds: 4));
  unawaited(() async {
    try {
      // Keep uploading until the deadline or until the server closes the
      // connection (write error or socket done); seeing the answer is not
      // a reason to stop, so the byte bound below stays meaningful.
      while (DateTime.now().isBefore(deadline) && !closedByServer.isCompleted) {
        List<int> frame = chunk;
        if (chunked) {
          frame = <int>[
            ...utf8.encode('${chunkSize.toRadixString(16)}\r\n'),
            ...chunk,
            ...utf8.encode('\r\n'),
          ];
        }
        socket.add(frame);
        exchange.bytesWritten += frame.length;
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      if (chunked && !closedByServer.isCompleted) {
        // Never reached while the server refuses early; ends the body for
        // a relay that reads it all.
        socket.add(utf8.encode('0\r\n\r\n'));
        exchange.bytesWritten += 5;
      }
    } catch (_) {
      // The server closed the connection mid-upload; that is the expected
      // way this loop stops after the change.
    }
  }());

  exchange.response = await responded.future.timeout(
    const Duration(seconds: 30),
    onTimeout: () => throw TimeoutException('no refusal answer arrived'),
  );
  await closedByServer.future
      .timeout(const Duration(seconds: 15))
      .onError((Object _, StackTrace _) => null);
  exchange.serverClosed = closedByServer.isCompleted;
  await subscription.cancel();
  await socket.close().catchError((Object _) {});
  return exchange;
}

Future<List<int>> _readUntilClosed(Socket socket) {
  final completer = Completer<List<int>>();
  final received = <int>[];
  socket.listen(
    received.addAll,
    onError: (Object _) {
      if (!completer.isCompleted) completer.complete(received);
    },
    onDone: () {
      if (!completer.isCompleted) completer.complete(received);
    },
    cancelOnError: true,
  );
  return completer.future.timeout(const Duration(seconds: 10));
}

Future<List<int>> _bodyOf(Response response) async {
  return await response.read().fold<List<int>>(
    <int>[],
    (all, chunk) => all..addAll(chunk),
  );
}

void _expectHandWrittenHeaders(_RawResponse response, String origin) {
  final requestId = response.headers['x-shikkit-request-id'];
  expect(requestId, isNotNull, reason: 'no x-shikkit-request-id');
  expect(requestId, matches(RegExp('^[0-9a-f]{24}\$')));
  expect(response.headers['access-control-allow-origin'], origin);
  expect(
    response.headers['content-length'],
    '${response.body.length}',
    reason: 'content-length must equal the body length',
  );
  expect(response.headers['connection'], 'close');
}

String _errorCodeOf(_RawResponse response) =>
    response.status == 401 ? 'unauthenticated' : 'request_too_large';

void _expectOneLogLine(RelaySession session, _RawResponse response) {
  final requestId = response.headers['x-shikkit-request-id'];
  final matches = <Map<String, Object?>>[];
  for (final line in session.logs) {
    final outcome = jsonDecode(line) as Map<String, Object?>;
    if (outcome['requestId'] == requestId) matches.add(outcome);
  }
  expect(matches, hasLength(1), reason: 'log lines for request id $requestId');
  expect(matches.single['status'], response.status);
  // How the request ended, with the code of the answer.
  expect(
    matches.single,
    endedAs('refused', reason: _errorCodeOf(response)),
    reason: 'log line for request id $requestId',
  );
}

_RawResponse? _tryParse(List<int> data) {
  final separatorIndex = _indexOf(data, '\r\n\r\n');
  if (separatorIndex < 0) return null;
  final headerText = utf8.decode(data.sublist(0, separatorIndex));
  final lines = headerText.split('\r\n');
  if (lines.isEmpty) return null;
  final statusLine = lines.first.split(' ');
  if (statusLine.length < 2) return null;
  final status = int.tryParse(statusLine[1]);
  if (status == null) return null;
  final headers = <String, String>{};
  for (final line in lines.skip(1)) {
    final colon = line.indexOf(':');
    if (colon <= 0) continue;
    headers[line.substring(0, colon).trim().toLowerCase()] = line
        .substring(colon + 1)
        .trim();
  }
  final declared = int.tryParse(headers['content-length'] ?? '');
  if (declared == null) return null;
  final bodyStart = separatorIndex + 4;
  if (data.length - bodyStart < declared) return null;
  return _RawResponse(
    status: status,
    headers: headers,
    body: data.sublist(bodyStart, bodyStart + declared),
  );
}

int _indexOf(List<int> data, String needle) {
  final pattern = utf8.encode(needle);
  for (var i = 0; i + pattern.length <= data.length; i++) {
    var matches = true;
    for (var j = 0; j < pattern.length; j++) {
      if (data[i + j] != pattern[j]) {
        matches = false;
        break;
      }
    }
    if (matches) return i;
  }
  return -1;
}

final class _Exchange {
  _Exchange({
    required this.bytesWritten,
    required this.serverClosed,
    required this.response,
  });

  int bytesWritten;
  bool serverClosed;
  _RawResponse? response;
}

final class _RawResponse {
  _RawResponse({
    required this.status,
    required this.headers,
    required this.body,
  });

  final int status;
  final Map<String, String> headers;
  final List<int> body;
}
