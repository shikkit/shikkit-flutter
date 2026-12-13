@TestOn('vm')
/// Spec 013 Phase-4 adapter unit tests: T013–T029.
///
/// Pins the adapter contract (contracts/public-api.md and research.md D2–D9)
/// covering transport pass-through, request fidelity, incremental SSE delivery,
/// abort in every phase, core cancel/timeout classification, error mapping,
/// timeout copy semantics, ownership and caller interceptor behavior.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_dio/shikkit_dio.dart';
import 'package:dio/dio.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:test/test.dart';

void main() {
  const closeWait = Duration(seconds: 2);

  test(
    'T013 send() passes status, headers, reason phrase and body bytes through untouched',
    () async {
      final server = await _Server.bind();

      // 1. Status 200 OK with custom headers (including multi-value comma flattening)
      server.respond = (conn) {
        _writeHead(
          conn,
          'HTTP/1.1 200 Custom OK\r\n'
          'Content-Type: text/plain\r\n'
          'X-Single: value1\r\n'
          'X-Multi: first\r\n'
          'X-Multi: second\r\n'
          'Connection: close\r\n'
          'Content-Length: 12\r\n'
          '\r\n',
        );
        conn.socket.add(utf8.encode('hello world!'));
      };

      final dio = Dio();
      final client = ShikKitDioClient(dio);

      final response200 = await client.send(
        http.Request('POST', Uri.parse('http://127.0.0.1:${server.port}/test')),
      );

      expect(response200.statusCode, 200);
      expect(response200.reasonPhrase, 'Custom OK');
      expect(response200.headers['x-single'], 'value1');
      expect(
        response200.headers['x-multi'],
        'first,second',
        reason: 'IOClient-identical header flattening: comma-joined lowercase',
      );
      expect(response200.contentLength, 12);
      expect(await response200.stream.bytesToString(), 'hello world!');

      // 2. Status 429 Too Many Requests with retry-after header
      server.respond = (conn) {
        _writeHead(
          conn,
          'HTTP/1.1 429 Too Many Requests\r\n'
          'Content-Type: application/json\r\n'
          'Retry-After: 3600\r\n'
          'Connection: close\r\n'
          'Content-Length: 17\r\n'
          '\r\n',
        );
        conn.socket.add(utf8.encode('{"error":"limit"}'));
      };

      final response429 = await client.send(
        http.Request(
          'POST',
          Uri.parse('http://127.0.0.1:${server.port}/rate-limit'),
        ),
      );

      expect(response429.statusCode, 429);
      expect(response429.reasonPhrase, 'Too Many Requests');
      expect(response429.headers['retry-after'], '3600');
      expect(await response429.stream.bytesToString(), '{"error":"limit"}');

      // 3. Status 503 Service Unavailable
      server.respond = (conn) {
        _writeHead(
          conn,
          'HTTP/1.1 503 Out Of Service\r\n'
          'Content-Type: text/plain\r\n'
          'Connection: close\r\n'
          'Content-Length: 11\r\n'
          '\r\n',
        );
        conn.socket.add(utf8.encode('unavailable'));
      };

      final response503 = await client.send(
        http.Request(
          'POST',
          Uri.parse('http://127.0.0.1:${server.port}/error503'),
        ),
      );

      expect(response503.statusCode, 503);
      expect(response503.reasonPhrase, 'Out Of Service');
      expect(await response503.stream.bytesToString(), 'unavailable');

      await server.dispose();
    },
  );

  test(
    'T014 the request goes out untouched: method, absolute URL, headers win, exact finalize() bytes, redirects',
    () async {
      final server = await _Server.bind(
        respond: (conn) {
          if (conn.path.contains('redirect-me')) {
            _writeHead(
              conn,
              'HTTP/1.1 302 Found\r\n'
              'Location: /destination\r\n'
              'Connection: close\r\n'
              'Content-Length: 0\r\n'
              '\r\n',
            );
            return;
          }
          _writeHead(
            conn,
            'HTTP/1.1 200 OK\r\n'
            'Content-Type: text/plain\r\n'
            'Connection: close\r\n'
            'Content-Length: 2\r\n'
            '\r\n',
          );
          conn.socket.add(utf8.encode('ok'));
        },
      );

      final dio = Dio(
        BaseOptions(
          baseUrl: 'http://127.0.0.1:9/wrong-prefix',
          headers: {
            'x-spike-base-only': 'should-not-leak',
            'x-spike-conflict': 'base-wins-never',
          },
        ),
      );
      final client = ShikKitDioClient(dio);

      // (a) Request fidelity: method, path, headers win, base-only absent, body bytes exact
      final request =
          http.Request(
              'POST',
              Uri.parse('http://127.0.0.1:${server.port}/api/chat?query=true'),
            )
            ..headers['x-spike-conflict'] = 'request-wins'
            ..headers['x-request-only'] = 'present'
            ..body = '{"exact":"body bytes","num":42}';

      final response = await client.send(request);
      expect(response.statusCode, 200);
      await response.stream.drain<void>();

      final conn = server.connections.first;
      expect(conn.method, 'POST');
      expect(conn.path, '/api/chat?query=true', reason: 'baseUrl was bypassed');
      expect(
        conn.headers['x-spike-conflict'],
        'request-wins',
        reason: 'request header won',
      );
      expect(
        conn.headers['x-spike-base-only'],
        isNull,
        reason: 'base-only headers must be absent',
      );
      expect(conn.headers['x-request-only'], 'present');
      expect(
        utf8.decode(conn.body),
        '{"exact":"body bytes","num":42}',
        reason: 'byte-exact body',
      );

      // (b) Redirects: followRedirects = false surfaces 302
      final noFollowReq = http.Request(
        'GET',
        Uri.parse('http://127.0.0.1:${server.port}/redirect-me'),
      )..followRedirects = false;
      final noFollowResp = await client.send(noFollowReq);
      expect(noFollowResp.statusCode, 302);
      await noFollowResp.stream.drain<void>();

      // (c) Redirects: followRedirects = true follows to /destination
      final followReq = http.Request(
        'GET',
        Uri.parse('http://127.0.0.1:${server.port}/redirect-me'),
      )..followRedirects = true;
      final followResp = await client.send(followReq);
      expect(followResp.statusCode, 200);
      await followResp.stream.drain<void>();

      // (d) maxRedirects: 1 throws when exceeded
      server.respond = (conn) {
        if (conn.path.contains('/hop1')) {
          _writeHead(
            conn,
            'HTTP/1.1 302 Found\r\n'
            'Location: /hop2\r\n'
            'Connection: close\r\n'
            'Content-Length: 0\r\n\r\n',
          );
        } else if (conn.path.contains('/hop2')) {
          _writeHead(
            conn,
            'HTTP/1.1 302 Found\r\n'
            'Location: /hop3\r\n'
            'Connection: close\r\n'
            'Content-Length: 0\r\n\r\n',
          );
        } else {
          _writeHead(
            conn,
            'HTTP/1.1 200 OK\r\n'
            'Connection: close\r\n'
            'Content-Length: 2\r\n\r\n',
          );
          conn.socket.add(utf8.encode('ok'));
        }
      };

      final maxRedirReq =
          http.Request('GET', Uri.parse('http://127.0.0.1:${server.port}/hop1'))
            ..followRedirects = true
            ..maxRedirects = 1;

      await expectLater(
        client.send(maxRedirReq),
        throwsA(anyOf(isA<http.ClientException>(), isA<RedirectException>())),
      );

      await server.dispose();
    },
  );

  test('T015 HTTP error statuses never throw from the adapter', () async {
    final server = await _Server.bind();
    final client = ShikKitDioClient(Dio());

    for (final status in [401, 429, 500, 502, 599]) {
      server.respond = (conn) {
        _writeHead(
          conn,
          'HTTP/1.1 $status Error\r\n'
          'Content-Type: text/plain\r\n'
          'Connection: close\r\n'
          'Content-Length: 6\r\n'
          '\r\n',
        );
        conn.socket.add(utf8.encode('status'));
      };

      final response = await client.send(
        http.Request(
          'GET',
          Uri.parse('http://127.0.0.1:${server.port}/status/$status'),
        ),
      );
      expect(response.statusCode, status);
      expect(await response.stream.bytesToString(), 'status');
    }

    await server.dispose();
  });

  test(
    'T016 SSE deltas arrive incrementally: the first delta lands before the body ends',
    () async {
      final releaseChunk2 = Completer<void>();
      final server = await _Server.bind(
        respond: (conn) {
          const chunk1 =
              'data: {"choices":[{"delta":{"content":"delta1"}}]}\n\n';
          const chunk2 =
              'data: {"choices":[{"delta":{"content":"delta2"}}]}\n\n';
          const done = 'data: [DONE]\n\n';

          final head = utf8.encode(
            'HTTP/1.1 200 OK\r\n'
            'Content-Type: text/event-stream\r\n'
            'Transfer-Encoding: chunked\r\n\r\n',
          );
          conn.socket.add(head);

          final c1Bytes = utf8.encode(chunk1);
          conn.socket.add(
            utf8.encode('${c1Bytes.length.toRadixString(16)}\r\n'),
          );
          conn.socket.add(c1Bytes);
          conn.socket.add(utf8.encode('\r\n'));
          unawaited(
            conn.socket.flush().then((_) async {
              await releaseChunk2.future;
              final c2Bytes = utf8.encode(chunk2);
              conn.socket.add(
                utf8.encode('${c2Bytes.length.toRadixString(16)}\r\n'),
              );
              conn.socket.add(c2Bytes);
              conn.socket.add(utf8.encode('\r\n'));

              final doneBytes = utf8.encode(done);
              conn.socket.add(
                utf8.encode('${doneBytes.length.toRadixString(16)}\r\n'),
              );
              conn.socket.add(doneBytes);
              conn.socket.add(utf8.encode('\r\n0\r\n\r\n'));
              await conn.socket.flush();
            }),
          );
        },
      );

      final client = ShikKitDioClient(Dio());
      final response = await client.send(
        http.Request(
          'GET',
          Uri.parse('http://127.0.0.1:${server.port}/stream'),
        ),
      );

      final receivedChunks = <String>[];
      final streamFinished = Completer<void>();

      response.stream.transform(utf8.decoder).listen((chunk) {
        receivedChunks.add(chunk);
        if (chunk.contains('delta1')) {
          expect(
            releaseChunk2.isCompleted,
            isFalse,
            reason:
                'first delta was received before server released remaining body',
          );
          releaseChunk2.complete();
        }
      }, onDone: streamFinished.complete);

      await streamFinished.future.timeout(closeWait);
      final fullText = receivedChunks.join();
      expect(fullText, contains('delta1'));
      expect(fullText, contains('delta2'));

      await server.dispose();
    },
  );

  test(
    'T017 an abort before headers throws http.RequestAbortedException',
    () async {
      final server = await _Server.bind(); // stalls without responding
      final client = ShikKitDioClient(Dio());
      final abortCompleter = Completer<void>();

      final request = http.AbortableRequest(
        'POST',
        Uri.parse('http://127.0.0.1:${server.port}/stall'),
        abortTrigger: abortCompleter.future,
      );

      final sendFuture = client.send(request);
      await _waitForConnection(server);
      await server.connections.first.received.future.timeout(closeWait);

      abortCompleter.complete();

      await expectLater(
        sendFuture,
        throwsA(isA<http.RequestAbortedException>()),
      );
      await server.connections.first.closed.future.timeout(closeWait);
      expect(
        server.openCount,
        0,
        reason: 'abort before headers must close server-side socket',
      );

      await server.dispose();
    },
  );

  test(
    'T018 an abort mid-body ends the body stream with http.RequestAbortedException',
    () async {
      final server = await _Server.bind(respond: _respondChunkedThenStall);
      final client = ShikKitDioClient(Dio());
      final abortCompleter = Completer<void>();

      final request = http.AbortableRequest(
        'POST',
        Uri.parse('http://127.0.0.1:${server.port}/stream'),
        abortTrigger: abortCompleter.future,
      );

      final response = await client.send(request);
      final errors = <Object>[];
      final bodyFinished = Completer<void>();

      response.stream.listen(
        (_) {
          if (!abortCompleter.isCompleted) {
            abortCompleter.complete();
          }
        },
        onError: (Object e) {
          errors.add(e);
          if (!bodyFinished.isCompleted) bodyFinished.complete();
        },
        onDone: () {
          if (!bodyFinished.isCompleted) bodyFinished.complete();
        },
      );

      await bodyFinished.future.timeout(closeWait);
      expect(errors, hasLength(1));
      expect(errors.first, isA<http.RequestAbortedException>());
      await server.connections.first.closed.future.timeout(closeWait);
      expect(
        server.openCount,
        0,
        reason: 'abort mid-body must close server-side socket',
      );

      await server.dispose();
    },
  );

  test(
    'T019 mid-stream user cancel: adapter guarantees + core-level parity with '
    'IOClient (re-scoped 2026-10-31 — the shared core outcome is CURRENT '
    'behaviour, not correct behaviour; see research.md KI-1)',
    () async {
      // (a) Adapter guarantees in a mid-stream cancel, driven like core drives
      // it: the abortTrigger fires and the body subscription is cancelled
      // right after. Whatever the interleaving:
      //  - oursCancelled is set before token.cancel(), so the surfaced error
      //    (if any) is http.RequestAbortedException — NEVER an
      //    ShikKitDioException or a raw DioException;
      //  - the internal CancelToken cancel closes the loopback connection.
      {
        final server = await _Server.bind(respond: _respondChunkedThenStall);
        final client = ShikKitDioClient(Dio());
        final abort = Completer<void>();
        final request = http.AbortableRequest(
          'POST',
          Uri.parse('http://127.0.0.1:${server.port}/stream'),
          abortTrigger: abort.future,
        );

        final response = await client.send(request);
        final errors = <Object>[];
        final firstChunk = Completer<void>();
        final sub = response.stream.listen(
          (_) {
            if (!firstChunk.isCompleted) firstChunk.complete();
          },
          onError: (Object e) {
            errors.add(e);
          },
        );
        await firstChunk.future.timeout(closeWait);

        abort.complete(); // oursCancelled = true; token.cancel()
        await sub
            .cancel()
            .timeout(closeWait)
            .catchError((Object _) {}); // subscriber cancel, like core
        await Future<void>.delayed(
          const Duration(milliseconds: 300),
        ); // let any follow-up error surface

        expect(
          errors.where((e) => e is! http.RequestAbortedException),
          isEmpty,
          reason: 'only the abort signal may surface; nothing else',
        );
        expect(errors.whereType<ShikKitDioException>(), isEmpty);
        expect(errors.whereType<DioException>(), isEmpty);
        await server.connections.single.closed.future.timeout(closeWait);
        expect(
          server.openCount,
          0,
          reason: 'the internal token cancel closed the connection',
        );

        await server.dispose();
      }

      // (b) Core-level parity: the same mid-body user cancel through
      // AgentConversation yields the IDENTICAL outcome shape on
      // ShikKitDioClient and IOClient. The shared outcome is current core
      // behaviour (KI-1); the correct-behaviour repro lives skipped in
      // test/parity/known_core_cancel_race_test.dart.
      {
        final factories = <String, http.BaseClient Function()>{
          'IOClient': IOClient.new,
          'ShikKitDioClient': () => ShikKitDioClient(Dio()),
        };
        final outcomes = <String, String>{};
        for (final entry in factories.entries) {
          outcomes[entry.key] = await _runMidBodyCancelTurn(entry.value);
        }
        expect(
          outcomes['ShikKitDioClient'],
          outcomes['IOClient'],
          reason:
              'adapter and IOClient must agree at core level '
              '(current behaviour: ${outcomes['IOClient']})',
        );
        expect(
          outcomes['IOClient']!,
          contains('delta'),
          reason: 'the cancel fired mid-body on both clients',
        );
      }
    },
  );

  test(
    'T020 a cancelled body subscription cancels the Dio request and nothing errors',
    () async {
      final server = await _Server.bind(respond: _respondChunkedThenStall);
      final client = ShikKitDioClient(Dio());

      final response = await client.send(
        http.Request(
          'GET',
          Uri.parse('http://127.0.0.1:${server.port}/stream'),
        ),
      );

      final firstChunk = Completer<void>();
      final sub = response.stream.listen((_) {
        if (!firstChunk.isCompleted) firstChunk.complete();
      });

      await firstChunk.future.timeout(closeWait);
      await sub.cancel();

      await server.connections.single.closed.future.timeout(closeWait);
      expect(
        server.openCount,
        0,
        reason: 'subscriber cancel must cancel request and close socket',
      );

      await server.dispose();
    },
  );

  test('T021 a non-abortable BaseRequest works', () async {
    final server = await _Server.bind(
      respond: (conn) {
        _writeHead(
          conn,
          'HTTP/1.1 200 OK\r\n'
          'Content-Type: text/plain\r\n'
          'Content-Length: 7\r\n\r\n',
        );
        conn.socket.add(utf8.encode('success'));
      },
    );

    final client = ShikKitDioClient(Dio());
    final request = http.Request(
      'POST',
      Uri.parse('http://127.0.0.1:${server.port}/plain'),
    )..body = 'plain non-abortable body';

    final response = await client.send(request);
    expect(response.statusCode, 200);
    expect(await response.stream.bytesToString(), 'success');

    await server.dispose();
  });

  test(
    'T022 a Dio receiveTimeout shorter than core\'s timeout surfaces as kind timeout',
    () async {
      // (a) Stalled loopback server + Dio receiveTimeout < provider timeout
      final server = await _Server.bind(); // stalls without answering
      final dioShortTimeout = Dio(
        BaseOptions(receiveTimeout: const Duration(milliseconds: 150)),
      );
      final clientShort = ShikKitDioClient(dioShortTimeout);

      final provider = OpenAiCompatibleProvider(
        ProviderConfig.proxy(
          baseUrl: Uri.parse('http://127.0.0.1:${server.port}/v1'),
          model: 'demo-model',
          tokenProvider: () async => 'test-token',
        ),
        client: clientShort,
        timeout: const Duration(seconds: 10),
        warningSink: (_) {},
      );

      try {
        await provider
            .completeStream(
              const ModelRequest(
                history: [Message(role: MessageRole.user, content: 'Hello')],
                maxTokens: 16,
              ),
            )
            .toList();
        fail('expected provider to throw');
      } on ProviderException catch (error) {
        expect(error.message, startsWith('Provider request failed'));
        expect(error.message, isNot(contains('timed out')));
        expect(error.failure.kind, ProviderFailureKind.unavailable);
        expect(error.cause, isA<ShikKitDioException>());
        final dioEx = error.cause as ShikKitDioException;
        expect(dioEx.kind, ShikKitDioFailureKind.timeout);
      }

      await server.dispose();

      // (b) FR-012/D8 timeout copy semantics without a server:
      // request options copy the caller's dio timeouts verbatim
      RequestOptions? capturedConfigured;
      final dioConfigured =
          Dio(
              BaseOptions(
                connectTimeout: const Duration(milliseconds: 100),
                sendTimeout: const Duration(milliseconds: 200),
                receiveTimeout: const Duration(milliseconds: 300),
              ),
            )
            ..interceptors.add(
              InterceptorsWrapper(
                onRequest: (options, handler) {
                  capturedConfigured = options;
                  handler.resolve(
                    Response(
                      requestOptions: options,
                      statusCode: 200,
                      data: ResponseBody.fromString('ok', 200),
                    ),
                  );
                },
              ),
            );

      final adapterConfigured = ShikKitDioClient(dioConfigured);
      await adapterConfigured.send(
        http.Request('GET', Uri.parse('http://127.0.0.1/test')),
      );
      expect(capturedConfigured, isNotNull);
      expect(
        capturedConfigured!.connectTimeout,
        const Duration(milliseconds: 100),
      );
      expect(
        capturedConfigured!.sendTimeout,
        const Duration(milliseconds: 200),
      );
      expect(
        capturedConfigured!.receiveTimeout,
        const Duration(milliseconds: 300),
      );

      RequestOptions? capturedDefault;
      final dioDefault = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              capturedDefault = options;
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: ResponseBody.fromString('ok', 200),
                ),
              );
            },
          ),
        );

      final adapterDefault = ShikKitDioClient(dioDefault);
      await adapterDefault.send(
        http.Request('GET', Uri.parse('http://127.0.0.1/test')),
      );
      expect(capturedDefault, isNotNull);
      expect(capturedDefault!.connectTimeout, isNull);
      expect(capturedDefault!.sendTimeout, isNull);
      expect(capturedDefault!.receiveTimeout, isNull);
    },
  );

  test(
    'T023 every DioExceptionType maps to the approved ShikKitDioFailureKind',
    () async {
      final mappingTable = <DioExceptionType, ShikKitDioFailureKind>{
        DioExceptionType.cancel: ShikKitDioFailureKind.cancelledByDio,
        DioExceptionType.connectionTimeout: ShikKitDioFailureKind.timeout,
        DioExceptionType.sendTimeout: ShikKitDioFailureKind.timeout,
        DioExceptionType.receiveTimeout: ShikKitDioFailureKind.timeout,
        DioExceptionType.badCertificate: ShikKitDioFailureKind.badCertificate,
        DioExceptionType.connectionError: ShikKitDioFailureKind.connection,
        DioExceptionType.unknown: ShikKitDioFailureKind.unknown,
        DioExceptionType.badResponse: ShikKitDioFailureKind.unknown,
      };

      for (final entry in mappingTable.entries) {
        final dio = Dio()
          ..interceptors.add(
            InterceptorsWrapper(
              onRequest: (options, handler) {
                handler.reject(
                  DioException(
                    requestOptions: options,
                    type: entry.key,
                    error: 'simulated-${entry.key.name}',
                  ),
                );
              },
            ),
          );

        final client = ShikKitDioClient(dio);
        try {
          await client.send(
            http.Request('GET', Uri.parse('http://127.0.0.1/test')),
          );
          fail('expected exception for ${entry.key}');
        } on ShikKitDioException catch (e) {
          expect(
            e.kind,
            entry.value,
            reason: 'mapping for DioExceptionType.${entry.key.name}',
          );
          // The cause is the sanitized summary, never the DioException.
          expect(e.cause, isA<ShikKitDioCause>());
          expect(e.cause, isNot(isA<DioException>()));
          expect(e.cause?.type, entry.key);
          expect(
            e.cause?.underlyingErrorMessage,
            'simulated-${entry.key.name}',
          );
        }
      }
    },
  );

  test(
    'T024 TlsException and HandshakeException, raw or as a cause, map to badCertificate',
    () async {
      // 1. DioException.unknown with TlsException cause
      final dio1 = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              handler.reject(
                DioException(
                  requestOptions: options,
                  type: DioExceptionType.unknown,
                  error: const TlsException('tls handshake failed'),
                ),
              );
            },
          ),
        );
      final client1 = ShikKitDioClient(dio1);
      try {
        await client1.send(
          http.Request('GET', Uri.parse('http://127.0.0.1/test')),
        );
        fail('expected exception');
      } on ShikKitDioException catch (e) {
        expect(e.kind, ShikKitDioFailureKind.badCertificate);
      }

      // 2. DioException.unknown with HandshakeException cause
      final dio2 = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              handler.reject(
                DioException(
                  requestOptions: options,
                  type: DioExceptionType.unknown,
                  error: const HandshakeException('handshake error'),
                ),
              );
            },
          ),
        );
      final client2 = ShikKitDioClient(dio2);
      try {
        await client2.send(
          http.Request('GET', Uri.parse('http://127.0.0.1/test')),
        );
        fail('expected exception');
      } on ShikKitDioException catch (e) {
        expect(e.kind, ShikKitDioFailureKind.badCertificate);
      }

      // 3. Raw TlsException thrown during send
      final dio3 = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              throw const TlsException('raw tls error');
            },
          ),
        );
      final client3 = ShikKitDioClient(dio3);
      try {
        await client3.send(
          http.Request('GET', Uri.parse('http://127.0.0.1/test')),
        );
        fail('expected exception');
      } on ShikKitDioException catch (e) {
        expect(e.kind, ShikKitDioFailureKind.badCertificate);
      }

      // 4. Raw HandshakeException thrown during send
      final dio4 = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              throw const HandshakeException('raw handshake error');
            },
          ),
        );
      final client4 = ShikKitDioClient(dio4);
      try {
        await client4.send(
          http.Request('GET', Uri.parse('http://127.0.0.1/test')),
        );
        fail('expected exception');
      } on ShikKitDioException catch (e) {
        expect(e.kind, ShikKitDioFailureKind.badCertificate);
      }

      // 5. Body stream error carrying raw TlsException
      final streamServer = StreamController<Uint8List>();
      final dio5 = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: ResponseBody(streamServer.stream, 200),
                ),
              );
            },
          ),
        );
      final client5 = ShikKitDioClient(dio5);
      final response5 = await client5.send(
        http.Request('GET', Uri.parse('http://127.0.0.1/test')),
      );
      final errors5 = <Object>[];
      final done5 = Completer<void>();
      response5.stream.listen(
        (_) {},
        onError: (Object e) {
          errors5.add(e);
          if (!done5.isCompleted) done5.complete();
        },
        onDone: () {
          if (!done5.isCompleted) done5.complete();
        },
      );
      streamServer.addError(const TlsException('stream tls error'));
      await done5.future.timeout(closeWait);
      expect(errors5, hasLength(1));
      expect(errors5.single, isA<ShikKitDioException>());
      expect(
        (errors5.single as ShikKitDioException).kind,
        ShikKitDioFailureKind.badCertificate,
      );
    },
  );

  test(
    'T025 a caller interceptor cancelling our token maps to cancelledByDio',
    () async {
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              // Interceptor grabs options.cancelToken and cancels it
              options.cancelToken?.cancel('interceptor cancel');
              handler.next(options);
            },
          ),
        );

      final client = ShikKitDioClient(dio);
      final abortTrigger = Completer<void>(); // NOT completed by caller

      final request = http.AbortableRequest(
        'POST',
        Uri.parse('http://127.0.0.1/test'),
        abortTrigger: abortTrigger.future,
      );

      try {
        await client.send(request);
        fail('expected request to fail');
      } catch (error) {
        expect(
          error,
          isNot(isA<http.RequestAbortedException>()),
          reason:
              'interceptor cancel must NOT be classified as our RequestAbortedException',
        );
        expect(error, isA<ShikKitDioException>());
        final dioEx = error as ShikKitDioException;
        expect(dioEx.kind, ShikKitDioFailureKind.cancelledByDio);
      }
    },
  );

  test('T026 onCancel after the body stream has finished is a no-op', () async {
    final server = await _Server.bind(respond: _respondSseDone);
    final client = ShikKitDioClient(Dio());

    final response = await client.send(
      http.Request('GET', Uri.parse('http://127.0.0.1:${server.port}/done')),
    );

    final done = Completer<void>();
    final sub = response.stream.listen((_) {}, onDone: done.complete);

    await done.future.timeout(closeWait);
    // The body stream has completely finished ([DONE] everyday path).
    // Cancelling subscription now must be a clean no-op.
    await expectLater(sub.cancel(), completes);

    await server.dispose();
  });

  test(
    'T027 a server drop mid-body becomes ShikKitDioException(kind: connection)',
    () async {
      final server = await _Server.bind(
        respond: (conn) {
          final sse = utf8.encode(
            'data: {"choices":[{"delta":{"content":"hi"}}]}\n\n',
          );
          _writeHead(
            conn,
            'HTTP/1.1 200 OK\r\n'
            'Content-Type: text/event-stream\r\n'
            'Transfer-Encoding: chunked\r\n\r\n'
            '${sse.length.toRadixString(16)}\r\n',
          );
          conn.socket.add(sse);
          conn.socket.add(utf8.encode('\r\n'));
          unawaited(
            conn.socket.flush().then((_) {
              if (!conn.wroteBody.isCompleted) conn.wroteBody.complete();
            }),
          );
        },
      );

      final client = ShikKitDioClient(Dio());
      final response = await client.send(
        http.Request(
          'GET',
          Uri.parse('http://127.0.0.1:${server.port}/stream'),
        ),
      );

      final errors = <Object>[];
      final done = Completer<void>();

      response.stream.listen(
        (_) {
          // Once body chunk arrives, drop socket mid-body
          server.connections.single.socket.destroy();
        },
        onError: (Object e) {
          errors.add(e);
          if (!done.isCompleted) done.complete();
        },
        onDone: () {
          if (!done.isCompleted) done.complete();
        },
      );

      await done.future.timeout(closeWait);
      expect(errors, hasLength(1));
      expect(errors.single, isA<ShikKitDioException>());
      final dioEx = errors.single as ShikKitDioException;
      expect(dioEx.kind, ShikKitDioFailureKind.connection);
      expect(errors.single, isNot(isA<HttpException>()));
      expect(errors.single, isNot(isA<SocketException>()));

      await server.dispose();
    },
  );

  test('T028 close() never closes the caller\'s Dio; it stays usable', () async {
    final server = await _Server.bind(
      respond: (conn) {
        _writeHead(
          conn,
          'HTTP/1.1 200 OK\r\n'
          'Content-Type: text/plain\r\n'
          'Content-Length: 4\r\n\r\n',
        );
        conn.socket.add(utf8.encode('pong'));
      },
    );

    final dio = Dio();
    // By API shape: ShikKitDioClient constructor takes only `dio`, and close() takes no arguments.
    // There is no `closeDio` parameter on either constructor or close() (compile-time shape check;
    // passing a named closeDio argument would not compile).
    final adapter = ShikKitDioClient(dio);
    adapter.close();

    // The caller's Dio remains completely open and usable:
    final res = await dio.get<String>('http://127.0.0.1:${server.port}/ping');
    expect(res.statusCode, 200);
    expect(res.data, 'pong');

    await server.dispose();
  });

  test(
    'T029 caller interceptors run; onError never sees 401/429/5xx',
    () async {
      final server = await _Server.bind();

      for (final statusCode in [401, 429, 500]) {
        server.respond = (conn) {
          _writeHead(
            conn,
            'HTTP/1.1 $statusCode Status\r\n'
            'Content-Type: text/plain\r\n'
            'Content-Length: 4\r\n\r\n',
          );
          conn.socket.add(utf8.encode('body'));
        };

        var onRequestCount = 0;
        var onResponseCount = 0;
        var onErrorCount = 0;

        final dio = Dio()
          ..interceptors.add(
            InterceptorsWrapper(
              onRequest: (options, handler) {
                onRequestCount++;
                handler.next(options);
              },
              onResponse: (response, handler) {
                onResponseCount++;
                handler.next(response);
              },
              onError: (error, handler) {
                onErrorCount++;
                handler.next(error);
              },
            ),
          );

        final client = ShikKitDioClient(dio);
        final response = await client.send(
          http.Request(
            'GET',
            Uri.parse('http://127.0.0.1:${server.port}/test'),
          ),
        );

        expect(response.statusCode, statusCode);
        expect(onRequestCount, 1);
        expect(onResponseCount, 1);
        expect(
          onErrorCount,
          0,
          reason: 'onError must never see $statusCode under the adapter',
        );
      }

      await server.dispose();
    },
  );
}

// --- loopback raw-socket helpers duplicated from dio_spike_test.dart ---

const _closeWait = Duration(seconds: 2);

/// Runs the T019(b) scenario once: a user cancel fired mid-SSE-body (first
/// delta received, server stalling) through a full AgentConversation turn.
/// Returns a stable outcome string: whether the delta arrived, the TurnResult
/// (stopReason + failure kind) or its absence, whether the event stream
/// completed, and any unhandled zone error. Deterministic across interleavings
/// by construction: whatever happens is recorded, not judged.
Future<String> _runMidBodyCancelTurn(
  http.BaseClient Function() clientFactory,
) async {
  final server = await _Server.bind(respond: _respondChunkedThenStall);
  Object? unhandled;
  var unhandledCount = 0;
  TurnResult? turnResult;
  var sawDelta = false;
  var streamDone = false;

  await runZonedGuarded(
    () async {
      final provider = OpenAiCompatibleProvider(
        ProviderConfig.proxy(
          baseUrl: Uri.parse('http://127.0.0.1:${server.port}/v1'),
          model: 'demo-model',
          tokenProvider: () async => 'test-token',
        ),
        client: clientFactory(),
        timeout: const Duration(seconds: 10),
        warningSink: (_) {},
      );
      final conversation = AgentConversation(
        provider: provider,
        tools: AgentToolRegistry(),
        isAuthenticated: () async => true,
      );

      final cancellation = TurnCancellation();
      final finished = Completer<void>();
      late final StreamSubscription<AgentEvent> sub;
      sub = conversation
          .sendStream('hello', cancellation: cancellation)
          .listen(
            (event) {
              if (event is TextDelta && !sawDelta) {
                sawDelta = true;
                cancellation.cancel();
              }
              if (event is TurnFinished) {
                turnResult = event.result;
                if (!finished.isCompleted) finished.complete();
              }
            },
            onDone: () {
              streamDone = true;
              if (!finished.isCompleted) finished.complete();
            },
            onError: (Object e, StackTrace _) {
              if (!finished.isCompleted) finished.complete();
            },
          );
      await finished.future.timeout(_closeWait, onTimeout: () {});
      await sub.cancel().timeout(_closeWait, onTimeout: () {});
    },
    (Object e, StackTrace _) {
      unhandledCount++;
      unhandled = e;
    },
  );

  await server.dispose();
  final result = turnResult;
  return [
    sawDelta ? 'delta' : 'no-delta',
    result == null
        ? 'no-turn'
        : 'turn:${result.stopReason.name}/'
              'failure:${result.failure?.kind.name}',
    streamDone ? 'done' : 'no-done',
    unhandledCount == 0 ? 'no-unhandled' : 'unhandled:${unhandled.runtimeType}',
  ].join('|');
}

Future<void> _waitForConnection(_Server server, {int count = 1}) async {
  final sw = Stopwatch()..start();
  while (server.connections.length < count) {
    if (sw.elapsed > const Duration(seconds: 2)) {
      fail('only ${server.connections.length} of $count connections arrived');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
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
