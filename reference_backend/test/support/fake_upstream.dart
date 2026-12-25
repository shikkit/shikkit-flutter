import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

/// One request the fake upstream accepted.
class RecordedUpstreamRequest {
  /// Captures the request line, headers, and body.
  const RecordedUpstreamRequest({
    required this.method,
    required this.path,
    required this.url,
    required this.headers,
    required this.body,
  });

  /// HTTP method.
  final String method;

  /// Path and query string, without the origin.
  final String path;

  /// Absolute request URL.
  final Uri url;

  /// Headers as Shelf received them (names are lower-case).
  final Map<String, String> headers;

  /// UTF-8 request body.
  final String body;
}

/// One SSE `data:` payload, optionally delayed before it is written.
class UpstreamFrame {
  /// [data] is JSON-encoded unless it is already a [String].
  const UpstreamFrame(this.data, {this.delayBefore = Duration.zero});

  /// Event payload. A [String] is written as-is; anything else is JSON.
  final Object? data;

  /// Pause before this frame. Used to open an idle gap mid-stream.
  final Duration delayBefore;
}

/// Stream bytes written exactly as given: no `data:` prefix and no added
/// blank line. Use it for comments, named events, several events in one
/// chunk, or bytes that are not UTF-8.
final class RawEvent {
  /// The UTF-8 bytes of [text].
  RawEvent(String text) : _bytes = utf8.encode(text);

  /// [bytes] as they are.
  const RawEvent.bytes(List<int> bytes) : _bytes = bytes;

  final List<int> _bytes;

  /// The bytes written to the stream.
  List<int> get bytes => _bytes;
}

/// Scripted reply for one upstream request.
sealed class UpstreamBehavior {
  const UpstreamBehavior();

  /// JSON chat completion with the given [usage] token counts.
  const factory UpstreamBehavior.json({
    String? text,
    List<Object?>? toolCalls,
    required int promptTokens,
    required int completionTokens,
  }) = JsonUpstream;

  /// SSE stream of [frames], then a usage chunk when token counts are set,
  /// then `data: [DONE]` when [done] is true.
  ///
  /// Omit the token counts to end without a usage chunk. Set a frame's
  /// [UpstreamFrame.delayBefore] to open a gap for an idle timeout.
  factory UpstreamBehavior.sse({
    required List<UpstreamFrame> frames,
    int? promptTokens,
    int? completionTokens,
    bool done = true,
  }) {
    return SseUpstream(
      frames: frames,
      promptTokens: promptTokens,
      completionTokens: completionTokens,
      done: done,
    );
  }

  /// Writes the first [after] frames (all of them when [after] is null),
  /// then closes the socket without `data: [DONE]`.
  const factory UpstreamBehavior.dropAfter({
    required List<UpstreamFrame> frames,
    int? after,
  }) = DropUpstream;

  /// Fixed HTTP error. [status] is typically 500 or 429.
  ///
  /// [body] defaults to a JSON error that names the upstream, so a relay
  /// test can assert that text never reaches the caller.
  factory UpstreamBehavior.error(
    int status, {
    String body =
        '{"error":{"message":"upstream failure","type":"upstream_error"}}',
  }) {
    return ErrorUpstream(status, body: body);
  }

  /// Accepts the request and never writes a response.
  ///
  /// [duration] is how long the handler waits before continuing to hold
  /// the socket. The response is still never written.
  factory UpstreamBehavior.stall([
    Duration duration = const Duration(hours: 1),
  ]) {
    return StallUpstream(duration);
  }
}

/// In-process Shelf upstream on an ephemeral port.
///
/// [script] is consumed one behavior per request. After it is exhausted,
/// [every] is used for every later request. With neither, the server
/// answers 500.
///
/// ```dart
/// final upstream = await FakeUpstream.start(
///   every: UpstreamBehavior.json(promptTokens: 3, completionTokens: 1, text: 'ok'),
/// );
/// // sequence, then fall back:
/// upstream.setScript(
///   [UpstreamBehavior.error(500), UpstreamBehavior.error(429)],
///   every: UpstreamBehavior.json(promptTokens: 1, completionTokens: 1),
/// );
/// await upstream.close();
/// ```
class FakeUpstream {
  FakeUpstream._(this._server, {List<UpstreamBehavior>? script, this.every})
    : _script = [...?script];

  HttpServer? _server;
  final List<UpstreamBehavior> _script;
  int _cursor = 0;

  /// Behavior used once [script] is exhausted. Null refuses further calls.
  UpstreamBehavior? every;

  /// Requests in arrival order.
  final List<RecordedUpstreamRequest> requests = [];

  /// Client disconnects observed before the scripted behavior finished.
  ///
  /// Incremented when a stall's socket closes before [StallUpstream.duration]
  /// elapses, when an SSE response is cancelled before the writer marks
  /// the script complete, and when a held response is closed by its client.
  /// A finished script does not increment it.
  int clientCloses = 0;

  /// Origin with no trailing slash, for example `http://127.0.0.1:54321`.
  String get baseUrl {
    final server = _server;
    if (server == null) {
      throw StateError('FakeUpstream is not listening.');
    }
    return 'http://${server.address.host}:${server.port}';
  }

  /// Starts listening on `127.0.0.1` and an ephemeral port.
  static Future<FakeUpstream> start({
    List<UpstreamBehavior> script = const [],
    UpstreamBehavior? every,
  }) async {
    final upstream = FakeUpstream._(null, script: script, every: every);
    upstream._server = await shelf_io.serve(
      upstream._handle,
      InternetAddress.loopbackIPv4,
      0,
    );
    return upstream;
  }

  /// Replaces the queue and the fallback. The queue cursor restarts at zero.
  void setScript(List<UpstreamBehavior> script, {UpstreamBehavior? every}) {
    _script
      ..clear()
      ..addAll(script);
    _cursor = 0;
    this.every = every;
  }

  /// Appends [behavior] to the queue. It is served before [every].
  void enqueue(UpstreamBehavior behavior) {
    _script.add(behavior);
  }

  /// Stops listening. Safe to call more than once.
  Future<void> close() async {
    final server = _server;
    _server = null;
    await server?.close(force: true);
  }

  Future<Response> _handle(Request request) async {
    final behavior = _take();
    final body = await request.readAsString();
    final url = request.requestedUri;
    final path = url.hasQuery ? '${url.path}?${url.query}' : url.path;
    requests.add(
      RecordedUpstreamRequest(
        method: request.method,
        path: path,
        url: url,
        headers: Map<String, String>.from(request.headers),
        body: body,
      ),
    );
    if (behavior == null) {
      return Response(
        500,
        body: 'FakeUpstream has no scripted behavior.',
        headers: const {'content-type': 'text/plain'},
      );
    }
    switch (behavior) {
      case JsonUpstream():
        return _json(behavior);
      case SseUpstream():
        return _sse(behavior);
      case ErrorUpstream():
        return _error(behavior);
      case DropUpstream():
        _drop(request, behavior);
      case HoldUpstream():
        _holdOpen(request, behavior);
      case StallUpstream():
        _stall(request, behavior);
    }
  }

  UpstreamBehavior? _take() {
    if (_cursor < _script.length) {
      return _script[_cursor++];
    }
    return every;
  }

  Response _json(JsonUpstream behavior) {
    final message = <String, Object?>{'content': behavior.text};
    final calls = behavior.toolCalls;
    if (calls != null) message['tool_calls'] = calls;
    final finishReason = calls != null && calls.isNotEmpty
        ? 'tool_calls'
        : 'stop';
    return Response.ok(
      jsonEncode({
        'id': 'chatcmpl-fake',
        'object': 'chat.completion',
        'choices': [
          {'index': 0, 'finish_reason': finishReason, 'message': message},
        ],
        'usage': {
          'prompt_tokens': behavior.promptTokens,
          'completion_tokens': behavior.completionTokens,
        },
      }),
      headers: const {'content-type': 'application/json'},
    );
  }

  Response _sse(SseUpstream behavior) {
    _requireUsagePair(behavior.promptTokens, behavior.completionTokens);
    final controller = StreamController<List<int>>();
    var finished = false;
    controller.onCancel = () {
      if (!finished) clientCloses++;
    };
    unawaited(
      _writeSse(controller, behavior, () {
        finished = true;
      }),
    );
    return Response.ok(
      controller.stream,
      headers: const {
        'content-type': 'text/event-stream',
        'cache-control': 'no-cache',
      },
      context: const {'shelf.io.buffer_output': false},
    );
  }

  Future<void> _writeSse(
    StreamController<List<int>> controller,
    SseUpstream behavior,
    void Function() markFinished,
  ) async {
    try {
      for (final frame in behavior.frames) {
        await _wait(frame.delayBefore);
        _add(controller, _event(frame));
      }
      final prompt = behavior.promptTokens;
      final completion = behavior.completionTokens;
      if (prompt != null && completion != null) {
        _add(
          controller,
          _event(
            UpstreamFrame({
              'id': 'chatcmpl-fake',
              'object': 'chat.completion.chunk',
              'choices': <Object?>[],
              'usage': {
                'prompt_tokens': prompt,
                'completion_tokens': completion,
              },
            }),
          ),
        );
      }
      if (behavior.done) {
        _add(controller, utf8.encode('data: [DONE]\n\n'));
      }
      markFinished();
      if (!controller.isClosed) await controller.close();
    } catch (_) {
      if (!controller.isClosed) await controller.close();
    }
  }

  Never _drop(Request request, DropUpstream behavior) {
    final limit = behavior.after ?? behavior.frames.length;
    final frames = behavior.frames.take(limit).toList();
    request.hijack((channel) {
      unawaited(_writeDrop(channel.sink, frames));
    });
  }

  Future<void> _writeDrop(
    StreamSink<List<int>> sink,
    List<UpstreamFrame> frames,
  ) async {
    try {
      sink.add(utf8.encode(_head));
      for (final frame in frames) {
        await _wait(frame.delayBefore);
        final payload = _event(frame);
        sink.add(utf8.encode('${payload.length.toRadixString(16)}\r\n'));
        sink.add(payload);
        sink.add(utf8.encode('\r\n'));
      }
      if (sink is IOSink) await sink.flush();
    } finally {
      if (sink is Socket) {
        sink.destroy();
      } else {
        await sink.close();
      }
    }
  }

  Never _holdOpen(Request request, HoldUpstream behavior) {
    request.hijack((channel) {
      unawaited(_writeHold(channel.sink, channel.stream, behavior.frames));
    });
  }

  /// Writes the stream headers and one chunk per frame, then leaves the
  /// response open: no final chunk. [incoming] ending means the client
  /// closed the socket.
  Future<void> _writeHold(
    StreamSink<List<int>> sink,
    Stream<List<int>> incoming,
    List<UpstreamFrame> frames,
  ) async {
    var closed = false;
    void clientClosed() {
      if (closed) return;
      closed = true;
      clientCloses++;
      final socket = sink;
      if (socket is Socket) socket.destroy();
    }

    incoming.listen(
      (_) {},
      onError: (Object _) => clientClosed(),
      onDone: clientClosed,
      cancelOnError: true,
    );
    try {
      sink.add(utf8.encode(_head));
      for (final frame in frames) {
        await _wait(frame.delayBefore);
        final payload = _event(frame);
        sink.add(utf8.encode('${payload.length.toRadixString(16)}\r\n'));
        sink.add(payload);
        sink.add(utf8.encode('\r\n'));
      }
      if (sink is IOSink) await sink.flush();
    } catch (_) {
      // The client closed the socket while a frame was still being written.
    }
  }

  Never _stall(Request request, StallUpstream behavior) {
    request.hijack((channel) {
      unawaited(_hold(channel.stream, behavior.duration));
    });
  }

  Future<void> _hold(Stream<List<int>> incoming, Duration duration) async {
    final closed = Completer<void>();
    incoming.listen(
      (_) {},
      onError: (_) {
        if (!closed.isCompleted) closed.complete();
      },
      onDone: () {
        if (!closed.isCompleted) closed.complete();
      },
      cancelOnError: true,
    );
    final timerFired = Completer<void>();
    unawaited(
      Future<void>.delayed(duration).then((_) {
        if (!timerFired.isCompleted) timerFired.complete();
      }),
    );
    await Future.any<void>([timerFired.future, closed.future]);
    if (closed.isCompleted && !timerFired.isCompleted) clientCloses++;
    if (!closed.isCompleted) await closed.future;
  }

  Response _error(ErrorUpstream behavior) {
    return Response(
      behavior.status,
      body: behavior.body,
      headers: const {'content-type': 'application/json'},
    );
  }
}

void _requireUsagePair(int? promptTokens, int? completionTokens) {
  final one = promptTokens == null;
  final other = completionTokens == null;
  if (one != other) {
    throw ArgumentError(
      'SSE usage needs both promptTokens and completionTokens.',
    );
  }
}

/// The headers of a raw chunked event stream, as [DropUpstream] and
/// [HoldUpstream] write them.
const _head =
    'HTTP/1.1 200 OK\r\n'
    'content-type: text/event-stream\r\n'
    'cache-control: no-cache\r\n'
    'transfer-encoding: chunked\r\n'
    '\r\n';

/// The bytes of one frame on the wire.
List<int> _event(UpstreamFrame frame) {
  final data = frame.data;
  if (data is RawEvent) return data.bytes;
  final payload = data is String ? data : jsonEncode(data);
  return utf8.encode('data: $payload\n\n');
}

void _add(StreamController<List<int>> controller, List<int> bytes) {
  if (!controller.isClosed) controller.add(bytes);
}

Future<void> _wait(Duration duration) {
  if (duration <= Duration.zero) return Future<void>.value();
  return Future<void>.delayed(duration);
}

final class JsonUpstream extends UpstreamBehavior {
  const JsonUpstream({
    this.text,
    this.toolCalls,
    required this.promptTokens,
    required this.completionTokens,
  });

  final String? text;
  final List<Object?>? toolCalls;
  final int promptTokens;
  final int completionTokens;
}

final class SseUpstream extends UpstreamBehavior {
  const SseUpstream({
    required this.frames,
    this.promptTokens,
    this.completionTokens,
    this.done = true,
  });

  final List<UpstreamFrame> frames;
  final int? promptTokens;
  final int? completionTokens;
  final bool done;
}

final class DropUpstream extends UpstreamBehavior {
  const DropUpstream({required this.frames, this.after});

  final List<UpstreamFrame> frames;

  /// How many frames to write before the socket is closed.
  ///
  /// Null writes every frame in [frames].
  final int? after;
}

final class HoldUpstream extends UpstreamBehavior {
  const HoldUpstream({required this.frames});

  final List<UpstreamFrame> frames;
}

final class ErrorUpstream extends UpstreamBehavior {
  const ErrorUpstream(
    this.status, {
    this.body =
        '{"error":{"message":"upstream failure","type":"upstream_error"}}',
  });

  final int status;
  final String body;
}

final class StallUpstream extends UpstreamBehavior {
  const StallUpstream([this.duration = const Duration(hours: 1)]);

  final Duration duration;
}
