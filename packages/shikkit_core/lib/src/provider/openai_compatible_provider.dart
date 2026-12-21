import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'agent_provider.dart';
import 'messages.dart';
import 'provider_config.dart';
import 'provider_failure.dart';
import 'sse_parser.dart';

/// Developer-facing failure from a provider call.
///
/// [message] is for logs and debugging. It is not text to show a person using
/// the host app.
class ProviderException implements Exception {
  /// Creates a provider failure.
  ProviderException(
    this.message, {
    this.statusCode,
    this.cause,
    this.failure = const ProviderFailure(ProviderFailureKind.unavailable),
  });

  /// What went wrong, including HTTP status text or the transport error.
  final String message;

  /// Classified failure. Existing throw sites stay [ProviderFailureKind.unavailable].
  final ProviderFailure failure;

  /// HTTP status when the provider responded with an error status.
  final int? statusCode;

  /// Underlying timeout, transport, or decode error.
  final Object? cause;

  @override
  String toString() {
    final code = statusCode == null ? '' : ' (HTTP $statusCode)';
    return 'ProviderException$code: $message';
  }
}

const String _directModeWarningDebug =
    'Direct API key mode is unsafe for production because the key ships inside the app.\n'
    'Use ProviderConfig.proxy. See docs/proxy-mode.md.';

const String _directModeWarningRelease =
    '$_directModeWarningDebug\n'
    'The key can be extracted from the shipped app, and anyone who extracts it spends your money.';

String _directModeWarning(bool isReleaseBuild) {
  return isReleaseBuild ? _directModeWarningRelease : _directModeWarningDebug;
}

bool _processDirectModeWarningEmitted = false;

/// Chat completions client for an OpenAI-compatible HTTP endpoint.
class OpenAiCompatibleProvider implements StreamingAgentProvider {
  /// Creates a provider.
  ///
  /// Pass [client] in tests. [warningSink] receives the direct-mode warning;
  /// when it is omitted the warning is printed once per process.
  ///
  /// [isReleaseBuild] is a test override for `dart.vm.product`. When it is
  /// omitted or null, the warning uses
  /// `const bool.fromEnvironment('dart.vm.product')`.
  OpenAiCompatibleProvider(
    this.config, {
    http.Client? client,
    void Function(String message)? warningSink,
    this.timeout = const Duration(seconds: 60),
    bool? isReleaseBuild = const bool.fromEnvironment('dart.vm.product'),
  }) : _client = client ?? http.Client(),
       _warningSink = warningSink,
       _isReleaseBuild =
           isReleaseBuild ?? const bool.fromEnvironment('dart.vm.product');

  /// Connection settings.
  final ProviderConfig config;

  /// How long one completion may take before it fails.
  final Duration timeout;

  final http.Client _client;
  final void Function(String message)? _warningSink;
  final bool _isReleaseBuild;
  var _instanceWarningEmitted = false;

  @override
  Future<ModelResponse> complete(ModelRequest request) async {
    _warnDirectMode();
    final encoded = jsonEncode(
      _completionBody(request, model: config.model, stream: false),
    );
    var response = await _post(encoded, refresh: false);
    if (_retryUnauthorized(response.statusCode)) {
      response = await _post(encoded, refresh: true);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _httpFailure(response.statusCode, response.body, response.headers);
    }
    try {
      return _parseResponse(
        response.body,
        relayRequestId: _relayRequestId(response.headers),
      );
    } on ProviderException catch (error) {
      throw ProviderException(
        error.message,
        statusCode: error.statusCode,
        cause: error.cause ?? error,
        failure: const ProviderFailure(ProviderFailureKind.unavailable),
      );
    }
  }

  @override
  Stream<ModelStreamEvent> completeStream(
    ModelRequest request, {
    Future<void>? abort,
  }) async* {
    _warnDirectMode();
    final encoded = jsonEncode(
      _completionBody(request, model: config.model, stream: true),
    );
    var abortState = _RequestAbort(abort);
    var streamed = await _openStream(encoded, abortState, refresh: false);
    if (streamed == null) {
      // The caller aborted while the request was opening; end without an
      // error so the cancelled stream unwinds cleanly.
      return;
    }
    if (_retryUnauthorized(streamed.statusCode)) {
      final drained = await _readBodyBounded(streamed, abortState);
      // The caller aborted while the body was being read; end as a cancel,
      // not an error (FR-008).
      if (drained == null) return;
      // The drained response is fully read: releasing its trigger frees the
      // abort listeners without touching the connection. The retry is its
      // own request: fresh completer, timer, trigger, and header-received
      // time.
      abortState = _RequestAbort(abort);
      streamed = await _openStream(encoded, abortState, refresh: true);
      if (streamed == null) return;
    }

    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      final errorBody = await _readBodyBounded(streamed, abortState);
      if (errorBody == null) return;
      throw _httpFailure(streamed.statusCode, errorBody, streamed.headers);
    }

    final text = StringBuffer();
    final calls = <int, _StreamToolCall>{};
    String? finishReason;
    ModelUsage? usage;
    var sawDone = false;
    try {
      await for (final payload in SseParser().parse(
        _withIdleTimeout(streamed.stream, timeout),
      )) {
        if (payload == '[DONE]') {
          sawDone = true;
          break;
        }
        final decoded = _decodeChunk(payload);
        if (decoded['error'] != null) {
          // Error wins over choices: a frame carrying both fails the turn.
          throw ProviderException(
            'Provider stream reported an error frame.',
            failure: classifyErrorFrameWithFallback(
              decoded,
              headers: streamed.headers,
              receivedAt: abortState.receivedAt,
            ),
          );
        }
        final choices = decoded['choices'];
        if (choices is List && choices.isNotEmpty) {
          final choice = choices.first;
          if (choice is! Map) {
            throw ProviderException(
              'Provider response choice must be an object.',
            );
          }
          final delta = choice['delta'];
          if (delta is Map) {
            final content = delta['content'];
            if (content is String && content.isNotEmpty) {
              text.write(content);
              yield ModelTextDelta(content);
            } else if (content != null && content is! String) {
              throw ProviderException(
                'Provider response content must be a string.',
              );
            }
            final rawCalls = delta['tool_calls'];
            if (rawCalls != null) {
              if (rawCalls is! List) {
                throw ProviderException(
                  'Provider response tool_calls must be a list.',
                );
              }
              for (final rawCall in rawCalls) {
                _absorbToolDelta(calls, rawCall);
              }
            }
          }
          final reason = choice['finish_reason'];
          if (reason != null) {
            if (reason is! String) {
              throw ProviderException(
                'Provider response finish_reason must be a string.',
              );
            }
            finishReason = reason;
          }
        } else if (choices != null && choices is! List) {
          throw ProviderException('Provider response choices must be a list.');
        }
        if (decoded['usage'] != null) {
          usage = _parseUsage(decoded['usage']);
        }
      }
    } on ProviderException {
      rethrow;
    } on TimeoutException catch (error) {
      // The idle timer fired: cancel the transport before failing.
      abortState.timedOut = true;
      abortState.complete();
      throw _timedOut(error);
    } on http.ClientException catch (error) {
      // A timeout that already fired surfaces as the timeout, even when the
      // abort it triggered raises through a client-injected path (D3).
      if (abortState.timedOut) throw _timedOut(error);
      throw _transportFailed(error);
    } on FormatException catch (error) {
      throw ProviderException(
        'Provider response was not valid JSON.',
        cause: error,
      );
    } finally {
      // No request outlives this loop: every exit releases the trigger so
      // nothing leaks an unresolved abort.
      abortState.complete();
    }

    if (!sawDone && finishReason == null) {
      throw ProviderException(
        'Provider stream ended without [DONE] or a finish reason.',
      );
    }
    // Read from the response headers received before the first frame, so the
    // id is on the assembled response no matter how the stream unfolds.
    yield ModelCompleted(
      _assembledResponse(
        text: text.toString(),
        calls: calls,
        finishReason: finishReason,
        usage: usage,
        relayRequestId: _relayRequestId(streamed.headers),
      ),
    );
  }

  void _warnDirectMode() {
    if (config.mode != ProviderMode.direct || _instanceWarningEmitted) return;
    _instanceWarningEmitted = true;
    final message = _directModeWarning(_isReleaseBuild);
    final sink = _warningSink;
    if (sink != null) {
      sink(message);
      return;
    }
    if (_processDirectModeWarningEmitted) return;
    _processDirectModeWarningEmitted = true;
    print(message);
  }

  bool _retryUnauthorized(int statusCode) {
    return statusCode == 401 && config.mode == ProviderMode.proxy;
  }

  ProviderException _httpFailure(
    int statusCode,
    String body,
    Map<String, String> headers,
  ) {
    return ProviderException(
      'Provider request failed with HTTP $statusCode: $body',
      statusCode: statusCode,
      failure: classifyHttpFailure(
        statusCode: statusCode,
        body: body,
        headers: headers,
        mode: config.mode,
      ),
    );
  }

  Future<http.Response> _post(String body, {required bool refresh}) async {
    // `complete()` takes no caller abort, so the trigger is internal only;
    // the timeout completes it and cancels the in-flight request.
    final abortState = _RequestAbort(null);
    try {
      // Token resolution stays outside the timed closure, as before.
      final headers = await _headers(refresh: refresh);
      final request =
          http.AbortableRequest(
              'POST',
              _completionsUri(config.baseUrl),
              abortTrigger: abortState.trigger,
            )
            ..headers.addAll(headers)
            ..body = body;
      // One budget over send plus body read, like `.post().timeout` before.
      final response = await () async {
        final streamed = await _client.send(request);
        return http.Response.fromStream(streamed);
      }().timeout(timeout);
      return response;
    } on TimeoutException catch (error) {
      abortState.timedOut = true;
      abortState.complete();
      throw _timedOut(error);
    } on http.ClientException catch (error) {
      abortState.complete();
      if (abortState.timedOut) throw _timedOut(error);
      throw _transportFailed(error);
    } catch (error) {
      // The request never opened (for example a token-provider failure):
      // still release the trigger before propagating.
      abortState.complete();
      rethrow;
    }
  }

  /// Opens the stream, or returns null when [abortState.trigger] won the
  /// race (a caller abort), so the cancelled generator can exit without an
  /// error that no one is listening for.
  Future<http.StreamedResponse?> _openStream(
    String body,
    _RequestAbort abortState, {
    required bool refresh,
  }) async {
    try {
      final httpRequest =
          http.AbortableRequest(
              'POST',
              _completionsUri(config.baseUrl),
              abortTrigger: abortState.trigger,
            )
            ..headers.addAll(await _headers(refresh: refresh))
            ..body = body;
      final send = _client.send(httpRequest).timeout(timeout);
      final response = await Future.any([
        send,
        abortState.trigger.then((_) => null as http.StreamedResponse?),
      ]);
      if (response == null) {
        // Abandoned send: swallow its eventual outcome, which the abort
        // trigger will produce. Release the internal completer so no abort
        // listener leaks when the caller's abort was the winner.
        abortState.complete();
        unawaited(send.then<void>((_) {}, onError: (Object _) {}));
        return null;
      }
      abortState.receivedAt = DateTime.now().toUtc();
      return response;
    } on TimeoutException catch (error) {
      abortState.timedOut = true;
      abortState.complete();
      throw _timedOut(error);
    } on http.ClientException catch (error) {
      abortState.complete();
      // A timeout that already fired surfaces as the timeout, even when the
      // abort it triggered raised the error (D3); a caller abort ends as a
      // cancel; anything else keeps today's transport classification.
      if (abortState.timedOut) throw _timedOut(error);
      if (abortState.callerAborted) return null;
      throw _transportFailed(error);
    } catch (error) {
      // The request never opened (for example a token-provider failure):
      // still release the trigger before propagating.
      abortState.complete();
      rethrow;
    }
  }

  /// Reads a whole response body inside the request [timeout].
  ///
  /// One total budget over the whole read (not a per-chunk idle limit),
  /// raced with [abortState.trigger]. A caller abort completes with null so
  /// the caller ends as a cancel; a timeout marks the state and throws the
  /// timeout failure; a transport error throws the classified transport
  /// failure. Every exit cancels the timer, cancels the body subscription —
  /// an injected client may ignore the abort trigger — and completes the
  /// abort state. The cancel is not awaited, so a stalled body cannot hold
  /// back the outcome.
  Future<String?> _readBodyBounded(
    http.StreamedResponse response,
    _RequestAbort abortState,
  ) {
    final builder = BytesBuilder(copy: false);
    final done = Completer<String?>();
    StreamSubscription<List<int>>? subscription;
    Timer? limit;

    void finish() {
      limit?.cancel();
      // The read is over: release the abort listeners.
      abortState.complete();
    }

    subscription = response.stream.listen(
      builder.add,
      onError: (Object error) {
        if (done.isCompleted) return;
        finish();
        if (error is http.ClientException) {
          // A timeout that already fired surfaces as the timeout, even when
          // the abort it triggered raised the error (D3); an abort the
          // caller caused ends as a cancel, not an error (FR-008).
          if (abortState.timedOut) {
            done.completeError(_timedOut(error));
          } else if (abortState.callerAborted) {
            done.complete(null);
          } else {
            done.completeError(_transportFailed(error));
          }
          return;
        }
        done.completeError(error);
      },
      onDone: () {
        if (done.isCompleted) return;
        finish();
        // A throw here would leave the read unfinished with no timer, so a
        // body that is not UTF-8 must still decode.
        done.complete(utf8.decode(builder.takeBytes(), allowMalformed: true));
      },
      cancelOnError: true,
    );
    limit = Timer(timeout, () {
      if (done.isCompleted) return;
      abortState.timedOut = true;
      finish();
      unawaited(subscription?.cancel());
      done.completeError(
        _timedOut(TimeoutException('Provider request timed out.', timeout)),
      );
    });
    unawaited(
      abortState.trigger.then((_) {
        if (done.isCompleted) return;
        finish();
        unawaited(subscription?.cancel());
        done.complete(null);
      }),
    );
    return done.future;
  }

  Future<Map<String, String>> _headers({required bool refresh}) async {
    final headers = <String, String>{
      ...?config.headers,
      'Content-Type': 'application/json',
    };
    final token = await _bearerToken(refresh: refresh);
    if (token != null) {
      headers['Authorization'] = 'Bearer $token';
    }
    return headers;
  }

  /// When [refresh] is true, uses [ProviderConfig.refreshToken] or, if that
  /// is null, [ProviderConfig.tokenProvider]. The provider key is not refreshed.
  Future<String?> _bearerToken({bool refresh = false}) async {
    if (!refresh) {
      final apiKey = config.apiKey;
      if (apiKey != null) return apiKey;
    }
    final tokenProvider = refresh
        ? (config.refreshToken ?? config.tokenProvider)
        : config.tokenProvider;
    if (tokenProvider == null) {
      if (refresh) {
        throw ProviderException(
          'Token provider returned an empty token.',
          failure: const ProviderFailure(ProviderFailureKind.unauthenticated),
        );
      }
      return null;
    }
    try {
      final token = await tokenProvider();
      if (token.isEmpty) {
        throw ProviderException(
          'Token provider returned an empty token.',
          failure: const ProviderFailure(ProviderFailureKind.unauthenticated),
        );
      }
      return token;
    } on ProviderException {
      rethrow;
    } catch (error) {
      throw ProviderException(
        'Token provider failed: $error',
        cause: error,
        failure: const ProviderFailure(ProviderFailureKind.unauthenticated),
      );
    }
  }
}

Map<String, Object?> _completionBody(
  ModelRequest request, {
  required String model,
  required bool stream,
}) {
  final body = <String, Object?>{
    'model': model,
    'messages': [
      for (final message in request.promptMessages) _messageJson(message),
    ],
    'max_tokens': request.maxTokens,
  };
  if (request.tools.isNotEmpty) {
    body['tools'] = [for (final tool in request.tools) tool.toToolDefinition()];
    body['tool_choice'] = 'auto';
  }
  if (stream) {
    body['stream'] = true;
    body['stream_options'] = {'include_usage': true};
  }
  return body;
}

/// The timeout failure. [error] is usually the [TimeoutException]; when the
/// D3 guard fires it is the abort-induced [http.ClientException] instead.
ProviderException _timedOut(Object error) {
  return ProviderException(
    'Provider request timed out.',
    cause: error,
    failure: const ProviderFailure(ProviderFailureKind.unavailable),
  );
}

/// Per-request abort state owned by the provider.
///
/// One internal completer per HTTP request (stream, 401-retry stream, and
/// non-stream). The transport's abort trigger is the caller's abort and the
/// internal completer raced together; a timeout completes only the internal
/// completer, never the caller's future, so user-cancel semantics stay with
/// the caller. [timedOut] guards the classification: once a timeout has
/// fired, a following abort-induced [http.ClientException] still reports the
/// timeout. [callerAborted] is set as soon as the caller's abort future
/// settles, so an abort the caller caused can always end as a cancel no
/// matter how the transport surfaces it. [receivedAt] is when the response
/// headers arrived, for the `Retry-After` fallback.
class _RequestAbort {
  _RequestAbort(Future<void>? callerAbort) : internal = Completer<void>() {
    if (callerAbort == null) {
      trigger = internal.future;
    } else {
      // Registered before the trigger's other listeners, so the flag is set
      // before anything the trigger's completion can cause downstream.
      unawaited(
        callerAbort.then(
          (_) => callerAborted = true,
          onError: (Object _) => callerAborted = true,
        ),
      );
      trigger = Future.any([callerAbort, internal.future]);
    }
  }

  final Completer<void> internal;

  /// Value handed to [http.AbortableRequest.abortTrigger].
  late final Future<void> trigger;

  /// Set before [internal] completes on a timeout.
  bool timedOut = false;

  /// True once the caller's abort future settled (a user cancel).
  bool callerAborted = false;

  /// When the response headers arrived (UTC).
  DateTime receivedAt = DateTime.now().toUtc();

  /// Completes the internal completer once; idempotent on every exit path.
  void complete() {
    if (!internal.isCompleted) internal.complete();
  }
}

ProviderException _transportFailed(http.ClientException error) {
  final message = error.message;
  return ProviderException(
    'Provider request failed: $message',
    cause: error,
    failure: ProviderFailure(
      ProviderFailureKind.unavailable,
      detail: message.length <= 200 ? message : message.substring(0, 200),
    ),
  );
}

Uri _completionsUri(Uri baseUrl) {
  final basePath = baseUrl.path;
  final path = basePath.endsWith('/')
      ? '${basePath}chat/completions'
      : '$basePath/chat/completions';
  return baseUrl.replace(path: path);
}

Map<String, Object?> _messageJson(Message message) {
  final json = <String, Object?>{'role': message.role.name};
  if (message.content != null) json['content'] = message.content;
  final calls = message.toolCalls;
  if (calls != null && calls.isNotEmpty) {
    json['tool_calls'] = [
      for (final call in calls)
        {
          'id': call.id,
          'type': 'function',
          'function': {'name': call.name, 'arguments': call.argumentsJson},
        },
    ];
  }
  if (message.toolCallId != null) json['tool_call_id'] = message.toolCallId;
  return json;
}

/// The relay's `X-ShikKit-Request-Id` from a header map, matched
/// case-insensitively by scanning the entries (the map's own casing rules are
/// not relied on). Trimmed, and returned only when it is 1 to 128 printable
/// ASCII characters with no spaces; otherwise null.
String? _relayRequestId(Map<String, String> headers) {
  for (final entry in headers.entries) {
    if (entry.key.toLowerCase() != 'x-shikkit-request-id') continue;
    final value = entry.value.trim();
    if (value.isEmpty || value.length > 128) return null;
    for (final codeUnit in value.codeUnits) {
      if (codeUnit < 0x21 || codeUnit > 0x7E) return null;
    }
    return value;
  }
  return null;
}

ModelResponse _parseResponse(String raw, {String? relayRequestId}) {
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException catch (error) {
    throw ProviderException(
      'Provider response was not valid JSON.',
      cause: error,
    );
  }
  if (decoded is! Map) {
    throw ProviderException('Provider response JSON must be an object.');
  }

  final choices = decoded['choices'];
  if (choices is! List || choices.isEmpty) {
    throw ProviderException('Provider response is missing choices.');
  }
  final choice = choices.first;
  if (choice is! Map) {
    throw ProviderException('Provider response choice must be an object.');
  }
  final message = choice['message'];
  if (message is! Map) {
    throw ProviderException('Provider response choice is missing message.');
  }

  final content = message['content'];
  if (content != null && content is! String) {
    throw ProviderException('Provider response content must be a string.');
  }

  final toolCalls = <ToolCall>[];
  final rawCalls = message['tool_calls'];
  if (rawCalls != null) {
    if (rawCalls is! List) {
      throw ProviderException('Provider response tool_calls must be a list.');
    }
    for (final rawCall in rawCalls) {
      toolCalls.add(_parseToolCall(rawCall));
    }
  }

  final finishReason = choice['finish_reason'];
  if (finishReason != null && finishReason is! String) {
    throw ProviderException(
      'Provider response finish_reason must be a string.',
    );
  }

  return ModelResponse(
    content: content as String?,
    toolCalls: toolCalls,
    finishReason: finishReason as String?,
    usage: _parseUsage(decoded['usage']),
    relayRequestId: relayRequestId,
  );
}

ModelUsage? _parseUsage(Object? rawUsage) {
  if (rawUsage == null) return null;
  if (rawUsage is! Map) {
    throw ProviderException('Provider response usage must be an object.');
  }
  final promptTokens = _asInt(rawUsage['prompt_tokens'], 'prompt_tokens');
  return ModelUsage(
    promptTokens: promptTokens,
    completionTokens: _asInt(
      rawUsage['completion_tokens'],
      'completion_tokens',
    ),
    cachedPromptTokens: _cachedPromptTokens(rawUsage, promptTokens),
  );
}

int? _cachedPromptTokens(Map<dynamic, dynamic> rawUsage, int promptTokens) {
  final details = rawUsage['prompt_tokens_details'];
  final Object? raw;
  final String field;
  if (details is Map && details['cached_tokens'] != null) {
    raw = details['cached_tokens'];
    field = 'prompt_tokens_details.cached_tokens';
  } else if (rawUsage['prompt_cache_hit_tokens'] != null) {
    raw = rawUsage['prompt_cache_hit_tokens'];
    field = 'prompt_cache_hit_tokens';
  } else {
    return null;
  }
  final cached = _asInt(raw, field);
  if (cached > promptTokens) return null;
  return cached;
}

int _asInt(Object? value, String field) {
  if (value is int) return value;
  throw ProviderException('Provider response $field must be an integer.');
}

ToolCall _parseToolCall(Object? raw) {
  if (raw is! Map) {
    throw ProviderException('Provider tool call must be an object.');
  }
  final id = raw['id'];
  final function = raw['function'];
  if (id is! String || function is! Map) {
    throw ProviderException('Provider tool call is missing id or function.');
  }
  final name = function['name'];
  if (name is! String) {
    throw ProviderException('Provider tool call is missing a function name.');
  }
  final arguments = function['arguments'];
  final String argumentsJson;
  if (arguments is String) {
    argumentsJson = arguments;
  } else if (arguments == null) {
    argumentsJson = '{}';
  } else {
    argumentsJson = jsonEncode(arguments);
  }
  return ToolCall(id: id, name: name, argumentsJson: argumentsJson);
}

/// Ends a chunk wait when the next byte does not arrive within [idle].
Stream<List<int>> _withIdleTimeout(
  Stream<List<int>> source,
  Duration idle,
) async* {
  final iterator = StreamIterator<List<int>>(source);
  try {
    while (true) {
      final hasNext = await iterator.moveNext().timeout(idle);
      if (!hasNext) break;
      yield iterator.current;
    }
  } finally {
    await iterator.cancel();
  }
}

Map<String, Object?> _decodeChunk(String payload) {
  final Object? decoded;
  try {
    decoded = jsonDecode(payload);
  } on FormatException catch (error) {
    throw ProviderException(
      'Provider response was not valid JSON.',
      cause: error,
    );
  }
  if (decoded is! Map) {
    throw ProviderException('Provider response JSON must be an object.');
  }
  return Map<String, Object?>.from(decoded);
}

void _absorbToolDelta(Map<int, _StreamToolCall> calls, Object? raw) {
  if (raw is! Map) {
    throw ProviderException('Provider tool call must be an object.');
  }
  final index = raw['index'];
  if (index is! int) {
    throw ProviderException('Provider tool call is missing an index.');
  }
  final partial = calls.putIfAbsent(index, _StreamToolCall.new);
  final id = raw['id'];
  if (id is String && id.isNotEmpty) {
    partial.id ??= id;
  }
  final function = raw['function'];
  if (function is! Map) return;
  final name = function['name'];
  if (name is String && name.isNotEmpty) {
    partial.name ??= name;
  }
  final arguments = function['arguments'];
  if (arguments is String) partial.arguments.write(arguments);
}

ModelResponse _assembledResponse({
  required String text,
  required Map<int, _StreamToolCall> calls,
  required String? finishReason,
  required ModelUsage? usage,
  String? relayRequestId,
}) {
  final indexes = calls.keys.toList()..sort();
  final toolCalls = <ToolCall>[];
  for (final index in indexes) {
    final partial = calls[index]!;
    final id = partial.id;
    final name = partial.name;
    if (id == null || name == null) {
      throw ProviderException(
        'Provider tool call is missing id or function name.',
      );
    }
    final arguments = partial.arguments.toString();
    toolCalls.add(
      ToolCall(
        id: id,
        name: name,
        argumentsJson: arguments.isEmpty ? '{}' : arguments,
      ),
    );
  }
  return ModelResponse(
    content: text.isEmpty ? null : text,
    toolCalls: toolCalls,
    finishReason: finishReason,
    usage: usage,
    relayRequestId: relayRequestId,
  );
}

class _StreamToolCall {
  String? id;
  String? name;
  final arguments = StringBuffer();
}
