import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// `error.type` for a proxy wire `error.code`.
///
/// The contract example maps `usage_limit_reached` to `usage_limit`: a
/// trailing `_reached` is removed. Every other code is its own type.
String proxyErrorType(String code) {
  const suffix = '_reached';
  if (code.endsWith(suffix) && code.length > suffix.length) {
    return code.substring(0, code.length - suffix.length);
  }
  return code;
}

/// OpenAI-shaped proxy error body from `contracts/proxy-wire.md`.
///
/// Sets `Retry-After` when [retryAfter] is given, and `error.reset_at` as
/// ISO-8601 UTC when [resetAt] is given.
http.Response proxyError({
  required int status,
  required String code,
  required String message,
  DateTime? resetAt,
  int? retryAfter,
}) {
  final error = <String, Object?>{
    'code': code,
    'type': proxyErrorType(code),
    'message': message,
  };
  if (resetAt != null) {
    error['reset_at'] = _iso8601Utc(resetAt);
  }
  return http.Response(
    jsonEncode({'error': error}),
    status,
    headers: {
      'content-type': 'application/json',
      if (retryAfter != null) 'retry-after': '$retryAfter',
    },
  );
}

/// Non-streaming chat completion in the shape
/// [OpenAiCompatibleProvider] parses.
///
/// [toolCalls] entries are placed on `choices[0].message.tool_calls` as
/// given. Each call should be a map with `id`, `type`, and `function`
/// (`name`, `arguments` string), which is what the provider's parser reads.
http.Response okCompletion({
  String? text,
  List<Object?>? toolCalls,
  required int promptTokens,
  required int completionTokens,
}) {
  final message = <String, Object?>{'content': text};
  if (toolCalls != null) {
    message['tool_calls'] = toolCalls;
  }
  final finishReason = toolCalls != null && toolCalls.isNotEmpty
      ? 'tool_calls'
      : 'stop';
  return http.Response(
    jsonEncode({
      'choices': [
        {'finish_reason': finishReason, 'message': message},
      ],
      'usage': {
        'prompt_tokens': promptTokens,
        'completion_tokens': completionTokens,
      },
    }),
    200,
    headers: const {'content-type': 'application/json'},
  );
}

/// One request observed by [RecordingClient].
class RecordedRequest {
  /// Captures the request line, headers, and decoded body.
  const RecordedRequest({
    required this.method,
    required this.url,
    required this.headers,
    required this.body,
  });

  /// HTTP method, such as `POST`.
  final String method;

  /// Absolute request URL.
  final Uri url;

  /// Headers as the client sent them.
  final Map<String, String> headers;

  /// UTF-8 request body.
  final String body;
}

/// [http.Client] that records each request, then forwards it.
///
/// Construct it with [RecordingClient.handler] or [RecordingClient.streaming]
/// the same way tests construct `MockClient`. The recorded body is copied
/// onto a new [http.Request] before the inner client sees it.
class RecordingClient extends http.BaseClient {
  /// Records requests, then forwards them to [inner].
  RecordingClient(http.Client inner) : _inner = inner;

  /// Records requests handled by a [MockClient] response callback.
  RecordingClient.handler(MockClientHandler handler)
    : _inner = MockClient(handler);

  /// Records requests handled by a [MockClient.streaming] callback.
  RecordingClient.streaming(MockClientStreamHandler handler)
    : _inner = MockClient.streaming(handler);

  final http.Client _inner;

  /// Requests in send order.
  final List<RecordedRequest> requests = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final method = request.method;
    final url = request.url;
    final headers = Map<String, String>.from(request.headers);
    final followRedirects = request.followRedirects;
    final maxRedirects = request.maxRedirects;
    final persistentConnection = request.persistentConnection;
    final bytes = await request.finalize().toBytes();
    requests.add(
      RecordedRequest(
        method: method,
        url: url,
        headers: headers,
        body: utf8.decode(bytes, allowMalformed: true),
      ),
    );
    final forwarded = http.Request(method, url)
      ..followRedirects = followRedirects
      ..maxRedirects = maxRedirects
      ..persistentConnection = persistentConnection
      ..headers.addAll(headers)
      ..bodyBytes = bytes;
    return _inner.send(forwarded);
  }

  @override
  void close() {
    _inner.close();
  }
}

/// UTC timestamp matching the contract example (`2026-10-18T00:00:00Z`).
///
/// Fractional seconds are kept when the instant is not whole seconds.
String _iso8601Utc(DateTime time) {
  final utc = time.toUtc();
  final text = utc.toIso8601String();
  if (utc.millisecond == 0 && utc.microsecond == 0) {
    return text.replaceFirst('.000Z', 'Z');
  }
  return text;
}
