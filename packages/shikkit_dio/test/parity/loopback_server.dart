@TestOn('vm')
/// Loopback raw-socket server for the spec 013 phase 5 parity suite
/// (FR-017, research.md D11).
///
/// Copied from the `_Server` / `_Conn` pattern in `dio_spike_test.dart` —
/// never imported from that file or from core's tests. Records each request
/// the server sees (method, path, lowercased headers, raw body) and tracks
/// socket closes (`closeReason`, [LoopbackConn.closed], [LoopbackServer.openCount]).
/// Supports a second request on the same connection (per-connection
/// [LoopbackRequest.indexOnConnection]) so a 401-then-retry can reuse the socket.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';

/// SSE body for a completed turn: two deltas, `finish_reason: stop`, `[DONE]`.
const String fullTurnSse =
    'data: {"choices":[{"delta":{"content":"Hel"}}]}\n\n'
    'data: {"choices":[{"delta":{"content":"lo"}}]}\n\n'
    'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\n'
    'data: [DONE]\n\n';

/// Delta texts carried by [fullTurnSse], in order.
const List<String> fullTurnDeltas = ['Hel', 'lo'];

/// Assistant text assembled from [fullTurnDeltas].
const String fullTurnText = 'Hello';

/// `finish_reason` on [fullTurnSse]. Core exposes it as
/// `TextCompleted.truncated` (`true` only when the reason is `length`).
const String fullTurnFinishReason = 'stop';

/// One SSE delta then `[DONE]`, with no finish_reason. The everyday `[DONE]`
/// path (research.md D5 rev 2).
const String doneOnlySse =
    'data: {"choices":[{"delta":{"content":"Hello"}}]}\n\n'
    'data: [DONE]\n\n';

/// A text delta followed by an SSE error frame.
const String errorFrameSse =
    'data: {"choices":[{"delta":{"content":"partial"}}]}\n\n'
    'data: {"error":{"code":"upstream_unavailable","message":"gone"}}\n\n';

/// Delta text inside [errorFrameSse].
const String errorFrameDelta = 'partial';

/// `reset_at` sent by [respond429]. Wins over [retryAfterSeconds].
const String limitResetAtIso = '2026-11-01T00:00:00Z';

/// `Retry-After` seconds sent by [respond429], alongside [limitResetAtIso].
const int retryAfterSeconds = 3600;

/// Chunk text written by [respondChunkedThenStall] and [respondChunkThenDestroy].
const String stalledDelta = 'hi';

/// One accepted HTTP request, as the server saw it.
class LoopbackRequest {
  /// Captures a fully received request.
  LoopbackRequest({
    required this.method,
    required this.path,
    required this.headers,
    required this.body,
    required this.indexOnConnection,
  });

  /// Request method, e.g. `POST`.
  final String method;

  /// Request target, e.g. `/v1/chat/completions`.
  final String path;

  /// Header names lowercased, values trimmed. Repeated names keep the last.
  final Map<String, String> headers;

  /// Raw body bytes, exactly [content-length] long.
  final Uint8List body;

  /// Zero-based index of this request on its connection (keep-alive retries).
  final int indexOnConnection;
}

/// A bound loopback socket that answers with [respond], or stalls when it is null.
class LoopbackServer {
  LoopbackServer._(this._socket, {this.respond});

  final ServerSocket _socket;

  /// Called once each request's body has been received. Null stalls with no bytes.
  void Function(LoopbackConn conn)? respond;

  /// Connections accepted so far, including ones that have since closed.
  final List<LoopbackConn> connections = [];

  /// Requests in arrival order, across connections.
  final List<LoopbackRequest> requests = [];

  final Map<int, Completer<void>> _gates = {};

  /// Binds `127.0.0.1` on an ephemeral port.
  static Future<LoopbackServer> bind({
    void Function(LoopbackConn conn)? respond,
  }) async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final server = LoopbackServer._(socket, respond: respond);
    socket.listen((client) {
      server.connections.add(LoopbackConn(client, server: server));
    });
    return server;
  }

  /// Ephemeral port.
  int get port => _socket.port;

  /// Connections whose socket has not yet closed.
  int get openCount => connections.where((c) => c.closeReason == null).length;

  void _record(LoopbackRequest request) {
    requests.add(request);
    for (final entry in _gates.entries) {
      if (requests.length >= entry.key && !entry.value.isCompleted) {
        entry.value.complete();
      }
    }
  }

  /// Completes when [count] requests have been fully received.
  Future<void> untilRequests(int count) {
    if (requests.length >= count) return Future<void>.value();
    final gate = _gates.putIfAbsent(count, Completer<void>.new);
    return gate.future.timeout(
      const Duration(seconds: 2),
      onTimeout: () {
        throw TimeoutException(
          'timed out waiting for $count request(s); have ${requests.length}',
        );
      },
    );
  }

  /// Destroys open sockets and closes the listening socket.
  Future<void> dispose() async {
    for (final conn in connections) {
      conn.socket.destroy();
    }
    await _socket.close();
  }
}

/// One accepted TCP connection. Parses one or more HTTP/1.1 requests.
class LoopbackConn {
  /// Starts reading [socket].
  LoopbackConn(this.socket, {required this.server}) {
    socket.listen(
      _absorb,
      onDone: () => _close('done'),
      onError: (Object error) => _close('error:$error'),
    );
  }

  /// The owning server, so a responder can see earlier requests.
  final LoopbackServer server;

  /// The accepted socket.
  final Socket socket;

  /// Completes when the first request on this connection has been received.
  final Completer<void> received = Completer<void>();

  /// Completes when a responder has flushed a body chunk.
  final Completer<void> wroteBody = Completer<void>();

  /// Completes when the socket closes.
  final Completer<void> closed = Completer<void>();

  /// `'done'` or `'error:...'` once the socket has closed.
  String? closeReason;

  /// Method of the request currently being parsed (latest, once received).
  String method = '';

  /// Path of the request currently being parsed.
  String path = '';

  /// Lowercased headers of the request currently being parsed.
  final Map<String, String> headers = {};

  /// Body of the latest request on this connection.
  Uint8List body = Uint8List(0);

  /// Requests fully received on this connection, in order.
  final List<LoopbackRequest> requests = [];

  final BytesBuilder _head = BytesBuilder();
  final BytesBuilder _body = BytesBuilder();
  var _haveHead = false;
  var _contentLength = 0;
  var _answered = false;

  void _absorb(Uint8List data) {
    var view = data;
    if (!_haveHead) {
      _head.add(view);
      final raw = utf8.decode(_head.toBytes(), allowMalformed: true);
      final end = raw.indexOf('\r\n\r\n');
      if (end < 0) return;
      final lines = raw.substring(0, end).split('\r\n');
      final parts = lines.first.split(' ');
      method = parts[0];
      path = parts.length > 1 ? parts[1] : '';
      headers.clear();
      for (final line in lines.skip(1)) {
        final colon = line.indexOf(':');
        if (colon > 0) {
          headers[line.substring(0, colon).trim().toLowerCase()] = line
              .substring(colon + 1)
              .trim();
        }
      }
      _contentLength = int.tryParse(headers['content-length'] ?? '') ?? 0;
      _haveHead = true;
      view = Uint8List.fromList(utf8.encode(raw.substring(end + 4)));
    }
    _body.add(view);
    if (_answered || _body.length < _contentLength) return;

    final all = _body.toBytes();
    final requestBody = Uint8List.fromList(all.sublist(0, _contentLength));
    final extra = all.length > _contentLength
        ? Uint8List.fromList(all.sublist(_contentLength))
        : null;
    _answered = true;
    body = requestBody;
    final recorded = LoopbackRequest(
      method: method,
      path: path,
      headers: Map<String, String>.from(headers),
      body: requestBody,
      indexOnConnection: requests.length,
    );
    requests.add(recorded);
    server._record(recorded);
    if (!received.isCompleted) received.complete();
    server.respond?.call(this);
    _reset();
    if (extra != null && extra.isNotEmpty) {
      _absorb(extra);
    }
  }

  void _reset() {
    _head.clear();
    _body.clear();
    _haveHead = false;
    _contentLength = 0;
    _answered = false;
    method = '';
    path = '';
    headers.clear();
    body = Uint8List(0);
  }

  void _close(String reason) {
    closeReason = reason;
    if (!closed.isCompleted) closed.complete();
  }
}

/// Writes an HTTP/1.1 response with `Content-Length` and `Connection: close`.
void respondText(
  LoopbackConn conn, {
  required int status,
  required String reason,
  required String body,
  Map<String, String> headers = const {},
}) {
  final bytes = utf8.encode(body);
  final head = StringBuffer()..write('HTTP/1.1 $status $reason\r\n');
  final merged = <String, String>{
    'Content-Length': '${bytes.length}',
    'Connection': 'close',
    ...headers,
  };
  for (final entry in merged.entries) {
    head.write('${entry.key}: ${entry.value}\r\n');
  }
  head.write('\r\n');
  conn.socket.add(utf8.encode(head.toString()));
  if (bytes.isNotEmpty) conn.socket.add(bytes);
}

/// Full SSE turn: deltas, finish_reason, `[DONE]`.
void respondFullTurn(LoopbackConn conn) {
  respondText(
    conn,
    status: 200,
    reason: 'OK',
    body: fullTurnSse,
    headers: const {'Content-Type': 'text/event-stream'},
  );
}

/// SSE body that ends at `[DONE]` and carries no finish_reason.
void respondDoneOnly(LoopbackConn conn) {
  respondText(
    conn,
    status: 200,
    reason: 'OK',
    body: doneOnlySse,
    headers: const {'Content-Type': 'text/event-stream'},
  );
}

/// Delta, then an `upstream_unavailable` error frame.
void respondErrorFrame(LoopbackConn conn) {
  respondText(
    conn,
    status: 200,
    reason: 'OK',
    body: errorFrameSse,
    headers: const {'Content-Type': 'text/event-stream'},
  );
}

/// First request the server has seen (or the first on this socket) is 401;
/// a later one is a completed SSE turn. Uses [LoopbackRequest.indexOnConnection]
/// so a keep-alive retry on the same socket is the success response.
void respond401ThenSse(LoopbackConn conn) {
  final current = conn.requests.last;
  final retry =
      current.indexOnConnection > 0 || conn.server.requests.length > 1;
  if (retry) {
    respondFullTurn(conn);
    return;
  }
  respondText(
    conn,
    status: 401,
    reason: 'Unauthorized',
    body: '{"error":{"message":"expired"}}',
    headers: const {'Content-Type': 'application/json'},
  );
}

/// 429 `usage_limit_reached` with both `reset_at` and `Retry-After`.
void respond429(LoopbackConn conn) {
  final body =
      '{"error":{"code":"usage_limit_reached","message":"over",'
      '"reset_at":"$limitResetAtIso"}}';
  respondText(
    conn,
    status: 429,
    reason: 'Too Many Requests',
    body: body,
    headers: const {
      'Content-Type': 'application/json',
      'Retry-After': '$retryAfterSeconds',
    },
  );
}

/// A 500 response.
void respond5xx(LoopbackConn conn) {
  respondText(
    conn,
    status: 500,
    reason: 'Internal Server Error',
    body: '{"error":{"message":"boom"}}',
    headers: const {'Content-Type': 'application/json'},
  );
}

/// 302 to `/v1/redirected`, then a completed SSE turn on that path.
void respondRedirect(LoopbackConn conn) {
  if (conn.path.contains('redirected')) {
    respondFullTurn(conn);
    return;
  }
  respondText(
    conn,
    status: 302,
    reason: 'Found',
    body: '',
    headers: const {'Location': '/v1/redirected'},
  );
}

/// Gzip-encoded completed SSE body.
void respondGzip(LoopbackConn conn) {
  final bytes = gzip.encode(utf8.encode(fullTurnSse));
  final head = StringBuffer()
    ..write('HTTP/1.1 200 OK\r\n')
    ..write('Content-Type: text/event-stream\r\n')
    ..write('Content-Encoding: gzip\r\n')
    ..write('Connection: close\r\n')
    ..write('Content-Length: ${bytes.length}\r\n')
    ..write('\r\n');
  conn.socket.add(utf8.encode(head.toString()));
  conn.socket.add(bytes);
}

void _writeChunkedDelta(LoopbackConn conn, {void Function()? onFlushed}) {
  final sse = utf8.encode(
    'data: {"choices":[{"delta":{"content":"$stalledDelta"}}]}\n\n',
  );
  final buffer = BytesBuilder()
    ..add(
      utf8.encode(
        'HTTP/1.1 200 OK\r\n'
        'Content-Type: text/event-stream\r\n'
        'Transfer-Encoding: chunked\r\n'
        '\r\n',
      ),
    )
    ..add(utf8.encode('${sse.length.toRadixString(16)}\r\n'))
    ..add(sse)
    ..add(utf8.encode('\r\n'));
  conn.socket.add(buffer.takeBytes());
  unawaited(
    conn.socket.flush().then((_) {
      if (!conn.wroteBody.isCompleted) conn.wroteBody.complete();
      onFlushed?.call();
    }),
  );
}

/// One chunked SSE delta, then no further bytes.
void respondChunkedThenStall(LoopbackConn conn) {
  _writeChunkedDelta(conn);
}

/// One chunked SSE delta, then [Socket.destroy] after the chunk is flushed.
void respondChunkThenDestroy(LoopbackConn conn) {
  _writeChunkedDelta(conn, onFlushed: () => conn.socket.destroy());
}
