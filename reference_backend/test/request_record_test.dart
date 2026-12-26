// CR-0039: the one record each request leaves on the logger. The shape of a
// line is fixed by the feature's request-record contract; these tests drive
// the relay against the fake provider and check the one line each request
// leaves, found through the `x-shikkit-request-id` of its response.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shikkit_reference_backend/reference_backend.dart'
    hide StaticTokenVerifier;
import 'package:shikkit_reference_backend/src/handler.dart';
import 'package:shikkit_reference_backend/src/limits/memory_usage_store.dart';
import 'package:shikkit_reference_backend/src/upstream/upstream_client.dart';
import 'package:shikkit_reference_backend/src/wire/request_record.dart';
import 'package:shikkit_reference_backend/src/wire/errors.dart' as errors;
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shikkit_core/shikkit_core.dart';
// The kit package does not export these two: the relay's reserved name is
// compared with the kit's own, and the kit's own summary request is sent.
// ignore: implementation_imports
import 'package:shikkit_core/src/loop/history_entry.dart';
// ignore: implementation_imports
import 'package:shikkit_core/src/loop/history_summary.dart';
import 'package:test/test.dart';

import 'support/fake_upstream.dart';
import 'support/relay_session.dart';
import 'support/request_end.dart';

/// Keys of every request line, whatever happened.
const alwaysKeys = {
  'requestId',
  'time',
  'userId',
  'status',
  'outcome',
  'promptTokens',
  'completionTokens',
  'estimated',
  'latencyMs',
};

/// A completed text message: not streamed or streamed, no cache count, a
/// valid conversation id.
const completedTextKeys = {
  ...alwaysKeys,
  'request',
  'model',
  'ending',
  'firstMs',
  'conversationId',
};

/// Stopped after the first text, streamed, no finish reason yet.
const stoppedAfterFirstTextKeys = {
  ...alwaysKeys,
  'request',
  'model',
  'firstMs',
};

/// Refused before the body was read.
const refusedBeforeBodyKeys = {...alwaysKeys, 'reason'};

/// A parsed chat request that reached the provider and then failed: no
/// reply text reached the relay.
const failedAtProviderKeys = {...alwaysKeys, 'request', 'model', 'reason'};

/// A parsed chat request refused by a rule after parsing, or by a store that
/// would not admit it: the provider was not called.
const refusedAfterParsingKeys = {...alwaysKeys, 'request', 'reason'};

/// The same, and the first reply text or call arrived before it broke.
const failedAfterFirstKeys = {...failedAtProviderKeys, 'firstMs'};

/// A completed chat message with no conversation id sent.
const completedNoConversationKeys = {
  ...alwaysKeys,
  'request',
  'model',
  'ending',
  'firstMs',
};

/// Another path (`request: other`), status below 400.
const otherPathKeys = {...alwaysKeys, 'request'};

/// Another path, refused with an error code.
const otherPathRefusedKeys = {...alwaysKeys, 'request', 'reason'};

/// Keys that come and go with the request: `cachedTokens`, `actions`, `grace`
/// and `conversationId`.
const conditionalKeys = {'cachedTokens', 'actions', 'grace', 'conversationId'};

/// A copy of [keys] without [key].
Set<String> without(Set<String> keys, String key) => {...keys}..remove(key);

const chatPath = '/chat/completions';
const eventsPath = '/events';
const allowancesPath = '/allowances';

const goodToken = 'good';

/// A chat body whose last message is [content] from the user.
String chatBody({String content = 'hello', bool stream = false}) {
  return jsonEncode({
    'model': 'client-model',
    'messages': [
      {'role': 'user', 'content': content},
    ],
    if (stream) 'stream': true,
  });
}

/// One text frame of the provider, optionally [delayed] before it is sent.
UpstreamFrame textFrame(String text, {Duration? delayBefore}) {
  return UpstreamFrame({
    'choices': [
      {
        'delta': {'content': text},
      },
    ],
  }, delayBefore: delayBefore ?? Duration.zero);
}

/// A frame that sets [finishReason] and carries nothing else.
UpstreamFrame finishFrame(String finishReason) {
  return UpstreamFrame({
    'choices': [
      {'delta': {}, 'finish_reason': finishReason},
    ],
  });
}

/// The provider's usage chunk.
UpstreamFrame usageFrame(int promptTokens, int completionTokens) {
  return UpstreamFrame({
    'id': 'chatcmpl-fake',
    'object': 'chat.completion.chunk',
    'choices': <Object?>[],
    'usage': {
      'prompt_tokens': promptTokens,
      'completion_tokens': completionTokens,
    },
  });
}

/// The provider's end marker.
UpstreamFrame get doneFrame => UpstreamFrame('[DONE]');

/// A finished streamed reply: [text], the finish reason `stop`, the usage
/// chunk and the end marker. [firstFrame] replaces the text frame, and
/// [tail] is inserted before the usage chunk.
List<UpstreamFrame> finishedStream({
  String text = 'hi',
  int promptTokens = 3,
  int completionTokens = 2,
  UpstreamFrame? firstFrame,
  List<UpstreamFrame> tail = const [],
}) {
  return [
    firstFrame ?? textFrame(text),
    ...tail,
    finishFrame('stop'),
    usageFrame(promptTokens, completionTokens),
    doneFrame,
  ];
}

/// A non-streamed completion body of any shape: [finishReason], [message]
/// and [usage] are the provider's, with whatever types it sends.
String completionBody({
  Object? finishReason,
  Map<String, Object?> message = const {'content': 'ok'},
  Map<String, Object?> usage = const {
    'prompt_tokens': 5,
    'completion_tokens': 3,
  },
}) {
  return jsonEncode({
    'id': 'chatcmpl-fake',
    'object': 'chat.completion',
    'choices': [
      {'index': 0, 'finish_reason': ?finishReason, 'message': message},
    ],
    'usage': usage,
  });
}

/// One call the assistant asks for: a piece of a stream delta, or an entry
/// of a non-streamed message's `tool_calls`. [index] is the stream's index
/// of the call; a non-streamed call has none.
Map<String, Object?> callPiece(
  String? id, {
  String? name,
  int? index,
  String arguments = '',
}) {
  return {
    'type': 'function',
    'index': ?index,
    'id': ?id,
    'function': {'name': name, 'arguments': arguments},
  };
}

/// One stream frame whose delta carries the tool-call piece [piece].
UpstreamFrame callFrame(Map<String, Object?> piece) {
  return UpstreamFrame({
    'choices': [
      {
        'index': 0,
        'delta': {
          'tool_calls': [piece],
        },
      },
    ],
  });
}

/// The result of the call [toolCallId], for a request's history.
Map<String, Object?> toolResult(String toolCallId) => {
  'role': 'tool',
  'tool_call_id': toolCallId,
  'content': 'SECRET_RESULT',
};

/// A chat body whose messages are [messages] and whose `tools` offer
/// [toolNames].
String askingBody({
  required List<Object?> messages,
  List<String> toolNames = const [],
  bool stream = false,
}) {
  return jsonEncode({
    'model': 'client-model',
    'messages': messages,
    if (toolNames.isNotEmpty)
      'tools': [
        for (final name in toolNames)
          {
            'type': 'function',
            'function': {
              'name': name,
              'parameters': {'type': 'object'},
            },
          },
      ],
    if (stream) 'stream': true,
  });
}

/// A reply with the text [text], then the calls [calls], ended by
/// [finishReason] and the end marker. Streamed or not.
UpstreamBehavior askingReply({
  required bool streamed,
  List<Map<String, Object?>> calls = const [],
  Object? finishReason,
  String? text = 'hi',
}) {
  if (!streamed) {
    return UpstreamBehavior.error(
      200,
      body: completionBody(
        finishReason: finishReason,
        message: {'content': text, 'tool_calls': calls},
      ),
    );
  }
  // The provider's usage chunk and end marker close the stream.
  return UpstreamBehavior.sse(
    frames: [
      if (text != null) textFrame(text),
      for (final call in calls) callFrame(call),
      // A finish reason that is not a word is sent as it is.
      if (finishReason is String) finishFrame(finishReason),
    ],
    promptTokens: 3,
    completionTokens: 2,
  );
}

/// The actions a chat request of these tests offers.
const offered = ['add_item', 'remove_item'];

/// POSTs a chat request to the chat path: [messages] (by default one user
/// message), the actions [offered], a valid conversation id. Returns the
/// answer with its request line.
Future<(http.Response, Map<String, Object?>)> chat(
  RecordRig rig, {
  bool streamed = false,
  List<Object?>? messages,
}) async {
  final response = await rig.post(
    chatPath,
    body: askingBody(
      messages:
          messages ??
          const [
            {'role': 'user', 'content': 'hi'},
          ],
      toolNames: offered,
      stream: streamed,
    ),
    headers: const {'x-shikkit-conversation-id': 'c1'},
    token: goodToken,
  );
  return (response, await rig.recordOf(response));
}

/// Asserts that [record] is the line of a completed chat message from the
/// user, with exactly the keys [keys]: status 200, `request` `message`, the
/// configured `model` and the provider's own counts.
void expectCompleted(Map<String, Object?> record, Set<String> keys) {
  expect(record['status'], 200, reason: '$record');
  expect(record, endedAs('completed'));
  expectKeys(record, keys);
  expect(record['request'], 'message');
  expect(record['model'], 'server-model');
  expect(record['estimated'], isFalse);
}

/// The bytes the fake provider writes for [frames] when the script adds no
/// usage chunk: what the relay must forward unchanged.
String wireOf(List<UpstreamFrame> frames) {
  return frames.map((frame) => 'data: ${jsonEncode(frame.data)}\n\n').join();
}

/// Asserts that [record] has exactly the keys [expected], no more and no
/// fewer.
void expectKeys(Map<String, Object?> record, Set<String> expected) {
  expect(
    record.keys.toSet(),
    expected,
    reason: 'keys of the request line $record',
  );
}

/// A streamed chat reply the test reads frame by frame.
final class OpenReply {
  OpenReply._(this.status, this.headers, this._stream);

  final int status;
  final Map<String, String> headers;
  final Stream<List<int>> _stream;

  String get requestId => headers['x-shikkit-request-id']!;

  /// Decodes the reply as UTF-8 text, split on [pattern] as it arrives.
  ///
  /// [until] sees each part and says when to stop reading. The subscription
  /// is cancelled when it does, which closes the connection to the relay.
  Future<String> readUntil({
    required bool Function(String text) until,
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final text = StringBuffer();
    final completer = Completer<void>();
    late final StreamSubscription<List<int>> subscription;
    subscription = _stream.listen(
      (chunk) {
        text.write(utf8.decode(chunk));
        if (!completer.isCompleted && until(text.toString())) {
          completer.complete();
        }
      },
      onError: (Object error, StackTrace stack) {
        if (!completer.isCompleted) completer.completeError(error, stack);
      },
      onDone: () {
        if (!completer.isCompleted) completer.complete();
      },
    );
    try {
      await completer.future.timeout(timeout);
    } on TimeoutException {
      fail('timed out waiting for the reply; read so far: "$text"');
    } finally {
      await subscription.cancel();
    }
    return text.toString();
  }

  /// Closes the connection to the relay without reading any further.
  Future<void> closeNow() async {
    await _stream.listen(null).cancel();
  }
}

/// What the relay wrote back on a raw socket, read until it closed.
final class RawAnswer {
  RawAnswer._(this.status, this.requestId, this.body);

  /// The status line's code.
  final int status;

  /// The `x-shikkit-request-id` of the answer, when it carries one.
  final String? requestId;

  /// The body after the head, as UTF-8.
  final String body;

  /// Reads [bytes] as one HTTP/1.1 answer.
  factory RawAnswer.parse(List<int> bytes) {
    final text = utf8.decode(bytes, allowMalformed: true);
    final headEnd = text.indexOf('\r\n\r\n');
    expect(headEnd, greaterThan(0), reason: 'no answer head in: $text');
    final lines = text.substring(0, headEnd).split('\r\n');
    final status = int.parse(lines.first.split(' ')[1]);
    final headers = <String, String>{
      for (final line in lines.skip(1))
        line.substring(0, line.indexOf(':')).trim().toLowerCase(): line
            .substring(line.indexOf(':') + 1)
            .trim(),
    };
    return RawAnswer._(
      status,
      headers['x-shikkit-request-id'],
      text.substring(headEnd + 4),
    );
  }
}

/// One relay under test, built on [createHandler] so a clock and an upstream
/// client can be injected.
final class RecordRig {
  RecordRig._({
    required this.upstream,
    required this.server,
    required this.logs,
    required this.spy,
    required this.killSwitch,
    required http.Client client,
    required UpstreamClient upstreamClient,
  }) : _client = client,
       _upstreamClient = upstreamClient;

  /// Starts the relay and closes it when the test ends.
  ///
  /// [script] is the fake provider's script; its fallback is one completed
  /// non-streamed reply. [clock] replaces the system clock of the handler.
  /// [upstreamClient] replaces the client built from the config.
  /// [verifier] replaces the static verifier, which accepts `good`.
  /// [store] replaces the in-memory usage store (still wrapped in the spy).
  /// [allowlist] replaces the one that admits every user.
  /// [httpClient] replaces the socket the relay's upstream client uses, for
  /// answers the fake provider cannot write.
  /// [onLine] sees every line before it is kept in [RecordRig.logs]; a throw
  /// from it is the relay's logger failing.
  /// [env] adds to or overrides the relay's environment.
  static Future<RecordRig> open({
    List<UpstreamBehavior> script = const [],
    DateTime Function()? clock,
    UpstreamClient? upstreamClient,
    TokenVerifier? verifier,
    UsageStore? store,
    Allowlist? allowlist,
    http.Client? httpClient,
    void Function(String line)? onLine,
    bool killActive = false,
    int limitTokens = 100000,
    int maxConcurrent = 2,
    int maxRequestBytes = 262144,
    Map<String, String> env = const {},
  }) async {
    final upstream = await FakeUpstream.start(
      script: script.isEmpty
          ? const [
              JsonUpstream(text: 'ok', promptTokens: 5, completionTokens: 3),
            ]
          : script,
    );
    final logs = <String>[];
    final spy = SpyUsageStore(store ?? MemoryUsageStore());
    final killSwitch = KillSwitchProbe(active: killActive);
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = probe.port;
    await probe.close();
    final config = BackendConfig.fromEnvironment({
      'PROVIDER_API_KEY': _providerKey,
      'UPSTREAM_BASE_URL': upstream.baseUrl,
      'MODEL': 'server-model',
      'AUTH_MODE': 'static',
      'ENVIRONMENT': 'development',
      'LIMIT_TOKENS': '$limitTokens',
      'MAX_CONCURRENT_PER_USER': '$maxConcurrent',
      'MAX_REQUEST_BYTES': '$maxRequestBytes',
      'MAX_OUTPUT_TOKENS': '64',
      'UPSTREAM_TIMEOUT_SECONDS': '3',
      'STREAM_IDLE_TIMEOUT_SECONDS': '3',
      'PORT': '$port',
      ...env,
    });
    final client =
        upstreamClient ??
        UpstreamClient(
          apiKey: config.providerApiKey,
          baseUrl: config.upstreamBaseUrl,
          timeout: config.upstreamTimeout,
          idleTimeout: config.idleTimeout,
          httpClient: httpClient,
        );
    final server = await shelf_io.serve(
      createHandler(
        config: config,
        verifier: verifier ?? const StaticTokenVerifier(),
        store: spy,
        killSwitch: killSwitch,
        allowlist: allowlist ?? const AdmitAll(),
        upstream: client,
        logger: (line) {
          onLine?.call(line);
          logs.add(line);
        },
        clock: clock,
      ),
      InternetAddress.loopbackIPv4,
      port,
    );
    final rig = RecordRig._(
      upstream: upstream,
      server: server,
      logs: logs,
      spy: spy,
      killSwitch: killSwitch,
      client: http.Client(),
      upstreamClient: client,
    );
    addTearDown(rig.close);
    return rig;
  }

  /// The fake provider the relay forwards to.
  final FakeUpstream upstream;

  /// The relay's listening socket.
  final HttpServer server;

  /// Every line the relay's logger wrote, oldest first.
  final List<String> logs;

  /// Counts the usage store's `admit`, `record` and `release` calls.
  final SpyUsageStore spy;

  /// The kill switch probe.
  final KillSwitchProbe killSwitch;

  final http.Client _client;
  final UpstreamClient _upstreamClient;

  Uri get _baseUrl => Uri(scheme: 'http', host: '127.0.0.1', port: server.port);

  /// Where the relay listens, for a client other than [RecordRig] itself.
  Uri get baseUrl => _baseUrl;

  /// Request lines only: activity lines carry `record: activity` and are
  /// not request records.
  List<Map<String, Object?>> get records => [
    for (final line in logs)
      if (_decode(line)['record'] != 'activity') _decode(line),
  ];

  /// `POST [path]` and waits for the whole answer. [body] is text or bytes.
  Future<http.Response> post(
    String path, {
    Object? body,
    Map<String, String> headers = const {},
    String? token,
  }) {
    return _client
        .post(
          _baseUrl.replace(path: path),
          headers: {
            if (body != null) 'content-type': 'application/json',
            if (token != null) 'authorization': 'Bearer $token',
            ...headers,
          },
          body: body,
        )
        .timeout(const Duration(seconds: 5));
  }

  /// `GET [path]` and waits for the whole answer.
  Future<http.Response> get(
    String path, {
    Map<String, String> headers = const {},
  }) {
    return _client
        .get(_baseUrl.replace(path: path), headers: headers)
        .timeout(const Duration(seconds: 5));
  }

  /// `[method] [path]` with no body and waits for the whole answer.
  Future<http.Response> send(
    String method,
    String path, {
    Map<String, String> headers = const {},
  }) {
    return _client
        .send(
          http.Request(method, _baseUrl.replace(path: path))
            ..headers.addAll(headers),
        )
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 5));
  }

  /// Starts a streamed chat request and returns the reply as soon as its
  /// headers arrived.
  Future<OpenReply> openChatStream(
    String body, {
    Map<String, String> headers = const {},
    String? token = goodToken,
  }) async {
    final response = await _client
        .send(
          http.Request('POST', _baseUrl.replace(path: chatPath))
            ..headers.addAll({
              'content-type': 'application/json',
              if (token != null) 'authorization': 'Bearer $token',
              ...headers,
            })
            ..body = body,
        )
        .timeout(const Duration(seconds: 5));
    return OpenReply._(response.statusCode, response.headers, response.stream);
  }

  /// The one request line of [response], found by the request id of its
  /// `x-shikkit-request-id` header. Fails when the header is missing or no
  /// exactly-one line matches.
  Future<Map<String, Object?>> recordOf(http.Response response) {
    final id = response.headers['x-shikkit-request-id'];
    expect(id, isNotNull, reason: 'no x-shikkit-request-id on the response');
    return recordFor(id!);
  }

  /// The one request line whose `requestId` is [requestId], waiting for it
  /// to be written. Fails when a second line has the same id.
  Future<Map<String, Object?>> recordFor(
    String requestId, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (true) {
      final found = records.where((r) => r['requestId'] == requestId).toList();
      if (found.length > 1) {
        fail('${found.length} request lines for request id $requestId');
      }
      if (found.length == 1) return found.single;
      if (DateTime.now().isAfter(deadline)) {
        fail('no request line for request id $requestId');
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  /// How many request lines are written so far.
  int get recordCount => records.length;

  /// The first request line written after the first [before] lines, waiting
  /// for it. For a request whose answer the client never reads to the end,
  /// so there is no response to take a request id from.
  Future<Map<String, Object?>> recordAfter(
    int before, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (recordCount <= before) {
      if (DateTime.now().isAfter(deadline)) {
        fail('no request line beyond the first $before; lines: $records');
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    return records[before];
  }

  /// Starts a chat request over a raw socket: writes the whole request and
  /// returns the socket. Whatever the relay answers is read and dropped.
  Future<Socket> openChatRaw(String body, {String? token = goodToken}) async {
    final socket = await Socket.connect(
      InternetAddress.loopbackIPv4,
      server.port,
    );
    addTearDown(socket.destroy);
    socket.listen((_) {}, onError: (Object _) {});
    socket.write(
      'POST $chatPath HTTP/1.1\r\n'
      'host: relay.test\r\n'
      'content-type: application/json\r\n'
      'authorization: Bearer $token\r\n'
      'content-length: ${utf8.encode(body).length}\r\n'
      '\r\n'
      '$body',
    );
    await socket.flush();
    return socket;
  }

  /// POSTs [body] to the chat path over a raw socket while declaring
  /// [declared] bytes, and returns what the relay wrote back. An HTTP
  /// client refuses to send such a request.
  Future<RawAnswer> postDeclared(
    String body, {
    required int declared,
    Map<String, String> headers = const {},
  }) async {
    final socket = await Socket.connect(
      InternetAddress.loopbackIPv4,
      server.port,
    );
    addTearDown(socket.destroy);
    final bytes = <int>[];
    final closed = Completer<void>();
    socket.listen(
      bytes.addAll,
      onError: (Object _) {
        if (!closed.isCompleted) closed.complete();
      },
      onDone: () {
        if (!closed.isCompleted) closed.complete();
      },
    );
    final extraHeaders = [
      for (final entry in headers.entries) '${entry.key}: ${entry.value}\r\n',
    ].join();
    socket.write(
      'POST $chatPath HTTP/1.1\r\n'
      'host: relay.test\r\n'
      'content-type: application/json\r\n'
      'authorization: Bearer $goodToken\r\n'
      '$extraHeaders'
      'content-length: $declared\r\n'
      '\r\n'
      '$body',
    );
    await socket.flush();
    // The relay answers, then closes: when it has waited long enough for
    // the rest of the body it gives up and takes what arrived.
    await closed.future.timeout(const Duration(seconds: 3), onTimeout: () {});
    return RawAnswer.parse(bytes);
  }

  /// POSTs [body] to the chat path over a raw socket, declaring [extra]
  /// bytes more than it sends, then closes the connection: the relay's read
  /// of the request body ends before the body does.
  Future<void> postTruncatedBody(String body, {int extra = 4096}) async {
    final socket = await Socket.connect(
      InternetAddress.loopbackIPv4,
      server.port,
    );
    addTearDown(socket.destroy);
    socket.write(
      'POST $chatPath HTTP/1.1\r\n'
      'host: relay.test\r\n'
      'content-type: application/json\r\n'
      'authorization: Bearer $goodToken\r\n'
      'content-length: ${utf8.encode(body).length + extra}\r\n'
      '\r\n'
      '$body',
    );
    await socket.flush();
    // Long enough for the relay to start reading the body.
    await Future<void>.delayed(const Duration(milliseconds: 150));
    socket.destroy();
  }

  /// Fails when two request lines share a request id, or when a line holds
  /// the token or the provider key. Call it last, when every request ended.
  void expectOneLinePerRequest({Set<String> secrets = const {}}) {
    final ids = <String>{};
    for (final record in records) {
      final id = record['requestId'];
      expect(id, isA<String>(), reason: '$record');
      expect(ids.add(id! as String), isTrue, reason: 'duplicate $id');
    }
    final forbidden = {goodToken, _providerKey, ...secrets};
    for (final line in logs) {
      for (final secret in forbidden) {
        expect(line.contains(secret), isFalse, reason: line);
      }
    }
  }

  /// Stops the client, the relay and the fake provider.
  Future<void> close() async {
    _client.close();
    await server.close(force: true);
    await _upstreamClient.close();
    await upstream.close();
  }
}

const _providerKey = 'sk-record-test-SECRET';

/// A chat body whose last message is [content] from the user, answered by
/// the fake provider's default non-streamed reply.
const _okReply = JsonUpstream(text: 'ok', promptTokens: 5, completionTokens: 3);

/// A provider error inside a stream, as one frame. Its text and code must
/// reach neither the app nor the log.
final providerErrorFrame = UpstreamFrame({
  'error': {'message': 'SECRET_PROVIDER_TEXT', 'code': 'secret_code'},
});

/// The provider's error text and code, as they must never appear.
const providerSecrets = {'SECRET_PROVIDER_TEXT', 'secret_code'};

/// `error.code` of a JSON error answer.
String errorCode(String body) =>
    (jsonDecode(body) as Map)['error']['code'] as String;

/// The body of the relay's `503 upstream_unavailable` answer, read the way
/// the client reads it.
Future<String> unavailableBody() async {
  final bytes = <int>[];
  await for (final chunk in errors.upstreamUnavailable().read()) {
    bytes.addAll(chunk);
  }
  return utf8.decode(bytes);
}

/// Asserts that [record] is the line of a request a rule refused with
/// [response]: the answer's status, `outcome` `refused` and, as `reason`,
/// [code] or the answer's `error.code`.
void expectRefused(
  Map<String, Object?> record,
  http.Response response, {
  String? code,
}) {
  expect(record['status'], response.statusCode, reason: '$record');
  expect(record, endedAs('refused', reason: code ?? errorCode(response.body)));
}

/// Asserts that [response] is the relay's usual `503 upstream_unavailable`
/// answer, byte for byte.
Future<void> expectUnavailable(http.Response response) async {
  expect(response.statusCode, 503, reason: response.body);
  expect(response.body, await unavailableBody());
}

/// Waits until [done] is true.
Future<void> _until(bool Function() done) async {
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (!done()) {
    if (DateTime.now().isAfter(deadline)) fail('timed out waiting');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// A verifier that fails like a broken auth dependency.
final class _ThrowingVerifier implements TokenVerifier {
  @override
  Future<VerifiedUser?> verify(String bearerToken) async {
    throw StateError('verifier is down');
  }
}

/// A store whose admission throws.
final class _AdmitThrowsStore implements UsageStore {
  _AdmitThrowsStore(this.inner, {this.message = 'store is down'});

  final UsageStore inner;
  final String message;

  @override
  Future<Admission> admit(
    String userId,
    DateTime now, {
    required int limitTokens,
    required Duration window,
    required int maxConcurrent,
  }) async {
    throw StateError(message);
  }

  @override
  Future<void> record(
    String userId,
    int tokens,
    DateTime now, {
    required Duration window,
  }) => inner.record(userId, tokens, now, window: window);

  @override
  Future<void> release(String userId) => inner.release(userId);
}

/// A store that admits and frees slots, applies the count in memory, and
/// then cannot finish the write: like a file store on a disk that stopped
/// working, the slot is freed but the write reports a failure.
final class _RecordThrowsStore implements UsageStore {
  _RecordThrowsStore(this.inner);

  final UsageStore inner;

  @override
  Future<Admission> admit(
    String userId,
    DateTime now, {
    required int limitTokens,
    required Duration window,
    required int maxConcurrent,
  }) => inner.admit(
    userId,
    now,
    limitTokens: limitTokens,
    window: window,
    maxConcurrent: maxConcurrent,
  );

  @override
  Future<void> record(
    String userId,
    int tokens,
    DateTime now, {
    required Duration window,
  }) async {
    await inner.record(userId, tokens, now, window: window);
    throw StateError('store is down');
  }

  @override
  Future<void> release(String userId) => inner.release(userId);
}

Map<String, Object?> _decode(String line) {
  final decoded = jsonDecode(line);
  expect(decoded, isA<Map>(), reason: line);
  return Map<String, Object?>.from(decoded as Map);
}

// CR-0040: a provider that never answers is cancelled at the time limit
// and frees the user's slot.
void _unansweredProvider() {
  group('a provider that never answers', () {
    test(
      'streamed: 503, provider_timeout, call aborted, next request admitted',
      () async {
        final aborted = Completer<void>();
        var calls = 0;
        final httpClient = MockClient.streaming((request, _) async {
          calls++;
          if (calls == 1) {
            (request as http.Abortable).abortTrigger?.then((_) {
              if (!aborted.isCompleted) aborted.complete();
            });
            return Completer<http.StreamedResponse>().future;
          }
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({
                  'id': 'chatcmpl-fake',
                  'object': 'chat.completion',
                  'choices': [
                    {
                      'index': 0,
                      'finish_reason': 'stop',
                      'message': {'content': 'ok'},
                    },
                  ],
                  'usage': {'prompt_tokens': 5, 'completion_tokens': 3},
                }),
              ),
            ),
            200,
            headers: const {'content-type': 'application/json'},
          );
        });
        final upstream = UpstreamClient(
          apiKey: _providerKey,
          baseUrl: Uri.parse('http://upstream.test'),
          timeout: const Duration(milliseconds: 200),
          idleTimeout: const Duration(seconds: 2),
          httpClient: httpClient,
        );
        final rig = await RecordRig.open(
          upstreamClient: upstream,
          maxConcurrent: 1,
        );

        final response = await rig.post(
          chatPath,
          body: chatBody(stream: true),
          token: goodToken,
        );
        await expectUnavailable(response);
        expect(response.statusCode, 503);
        final record = await rig.recordOf(response);
        expect(record['status'], 503);
        expect(record, endedAs('failed', reason: 'provider_timeout'));
        expectKeys(record, failedAtProviderKeys);
        await aborted.future.timeout(const Duration(seconds: 1));
        expect(rig.spy.releaseCalls, 1);

        final next = await rig.post(
          chatPath,
          body: chatBody(),
          token: goodToken,
        );
        expect(next.statusCode, 200, reason: next.body);
        rig.expectOneLinePerRequest();
      },
    );
  });
}

// CR-0040: an error answer whose body never ends keeps the ordinary answer
// and reason, is cancelled at the time limit, and frees the user's slot.
void _endlessErrorAnswer() {
  group('an error answer that never ends', () {
    test('streamed 500: 503 upstream_unavailable, provider_down, call aborted, '
        'next request admitted', () async {
      final body = StreamController<List<int>>();
      var calls = 0;
      final httpClient = MockClient.streaming((request, _) async {
        calls++;
        if (calls == 1) {
          return http.StreamedResponse(body.stream, 500);
        }
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(
              jsonEncode({
                'id': 'chatcmpl-fake',
                'object': 'chat.completion',
                'choices': [
                  {
                    'index': 0,
                    'finish_reason': 'stop',
                    'message': {'content': 'ok'},
                  },
                ],
                'usage': {'prompt_tokens': 5, 'completion_tokens': 3},
              }),
            ),
          ),
          200,
          headers: const {'content-type': 'application/json'},
        );
      });
      addTearDown(() {
        unawaited(body.close());
      });
      final upstream = UpstreamClient(
        apiKey: _providerKey,
        baseUrl: Uri.parse('http://upstream.test'),
        timeout: const Duration(milliseconds: 200),
        idleTimeout: const Duration(seconds: 2),
        httpClient: httpClient,
      );
      final rig = await RecordRig.open(
        upstreamClient: upstream,
        maxConcurrent: 1,
      );

      final response = await rig.post(
        chatPath,
        body: chatBody(stream: true),
        token: goodToken,
      );
      await expectUnavailable(response);
      expect(response.statusCode, 503);
      final record = await rig.recordOf(response);
      expect(record['status'], 503);
      expect(record, endedAs('failed', reason: 'provider_down'));
      expectKeys(record, failedAtProviderKeys);
      expect(rig.spy.releaseCalls, 1);

      final next = await rig.post(chatPath, body: chatBody(), token: goodToken);
      expect(next.statusCode, 200, reason: next.body);
      rig.expectOneLinePerRequest();
    });
  });
}

void main() {
  test(
    'a chat request leaves exactly one line, found by its response id',
    () async {
      final rig = await RecordRig.open();
      final response = await rig.post(
        chatPath,
        body: chatBody(),
        token: goodToken,
      );
      expect(response.statusCode, 200);
      final record = await rig.recordOf(response);
      expect(record['requestId'], response.headers['x-shikkit-request-id']);
      expect(rig.records, hasLength(1));
      rig.expectOneLinePerRequest();
    },
  );

  _stops();
  _finishedReplies();
  _failedReplies();
  _ruleRefusals();
  _dependencyFailures();
  _otherPaths();
  _whatWasAsked();
  _howTheReplyEnded();
  _whatItUsed();
  _writingTheLine();
  _noContent();
  _unansweredProvider();
  _endlessErrorAnswer();
}

// User story 2: what was asked for. Read from the last message of the body
// the relay accepted; never guessed, and it changes no limit.
void _whatWasAsked() {
  group('request: what was asked for', () {
    const call = {
      'role': 'assistant',
      'content': null,
      'tool_calls': [
        {
          'type': 'function',
          'id': 'call_1',
          'function': {'name': 'add_item', 'arguments': '{}'},
        },
      ],
    };
    final kinds = <String, (List<Object?>, String)>{
      'a new message from the user': (
        [
          {'role': 'user', 'content': 'SECRET_MESSAGE'},
        ],
        'message',
      ),
      'the result of an action': (
        [
          {'role': 'user', 'content': 'add it'},
          call,
          toolResult('call_1'),
        ],
        'continuation',
      ),
      'the result of the reserved summary call': (
        [
          {'role': 'user', 'content': 'Write the updated summary.'},
          call,
          toolResult(earlierConversationName),
        ],
        'summary',
      ),
    };
    for (final streamed in [false, true]) {
      final how = streamed ? 'streamed' : 'not streamed';
      for (final entry in kinds.entries) {
        test('$how, ${entry.key}: ${entry.value.$2}', () async {
          final rig = await RecordRig.open(
            script: streamed ? [_sse(finishedStream())] : const [_okReply],
          );
          final (_, record) = await chat(
            rig,
            streamed: streamed,
            messages: entry.value.$1,
          );
          expect(record['request'], entry.value.$2);
          // The kind of request changes nothing that is counted.
          expect(rig.spy.admitted, 1);
          expect(rig.spy.recordCalls, 1);
          expect(rig.spy.releaseCalls, 0);
          rig.expectOneLinePerRequest();
        });
      }
    }

    test("the relay's reserved name is the kit's own", () {
      expect(earlierConversation, earlierConversationName);
    });

    test(
      "the kit's own summary request, sent by the kit's provider: summary",
      () async {
        final rig = await RecordRig.open();
        final client = http.Client();
        addTearDown(client.close);
        final provider = OpenAiCompatibleProvider(
          ProviderConfig.proxy(
            baseUrl: rig.baseUrl,
            model: 'client-model',
            tokenProvider: () async => goodToken,
          ),
          client: client,
          warningSink: (_) {},
        );
        final request = summaryRequest(
          summarySoFar: '',
          folded: const [
            HistoryEntry(
              turn: 0,
              message: Message(
                role: MessageRole.user,
                content: 'SECRET_FOLDED',
              ),
              fullChars: 14,
              shapedChars: 14,
            ),
          ],
        );

        final response = await provider
            .complete(request)
            .timeout(const Duration(seconds: 5));
        expect(response.content, 'ok');

        // One request reached the relay, and nothing else did.
        final record = await rig.recordAfter(0);
        expect(rig.records, hasLength(1));
        expect(record['status'], 200);
        expect(record, endedAs('completed'));
        expect(record['request'], 'summary');
        expect(record['model'], 'server-model');
        rig.expectOneLinePerRequest(secrets: const {'SECRET_FOLDED'});
      },
    );

    // Bodies the relay forwards but cannot name. (A malformed body is in
    // "refused by a rule: a malformed body": no request value either.)
    group('no request value is guessed', () {
      final bodies = <String, Object?>{
        'a last message of another role': askingBody(
          messages: [
            {'role': 'system', 'content': 'SECRET_SYSTEM'},
            {'role': 'assistant', 'content': null},
          ],
        ),
        'an empty message list': askingBody(messages: const []),
        'a last message that is not an object': askingBody(
          messages: [
            {'role': 'user', 'content': 'hi'},
            'SECRET_LAST',
          ],
        ),
      };
      for (final entry in bodies.entries) {
        test(entry.key, () async {
          final rig = await RecordRig.open();
          final response = await rig.post(
            chatPath,
            body: entry.value,
            token: goodToken,
          );
          expect(response.statusCode, 200, reason: response.body);
          final record = await rig.recordOf(response);
          expect(record, isNot(contains('request')));
          rig.expectOneLinePerRequest(
            secrets: const {'SECRET_SYSTEM', 'SECRET_LAST'},
          );
        });
      }

      test('not UTF-8', () async {
        final rig = await RecordRig.open();
        final response = await rig.post(
          chatPath,
          body: [0x7b, 0xff, 0x7d],
          token: goodToken,
        );
        expect(response.statusCode, 400);
        final record = await rig.recordOf(response);
        expect(record, isNot(contains('request')));
      });

      final beforeBody = <String, (bool, String?, Set<String>?)>{
        // (kill switch active, token, users admitted)
        'an active kill switch': (true, goodToken, null),
        'no token': (false, null, null),
        'a user not on the allow list': (false, goodToken, {'someone-else'}),
      };
      for (final entry in beforeBody.entries) {
        test('refused before the body was read: ${entry.key}', () async {
          final (killActive, token, admitted) = entry.value;
          final rig = await RecordRig.open(
            killActive: killActive,
            allowlist: admitted == null
                ? null
                : ConfigAllowlist.forIds(admitted),
          );
          final response = await rig.post(
            chatPath,
            body: chatBody(),
            token: token,
          );
          expect(response.statusCode, greaterThanOrEqualTo(400));
          final record = await rig.recordOf(response);
          expectKeys(record, refusedBeforeBodyKeys);
          expect(record, isNot(contains('request')));
          expect(record, isNot(contains('model')));
          expect(rig.spy.admitCalls, 0);
        });
      }
    });
  });
}

// User story 2: how the reply ended and which actions it asked for. Both
// come from the provider's frames, and only from their shape.
void _howTheReplyEnded() {
  for (final streamed in [false, true]) {
    final how = streamed ? 'streamed' : 'not streamed';
    group('a $how reply', () {
      final withText = <String, String>{
        'stop': 'complete',
        'length': 'cut',
        'content_filter': 'filtered',
      };
      for (final entry in withText.entries) {
        test('finish_reason ${entry.key}: ending ${entry.value}', () async {
          final rig = await RecordRig.open(
            script: [askingReply(streamed: streamed, finishReason: entry.key)],
          );
          final (response, record) = await chat(rig, streamed: streamed);
          expect(response.statusCode, 200, reason: response.body);
          expectCompleted(record, completedTextKeys);
          expect(record['ending'], entry.value);
          expect(record, isNot(contains('actions')));
        });
      }

      final call = callPiece('call_1', name: 'add_item', index: 0);

      test(
        'finish_reason tool_calls: ending actions, the calls listed',
        () async {
          final rig = await RecordRig.open(
            script: [
              askingReply(
                streamed: streamed,
                calls: [
                  call,
                  callPiece(
                    'call_2',
                    name: 'remove_item',
                    index: 1,
                    arguments: '{"x":"SECRET_ARGUMENTS"}',
                  ),
                ],
                finishReason: 'tool_calls',
                text: null,
              ),
            ],
          );
          final (_, record) = await chat(rig, streamed: streamed);
          expectCompleted(record, {...completedTextKeys, 'actions'});
          expect(record['ending'], 'actions');
          // Each call's id and name, in order, and nothing of the arguments.
          expect(record['actions'], [
            {'id': 'call_1', 'name': 'add_item'},
            {'id': 'call_2', 'name': 'remove_item'},
          ]);
          rig.expectOneLinePerRequest(secrets: const {'SECRET_ARGUMENTS'});
        },
      );

      test(
        'finish_reason function_call (the old shape): ending actions',
        () async {
          final rig = await RecordRig.open(
            script: [
              streamed
                  ? UpstreamBehavior.sse(
                      frames: [
                        UpstreamFrame({
                          'choices': [
                            {
                              'index': 0,
                              'delta': {
                                'function_call': {
                                  'name': 'add_item',
                                  'arguments': '{}',
                                },
                              },
                            },
                          ],
                        }),
                        finishFrame('function_call'),
                      ],
                      promptTokens: 3,
                      completionTokens: 2,
                    )
                  : UpstreamBehavior.error(
                      200,
                      body: completionBody(
                        finishReason: 'function_call',
                        message: {
                          'content': null,
                          'function_call': {
                            'name': 'add_item',
                            'arguments': '{}',
                          },
                        },
                      ),
                    ),
            ],
          );
          final (_, record) = await chat(rig, streamed: streamed);
          expectCompleted(record, completedTextKeys);
          expect(record['ending'], 'actions');
        },
      );

      final none = <String, Object?>{
        'no finish reason': null,
        'an unknown finish reason': 'end_turn',
        'a finish reason that is not text': 5,
      };
      for (final entry in none.entries) {
        test('${entry.key}: no ending', () async {
          final rig = await RecordRig.open(
            script: [
              askingReply(streamed: streamed, finishReason: entry.value),
            ],
          );
          final (response, record) = await chat(rig, streamed: streamed);
          expect(response.statusCode, 200, reason: response.body);
          // The reply is a whole one, as the app always got it.
          expectCompleted(record, without(completedTextKeys, 'ending'));
          rig.expectOneLinePerRequest();
        });
      }

      test(
        'an action the request did not offer: the id, and no name',
        () async {
          final rig = await RecordRig.open(
            script: [
              askingReply(
                streamed: streamed,
                calls: [
                  callPiece('call_1', name: 'SECRET_UNOFFERED_NAME', index: 0),
                ],
                finishReason: 'tool_calls',
                text: null,
              ),
            ],
          );
          final (_, record) = await chat(rig, streamed: streamed);
          expectCompleted(record, {...completedTextKeys, 'actions'});
          expect(record['ending'], 'actions');
          expect(record['actions'], [
            {'id': 'call_1'},
          ]);
          rig.expectOneLinePerRequest(secrets: const {'SECRET_UNOFFERED_NAME'});
        },
      );

      final badIds = <String, String?>{
        'empty': '',
        'over 200 characters': 'x' * 201,
        'not ASCII': 'café',
        'a control character': 'call\t1',
        'a line break': 'call\n1',
        'a character outside ASCII': 'ca\u00a0ll',
      };
      for (final entry in badIds.entries) {
        test('a call id that is ${entry.key}: the entry is dropped', () async {
          final rig = await RecordRig.open(
            script: [
              askingReply(
                streamed: streamed,
                calls: [callPiece(entry.value, name: 'add_item', index: 0)],
                finishReason: 'tool_calls',
                text: null,
              ),
            ],
          );
          final (_, record) = await chat(rig, streamed: streamed);
          // The ending is the provider's own word; dropped is only the entry,
          // and it is never cut to a usable prefix.
          expectCompleted(record, completedTextKeys);
          expect(record['ending'], 'actions');
          expect(record['actions'], isNull);
          rig.expectOneLinePerRequest();
        });
      }

      test('a call id of 200 characters is kept, whole', () async {
        final id = 'x' * 200;
        final rig = await RecordRig.open(
          script: [
            askingReply(
              streamed: streamed,
              calls: [callPiece(id, name: 'add_item', index: 0)],
              finishReason: 'tool_calls',
              text: null,
            ),
          ],
        );
        final (_, record) = await chat(rig, streamed: streamed);
        expect(record['actions'], [
          {'id': id, 'name': 'add_item'},
        ]);
      });

      test(
        'a space, a quote and a backslash are printable: kept as sent',
        () async {
          const id = 'ca "l"\\l 1';
          final rig = await RecordRig.open(
            script: [
              askingReply(
                streamed: streamed,
                calls: [callPiece(id, name: 'add_item', index: 0)],
                finishReason: 'tool_calls',
                text: null,
              ),
            ],
          );
          final (_, record) = await chat(rig, streamed: streamed);
          expect(record['actions'], [
            {'id': id, 'name': 'add_item'},
          ]);
        },
      );

      test('at most 50 actions, the first 50', () async {
        final rig = await RecordRig.open(
          script: [
            askingReply(
              streamed: streamed,
              calls: [
                for (var i = 0; i < 60; i++)
                  callPiece('call_$i', name: 'add_item', index: i),
              ],
              finishReason: 'tool_calls',
              text: null,
            ),
          ],
        );
        final (_, record) = await chat(rig, streamed: streamed);
        final actions = record['actions'] as List;
        expect(actions, hasLength(50));
        expect(actions, [
          for (var i = 0; i < 50; i++) {'id': 'call_$i', 'name': 'add_item'},
        ]);
      });

      test(
        'values of the wrong type are ignored, and the reply is unchanged',
        () async {
          final frames = [
            UpstreamFrame({'choices': 'nope'}),
            const UpstreamFrame({'choices': []}),
            const UpstreamFrame({
              'choices': [
                {'delta': 'text'},
              ],
            }),
            const UpstreamFrame({
              'choices': [
                {
                  'delta': {'content': 5},
                },
              ],
            }),
            const UpstreamFrame({
              'choices': [
                {
                  'delta': {'content': ''},
                },
              ],
            }),
            const UpstreamFrame({
              'choices': [
                {
                  'delta': {'tool_calls': 'nope'},
                },
              ],
            }),
            const UpstreamFrame({
              'choices': [
                {
                  'delta': {
                    'tool_calls': [
                      'str',
                      5,
                      {'index': '0', 'id': 5, 'function': 'x'},
                      {
                        'index': 0,
                        'id': '',
                        'function': {'name': 'add_item'},
                      },
                      {'index': 1, 'id': 'call_ok', 'function': 'add_item'},
                      {'index': 2, 'id': 'call_2', 'function': 7},
                    ],
                  },
                },
              ],
            }),
            const UpstreamFrame({
              'choices': [
                {
                  'delta': {'function_call': 'str'},
                },
              ],
            }),
            const UpstreamFrame({
              'choices': [
                {'delta': {}, 'finish_reason': 5},
              ],
            }),
            finishFrame('stop'),
          ];
          final body = completionBody(
            finishReason: 5,
            message: {
              'content': 5,
              'tool_calls': 'nope',
              'function_call': 'str',
            },
          );
          final rig = await RecordRig.open(
            script: [
              streamed
                  // The fake provider adds its usage chunk and end marker.
                  ? UpstreamBehavior.sse(
                      frames: frames,
                      promptTokens: 3,
                      completionTokens: 2,
                    )
                  : UpstreamBehavior.error(200, body: body),
            ],
          );
          final response = await rig.post(
            chatPath,
            body: chatBody(stream: streamed),
            headers: const {'x-shikkit-conversation-id': 'c1'},
            token: goodToken,
          );
          // What the app gets is what the provider sent.
          if (streamed) {
            expect(
              response.body,
              '${wireOf(frames)}'
              'data: {"id":"chatcmpl-fake","object":"chat.completion.chunk",'
              '"choices":[],"usage":{"prompt_tokens":3,"completion_tokens":2}}'
              '\n\ndata: [DONE]\n\n',
            );
          } else {
            expect(response.body, body);
          }
          final record = await rig.recordOf(response);
          expect(record['status'], 200);
          expect(record, endedAs('completed'));
          // Streamed, two calls have a usable id and no name (one has a name
          // of the wrong type). Streamed, the finish reason 5 is followed by
          // `stop`; not streamed, 5 is the only one.
          expectKeys(
            record,
            streamed
                ? {...completedTextKeys, 'actions'}
                : without(without(completedTextKeys, 'ending'), 'firstMs'),
          );
          expect(record['ending'], streamed ? 'complete' : isNull);
          expect(
            record['actions'],
            streamed
                ? [
                    {'id': 'call_ok'},
                    {'id': 'call_2'},
                  ]
                : isNull,
          );
        },
      );

      test('filtered, with calls: the finish reason decides', () async {
        final rig = await RecordRig.open(
          script: [
            askingReply(
              streamed: streamed,
              calls: [call],
              finishReason: 'content_filter',
              text: null,
            ),
          ],
        );
        final (_, record) = await chat(rig, streamed: streamed);
        expect(record['ending'], 'filtered');
        // The calls it asked for by then are still listed.
        expect(record['actions'], [
          {'id': 'call_1', 'name': 'add_item'},
        ]);
      });

      test('cut, with calls: the finish reason decides', () async {
        final rig = await RecordRig.open(
          script: [
            askingReply(
              streamed: streamed,
              calls: [call],
              finishReason: 'length',
              text: null,
            ),
          ],
        );
        final (_, record) = await chat(rig, streamed: streamed);
        expect(record['ending'], 'cut');
        expect(record['actions'], [
          {'id': 'call_1', 'name': 'add_item'},
        ]);
      });
    });

    group('a $how reply that asks for actions in pieces', () {
      test('one entry per index, however the pieces are split', () async {
        final frames = [
          callFrame(callPiece('call_1', name: 'add_item', index: 0)),
          callFrame(callPiece(null, index: 0, arguments: '{"x":')),
          callFrame(callPiece(null, index: 0, arguments: '1}')),
          callFrame(callPiece('call_2', name: 'remove_item', index: 1)),
          callFrame(callPiece(null, index: 1, arguments: '{"x":2}')),
          finishFrame('tool_calls'),
          doneFrame,
        ];
        final rig = await RecordRig.open(script: [_sse(frames)]);
        final (_, record) = await chat(rig, streamed: true);
        expect(record['actions'], [
          {'id': 'call_1', 'name': 'add_item'},
          {'id': 'call_2', 'name': 'remove_item'},
        ]);
      });

      test('no index: one entry per id', () async {
        final rig = await RecordRig.open(
          script: streamed
              ? <UpstreamBehavior>[
                  _sse([
                    callFrame(callPiece('call_1', name: 'add_item')),
                    callFrame(callPiece('call_1', arguments: '{"x":1}')),
                    finishFrame('tool_calls'),
                    doneFrame,
                  ]),
                ]
              : <UpstreamBehavior>[
                  askingReply(
                    streamed: false,
                    calls: [
                      callPiece('call_1', name: 'add_item'),
                      callPiece('call_1', arguments: '{"x":1}'),
                    ],
                    finishReason: 'tool_calls',
                    text: null,
                  ),
                ],
        );
        final (_, record) = await chat(rig, streamed: streamed);
        expect(record['actions'], [
          {'id': 'call_1', 'name': 'add_item'},
        ]);
      });
    });
  }

  group(
    'a reply that did not reach its end keeps the actions known by then',
    () {
      final first = callFrame(callPiece('call_1', name: 'add_item', index: 0));

      test('stopped', () async {
        final rig = await RecordRig.open(
          script: [
            HoldUpstream(
              frames: [
                first,
                textFrame(
                  'later',
                  delayBefore: const Duration(milliseconds: 300),
                ),
              ],
            ),
          ],
        );
        final reply = await rig.openChatStream(
          askingBody(
            messages: const [
              {'role': 'user', 'content': 'do it'},
            ],
            toolNames: offered,
            stream: true,
          ),
        );
        await reply.readUntil(until: (text) => text.contains('call_1'));

        final record = await rig.recordFor(reply.requestId);
        expect(record, endedAs('stopped'));
        expectKeys(record, {...stoppedAfterFirstTextKeys, 'actions'});
        expect(record['actions'], [
          {'id': 'call_1', 'name': 'add_item'},
        ]);
      });

      test('failed', () async {
        final rig = await RecordRig.open(
          script: [
            _sse([first, providerErrorFrame]),
          ],
        );
        final (response, record) = await chat(rig, streamed: true);
        expect(response.body, contains('upstream_unavailable'));
        expect(record, endedAs('failed', reason: 'reply_broken'));
        expectKeys(record, {
          ...alwaysKeys,
          'request',
          'model',
          'reason',
          'actions',
          'firstMs',
          'conversationId',
        });
        expect(record['actions'], [
          {'id': 'call_1', 'name': 'add_item'},
        ]);
        rig.expectOneLinePerRequest(secrets: providerSecrets);
      });
    },
  );
}

// User story 1: a stop is a stop. The relay cannot tell a stop button from
// a closed app or a lost connection: all three close the connection.
void _stops() {
  group('the client closes a streamed reply', () {
    // What the server can notice: dart:io reports a closed client only when
    // the relay next writes to it. A close is therefore noticed at the
    // provider's next frame, never on a silent stream. No keep-alive bytes
    // are added: the wire must not change.

    test('after the first text: stopped, counted as before', () async {
      final frame = textFrame('hi');
      final later = textFrame(
        'later',
        delayBefore: const Duration(milliseconds: 300),
      );
      final rig = await RecordRig.open(
        script: [
          HoldUpstream(frames: [frame, later]),
        ],
      );
      final reply = await rig.openChatStream(chatBody(stream: true));
      expect(reply.status, 200);
      final text = await reply.readUntil(until: (text) => text.contains('hi'));
      expect(text, isNot(contains('[DONE]')));
      expect(text, isNot(contains('upstream_unavailable')));

      final record = await rig.recordFor(reply.requestId);
      expect(record['status'], 200);
      expect(record, endedAs('stopped'));
      expectKeys(record, stoppedAfterFirstTextKeys);
      expect(record['userId'], 'user-a');

      // Counted as before: text was relayed, so the estimate is recorded,
      // and that record frees the slot.
      expect(rig.spy.admitted, 1);
      expect(rig.spy.recordCalls, 1);
      expect(rig.spy.releaseCalls, 0);
      expect(record['estimated'], isTrue);
      expect(
        record['promptTokens'],
        rig.upstream.requests.single.body.length ~/ 4,
      );
      // The estimate counts the text the model wrote until the stop was
      // noticed, not the frames that carried it.
      expect(
        record['completionTokens'],
        ('hi'.length + 'later'.length + 3) ~/ 4,
      );
      rig.expectOneLinePerRequest();
    });

    test(
      'before any text: stopped when the provider sends its first frame',
      () async {
        final frame = textFrame(
          'late',
          delayBefore: const Duration(milliseconds: 600),
        );
        final rig = await RecordRig.open(
          script: [
            HoldUpstream(frames: [frame]),
            _okReply,
          ],
          maxConcurrent: 1,
        );
        // Over a raw socket: the response head reaches the client only with
        // the first frame, so an HTTP client cannot close before any text.
        final socket = await rig.openChatRaw(chatBody(stream: true));
        await _until(() => rig.upstream.requests.length == 1);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        socket.destroy();

        final record = await rig.recordAfter(0);
        expect(record['status'], 200);
        expect(record, endedAs('stopped'));
        expectKeys(record, stoppedAfterFirstTextKeys);
        // Counted as before: the frame that told the relay was relayed
        // output to it, so the estimate is recorded.
        expect(rig.spy.admitted, 1);
        expect(rig.spy.recordCalls, 1);
        expect(rig.spy.releaseCalls, 0);
        expect(record['estimated'], isTrue);

        // The slot is free.
        final next = await rig.post(
          chatPath,
          body: chatBody(),
          token: goodToken,
        );
        expect(next.statusCode, 200, reason: next.body);
        rig.expectOneLinePerRequest();
      },
    );

    test('a close the relay cannot notice yet: the record says how the '
        "relay's own work ended", () async {
      // The client closes after the first text and the provider then sends
      // nothing more. The relay sees a provider that went silent.
      final rig = await RecordRig.open(
        script: [
          HoldUpstream(frames: [textFrame('hi')]),
        ],
        env: const {'STREAM_IDLE_TIMEOUT_SECONDS': '1'},
      );
      final reply = await rig.openChatStream(chatBody(stream: true));
      await reply.readUntil(until: (text) => text.contains('hi'));

      final record = await rig.recordFor(reply.requestId);
      expect(record['status'], 200);
      expect(record, endedAs('failed', reason: 'provider_timeout'));
      rig.expectOneLinePerRequest();
    });

    test('right after the end marker: completed', () async {
      final rig = await RecordRig.open(
        script: [
          _sse([textFrame('hi')], done: true),
        ],
      );
      final reply = await rig.openChatStream(chatBody(stream: true));
      await reply.readUntil(until: (text) => text.contains('[DONE]'));

      final record = await rig.recordFor(reply.requestId);
      expect(record['status'], 200);
      expect(record, endedAs('completed'));
      expect(record['estimated'], isTrue);
      expect(rig.spy.recordCalls, 1);
      expect(rig.spy.releaseCalls, 0);
      rig.expectOneLinePerRequest();
    });

    test('after the usage chunk, with no end marker: stopped', () async {
      final rig = await RecordRig.open(
        script: [
          HoldUpstream(
            frames: [
              textFrame('hi'),
              usageFrame(9, 4),
              textFrame(
                'later',
                delayBefore: const Duration(milliseconds: 300),
              ),
            ],
          ),
        ],
      );
      final reply = await rig.openChatStream(chatBody(stream: true));
      await reply.readUntil(
        until: (text) => text.contains('"completion_tokens":4'),
      );

      final record = await rig.recordFor(reply.requestId);
      expect(record['status'], 200);
      expect(record, endedAs('stopped'));
      // The provider's counts were in: they are what is recorded.
      expect(record['estimated'], isFalse);
      expect(record['promptTokens'], 9);
      expect(record['completionTokens'], 4);
      expect(rig.spy.recordCalls, 1);
      expect(rig.spy.releaseCalls, 0);
      rig.expectOneLinePerRequest();
    });

    test('after the provider already failed: the failure is kept', () async {
      final rig = await RecordRig.open(
        script: [
          HoldUpstream(frames: [textFrame('hi'), providerErrorFrame]),
        ],
      );
      final reply = await rig.openChatStream(chatBody(stream: true));
      await reply.readUntil(
        until: (text) => text.contains('upstream_unavailable'),
      );

      final record = await rig.recordFor(reply.requestId);
      expect(record['status'], 200);
      expect(record, endedAs('failed', reason: 'reply_broken'));
      expect(record['estimated'], isTrue);
      expect(rig.spy.recordCalls, 1);
      expect(rig.spy.releaseCalls, 0);
      rig.expectOneLinePerRequest(secrets: providerSecrets);
    });
  });
}

// User story 1: a reply that reached its end is `completed`, also when the
// provider's counts are missing and had to be estimated.
void _finishedReplies() {
  group('a reply that reached its end', () {
    for (final streamed in [false, true]) {
      final how = streamed ? 'streamed' : 'not streamed';

      test('$how: completed, with no reason', () async {
        final rig = await RecordRig.open(
          script: streamed ? [_sse(finishedStream())] : const [_okReply],
        );
        final response = await rig.post(
          chatPath,
          body: chatBody(stream: streamed),
          headers: const {'x-shikkit-conversation-id': 'c1'},
          token: goodToken,
        );
        expect(response.statusCode, 200, reason: response.body);

        final record = await rig.recordOf(response);
        expect(record['status'], 200);
        expect(record, endedAs('completed'));
        expectKeys(record, completedTextKeys);
        expect(record['conversationId'], 'c1');
        expect(record['estimated'], isFalse);
        expect(record['promptTokens'], streamed ? 3 : 5);
        expect(record['completionTokens'], streamed ? 2 : 3);
        expect(rig.spy.recordCalls, 1);
        expect(rig.spy.releaseCalls, 0);
        rig.expectOneLinePerRequest();
      });
    }

    final endings = <(String, UpstreamBehavior, Map<String, String>)>[
      (
        'the usage chunk, then a close',
        _sse([textFrame('hi'), finishFrame('stop'), usageFrame(9, 4)]),
        const {},
      ),
      (
        'the usage chunk, then a drop',
        DropUpstream(
          frames: [textFrame('hi'), finishFrame('stop'), usageFrame(9, 4)],
        ),
        const {},
      ),
      (
        'the usage chunk, then silence',
        HoldUpstream(
          frames: [textFrame('hi'), finishFrame('stop'), usageFrame(9, 4)],
        ),
        const {'STREAM_IDLE_TIMEOUT_SECONDS': '1'},
      ),
    ];
    for (final (name, behavior, env) in endings) {
      test('streamed, $name: completed with the provider counts', () async {
        final rig = await RecordRig.open(script: [behavior], env: env);
        final response = await rig.post(
          chatPath,
          body: chatBody(stream: true),
          headers: const {'x-shikkit-conversation-id': 'c1'},
          token: goodToken,
        );
        expect(response.statusCode, 200, reason: response.body);
        // The reply ends as it always did: one end marker, no error frame.
        expect('[DONE]'.allMatches(response.body), hasLength(1));
        expect(response.body, isNot(contains('upstream_unavailable')));

        final record = await rig.recordOf(response);
        expect(record, endedAs('completed'));
        expectKeys(record, completedTextKeys);
        expect(record['estimated'], isFalse);
        expect(record['promptTokens'], 9);
        expect(record['completionTokens'], 4);
        expect(rig.spy.recordCalls, 1);
        expect(rig.spy.releaseCalls, 0);
        rig.expectOneLinePerRequest();
      });
    }

    test(
      'streamed, the end marker with no usage: completed, estimated',
      () async {
        final rig = await RecordRig.open(
          script: [
            _sse([textFrame('hi'), finishFrame('stop')], done: true),
          ],
        );
        final response = await rig.post(
          chatPath,
          body: chatBody(stream: true),
          headers: const {'x-shikkit-conversation-id': 'c1'},
          token: goodToken,
        );
        expect(response.statusCode, 200, reason: response.body);
        expect(response.body, contains('[DONE]'));

        final record = await rig.recordOf(response);
        // An estimate alone is not a failure.
        expect(record, endedAs('completed'));
        expectKeys(record, completedTextKeys);
        expect(record['estimated'], isTrue);
        expect(rig.spy.recordCalls, 1);
        expect(rig.spy.releaseCalls, 0);
        rig.expectOneLinePerRequest();
      },
    );
  });
}

// User story 1: the record names why a reply failed, and the app gets the
// answer it always got.
void _failedReplies() {
  group('a reply the provider accepted and then broke', () {
    final broken = <String, UpstreamBehavior>{
      'a provider error as the first event': _sse([providerErrorFrame]),
      'text, then a provider error': _sse([
        textFrame('hi'),
        providerErrorFrame,
      ]),
      'a drop before any frame': const DropUpstream(frames: []),
      'a clean close before any frame': _sse([]),
      'text, then a drop': DropUpstream(frames: [textFrame('hi')]),
      'text, then a clean close': _sse([textFrame('hi')]),
      'a keep-alive line, then a drop': DropUpstream(
        frames: [UpstreamFrame(RawEvent(': ping\n\n'))],
      ),
    };
    for (final entry in broken.entries) {
      test('${entry.key}: failed, reply_broken', () async {
        final rig = await RecordRig.open(script: [entry.value]);
        final response = await rig.post(
          chatPath,
          body: chatBody(stream: true),
          token: goodToken,
        );
        expect(response.statusCode, 200, reason: response.body);
        expect(response.body, contains('upstream_unavailable'));
        expect(response.body, isNot(contains('[DONE]')));

        final record = await rig.recordOf(response);
        expect(record['status'], 200);
        expect(record, endedAs('failed', reason: 'reply_broken'));
        // The provider's text came first in the cases its name says so.
        expectKeys(
          record,
          entry.key.startsWith('text,')
              ? failedAfterFirstKeys
              : failedAtProviderKeys,
        );
        rig.expectOneLinePerRequest(secrets: providerSecrets);
      });
    }

    final silent = <String, UpstreamBehavior>{
      'a silent stream': const HoldUpstream(frames: []),
      'text, then silence': HoldUpstream(frames: [textFrame('hi')]),
    };
    for (final entry in silent.entries) {
      test('${entry.key}: failed, provider_timeout', () async {
        final rig = await RecordRig.open(
          script: [entry.value],
          env: const {'STREAM_IDLE_TIMEOUT_SECONDS': '1'},
        );
        final response = await rig.post(
          chatPath,
          body: chatBody(stream: true),
          token: goodToken,
        );
        expect(response.statusCode, 200, reason: response.body);
        expect(response.body, contains('upstream_unavailable'));

        final record = await rig.recordOf(response);
        expect(record['status'], 200);
        expect(record, endedAs('failed', reason: 'provider_timeout'));
        expectKeys(
          record,
          entry.key.startsWith('text,')
              ? failedAfterFirstKeys
              : failedAtProviderKeys,
        );
        rig.expectOneLinePerRequest();
      });
    }
  });

  group('a non-streamed 200 whose body is not a usable reply', () {
    final bodies = <String, String>{
      'invalid JSON': 'not json at all',
      'an error object': '{"error":{"message":"SECRET_PROVIDER_TEXT"}}',
      'no usage': '{"id":"chatcmpl-fake","choices":[]}',
    };
    for (final entry in bodies.entries) {
      test('${entry.key}: the usual 503, failed, reply_broken', () async {
        final rig = await RecordRig.open(
          script: [
            UpstreamBehavior.error(200, body: entry.value),
            _okReply,
          ],
          maxConcurrent: 1,
        );
        final response = await rig.post(
          chatPath,
          body: chatBody(),
          token: goodToken,
        );
        await expectUnavailable(response);

        final record = await rig.recordOf(response);
        expect(record['status'], 503);
        expect(record, endedAs('failed', reason: 'reply_broken'));
        expectKeys(record, failedAtProviderKeys);
        // Costs nothing, frees the slot, and the provider is not asked twice.
        expect(rig.upstream.requests, hasLength(1));
        expect(rig.spy.recordCalls, 0);
        expect(rig.spy.releaseCalls, 1);
        final next = await rig.post(
          chatPath,
          body: chatBody(),
          token: goodToken,
        );
        expect(next.statusCode, 200, reason: next.body);
        rig.expectOneLinePerRequest();
      });
    }

    test('invalid UTF-8: the usual 503, failed, reply_broken', () async {
      final rig = await RecordRig.open(
        httpClient: MockClient.streaming(
          (_, _) async => http.StreamedResponse(
            Stream.value([0x7b, 0xff, 0x7d]),
            200,
            headers: const {'content-type': 'application/json'},
          ),
        ),
        maxConcurrent: 1,
      );
      final response = await rig.post(
        chatPath,
        body: chatBody(),
        token: goodToken,
      );
      await expectUnavailable(response);
      final record = await rig.recordOf(response);
      expect(record, endedAs('failed', reason: 'reply_broken'));
      expectKeys(record, failedAtProviderKeys);
      expect(rig.spy.recordCalls, 0);
      expect(rig.spy.releaseCalls, 1);
    });
  });

  group('a call the provider does not accept', () {
    const secret = '{"error":{"message":"SECRET_UPSTREAM_BODY"}}';
    final refusals = <(String, UpstreamBehavior, FailureReason)>[
      (
        '401',
        UpstreamBehavior.error(401, body: secret),
        FailureReason.providerKey,
      ),
      (
        '403',
        UpstreamBehavior.error(403, body: secret),
        FailureReason.providerKey,
      ),
      (
        '402',
        UpstreamBehavior.error(402, body: secret),
        FailureReason.providerQuota,
      ),
      (
        '429, no credit left',
        UpstreamBehavior.error(
          429,
          body:
              '{"error":{"code":"insufficient_quota",'
              '"message":"SECRET_UPSTREAM_BODY"}}',
        ),
        FailureReason.providerQuota,
      ),
      (
        '429',
        UpstreamBehavior.error(429, body: secret),
        FailureReason.providerBusy,
      ),
      (
        '400',
        UpstreamBehavior.error(400, body: secret),
        FailureReason.providerRejected,
      ),
      (
        '500',
        UpstreamBehavior.error(500, body: secret),
        FailureReason.providerDown,
      ),
    ];
    for (final streamed in [false, true]) {
      final how = streamed ? 'streamed' : 'not streamed';
      for (final (status, behavior, reason) in refusals) {
        test('$how, $status: 503, failed, ${reason.wireName}', () async {
          final rig = await RecordRig.open(
            script: [behavior, _okReply],
            maxConcurrent: 1,
          );
          final response = await rig.post(
            chatPath,
            body: chatBody(stream: streamed),
            token: goodToken,
          );
          await expectUnavailable(response);

          final record = await rig.recordOf(response);
          expect(record, endedAs('failed', reason: reason.wireName));
          expectKeys(record, failedAtProviderKeys);
          expect(rig.upstream.requests, hasLength(1));
          expect(rig.spy.recordCalls, 0);
          expect(rig.spy.releaseCalls, 1);
          final next = await rig.post(
            chatPath,
            body: chatBody(),
            token: goodToken,
          );
          expect(next.statusCode, 200, reason: next.body);
          rig.expectOneLinePerRequest(secrets: const {'SECRET_UPSTREAM_BODY'});
        });
      }

      test('$how, no answer in time: 503, failed, provider_timeout', () async {
        final rig = await RecordRig.open(
          script: [UpstreamBehavior.stall(), _okReply],
          env: const {'UPSTREAM_TIMEOUT_SECONDS': '1'},
        );
        final response = await rig.post(
          chatPath,
          body: chatBody(stream: streamed),
          token: goodToken,
        );
        await expectUnavailable(response);
        final record = await rig.recordOf(response);
        expect(record, endedAs('failed', reason: 'provider_timeout'));
        expectKeys(record, failedAtProviderKeys);
        expect(rig.spy.releaseCalls, 1);
        rig.expectOneLinePerRequest();
      });
    }
  });
}

// User story 1: a rule of the relay refused the request. The reason is the
// code the app got, nothing the relay makes up.
void _ruleRefusals() {
  group('refused by a rule', () {
    test('an active kill switch', () async {
      final rig = await RecordRig.open(killActive: true);
      final response = await rig.post(
        chatPath,
        body: chatBody(),
        token: goodToken,
      );
      expect(response.statusCode, 503);
      final record = await rig.recordOf(response);
      expectRefused(record, response, code: 'assistant_disabled');
      expectKeys(record, refusedBeforeBodyKeys);
      expect(rig.spy.admitCalls, 0);
    });

    for (final (name, token) in [('no token', null), ('a bad token', 'bad')]) {
      test(name, () async {
        final rig = await RecordRig.open();
        final response = await rig.post(
          chatPath,
          body: chatBody(),
          token: token,
        );
        expect(response.statusCode, 401);
        final record = await rig.recordOf(response);
        expectRefused(record, response, code: 'unauthenticated');
        expectKeys(record, refusedBeforeBodyKeys);
        expect(record['userId'], isNull);
        rig.expectOneLinePerRequest();
      });
    }

    test('a user not on the allow list', () async {
      final rig = await RecordRig.open(
        allowlist: ConfigAllowlist.forIds({'someone-else'}),
      );
      final response = await rig.post(
        chatPath,
        body: chatBody(),
        token: goodToken,
      );
      expect(response.statusCode, 503);
      final record = await rig.recordOf(response);
      expectRefused(record, response, code: 'assistant_disabled');
      expectKeys(record, refusedBeforeBodyKeys);
      expect(record['userId'], 'user-a');
    });

    test('a declared body over the limit', () async {
      final rig = await RecordRig.open(maxRequestBytes: 1024);
      final answer = await rig.postDeclared(chatBody(), declared: 999999);
      expect(answer.status, 413);
      expect(errorCode(answer.body), 'request_too_large');
      final record = await rig.recordFor(answer.requestId!);
      expect(record, endedAs('refused', reason: 'request_too_large'));
      expectKeys(record, refusedBeforeBodyKeys);
      expect(rig.spy.admitCalls, 0);
    });

    test(
      'a declared body over the limit keeps a valid conversation id',
      () async {
        final rig = await RecordRig.open(maxRequestBytes: 1024);
        final answer = await rig.postDeclared(
          chatBody(),
          declared: 999999,
          headers: const {'x-shikkit-conversation-id': 'c1'},
        );
        expect(answer.status, 413);
        expect(errorCode(answer.body), 'request_too_large');
        final record = await rig.recordFor(answer.requestId!);
        expect(record, endedAs('refused', reason: 'request_too_large'));
        expect(record['conversationId'], 'c1');
        expectKeys(record, {...refusedBeforeBodyKeys, 'conversationId'});
        expect(rig.spy.admitCalls, 0);
        expect(record['userId'], isNull);
      },
    );

    test(
      'a declared body over the limit drops an invalid conversation id',
      () async {
        final rig = await RecordRig.open(maxRequestBytes: 1024);
        final answer = await rig.postDeclared(
          chatBody(),
          declared: 999999,
          headers: const {'x-shikkit-conversation-id': 'bad id!'},
        );
        expect(answer.status, 413);
        expect(errorCode(answer.body), 'request_too_large');
        final record = await rig.recordFor(answer.requestId!);
        expect(record, endedAs('refused', reason: 'request_too_large'));
        expect(record, isNot(contains('conversationId')));
        expectKeys(record, refusedBeforeBodyKeys);
        expect(rig.spy.admitCalls, 0);
        expect(record['userId'], isNull);
      },
    );

    test('a body over the limit as it is read', () async {
      final rig = await RecordRig.open(maxRequestBytes: 32);
      final response = await rig.post(
        chatPath,
        body: chatBody(content: 'x' * 80),
        token: goodToken,
      );
      expect(response.statusCode, 413);
      final record = await rig.recordOf(response);
      expectRefused(record, response, code: 'request_too_large');
      expectKeys(record, refusedBeforeBodyKeys);
      expect(rig.spy.admitCalls, 0);
    });

    group('a malformed body', () {
      for (final (name, body) in [
        ('not JSON', '{'),
        ('no message list', '{"model":"m"}'),
      ]) {
        test(name, () async {
          final rig = await RecordRig.open();
          final response = await rig.post(
            chatPath,
            body: body,
            token: goodToken,
          );
          expect(response.statusCode, 400);
          final record = await rig.recordOf(response);
          expectRefused(record, response, code: 'invalid_request');
          // A malformed body: no request value is guessed.
          expectKeys(record, refusedBeforeBodyKeys);
          expect(record, isNot(contains('request')));
          expect(rig.spy.admitCalls, 0);
        });
      }

      test('not UTF-8', () async {
        final rig = await RecordRig.open();
        final response = await rig.post(
          chatPath,
          body: [0x7b, 0xff, 0x7d],
          token: goodToken,
        );
        expect(response.statusCode, 400);
        expectRefused(await rig.recordOf(response), response);
        expect(rig.spy.admitCalls, 0);
      });
    });

    group('after admission, by a size rule', () {
      test('the input estimate is over the ceiling', () async {
        final rig = await RecordRig.open(env: const {'MAX_INPUT_TOKENS': '1'});
        final response = await rig.post(
          chatPath,
          body: chatBody(),
          token: goodToken,
        );
        expect(response.statusCode, 413);
        final record = await rig.recordOf(response);
        expectRefused(record, response, code: 'request_too_large');
        // Parsed before the rule refused it: the request is recorded.
        expectKeys(record, refusedAfterParsingKeys);
        expect(record['request'], 'message');
        expect(rig.spy.admitted, 1);
        expect(rig.spy.releaseCalls, 1);
        expect(rig.upstream.requests, isEmpty);
      });

      test('an invalid max_tokens', () async {
        final rig = await RecordRig.open();
        final response = await rig.post(
          chatPath,
          body:
              '{"messages":[{"role":"user","content":"hi"}],"max_tokens":"x"}',
          token: goodToken,
        );
        expect(response.statusCode, 400);
        expectRefused(await rig.recordOf(response), response);
        expectKeys(await rig.recordOf(response), refusedAfterParsingKeys);
        expect(rig.spy.releaseCalls, 1);
        expect(rig.upstream.requests, isEmpty);
      });
    });

    test('over the usage limit', () async {
      final rig = await RecordRig.open(limitTokens: 5);
      final first = await rig.post(
        chatPath,
        body: chatBody(),
        token: goodToken,
      );
      expect(first.statusCode, 200, reason: first.body);
      final second = await rig.post(
        chatPath,
        body: chatBody(),
        token: goodToken,
      );
      expect(second.statusCode, 429);

      final record = await rig.recordOf(second);
      expectRefused(record, second, code: 'usage_limit_reached');
      expectKeys(record, refusedAfterParsingKeys);
      expect(record['request'], 'message');
      expect(rig.upstream.requests, hasLength(1));
      rig.expectOneLinePerRequest();
    });

    test('too many simultaneous requests', () async {
      final rig = await RecordRig.open(
        script: [
          // The second frame lets the relay notice when the client closes.
          HoldUpstream(
            frames: [
              textFrame('hi'),
              textFrame(
                'later',
                delayBefore: const Duration(milliseconds: 300),
              ),
            ],
          ),
        ],
        maxConcurrent: 1,
      );
      final held = await rig.openChatStream(chatBody(stream: true));
      await _until(() => rig.spy.admitted == 1);

      final refused = await rig.post(
        chatPath,
        body: chatBody(),
        token: goodToken,
      );
      expect(refused.statusCode, 429);
      final record = await rig.recordOf(refused);
      expectRefused(record, refused, code: 'too_many_requests');
      expectKeys(record, refusedAfterParsingKeys);
      expect(record['request'], 'message');
      expect(rig.upstream.requests, hasLength(1));

      await held.closeNow();
      rig.expectOneLinePerRequest();
    });
  });
}

// User story 1: the token could not be checked, or the relay itself broke.
void _dependencyFailures() {
  group('a dependency of the chat request fails', () {
    test('the verifier throws: 503, failed, auth_unavailable', () async {
      final rig = await RecordRig.open(verifier: _ThrowingVerifier());
      final response = await rig.post(
        chatPath,
        body: chatBody(),
        token: goodToken,
      );
      expect(response.statusCode, 503);
      expect(errorCode(response.body), 'auth_unavailable');

      final record = await rig.recordOf(response);
      expect(record, endedAs('failed', reason: 'auth_unavailable'));
      expectKeys(record, refusedBeforeBodyKeys);
      expect(record['userId'], isNull);
      expect(rig.spy.admitCalls, 0);
      rig.expectOneLinePerRequest();
    });

    test('the store refuses to admit: 503, failed, relay_error', () async {
      final rig = await RecordRig.open(
        store: _AdmitThrowsStore(MemoryUsageStore()),
        maxConcurrent: 1,
      );
      final response = await rig.post(
        chatPath,
        body: chatBody(),
        token: goodToken,
      );
      await expectUnavailable(response);
      final record = await rig.recordOf(response);
      expect(record, endedAs('failed', reason: 'relay_error'));
      expectKeys(record, refusedAfterParsingKeys);
      expect(rig.upstream.requests, isEmpty);
      expect(rig.spy.releaseCalls, 0);
      rig.expectOneLinePerRequest();
    });

    for (final streamed in [false, true]) {
      final how = streamed ? 'streamed' : 'not streamed';
      test('the store cannot record after a $how reply: the reply stands, '
          'completed', () async {
        final rig = await RecordRig.open(
          store: _RecordThrowsStore(MemoryUsageStore()),
          script: streamed
              ? [_sse(finishedStream()), _okReply]
              : const [_okReply, _okReply],
          maxConcurrent: 1,
        );
        final response = await rig.post(
          chatPath,
          body: chatBody(stream: streamed),
          token: goodToken,
        );
        expect(response.statusCode, 200, reason: response.body);
        if (streamed) expect(response.body, contains('[DONE]'));

        final record = await rig.recordOf(response);
        expect(record, endedAs('completed'));
        expectKeys(record, completedNoConversationKeys);
        expect(rig.spy.recordCalls, 1);
        // The slot was freed in memory, so the user is not stuck.
        final next = await rig.post(
          chatPath,
          body: chatBody(),
          token: goodToken,
        );
        expect(next.statusCode, 200, reason: next.body);
        rig.expectOneLinePerRequest();
      });
    }

    test(
      'the client closes while its body is still arriving: stopped',
      () async {
        // The relay then refuses before the body was read, so it answers
        // by hand on a socket that is already gone. That write fails inside
        // the server with a null check, as it did before this change; the
        // guarded zone keeps it from failing the test, and nothing else
        // may escape.
        final zoneErrors = <Object>[];
        await runZonedGuarded(() async {
          final rig = await RecordRig.open();
          await rig.postTruncatedBody(chatBody());

          final record = await rig.recordAfter(0);
          expect(record['status'], 503);
          expect(record, endedAs('stopped'));
          // The body was never read: nothing of the request is known.
          expectKeys(record, alwaysKeys);
          expect(rig.spy.admitCalls, 0);
          expect(rig.upstream.requests, isEmpty);
          rig.expectOneLinePerRequest();
          await rig.close();
        }, (Object error, StackTrace stack) => zoneErrors.add(error));
        expect(
          zoneErrors.where((error) => error is! TypeError),
          isEmpty,
          reason: 'unexpected errors: $zoneErrors',
        );
      },
    );
  });
}

// Requests that are not the chat POST. How they ended follows their status.
void _otherPaths() {
  group('a path that is not the chat POST', () {
    final notFound = <String, (String, String)>{
      'GET an unknown path': ('GET', '/nope'),
      'DELETE an unknown path': ('DELETE', '/nope'),
      'PUT the chat path': ('PUT', chatPath),
      'GET the chat path': ('GET', chatPath),
      'POST the health path': ('POST', '/healthz'),
      'POST the allowances path': ('POST', allowancesPath),
    };
    for (final entry in notFound.entries) {
      test('${entry.key}: refused with no reason', () async {
        final (method, path) = entry.value;
        final rig = await RecordRig.open();
        final response = await rig.send(method, path);
        expect(response.statusCode, anyOf(404, 405));
        final record = await rig.recordOf(response);
        expect(record['status'], response.statusCode);
        expect(record, endedAs('refused'));
        expectKeys(record, otherPathKeys);
        expect(record['request'], 'other');
        rig.expectOneLinePerRequest();
      });
    }

    final completed = <String, Future<http.Response> Function(RecordRig)>{
      'GET the health path': (rig) => rig.get('/healthz'),
      'GET the allowances path with a token': (rig) => rig.get(
        allowancesPath,
        headers: const {'authorization': 'Bearer $goodToken'},
      ),
      'a preflight from an allowed origin': (rig) => rig.send(
        'OPTIONS',
        chatPath,
        headers: const {'origin': 'https://app.example'},
      ),
      'POST a report to the events path': (rig) => rig.post(
        eventsPath,
        body: '{"events":[{"id":"e"}]}',
        token: goodToken,
      ),
    };
    for (final entry in completed.entries) {
      test('${entry.key}: completed', () async {
        final rig = await RecordRig.open(
          env: const {'CORS_ALLOWED_ORIGINS': 'https://app.example'},
        );
        final response = await entry.value(rig);
        expect(response.statusCode, anyOf(200, 202, 204));
        final record = await rig.recordOf(response);
        expect(record['status'], response.statusCode);
        expect(record, endedAs('completed'));
        expectKeys(record, otherPathKeys);
        expect(record['request'], 'other');
        rig.expectOneLinePerRequest();
      });
    }

    final refused =
        <String, (Future<http.Response> Function(RecordRig), String)>{
          'the allowances path without a token': (
            (rig) => rig.get(allowancesPath),
            'unauthenticated',
          ),
          'a preflight from another origin': (
            (rig) => rig.send(
              'OPTIONS',
              chatPath,
              headers: const {'origin': 'https://elsewhere.example'},
            ),
            // No error body, so no code.
            '',
          ),
          'the events path without a token': (
            (rig) => rig.post(eventsPath, body: '{"events":[]}'),
            'unauthenticated',
          ),
          'the events path with a malformed report': (
            (rig) =>
                rig.post(eventsPath, body: '{"events":[]}', token: goodToken),
            'invalid_request',
          ),
        };
    for (final entry in refused.entries) {
      final (send, code) = entry.value;
      test('${entry.key}: refused with the answer\'s code', () async {
        final rig = await RecordRig.open(
          env: const {'CORS_ALLOWED_ORIGINS': 'https://app.example'},
        );
        final response = await send(rig);
        final record = await rig.recordOf(response);
        expect(record['status'], response.statusCode);
        expect(record, endedAs('refused', reason: code.isEmpty ? null : code));
        expectKeys(record, code.isEmpty ? otherPathKeys : otherPathRefusedKeys);
        expect(record['request'], 'other');
        rig.expectOneLinePerRequest();
      });
    }

    group('a dependency fails off the chat path: refused with the code', () {
      // Even a failure there is `request: other`: it cannot be taken for a
      // chat request.
      Future<void> expectOther(http.Response response, RecordRig rig) async {
        final record = await rig.recordOf(response);
        expect(record['request'], 'other');
        expectKeys(record, otherPathRefusedKeys);
      }

      test('the verifier throws on the allowances path', () async {
        final rig = await RecordRig.open(verifier: _ThrowingVerifier());
        final response = await rig.get(
          allowancesPath,
          headers: const {'authorization': 'Bearer $goodToken'},
        );
        expect(response.statusCode, 503);
        expectRefused(await rig.recordOf(response), response);
        await expectOther(response, rig);
      });

      test('the verifier throws on the events path', () async {
        final rig = await RecordRig.open(verifier: _ThrowingVerifier());
        final response = await rig.post(
          eventsPath,
          body: '{"events":[{"id":"e"}]}',
          token: goodToken,
        );
        expect(response.statusCode, 503);
        expectRefused(await rig.recordOf(response), response);
        await expectOther(response, rig);
      });

      test('the logger throws while writing an activity line', () async {
        final rig = await RecordRig.open(
          onLine: (line) {
            if (line.contains('"record":"activity"')) {
              throw StateError('logger is down');
            }
          },
        );
        final response = await rig.post(
          eventsPath,
          body: _report,
          token: goodToken,
        );
        // The answer is what it always was; the record says how it ended.
        expect(response.statusCode, 503);
        expectRefused(await rig.recordOf(response), response);
        await expectOther(response, rig);
      });
    });
  });
}

// A report of one valid activity event, so the relay writes an activity
// line.
const _report =
    '{"events":[{"id":"e1","type":"turn","conversation_id":"c1","age_ms":5}]}';

// No content and no secret reaches the log, wherever it was planted.
void _noContent() {
  const marker = 'SECRET_MARKER_7f3a';

  /// No log line of [rig] holds [marker], the token, the provider key or the
  /// `authorization` header name.
  void expectNoSecrets(RecordRig rig) {
    expect(rig.logs, isNotEmpty);
    for (final line in rig.logs) {
      for (final forbidden in [
        marker,
        goodToken,
        _providerKey,
        'authorization',
      ]) {
        expect(
          line.contains(forbidden),
          isFalse,
          reason: 'log line contains "$forbidden": $line',
        );
      }
    }
  }

  test('planted marker text reaches no log line', () async {
    // In a message.
    final messageRig = await RecordRig.open();
    final messageResponse = await messageRig.post(
      chatPath,
      body: chatBody(content: marker),
      token: goodToken,
    );
    expect(messageResponse.statusCode, 200, reason: messageResponse.body);
    expect(messageRig.upstream.requests.single.body, contains(marker));
    expectNoSecrets(messageRig);

    // In a reply: streamed text the app receives unchanged.
    final replyRig = await RecordRig.open(
      script: [
        _sse([textFrame(marker), finishFrame('stop')]),
      ],
    );
    final replyResponse = await replyRig.post(
      chatPath,
      body: chatBody(stream: true),
      token: goodToken,
    );
    expect(replyResponse.statusCode, 200, reason: replyResponse.body);
    expect(replyResponse.body, contains(marker));
    expectNoSecrets(replyRig);

    // In tool arguments.
    final argumentsRig = await RecordRig.open(
      script: [
        askingReply(
          streamed: false,
          calls: [callPiece('call_1', name: 'add_item', arguments: marker)],
          finishReason: 'tool_calls',
          text: null,
        ),
      ],
    );
    final argumentsResponse = await argumentsRig.post(
      chatPath,
      body: askingBody(
        messages: const [
          {'role': 'user', 'content': 'do it'},
        ],
        toolNames: offered,
      ),
      token: goodToken,
    );
    expect(argumentsResponse.statusCode, 200, reason: argumentsResponse.body);
    expect(argumentsResponse.body, contains(marker));
    expectNoSecrets(argumentsRig);

    // In a tool result.
    final resultRig = await RecordRig.open();
    final resultResponse = await resultRig.post(
      chatPath,
      body: askingBody(
        messages: [
          {'role': 'user', 'content': 'do it'},
          const {
            'role': 'assistant',
            'content': null,
            'tool_calls': [
              {
                'type': 'function',
                'id': 'call_1',
                'function': {'name': 'add_item', 'arguments': '{}'},
              },
            ],
          },
          {'role': 'tool', 'tool_call_id': 'call_1', 'content': marker},
        ],
        toolNames: offered,
      ),
      token: goodToken,
    );
    expect(resultResponse.statusCode, 200, reason: resultResponse.body);
    expect(resultRig.upstream.requests.single.body, contains(marker));
    expectNoSecrets(resultRig);

    // In an action name the request did not offer.
    final nameRig = await RecordRig.open(
      script: [
        askingReply(
          streamed: true,
          calls: [callPiece('call_1', name: marker, index: 0)],
          finishReason: 'tool_calls',
          text: null,
        ),
      ],
    );
    final nameResponse = await nameRig.post(
      chatPath,
      body: askingBody(
        messages: const [
          {'role': 'user', 'content': 'do it'},
        ],
        toolNames: offered,
        stream: true,
      ),
      token: goodToken,
    );
    expect(nameResponse.statusCode, 200, reason: nameResponse.body);
    expect(nameResponse.body, contains(marker));
    expectNoSecrets(nameRig);

    // In a provider error body: 429 is the one whose body is read.
    final errorBodyRig = await RecordRig.open(
      script: [
        UpstreamBehavior.error(
          429,
          body: '{"error":{"code":"insufficient_quota","message":"$marker"}}',
        ),
        _okReply,
      ],
      maxConcurrent: 1,
    );
    final errorBodyResponse = await errorBodyRig.post(
      chatPath,
      body: chatBody(),
      token: goodToken,
    );
    await expectUnavailable(errorBodyResponse);
    expectNoSecrets(errorBodyRig);

    // In a provider error inside a stream.
    final streamErrorRig = await RecordRig.open(
      script: [
        _sse([
          textFrame('hi'),
          UpstreamFrame({
            'error': {'message': marker, 'code': marker},
          }),
        ]),
      ],
    );
    final streamErrorResponse = await streamErrorRig.post(
      chatPath,
      body: chatBody(stream: true),
      token: goodToken,
    );
    expect(
      streamErrorResponse.statusCode,
      200,
      reason: streamErrorResponse.body,
    );
    expectNoSecrets(streamErrorRig);

    // An unexpected failure whose exception text carries the marker.
    final failureRig = await RecordRig.open(
      store: _AdmitThrowsStore(MemoryUsageStore(), message: marker),
      maxConcurrent: 1,
    );
    final failureResponse = await failureRig.post(
      chatPath,
      body: chatBody(),
      token: goodToken,
    );
    await expectUnavailable(failureResponse);
    final failureRecord = await failureRig.recordOf(failureResponse);
    expect(failureRecord, endedAs('failed', reason: 'relay_error'));
    expectNoSecrets(failureRig);
  });
}

// The line itself.
void _writingTheLine() {
  group('writing the line', () {
    for (final streamed in [false, true]) {
      final how = streamed ? 'streamed' : 'not streamed';
      test('a logger that throws does not change a $how answer', () async {
        final rig = await RecordRig.open(
          script: streamed
              ? [_sse(finishedStream()), _sse(finishedStream())]
              : const [_okReply, _okReply],
          onLine: (_) => throw StateError('logger is down'),
        );
        final response = await rig.post(
          chatPath,
          body: chatBody(stream: streamed),
          token: goodToken,
        );
        expect(response.statusCode, 200, reason: response.body);
        if (streamed) {
          expect('[DONE]'.allMatches(response.body), hasLength(1));
        } else {
          expect(response.body, contains('"content":"ok"'));
        }
        // The relay keeps serving.
        final next = await rig.post(
          chatPath,
          body: chatBody(stream: streamed),
          token: goodToken,
        );
        expect(next.statusCode, 200, reason: next.body);
      });
    }

    test('time is the clock at arrival, UTC, ISO 8601', () async {
      final instant = DateTime.utc(2026, 12, 26, 10, 15, 2, 114);
      // The same instant, as a local time and with a non-zero fraction.
      final local = DateTime.fromMicrosecondsSinceEpoch(
        instant.microsecondsSinceEpoch + 7,
        isUtc: false,
      );
      final rig = await RecordRig.open(clock: () => local);
      final refused = await rig.post(chatPath, body: chatBody());
      final response = await rig.post(
        chatPath,
        body: chatBody(),
        token: goodToken,
      );
      expect(response.statusCode, 200);

      final expected = DateTime.fromMicrosecondsSinceEpoch(
        instant.microsecondsSinceEpoch + 7,
        isUtc: true,
      ).toIso8601String();
      expect((await rig.recordOf(refused))['time'], expected);
      expect((await rig.recordOf(response))['time'], expected);
      expect(rig.records, hasLength(2));
    });
  });
}

/// A stream the fake provider serves with no usage chunk and no end marker
/// of its own: [frames] holds everything the provider sends.
UpstreamBehavior _sse(List<UpstreamFrame> frames, {bool done = false}) =>
    UpstreamBehavior.sse(frames: frames, done: done);

// User story 3: what the request used and how fast the reply was.
void _whatItUsed() {
  /// A usage object with nine prompt tokens whose
  /// `prompt_tokens_details.cached_tokens` is [cached].
  Map<String, Object?> usageWith(Object? cached) => {
    'prompt_tokens': 9,
    'completion_tokens': 4,
    'prompt_tokens_details': {'cached_tokens': cached},
  };

  /// A finished reply that says [cached] of its nine prompt tokens were
  /// read from the cache: streamed or not.
  UpstreamBehavior replyWithCache(Object? cached, {required bool streamed}) {
    return streamed
        ? _sse([
            textFrame('hi'),
            finishFrame('stop'),
            UpstreamFrame({
              'id': 'chatcmpl-fake',
              'object': 'chat.completion.chunk',
              'choices': <Object?>[],
              'usage': usageWith(cached),
            }),
          ], done: true)
        : UpstreamBehavior.error(
            200,
            body: completionBody(
              finishReason: 'stop',
              usage: usageWith(cached),
            ),
          );
  }

  group('model: the one the relay forwards with', () {
    for (final streamed in [false, true]) {
      final how = streamed ? 'streamed' : 'not streamed';
      test('$how: the configured one, not the one the caller sent', () async {
        final rig = await RecordRig.open(
          script: streamed ? [_sse(finishedStream())] : const [_okReply],
        );
        final (response, record) = await chat(rig, streamed: streamed);
        expect(response.statusCode, 200, reason: response.body);
        expectCompleted(record, completedTextKeys);
        expect(record['model'], 'server-model');
        // The caller asked for another one; it reaches neither the log nor
        // the provider.
        for (final line in rig.logs) {
          expect(line, isNot(contains('client-model')));
        }
        final sent = jsonDecode(rig.upstream.requests.single.body) as Map;
        expect(sent['model'], 'server-model');
      });
    }

    test(
      'present from the moment the provider is called, also when it fails',
      () async {
        final rig = await RecordRig.open(
          script: [UpstreamBehavior.error(500), _okReply],
          maxConcurrent: 1,
        );
        final (response, record) = await chat(rig);
        await expectUnavailable(response);
        expect(record, endedAs('failed', reason: 'provider_down'));
        expectKeys(record, {...failedAtProviderKeys, 'conversationId'});
        expect(record['model'], 'server-model');
      },
    );

    test('absent when the provider was not called', () async {
      // Refused before the body was read, then by the usage limit after it
      // was parsed: neither reaches the provider.
      final rig = await RecordRig.open(limitTokens: 5, killActive: true);
      final disabled = await rig.post(
        chatPath,
        body: chatBody(),
        token: goodToken,
      );
      final first = await rig.recordOf(disabled);
      expectKeys(first, refusedBeforeBodyKeys);

      rig.killSwitch.active = false;
      final ok = await rig.post(chatPath, body: chatBody(), token: goodToken);
      expect(ok.statusCode, 200, reason: ok.body);
      final limited = await rig.post(
        chatPath,
        body: chatBody(),
        token: goodToken,
      );
      expect(limited.statusCode, 429);
      final record = await rig.recordOf(limited);
      expectKeys(record, refusedAfterParsingKeys);
      for (final line in [first, record]) {
        expect(line, isNot(contains('model')));
      }
      expect(rig.upstream.requests, hasLength(1));
    });
  });

  group(
    'cachedTokens: the part of the prompt the provider read from its cache',
    () {
      final reported = <String, Object?>{
        'none (zero)': 0,
        'part of the prompt': 6,
        'the whole prompt': 9,
      };
      for (final streamed in [false, true]) {
        final how = streamed ? 'streamed' : 'not streamed';
        for (final entry in reported.entries) {
          test('$how, cached ${entry.key}', () async {
            final rig = await RecordRig.open(
              script: [replyWithCache(entry.value, streamed: streamed)],
            );
            final (_, record) = await chat(rig, streamed: streamed);
            expectCompleted(record, {...completedTextKeys, 'cachedTokens'});
            expect(record['promptTokens'], 9);
            expect(record['cachedTokens'], entry.value);
          });
        }
      }

      final invalid = <String, Object?>{
        'negative': -1,
        'more than the prompt tokens': 10,
        'a string': '6',
        'a fraction': 6.5,
        'a boolean': true,
        'an object': <Object?, Object?>{},
      };
      for (final streamed in [false, true]) {
        final how = streamed ? 'streamed' : 'not streamed';
        for (final entry in invalid.entries) {
          test('$how, cached ${entry.key}: absent, not zero', () async {
            final rig = await RecordRig.open(
              script: [replyWithCache(entry.value, streamed: streamed)],
            );
            final (_, record) = await chat(rig, streamed: streamed);
            expectCompleted(record, completedTextKeys);
          });
        }
      }

      final notReported = <String, Map<String, Object?>>{
        'not reported': {'prompt_tokens': 9, 'completion_tokens': 4},
        'a details field that is not an object': {
          'prompt_tokens': 9,
          'completion_tokens': 4,
          'prompt_tokens_details': 'none',
        },
        'reported outside the details object': {
          'prompt_tokens': 9,
          'completion_tokens': 4,
          'cached_tokens': 6,
        },
      };
      for (final streamed in [false, true]) {
        final how = streamed ? 'streamed' : 'not streamed';
        for (final entry in notReported.entries) {
          test('$how, ${entry.key}: absent, not zero', () async {
            final rig = await RecordRig.open(
              script: [
                streamed
                    ? _sse([
                        textFrame('hi'),
                        finishFrame('stop'),
                        UpstreamFrame({
                          'id': 'chatcmpl-fake',
                          'object': 'chat.completion.chunk',
                          'choices': <Object?>[],
                          'usage': entry.value,
                        }),
                      ], done: true)
                    : UpstreamBehavior.error(
                        200,
                        body: completionBody(
                          finishReason: 'stop',
                          usage: entry.value,
                        ),
                      ),
              ],
            );
            final (_, record) = await chat(rig, streamed: streamed);
            expectCompleted(record, completedTextKeys);
          });
        }
      }

      test(
        'counts that were estimated: absent, even when the object has one',
        () async {
          // The usage chunk carries a cache count, but counts the relay cannot
          // take: the tokens are estimated, so the count is not beside them.
          final rig = await RecordRig.open(
            script: [
              _sse([
                textFrame('hi'),
                finishFrame('stop'),
                UpstreamFrame(
                  RawEvent(
                    'data: {"id":"chatcmpl-fake","object":"chat.completion.chunk",'
                    '"choices":[],"usage":{"prompt_tokens":"9",'
                    '"completion_tokens":4,'
                    '"prompt_tokens_details":{"cached_tokens":6}}}\n\n',
                  ),
                ),
              ], done: true),
            ],
          );
          final (response, record) = await chat(rig, streamed: true);
          expect(response.body, contains('[DONE]'));
          expect(record['status'], 200);
          expect(record, endedAs('completed'));
          expectKeys(record, completedTextKeys);
          expect(record['estimated'], isTrue);
        },
      );
    },
  );

  group('firstMs: the time to the first text or call', () {
    const delay = Duration(milliseconds: 250);

    test('streamed, text that comes late', () async {
      final rig = await RecordRig.open(
        script: [
          UpstreamBehavior.sse(
            frames: [
              textFrame('hi', delayBefore: delay),
              finishFrame('stop'),
            ],
            promptTokens: 3,
            completionTokens: 2,
          ),
        ],
      );
      final (_, record) = await chat(rig, streamed: true);
      expectCompleted(record, completedTextKeys);
      expect(record['firstMs'], greaterThanOrEqualTo(200));
      expect(record['firstMs'], lessThanOrEqualTo(record['latencyMs'] as int));
    });

    test('streamed, a first tool call and no text', () async {
      // The call is the first frame, and it comes late.
      final call = callPiece('call_1', name: 'add_item', index: 0);
      final rig = await RecordRig.open(
        script: [
          UpstreamBehavior.sse(
            frames: [
              UpstreamFrame(callFrame(call).data, delayBefore: delay),
              finishFrame('tool_calls'),
            ],
            promptTokens: 3,
            completionTokens: 2,
          ),
        ],
      );
      final (_, record) = await chat(rig, streamed: true);
      expectCompleted(record, {...completedTextKeys, 'actions'});
      expect(record['firstMs'], greaterThanOrEqualTo(200));
      expect(record['firstMs'], lessThanOrEqualTo(record['latencyMs'] as int));
    });

    test('streamed, an empty content string does not set it', () async {
      final rig = await RecordRig.open(
        script: [
          UpstreamBehavior.sse(
            frames: [
              textFrame('', delayBefore: delay),
              textFrame('hi', delayBefore: delay),
              finishFrame('stop'),
            ],
            promptTokens: 3,
            completionTokens: 2,
          ),
        ],
      );
      final (_, record) = await chat(rig, streamed: true);
      expectCompleted(record, completedTextKeys);
      // The first text is the second frame, after both waits.
      expect(record['firstMs'], greaterThanOrEqualTo(450));
    });

    test('not streamed: when the body was read', () async {
      final rig = await RecordRig.open(
        httpClient: MockClient.streaming((_, _) async {
          await Future<void>.delayed(delay);
          return http.StreamedResponse(
            Stream.value(utf8.encode(completionBody(finishReason: 'stop'))),
            200,
            headers: const {'content-type': 'application/json'},
          );
        }),
      );
      final (_, record) = await chat(rig);
      expectCompleted(record, completedTextKeys);
      expect(record['firstMs'], greaterThanOrEqualTo(200));
      expect(record['firstMs'], lessThanOrEqualTo(record['latencyMs'] as int));
    });

    for (final streamed in [false, true]) {
      final how = streamed ? 'streamed' : 'not streamed';
      test('$how, a reply with neither text nor a call: absent', () async {
        final rig = await RecordRig.open(
          script: [
            streamed
                ? UpstreamBehavior.sse(
                    frames: [finishFrame('content_filter')],
                    promptTokens: 9,
                    completionTokens: 4,
                  )
                : UpstreamBehavior.error(
                    200,
                    body: completionBody(
                      finishReason: 'content_filter',
                      message: {'content': ''},
                    ),
                  ),
          ],
        );
        final (_, record) = await chat(rig, streamed: streamed);
        expectCompleted(record, without(completedTextKeys, 'firstMs'));
        expect(record['ending'], 'filtered');
      });
    }
  });

  test('the five rows of the contract, each with exactly its keys', () async {
    final rig = await RecordRig.open(
      script: [
        // The stopped reply: the later frame tells the relay the client is
        // gone. Then the completed streamed one.
        HoldUpstream(
          frames: [
            textFrame('hi'),
            textFrame('later', delayBefore: const Duration(milliseconds: 300)),
          ],
        ),
        _sse(finishedStream()),
      ],
    );

    // Another path, status below 400.
    final health = await rig.get('/healthz');
    expectKeys(await rig.recordOf(health), otherPathKeys);
    // Another path, refused with an error code.
    final noToken = await rig.post(eventsPath, body: '{"events":[]}');
    expectKeys(await rig.recordOf(noToken), otherPathRefusedKeys);
    // Refused before the body was read.
    final refused = await rig.post(chatPath, body: chatBody());
    expectKeys(await rig.recordOf(refused), refusedBeforeBodyKeys);
    // Stopped after the first text, streamed, no finish reason yet.
    final reply = await rig.openChatStream(chatBody(stream: true));
    await reply.readUntil(until: (text) => text.contains('hi'));
    expectKeys(await rig.recordFor(reply.requestId), stoppedAfterFirstTextKeys);
    // A completed text message, streamed, with a valid conversation id.
    final done = await rig.post(
      chatPath,
      body: chatBody(stream: true),
      headers: const {'x-shikkit-conversation-id': 'c1'},
      token: goodToken,
    );
    expect(done.statusCode, 200, reason: done.body);
    expectKeys(await rig.recordOf(done), completedTextKeys);
    rig.expectOneLinePerRequest();
  });
}
