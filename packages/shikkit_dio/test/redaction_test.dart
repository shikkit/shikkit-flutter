@TestOn('vm')
/// Spec 013 redaction tests: T030 plus the follow-up sanitized-cause and
/// redacted-URI coverage (M2/M3).
///
/// Verifies that when a request carrying sensitive headers (such as
/// Authorization), sensitive body content, a URL with userinfo and a secret
/// query parameter fails, nothing sensitive appears anywhere on
/// ShikKitDioException — message, toString(), uri, or its sanitized cause
/// (every field and its toString) — on both the send path (refused
/// connection) and the body-stream path (mid-body drop), while the original
/// stack trace is preserved (FR-014/SC-009).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:shikkit_dio/shikkit_dio.dart';
import 'package:dio/dio.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

void main() {
  test(
    'redactUri strips userinfo and redacts every secret query parameter',
    () {
      const secretKeys = [
        'api_key',
        'key',
        'token',
        'access_token',
        'secret',
        'password',
        'sig',
        'signature',
      ];
      final query = secretKeys.map((k) => '$k=qv-$k').join('&');
      final uri = Uri.parse(
        'https://mk-user:mk-passwd@example.com/v1/chat?$query&model=demo',
      );

      final redacted = ShikKitDioException.redactUri(uri);

      expect(redacted.userInfo, isEmpty);
      expect(redacted.host, 'example.com');
      for (final key in secretKeys) {
        expect(
          redacted.queryParameters[key],
          '<redacted>',
          reason: 'query param "$key" must be redacted (case-insensitive)',
        );
      }
      expect(redacted.queryParameters['model'], 'demo');
      expect(redacted.toString(), isNot(contains('mk-user')));
      expect(redacted.toString(), isNot(contains('mk-passwd')));
      expect(redacted.toString(), isNot(contains('qv-')));

      // Case-insensitivity of the key names.
      final mixed = ShikKitDioException.redactUri(
        Uri.parse('https://example.com/v1?API_KEY=qv-upper&Token=qv-tok'),
      );
      expect(mixed.queryParameters['API_KEY'], '<redacted>');
      expect(mixed.queryParameters['Token'], '<redacted>');
    },
  );

  test(
    'T030 a failed request leaks nothing into message, toString(), uri, or cause',
    () async {
      // All sentinels are short, dashed, low-entropy markings that do not
      // resemble real credentials (and stay below gitleaks' generic-api-key
      // length threshold).
      const tokenValue = 'br-mk-42';
      const headerValue = 'hk-mk-42';
      const bodySentinel = 'bd-mk-42';
      const querySecret = 'qk-mk-42';
      const userName = 'fakeuser';
      const userPass = 'p-mk-42';

      // (a) Connection refused (send path)
      final server = await _Server.bind(
        respond: (conn) {
          // Immediately destroy socket to refuse/cut the connection
          conn.socket.destroy();
        },
      );

      final dio = Dio();
      final client = ShikKitDioClient(dio);

      final request =
          http.Request(
              'POST',
              Uri.parse(
                'http://$userName:$userPass@127.0.0.1:${server.port}'
                '/v1/chat/completions?token=$querySecret&model=demo',
              ),
            )
            ..headers['Authorization'] = 'Bearer $tokenValue'
            ..headers['X-Api-Key'] = headerValue
            ..body = '{"secret_payload": "$bodySentinel"}';

      ShikKitDioException? capturedException;
      StackTrace? capturedStackTrace;

      try {
        await client.send(request);
        fail('expected send() to throw ShikKitDioException');
      } on ShikKitDioException catch (e, st) {
        capturedException = e;
        capturedStackTrace = st;
      }

      expect(capturedException, isNotNull);
      expect(capturedException.cause, isNot(isA<DioException>()));
      expect(capturedException.cause, isA<ShikKitDioCause>());

      expect(
        capturedStackTrace.toString(),
        contains('redaction_test.dart'),
        reason: 'stack trace preserved through Error.throwWithStackTrace',
      );

      _expectNothingLeaks(capturedException, const [
        tokenValue,
        headerValue,
        bodySentinel,
        querySecret,
        userName,
        userPass,
      ]);

      // (b) Connection cut mid-body on the response body stream (onError path)
      final streamServer = await _Server.bind(
        respond: (conn) {
          final chunk = utf8.encode('data: {"delta": "hello"}\n\n');
          conn.socket.add(
            utf8.encode(
              'HTTP/1.1 200 OK\r\n'
              'Content-Type: text/event-stream\r\n'
              'Transfer-Encoding: chunked\r\n\r\n'
              '${chunk.length.toRadixString(16)}\r\n',
            ),
          );
          conn.socket.add(chunk);
          conn.socket.add(utf8.encode('\r\n'));
          unawaited(
            conn.socket.flush().then((_) {
              // Cut connection mid-stream
              conn.socket.destroy();
            }),
          );
        },
      );

      final streamRequest =
          http.Request(
              'POST',
              Uri.parse(
                'http://$userName:$userPass@127.0.0.1:${streamServer.port}'
                '/v1/chat/completions?token=$querySecret&model=demo',
              ),
            )
            ..headers['Authorization'] = 'Bearer $tokenValue'
            ..headers['X-Api-Key'] = headerValue
            ..body = '{"secret_payload": "$bodySentinel"}';

      final response = await client.send(streamRequest);
      final streamErrors = <Object>[];
      final streamStackTraces = <StackTrace>[];
      final streamDone = Completer<void>();

      response.stream.listen(
        (_) {},
        onError: (Object e, StackTrace st) {
          streamErrors.add(e);
          streamStackTraces.add(st);
          if (!streamDone.isCompleted) streamDone.complete();
        },
        onDone: () {
          if (!streamDone.isCompleted) streamDone.complete();
        },
      );

      await streamDone.future.timeout(const Duration(seconds: 2));
      expect(streamErrors, hasLength(1));
      expect(streamErrors.single, isA<ShikKitDioException>());

      final streamEx = streamErrors.single as ShikKitDioException;
      expect(streamEx.cause, isNot(isA<DioException>()));
      expect(streamEx.cause, isA<ShikKitDioCause>());
      expect(streamStackTraces.single.toString(), isNotEmpty);

      _expectNothingLeaks(streamEx, const [
        tokenValue,
        headerValue,
        bodySentinel,
        querySecret,
        userName,
        userPass,
      ]);

      await server.dispose();
      await streamServer.dispose();
    },
  );
}

/// Walks every string reachable from [error] — message, toString(), the
/// redacted uri, and the sanitized cause's fields and toString() — and
/// asserts none of [sentinels] (header values, query secrets, userinfo,
/// body values) appears anywhere.
void _expectNothingLeaks(ShikKitDioException error, List<String> sentinels) {
  // Recursively collect every string field reachable from the cause; the
  // enum/int fields cannot carry secret text but their names are covered by
  // cause.toString().
  final causeStrings = <String>[];
  void walk(Object? node) {
    switch (node) {
      case ShikKitDioCause cause:
        causeStrings.add(cause.toString());
        causeStrings.add(cause.underlyingErrorType ?? '');
        causeStrings.add(cause.underlyingErrorMessage ?? '');
      case Iterable<Object?> values:
        for (final value in values) {
          walk(value);
        }
      default:
        break;
    }
  }

  walk(error.cause);

  final surfaces = <String>[
    error.message,
    error.toString(),
    error.uri?.toString() ?? '',
    ...causeStrings,
  ];

  for (final surface in surfaces) {
    for (final sentinel in sentinels) {
      expect(
        surface,
        isNot(contains(sentinel)),
        reason:
            'sentinel "$sentinel" leaked into: '
            '"${surface.length > 300 ? surface.substring(0, 300) : surface}"',
      );
    }
  }

  // The URI itself must be redacted, not just absent of sentinels.
  expect(error.uri?.userInfo ?? '', isEmpty);
  expect(error.uri?.queryParameters['token'], '<redacted>');
}

// --- loopback raw-socket helpers duplicated from dio_spike_test.dart ---

class _Server {
  _Server(this._socket, {this.respond});

  final ServerSocket _socket;
  final connections = <_Conn>[];
  void Function(_Conn conn)? respond;

  static Future<_Server> bind({void Function(_Conn conn)? respond}) async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final server = _Server(socket, respond: respond);
    socket.listen((client) {
      final conn = _Conn(client, respond: (conn) => server.respond?.call(conn));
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
      if (!received.isCompleted) received.complete();
      respond?.call(this);
    }
  }

  void _close(String reason) {
    closeReason = reason;
    if (!closed.isCompleted) closed.complete();
  }
}
