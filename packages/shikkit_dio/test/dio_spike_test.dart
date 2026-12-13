@TestOn('vm')
/// Spec 013 phase-0 spike: answers the seven research questions (a)-(g)
/// against a REAL loopback socket server, per
/// packages/shikkit_core/test/openai_abort_spike_test.dart's pattern.
///
/// Every test prints a `SPIKE <id>:` observation line; research.md's decision
/// table is transcribed from a run on the candidate dio floor and on the
/// latest dio (dual-green run transcript: dio 5.5.0 and 5.11.1, 2026-10-31;
/// see research.md §D1). Assertions pin only what the design depends on; if a
/// pin fails on a version, that version cannot be the floor.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:test/test.dart';

void main() {
  test('a1: cancel while connecting closes the socket', () async {
    final server = await _Server.bind();
    final dio = _dio();
    final token = CancelToken();
    final future = _streamRequest(dio, server, cancelToken: token);
    // Cancel immediately: on loopback the TCP connect is near-instant, so
    // this races connect/headers-write. The assertion that matters is that
    // nothing is left open and the error is a cancel.
    token.cancel('spike-a1');
    final error = await _capture(future);
    _observe(
      'a1',
      'error=${_shape(error)}; connections=${server.connections.length}',
    );
    expect(error, isA<DioException>());
    expect((error as DioException).type, DioExceptionType.cancel);
    for (final conn in server.connections) {
      await conn.closed.future.timeout(_closeWait);
    }
    expect(server.openCount, 0, reason: 'no socket may stay open');
    await server.dispose();
  });

  test('a2: cancel while waiting for headers closes the socket', () async {
    final server = await _Server.bind(); // accepts, never answers
    final dio = _dio();
    final token = CancelToken();
    final future = _streamRequest(dio, server, cancelToken: token);
    await _waitForConnection(server);
    await server.connections.first.received.future.timeout(_closeWait);
    token.cancel('spike-a2');
    final error = await _capture(future);
    final conn = server.connections.single;
    await conn.closed.future.timeout(_closeWait);
    _observe('a2', 'error=${_shape(error)}; closeReason=${conn.closeReason}');
    expect(error, isA<DioException>());
    expect((error as DioException).type, DioExceptionType.cancel);
    expect(server.openCount, 0);
    await server.dispose();
  });

  test(
    'a3: cancel mid-body closes the socket and errors the body stream',
    () async {
      final server = await _Server.bind(respond: _respondChunkedThenStall);
      final dio = _dio();
      final token = CancelToken();
      final response = await _streamRequest(dio, server, cancelToken: token);
      final body = response.data as ResponseBody;
      final emitted = <Object>[];
      final bodyDone = Completer<void>();
      final sub = body.stream.listen(
        emitted.add,
        onError: (Object e) {
          emitted.add(e);
          bodyDone.complete();
        },
        onDone: bodyDone.complete,
      );
      await server.connections.single.wroteBody.future.timeout(_closeWait);
      token.cancel('spike-a3');
      await bodyDone.future.timeout(_closeWait);
      await sub.cancel();
      final conn = server.connections.single;
      await conn.closed.future.timeout(_closeWait);
      _observe(
        'a3',
        'bodyEmits=${emitted.map(_shape).toList()}; '
            'closeReason=${conn.closeReason}',
      );
      expect(emitted.whereType<DioException>(), isNotEmpty);
      expect(server.openCount, 0);
      await server.dispose();
    },
  );

  test('b: cancelling the response stream subscription', () async {
    final server = await _Server.bind(respond: _respondChunkedThenStall);
    final dio = _dio();
    final response = await _streamRequest(dio, server);
    final body = response.data as ResponseBody;
    final firstChunk = Completer<void>();
    final sub = body.stream.listen((_) {
      if (!firstChunk.isCompleted) firstChunk.complete();
    });
    await firstChunk.future.timeout(_closeWait);
    await sub.cancel(); // no CancelToken involved: raw Dio behaviour only
    final conn = server.connections.single;
    var closedBy = 'TIMEOUT';
    try {
      await conn.closed.future.timeout(_closeWait);
      closedBy = conn.closeReason ?? 'done';
    } on TimeoutException {
      // Still open after the subscription cancel.
    }
    _observe(
      'b',
      'socketClosedAfterSubscriptionCancel=${closedBy != 'TIMEOUT'}; '
          'closeReason=$closedBy',
    );
    // FR-009 does not depend on this either way: the adapter will cancel its
    // own CancelToken on subscriber cancel. The observation is recorded so
    // the design can state whether Dio alone suffices.
    await sub.cancel();
    conn.socket.destroy();
    await server.dispose();
  });

  test('c1: body stream emission on mid-body token cancel', () async {
    final server = await _Server.bind(respond: _respondChunkedThenStall);
    final dio = _dio();
    final token = CancelToken();
    final response = await _streamRequest(dio, server, cancelToken: token);
    final body = response.data as ResponseBody;
    final failures = <Object>[];
    final done = Completer<void>();
    final sub = body.stream.listen(
      (_) {},
      onError: (Object e) {
        failures.add(e);
        done.complete();
      },
      onDone: done.complete,
    );
    await server.connections.single.wroteBody.future.timeout(_closeWait);
    token.cancel('spike-c1');
    await done.future.timeout(_closeWait);
    await sub.cancel();
    _observe('c1', 'midBodyTokenCancel=${failures.map(_shape).toList()}');
    expect(failures, isNotEmpty);
    server.connections.single.socket.destroy();
    await server.dispose();
  });

  test('c2: body stream emission on a server drop mid-body', () async {
    final server = await _Server.bind(respond: _respondChunkedThenStall);
    final dio = _dio();
    final response = await _streamRequest(dio, server);
    final body = response.data as ResponseBody;
    final failures = <Object>[];
    final done = Completer<void>();
    final sub = body.stream.listen(
      (_) {},
      onError: (Object e) {
        failures.add(e);
        done.complete();
      },
      onDone: done.complete,
    );
    await server.connections.single.wroteBody.future.timeout(_closeWait);
    server.connections.single.socket.destroy(); // the drop
    await done.future.timeout(_closeWait);
    await sub.cancel();
    _observe('c2', 'serverDrop=${failures.map(_shape).toList()}');
    expect(failures, isNotEmpty);
    await server.dispose();
  });

  test(
    'd: telling our-token cancel apart from interceptor interference',
    () async {
      // (i) cancel through a token that is NOT ours
      final other = CancelToken();
      final dioReject = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              other.cancel('interceptor-reject');
              handler.reject(
                DioException(
                  requestOptions: options,
                  type: DioExceptionType.cancel,
                  error: 'interceptor cancelled',
                ),
              );
            },
          ),
        );
      final server = await _Server.bind();
      final e1 = await _capture(
        _streamRequest(dioReject, server, cancelToken: CancelToken()),
      );
      // (ii) a plain interceptor reject with a custom error object
      final dioPlain = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) => handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.unknown,
                error: StateError('interceptor says no'),
              ),
            ),
          ),
        );
      final e2 = await _capture(_streamRequest(dioPlain, server));
      // (iii) our own token cancel, for contrast
      final ours = CancelToken();
      final e3 = await _capture(() async {
        final future = _streamRequest(_dio(), server, cancelToken: ours);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        ours.cancel('ours');
        return future;
      }());
      _observe(
        'd',
        'otherTokenCancel=${_shape(e1)}; '
            'interceptorReject=${_shape(e2)}; '
            'ours=${_shape(e3)}',
      );
      // The design disambiguates via CancelToken.whenCancel, not via these
      // shapes; the spike records them.
      expect(e3, isA<DioException>());
      await server.dispose();
    },
  );

  test('e: which timeouts a single request can override', () async {
    // Behavioral probe: per-request receiveTimeout on a stalled server.
    final server = await _Server.bind(); // never answers
    final dio = _dio();
    final sw = Stopwatch()..start();
    final error = await _capture(
      _streamRequest(
        dio,
        server,
        options: Options(
          responseType: ResponseType.stream,
          validateStatus: (_) => true,
          receiveTimeout: const Duration(milliseconds: 150),
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
    sw.stop();
    _observe(
      'e',
      'perRequestReceiveTimeout=${_shape(error)} after ${sw.elapsedMilliseconds}ms',
    );
    expect(error, isA<DioException>());
    expect((error as DioException).type, DioExceptionType.receiveTimeout);
    // connectTimeout is BaseOptions-only in dio 5.x (Options has no such
    // constructor parameter); send/receive are per-request. Source-verified
    // per version in research.md.
    server.connections.single.socket.destroy();
    await server.dispose();
  });

  test('f: request fidelity (headers, body, baseUrl bypass)', () async {
    final server = await _Server.bind(respond: _respondSseDone);
    // dio.request-style compose: base headers merge in (request wins on
    // conflict, but base-only headers LEAK) — the observation that motivates
    // the adapter calling dio.fetch with its own RequestOptions instead.
    final dioComposed = Dio(
      BaseOptions(
        baseUrl: 'http://127.0.0.1:9/wrong-prefix', // must be bypassed
        headers: {'x-spike-base-only': 'leaks', 'x-spike-conflict': 'base'},
      ),
    );
    final response = await dioComposed.post<ResponseBody>(
      'http://127.0.0.1:${server.port}/v1/chat/completions', // absolute
      data: Uint8List.fromList(utf8.encode('{"stream":true}')),
      options: Options(
        responseType: ResponseType.stream,
        validateStatus: (_) => true,
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer spike',
          'x-spike-conflict': 'request',
        },
      ),
    );
    final conn = server.connections.single;
    await conn.received.future.timeout(_closeWait);
    final responseBody = response.data!;
    await responseBody.stream.drain<void>();
    _observe(
      'f1-compose',
      'method=${conn.method}; path=${conn.path}; '
          'headers=${conn.headerNames}; body=${utf8.decode(conn.body)}; '
          'conflict=${conn.headers['x-spike-conflict']}; '
          'baseOnlyLeak=${conn.headers['x-spike-base-only']}; '
          'status=${response.statusCode}; '
          'statusMessage=${responseBody.statusMessage}',
    );
    expect(conn.path, '/v1/chat/completions');
    expect(conn.headers['x-spike-conflict'], 'request');
    expect(utf8.decode(conn.body), '{"stream":true}');

    // The adapter's intended entry point: dio.fetch with a RequestOptions
    // built entirely from the BaseRequest. Base options must not leak.
    final dioFetch = Dio(
      BaseOptions(
        baseUrl: 'http://127.0.0.1:9/wrong-prefix',
        headers: {'x-spike-base-only': 'leaks', 'x-spike-conflict': 'base'},
      ),
    );
    final requestOptions = RequestOptions(
      method: 'POST',
      // RequestOptions takes baseUrl+path, not a uri; an absolute baseUrl
      // with an empty path is the full request URL.
      baseUrl: 'http://127.0.0.1:${server.port}/v1/chat/completions',
      path: '',
      headers: {
        'content-type': 'application/json',
        'x-spike-conflict': 'request',
      },
      data: Uint8List.fromList(utf8.encode('{"stream":true}')),
      responseType: ResponseType.stream,
      validateStatus: (_) => true,
    );
    final fetchResponse = await dioFetch.fetch<ResponseBody>(requestOptions);
    await _waitForConnection(server, count: 2);
    final conn2 = server.connections[1];
    await conn2.received.future.timeout(_closeWait);
    await fetchResponse.data!.stream.drain<void>();
    _observe(
      'f2-fetch',
      'path=${conn2.path}; headers=${conn2.headerNames}; '
          'conflict=${conn2.headers['x-spike-conflict']}; '
          'baseOnlyLeak=${conn2.headers['x-spike-base-only']}; '
          'status=${fetchResponse.statusCode}',
    );
    expect(conn2.path, '/v1/chat/completions');
    expect(conn2.headers['x-spike-conflict'], 'request');
    expect(
      conn2.headers['x-spike-base-only'],
      isNull,
      reason: 'dio.fetch must not merge BaseOptions headers',
    );
    expect(utf8.decode(conn2.body), '{"stream":true}');
    await server.dispose();
  });

  test('g1: redirects under ResponseType.stream', () async {
    final server = await _Server.bind(respond: _respondRedirectThenSse);
    final dio = _dio();
    final response = await _streamRequest(dio, server);
    final chunks = await (response.data as ResponseBody).stream.toList();
    _observe(
      'g1',
      'followedStatus=${response.statusCode}; '
          'redirects=${response.redirects.length}; '
          'bytes=${chunks.fold<int>(0, (sum, c) => sum + c.length)}',
    );
    // dart:io does not follow a 302 for a POST — identical on IOClient, so
    // parity holds; the 3xx surfaces to core like any error status.
    expect(response.statusCode, 302);
    await server.dispose();
  });

  test('g2: no-follow redirect surfaces the 3xx', () async {
    final server = await _Server.bind(respond: _respondRedirectThenSse);
    final dio = Dio();
    final response = await _streamRequest(dio, server, followRedirects: false);
    final body = response.data!;
    await body.stream.drain<void>().catchError((Object _) {});
    _observe(
      'g2',
      'noFollowStatus=${response.statusCode}; '
          'isRedirect=${body.isRedirect}',
    );
    expect(response.statusCode, 302);
    await server.dispose();
  });

  test('g3: gzip body under ResponseType.stream', () async {
    final server = await _Server.bind(respond: _respondGzip);
    final dio = _dio();
    final response = await _streamRequest(dio, server);
    final chunks = await (response.data as ResponseBody).stream.toList();
    final text = utf8.decode(chunks.expand((c) => c).toList());
    _observe(
      'g3',
      'gunzipped=${text.contains('data: {')}; '
          'contentEncoding=${response.headers.value('content-encoding')}',
    );
    expect(text, contains('data: {'));
    await server.dispose();
  });

  test('g4: reason phrase and header surface on a 429', () async {
    final server = await _Server.bind(respond: _respond429);
    final dio = _dio();
    final response = await _streamRequest(dio, server);
    await (response.data as ResponseBody).stream.drain<void>();
    final body = response.data as ResponseBody;
    _observe(
      'g4',
      'status=${response.statusCode}; '
          'statusMessage=${body.statusMessage}; '
          'contentLength=${response.headers.value('content-length')}; '
          'retryAfter=${response.headers.value('retry-after')}',
    );
    expect(response.statusCode, 429);
    expect(response.headers.value('retry-after'), '3600');
    await server.dispose();
  });
}

const _closeWait = Duration(seconds: 2);

Dio _dio() => Dio();

Future<Response<ResponseBody>> _streamRequest(
  Dio dio,
  _Server server, {
  CancelToken? cancelToken,
  bool followRedirects = true,
  Options? options,
}) {
  return dio.post<ResponseBody>(
    'http://127.0.0.1:${server.port}/v1/chat/completions',
    data: '{"stream":true}',
    options:
        options ??
        Options(
          responseType: ResponseType.stream,
          validateStatus: (_) => true,
          followRedirects: followRedirects,
          headers: {'content-type': 'application/json'},
        ),
    cancelToken: cancelToken,
  );
}

Future<void> _waitForConnection(_Server server, {int count = 1}) async {
  final sw = Stopwatch()..start();
  while (server.connections.length < count) {
    if (sw.elapsed > _closeWait) {
      fail('only ${server.connections.length} of $count connections arrived');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

Future<Object?> _capture(Future<Object> future) async {
  try {
    return await future;
  } catch (error) {
    return error;
  }
}

String _shape(Object? error) {
  if (error is DioException) {
    final cause = error.error == null ? '' : '(${error.error.runtimeType})';
    return 'DioException.${error.type.name}$cause';
  }
  return error.runtimeType.toString();
}

void _observe(String id, String observation) {
  // ignore: avoid_print
  print('SPIKE $id: $observation');
}

// --- server -------------------------------------------------------------

class _Server {
  _Server(this._socket);

  final ServerSocket _socket;
  final connections = <_Conn>[];

  static Future<_Server> bind({void Function(_Conn conn)? respond}) async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final server = _Server(socket);
    socket.listen((client) {
      final conn = _Conn(client, respond: respond);
      server.connections.add(conn);
    });
    return server;
  }

  int get openCount => connections.where((c) => c.closeReason == null).length;

  int get port => _socket.port;

  Future<void> dispose() async {
    for (final conn in connections) {
      conn.socket.destroy();
    }
    await _socket.close();
  }
}

class _Conn {
  _Conn(this.socket, {this.respond}) {
    socket.listen(
      _absorb,
      onDone: () => _close('done'),
      onError: (Object e) => _close('error:$e'),
    );
  }

  final Socket socket;
  final void Function(_Conn conn)? respond;

  final Completer<void> received = Completer<void>();
  final Completer<void> wroteBody = Completer<void>();
  final Completer<void> closed = Completer<void>();
  String? closeReason;
  String? closeError;

  String method = '';
  String path = '';
  final Map<String, String> headers = {};
  Uint8List body = Uint8List(0);

  List<String> get headerNames => headers.keys.toList();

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
      method = lines.first.split(' ')[0];
      path = lines.first.split(' ')[1];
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
    if (_body.length >= _contentLength && !_answered) {
      _answered = true;
      body = _body.toBytes();
      received.complete();
      respond?.call(this);
    }
  }

  void _close(String reason) {
    closeReason = reason;
    if (!closed.isCompleted) closed.complete();
  }
}

void _writeHead(_Conn conn, String head) {
  conn.socket.add(utf8.encode(head));
}

void _respondChunkedThenStall(_Conn conn) {
  final sse = utf8.encode('data: {"choices":[{"delta":{"content":"hi"}}]}\n\n');
  final buffer = BytesBuilder();
  buffer.add(
    utf8.encode(
      'HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\n\r\n',
    ),
  );
  buffer.add(utf8.encode('${sse.length.toRadixString(16)}\r\n'));
  buffer.add(sse);
  buffer.add(utf8.encode('\r\n'));
  _writeHead(conn, '');
  conn.socket.add(buffer.takeBytes());
  unawaited(
    conn.socket.flush().then((_) {
      if (!conn.wroteBody.isCompleted) conn.wroteBody.complete();
    }),
  );
}

void _respondSseDone(_Conn conn) {
  const body =
      'data: {"choices":[{"delta":{"content":"hi"}}]}\n\n'
      'data: [DONE]\n\n';
  _writeHead(
    conn,
    'HTTP/1.1 200 OK\r\n'
    'Content-Type: text/event-stream\r\n'
    'Connection: close\r\n'
    'Content-Length: ${utf8.encode(body).length}\r\n'
    '\r\n',
  );
  conn.socket.add(utf8.encode(body));
  unawaited(
    conn.socket.flush().then((_) {
      if (!conn.wroteBody.isCompleted) conn.wroteBody.complete();
    }),
  );
}

void _respondRedirectThenSse(_Conn conn) {
  if (conn.path.contains('redirected')) {
    _respondSseDone(conn);
    return;
  }
  _writeHead(
    conn,
    'HTTP/1.1 302 Found\r\n'
    'Location: /v1/redirected\r\n'
    'Content-Length: 0\r\n'
    '\r\n',
  );
}

void _respondGzip(_Conn conn) {
  final gzip = GZipCodec();
  const body =
      'data: {"choices":[{"delta":{"content":"hi"}}]}\n\ndata: [DONE]\n\n';
  final bytes = gzip.encode(utf8.encode(body));
  _writeHead(
    conn,
    'HTTP/1.1 200 OK\r\n'
    'Content-Type: text/event-stream\r\n'
    'Content-Encoding: gzip\r\n'
    'Content-Length: ${bytes.length}\r\n'
    '\r\n',
  );
  conn.socket.add(bytes);
}

void _respond429(_Conn conn) {
  const body =
      '{"error":{"code":"usage_limit_reached","message":"over","reset_at":"2026-11-01T00:00:00Z"}}';
  _writeHead(
    conn,
    'HTTP/1.1 429 Too Many Requests\r\n'
    'Content-Type: application/json\r\n'
    'Retry-After: 3600\r\n'
    'Content-Length: ${utf8.encode(body).length}\r\n'
    '\r\n',
  );
  conn.socket.add(utf8.encode(body));
}
