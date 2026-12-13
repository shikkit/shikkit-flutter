@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:test/test.dart';

/// Spike for research D5: proves on real sockets that a provider-internal
/// abort closes the transport when a request or idle timeout fires.
///
/// A raw [ServerSocket] plays the provider endpoint: dart:io's `HttpServer`
/// cannot observe a peer close while a response is pending (its read side
/// stays parked, and `connectionsInfo` never updates), while a raw socket
/// surfaces the close as `done` immediately. Each case stalls the provider
/// the way a real outage would and asserts server-side that the connection
/// closes after the turn fails with exactly `Provider request timed out.`
void main() {
  const closeWait = Duration(seconds: 2);

  test('request timeout closes the connection before headers', () async {
    final server = await _bindStallServer((index) => index == 0);
    final (provider, client) = _spawn(server.$1.port);

    await _expectTimedOut(provider.completeStream(_request()).toList());
    expect(server.$2, hasLength(1));
    await server.$2.single.closed.future.timeout(closeWait);

    client.close();
    await server.$1.close();
  });

  test('idle timeout closes the connection mid-body', () async {
    // Headers plus one SSE chunk, then no further byte: the client hits its
    // idle timeout waiting for the next chunk.
    final server = await _bindStallServer(
      (index) => false,
      respond: (conn) {
        final sse = utf8.encode(
          'data: {"choices":[{"delta":{"content":"hi"}}]}\n\n',
        );
        _writeChunked(conn.socket, 200, [sse]);
      },
    );
    final (provider, client) = _spawn(server.$1.port);

    final events = <ModelStreamEvent>[];
    await _expectTimedOut(
      provider.completeStream(_request()).forEach(events.add),
    );
    expect(events.whereType<ModelTextDelta>().map((event) => event.text), [
      'hi',
    ]);
    expect(server.$2, hasLength(1));
    await server.$2.single.closed.future.timeout(closeWait);

    client.close();
    await server.$1.close();
  });

  test('timeout closes the retry connection after a 401', () async {
    // The first request is answered with a real 401 (Connection: close); the
    // retried request stalls, and that second connection is the one that
    // must close.
    final server = await _bindStallServer(
      (index) => index > 0,
      respond: (conn) {
        final body = '{"error":{"code":"unauthenticated","message":"expired"}}';
        final head = utf8.encode(
          'HTTP/1.1 401 Unauthorized\r\n'
          'Content-Type: application/json\r\n'
          'Content-Length: ${body.length}\r\n'
          'Connection: close\r\n'
          '\r\n$body',
        );
        conn.socket.add(head);
        unawaited(conn.socket.flush().then((_) => conn.socket.close()));
      },
    );
    final (provider, client) = _spawn(server.$1.port);

    await _expectTimedOut(provider.completeStream(_request()).toList());
    expect(server.$2, hasLength(2));
    await server.$2[1].closed.future.timeout(closeWait);

    client.close();
    await server.$1.close();
  });

  test('non-stream timeout closes the connection', () async {
    final server = await _bindStallServer((index) => index == 0);
    final (provider, client) = _spawn(server.$1.port);

    await _expectTimedOut(provider.complete(_request()));
    expect(server.$2, hasLength(1));
    await server.$2.single.closed.future.timeout(closeWait);

    client.close();
    await server.$1.close();
  });

  test(
    'a clean turn keeps the connection reusable (no abort on [DONE])',
    () async {
      // The provider completes its internal abort trigger on every exit path,
      // including after a clean [DONE]. Completing it once the response is
      // fully read has no effect on an IOClient, so keep-alive reuse must
      // survive: two full turns share one connection.
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final connections = <Socket>[];
      server.listen((socket) {
        connections.add(socket);
        final conn = _KeepAliveConn(socket);
        unawaited(conn.serve());
      });
      final client = IOClient();
      final provider = OpenAiCompatibleProvider(
        ProviderConfig.proxy(
          baseUrl: Uri.parse('http://127.0.0.1:${server.port}/v1'),
          model: 'demo-model',
          tokenProvider: () async => 'test-token',
        ),
        client: client,
        timeout: const Duration(seconds: 10),
        warningSink: (_) {},
      );

      for (var i = 0; i < 2; i++) {
        final events = await provider
            .completeStream(_request())
            .toList()
            .timeout(const Duration(seconds: 5));
        expect(events.whereType<ModelCompleted>(), hasLength(1));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(connections, hasLength(1));

      client.close();
      await server.close();
    },
  );
}

/// Binds a raw HTTP endpoint where every [stallWhen]-indexed request stalls
/// without an answer; the others (optionally) get [respond] first.
///
/// Returns the server and every accepted connection in order; [conn.closed]
/// completes when the peer closes that socket.
Future<(ServerSocket, List<_Conn>)> _bindStallServer(
  bool Function(int index) stallWhen, {
  void Function(_Conn conn)? respond,
}) async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final connections = <_Conn>[];
  var index = 0;
  server.listen((socket) {
    final current = index++;
    final conn = _Conn(
      socket,
      onRequest: (conn) {
        if (stallWhen(current)) {
          // Never answers: the client waits until its timeout.
          return;
        }
        respond?.call(conn);
      },
    );
    connections.add(conn);
  });
  return (server, connections);
}

/// Writes [chunks] over the wire with chunked framing and no final chunk, so
/// the body stays open.
void _writeChunked(Socket socket, int status, List<Uint8List> chunks) {
  const reason = {200: 'OK', 401: 'Unauthorized'};
  final buffer = BytesBuilder();
  buffer.add(
    utf8.encode(
      'HTTP/1.1 $status ${reason[status]}\r\n'
      'Content-Type: text/event-stream\r\n'
      'Transfer-Encoding: chunked\r\n'
      '\r\n',
    ),
  );
  for (final chunk in chunks) {
    buffer.add(utf8.encode('${chunk.lengthInBytes.toRadixString(16)}\r\n'));
    buffer.add(chunk);
    buffer.add(utf8.encode('\r\n'));
  }
  socket.add(buffer.takeBytes());
}

/// One raw-socket connection: reads the request, then hands over to
/// [onRequest]. [closed] completes when the peer closes the socket.
class _Conn {
  _Conn(this.socket, {this.onRequest}) {
    socket.listen(
      _absorb,
      onDone: () => _closed(),
      onError: (Object _) => _closed(),
    );
  }

  final Socket socket;
  final void Function(_Conn conn)? onRequest;
  final Completer<void> closed = Completer<void>();

  final BytesBuilder _body = BytesBuilder();
  var _haveHeaders = false;
  var _contentLength = 0;
  var _answered = false;

  void _absorb(Uint8List data) {
    var view = data;
    if (!_haveHeaders) {
      final end = _findHeaderEnd(view);
      if (end < 0) return;
      _contentLength = _contentLengthOf(view, end);
      _haveHeaders = true;
      view = view.sublist(end + 4);
    }
    _body.add(view);
    if (_body.length >= _contentLength && !_answered) {
      _answered = true;
      onRequest?.call(this);
    }
  }

  void _closed() {
    if (!closed.isCompleted) closed.complete();
  }
}

int _findHeaderEnd(Uint8List data) {
  for (var i = 0; i + 3 < data.length; i++) {
    if (data[i] == 13 &&
        data[i + 1] == 10 &&
        data[i + 2] == 13 &&
        data[i + 3] == 10) {
      return i;
    }
  }
  return -1;
}

int _contentLengthOf(Uint8List data, int end) {
  final headers = utf8.decode(data.sublist(0, end)).toLowerCase();
  for (final line in headers.split('\r\n')) {
    if (line.startsWith('content-length:')) {
      return int.tryParse(line.substring('content-length:'.length).trim()) ?? 0;
    }
  }
  return 0;
}

(OpenAiCompatibleProvider, http.Client) _spawn(int port) {
  final client = IOClient();
  return (
    OpenAiCompatibleProvider(
      ProviderConfig.proxy(
        baseUrl: Uri.parse('http://127.0.0.1:$port/v1'),
        model: 'demo-model',
        tokenProvider: () async => 'test-token',
      ),
      client: client,
      timeout: const Duration(milliseconds: 500),
      warningSink: (_) {},
    ),
    client,
  );
}

ModelRequest _request() {
  return const ModelRequest(
    history: [Message(role: MessageRole.user, content: 'Hello')],
    maxTokens: 16,
  );
}

Future<void> _expectTimedOut(Future<void> future) {
  return expectLater(
    future,
    throwsA(
      isA<ProviderException>()
          .having(
            (error) => error.message,
            'message',
            'Provider request timed out.',
          )
          .having(
            (error) => error.failure.kind,
            'kind',
            ProviderFailureKind.unavailable,
          ),
    ),
  );
}

const _sseBody =
    'data: {"choices":[{"delta":{"content":"hi"}}]}\n\n'
    'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\n'
    'data: [DONE]\n\n';

/// A keep-alive raw-socket endpoint: answers every complete request on the
/// same connection with one full SSE body and keeps the connection open.
class _KeepAliveConn {
  _KeepAliveConn(this.socket);

  final Socket socket;
  final BytesBuilder _pending = BytesBuilder();
  final _queue = <Completer<void>>[];

  Future<void> serve() async {
    socket.listen(
      _absorb,
      onDone: socket.close,
      onError: (Object _) => socket.close,
    );
    while (true) {
      await _nextRequest();
      final bytes = utf8.encode(_sseBody);
      socket.add(
        utf8.encode(
          'HTTP/1.1 200 OK\r\n'
          'Content-Type: text/event-stream\r\n'
          'Content-Length: ${bytes.length}\r\n'
          '\r\n',
        ),
      );
      socket.add(bytes);
      await socket.flush();
    }
  }

  Future<void> _nextRequest() {
    final completer = Completer<void>();
    _queue.add(completer);
    return completer.future;
  }

  void _absorb(Uint8List data) {
    _pending.add(data);
    final text = utf8.decode(_pending.toBytes(), allowMalformed: true);
    if (!text.contains('\r\n\r\n')) return;
    final headerEnd = text.indexOf('\r\n\r\n');
    final head = text.substring(0, headerEnd).toLowerCase();
    var length = 0;
    for (final line in head.split('\r\n')) {
      if (line.startsWith('content-length:')) {
        length = int.tryParse(line.substring(15).trim()) ?? 0;
      }
    }
    if (text.length - headerEnd - 4 < length) return;
    _pending.clear();
    if (_queue.isNotEmpty) _queue.removeAt(0).complete();
  }
}
