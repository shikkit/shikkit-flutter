@TestOn('vm')
/// Regression guard for KI-1 (research.md §Known issues): core's `_readModel`
/// used to lose a mid-body user cancel to a subscription-cancel race.
///
/// A user cancel mid-SSE-body raced core's `_readModel` subscription cancel
/// against the abort-triggered stream error. The error could be thrown from
/// `OpenAiCompatibleProvider.completeStream` into an already-cancelled
/// subscription: the caller saw an unhandled ProviderException and the turn
/// never finished. IOClient reproduced it identically — it was a core defect,
/// not an adapter one. Core 1.10.1 ends a cancelled run at once, and these
/// tests are the proof: the turn finishes cancelled with no failure, the
/// stream closes, and the socket is closed, on both clients.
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
  final clients = <String, http.BaseClient Function()>{
    'IOClient': IOClient.new,
    'ShikKitDioClient': () => ShikKitDioClient(Dio()),
  };
  for (final entry in clients.entries) {
    test(
      '${entry.key}: a user cancel mid-body ends the turn cancelled',
      () async {
        final server = await _Server.bind(respond: _respondChunkThenStall);
        addTearDown(server.dispose);

        final provider = OpenAiCompatibleProvider(
          ProviderConfig.proxy(
            baseUrl: Uri.parse('http://127.0.0.1:${server.port}/v1'),
            model: 'demo-model',
            tokenProvider: () async => 'test-token',
          ),
          client: entry.value(),
          timeout: const Duration(seconds: 10),
          warningSink: (_) {},
        );
        final conversation = AgentConversation(
          provider: provider,
          tools: AgentToolRegistry(),
          isAuthenticated: () async => true,
        );

        final cancellation = TurnCancellation();
        TurnResult? turnResult;
        await for (final event in conversation.sendStream(
          'hello',
          cancellation: cancellation,
        )) {
          if (event is TextDelta) {
            cancellation.cancel();
          }
          if (event is TurnFinished) {
            turnResult = event.result;
          }
        }

        final result = turnResult;
        if (result == null) fail('the turn must finish');
        expect(result.stopReason, TurnStopReason.cancelled);
        expect(result.failure, isNull);
        await server.connections.single.closed.future.timeout(
          const Duration(seconds: 2),
        );
      },
    );
  }
}

void _respondChunkThenStall(_Conn conn) {
  const sse = 'data: {"choices":[{"delta":{"content":"hello"}}]}\n\n';
  conn.socket.add(
    utf8.encode(
      'HTTP/1.1 200 OK\r\n'
      'Content-Type: text/event-stream\r\n'
      'Transfer-Encoding: chunked\r\n\r\n'
      '${sse.length.toRadixString(16)}\r\n$sse\r\n',
    ),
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
      onDone: () => _close(),
      onError: (Object _) => _close(),
    );
  }

  final Socket socket;
  final void Function(_Conn conn)? respond;
  final Completer<void> closed = Completer<void>();

  final BytesBuilder _head = BytesBuilder();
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
      for (final line in lines.skip(1)) {
        final colon = line.indexOf(':');
        if (colon > 0 &&
            line.substring(0, colon).trim().toLowerCase() == 'content-length') {
          _contentLength = int.tryParse(line.substring(colon + 1).trim()) ?? 0;
        }
      }
      _haveHead = true;
      view = Uint8List.fromList(utf8.encode(raw.substring(end + 4)));
    }
    if (_answered) return;
    if (view.length >= _contentLength) {
      _answered = true;
      respond?.call(this);
    }
  }

  void _close() {
    if (!closed.isCompleted) closed.complete();
  }
}
