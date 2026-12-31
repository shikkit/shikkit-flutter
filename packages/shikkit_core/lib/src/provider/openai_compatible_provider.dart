import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'package:meta/meta.dart';

import 'transport_error.dart' if (dart.library.io) 'transport_error_io.dart';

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

/// Limit on the sign-in call of a report, and on its send plus body read.
const Duration _reportTimeout = Duration(seconds: 10);

/// Answer of [postActivityReport].
sealed class ActivityReportAnswer {
  /// Creates an answer.
  const ActivityReportAnswer();
}

/// The relay answered with [statusCode].
final class ActivityReportAnswered extends ActivityReportAnswer {
  /// Creates an answer for a status code.
  const ActivityReportAnswered(this.statusCode);

  /// HTTP status of the relay's answer.
  final int statusCode;
}

/// No sign-in: the token call threw, or gave an empty token.
final class ActivityReportNoToken extends ActivityReportAnswer {
  /// Creates the answer.
  const ActivityReportNoToken();
}

/// No answer in time, or the transport failed.
final class ActivityReportNoAnswer extends ActivityReportAnswer {
  /// Creates the answer.
  const ActivityReportNoAnswer();
}

/// Not sent: [postActivityReport] was told after the token call that the
/// report is no longer wanted.
final class ActivityReportWithdrawn extends ActivityReportAnswer {
  /// Creates the answer.
  const ActivityReportWithdrawn();
}

/// Whether reports can be sent through [provider].
///
/// True only for the kit's own provider in proxy mode. A host's own provider,
/// or one that wraps the kit's, sends no reports.
@internal
bool providerTakesActivityReports(AgentProvider provider) {
  return provider is OpenAiCompatibleProvider &&
      provider.config.mode == ProviderMode.proxy;
}

/// Posts a report [body] to `{base}/events` through [provider].
///
/// The report uses the provider's address, HTTP client and the headers a chat
/// request sends: `Authorization` from the token call, none without a token.
/// [refresh] asks for a fresh token, as after a rejected chat request.
///
/// The token call has ten seconds, and so have the send and the body read.
/// A token call that throws or gives an empty token is
/// [ActivityReportNoToken]; a timeout or a transport failure is
/// [ActivityReportNoAnswer]. [stillWanted] runs after the token call and
/// before the send: when it answers false the report is not sent and the
/// answer is [ActivityReportWithdrawn]. Nothing is thrown.
@internal
Future<ActivityReportAnswer> postActivityReport(
  OpenAiCompatibleProvider provider,
  String body, {
  required bool refresh,
  bool Function()? stillWanted,
}) {
  try {
    return provider._postReport(
      body,
      refresh: refresh,
      stillWanted: stillWanted,
    );
  } catch (_) {
    return Future<ActivityReportAnswer>.value(const ActivityReportNoAnswer());
  }
}

/// The kit's answer limit for one allowance list: 64 KB.
const int _allowancesMaxBytes = 64 * 1024;

/// Answers of [getAllowances].
@internal
sealed class AllowanceListAnswer {
  /// Creates an answer.
  const AllowanceListAnswer();
}

/// The relay answered [statusCode] with [body].
@internal
final class AllowanceListAnswered extends AllowanceListAnswer {
  /// Creates an answer for a status code and body.
  const AllowanceListAnswered(this.statusCode, this.body);

  /// HTTP status of the relay's answer.
  final int statusCode;

  /// UTF-8 body of the answer.
  final String body;
}

/// No sign-in: the token call threw, or gave an empty token.
@internal
final class AllowanceListNoToken extends AllowanceListAnswer {
  /// Creates the answer.
  const AllowanceListNoToken();
}

/// No answer in time, the caller aborted, or the transport failed.
@internal
final class AllowanceListNoAnswer extends AllowanceListAnswer {
  /// Creates the answer.
  const AllowanceListNoAnswer();
}

/// The body exceeded the 64 KB limit.
@internal
final class AllowanceListTooLarge extends AllowanceListAnswer {
  /// Creates the answer.
  const AllowanceListTooLarge();
}

/// Whether allowances can be read through [provider].
///
/// True only for the kit's own provider in proxy mode. A host's own provider,
/// or one that wraps the kit's, reads no allowances.
@internal
bool providerTakesAllowances(AgentProvider provider) {
  return provider is OpenAiCompatibleProvider &&
      provider.config.mode == ProviderMode.proxy;
}

/// Reads `GET {base}/allowances` through [provider].
///
/// Uses the provider's address, HTTP client, extra headers and the
/// `Authorization` from the token call. No body and no conversation header
/// are sent. The token call, send and body read race [abort]; when [abort]
/// wins the answer is [AllowanceListNoAnswer]. A late send or response is
/// swallowed and its stream cancelled, and the body is counted against
/// 64 KB while it arrives. Never throws.
@internal
Future<AllowanceListAnswer> getAllowances(
  OpenAiCompatibleProvider provider, {
  required bool refresh,
  Future<void>? abort,
}) {
  try {
    return provider._getAllowances(refresh: refresh, abort: abort);
  } catch (_) {
    return Future<AllowanceListAnswer>.value(const AllowanceListNoAnswer());
  }
}

final Object _allowanceAborted = Object();
final Object _allowanceTooLarge = Object();
final Object _allowanceNoAnswer = Object();

/// What crosses between a conversation and this provider for one request.
///
/// Kept in a hidden [Expando] keyed on the [ModelRequest], so [ModelRequest]
/// gains no field. The conversation gives [conversationId] before the call and
/// the provider reads it as the request is sent; the provider writes [relayRequestId] as soon as the response headers
/// arrive, so a cancelled, failed or unreadable call keeps the relay's id too.
/// A retried call keeps the id of its second attempt.
final class RequestExchange {
  /// Id of the conversation the request belongs to, when reports are on.
  ///
  /// Asked at each send, after the sign-in call: the reports of a chat can
  /// end while that call waits, and the request then carries no id.
  String? Function()? conversationId;

  /// Whether the request permits the relay to record message text, when
  /// reports are on. Asked at each send, like [conversationId]. The header
  /// goes only with a conversation id.
  bool Function()? recordMessages;

  /// The relay's `X-ShikKit-Request-Id`, when it sent a usable one.
  String? relayRequestId;

  /// Keeps the relay's request id of [headers], when there was none yet or
  /// this is a later attempt.
  void noteRelayRequestId(Map<String, String> headers) {
    relayRequestId = _relayRequestId(headers);
  }
}

final Expando<RequestExchange> _requestExchanges = Expando<RequestExchange>();

/// Attaches an exchange record to [request].
///
/// Internal: the conversation is the only caller. It gives a [conversationId]
/// only while activity reports are on, and a [recordMessages] permission
/// beside it.
@internal
void attachRequestExchange(
  ModelRequest request, {
  String? Function()? conversationId,
  bool Function()? recordMessages,
}) {
  _requestExchanges[request] = RequestExchange()
    ..conversationId = conversationId
    ..recordMessages = recordMessages;
}

/// The relay's request id noted for [request], or null.
///
/// Known as soon as the relay's answer began, so it is there also for a call
/// that was then cancelled, failed or could not be read. Internal: the
/// conversation reads it after a call, for the report of the run.
@internal
String? relayRequestIdOf(ModelRequest request) =>
    _requestExchanges[request]?.relayRequestId;

final Expando<bool> _maxTokensUnset = Expando<bool>();

/// Marks [request] as carrying no reply limit the developer set.
///
/// Internal: the conversation marks its chat requests when the app left its
/// reply limit unset. In proxy mode the provider then leaves `max_tokens`
/// out, so the relay's ceiling applies.
@internal
void markMaxTokensUnset(ModelRequest request) {
  _maxTokensUnset[request] = true;
}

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
    final exchange = _requestExchanges[request];
    final encoded = jsonEncode(
      _completionBody(
        request,
        model: config.model,
        stream: false,
        mode: config.mode,
      ),
    );
    var response = await _post(encoded, refresh: false, exchange: exchange);
    if (_retryUnauthorized(response.statusCode)) {
      response = await _post(encoded, refresh: true, exchange: exchange);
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
      // The answer began: its failure names the relay's request.
      throw ProviderException(
        error.message,
        statusCode: error.statusCode,
        cause: error.cause ?? error,
        failure: _withRelayRequestId(
          const ProviderFailure(ProviderFailureKind.unavailable),
          _relayRequestId(response.headers),
        ),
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
      _completionBody(
        request,
        model: config.model,
        stream: true,
        mode: config.mode,
      ),
    );
    final exchange = _requestExchanges[request];
    var abortState = _RequestAbort(abort);
    var streamed = await _openStream(
      encoded,
      abortState,
      refresh: false,
      exchange: exchange,
    );
    if (streamed == null) {
      // The caller aborted while the request was opening; end without an
      // error so the cancelled stream unwinds cleanly.
      return;
    }
    if (_retryUnauthorized(streamed.statusCode)) {
      // The caller aborted while the body was being read; end as a cancel,
      // not an error (FR-008). The read has its own guard, so that only its
      // own failure names the first request.
      final String? drainedBody;
      try {
        drainedBody = await _readBodyBounded(streamed, abortState);
      } on ProviderException catch (error) {
        throw _withRelayId(error, _relayRequestId(streamed.headers));
      }
      if (drainedBody == null) return;
      // The drained response is fully read: releasing its trigger frees the
      // abort listeners without touching the connection. The retry is its
      // own request: fresh completer, timer, trigger, and header-received
      // time.
      abortState = _RequestAbort(abort);
      streamed = await _openStream(
        encoded,
        abortState,
        refresh: true,
        exchange: exchange,
      );
      if (streamed == null) return;
    }

    // Read with `await for`, not `yield *`: an error of the answer must be
    // thrown here, to be marked, not passed on as it is.
    try {
      await for (final event in _readStream(streamed, abortState)) {
        yield event;
      }
    } on ProviderException catch (error) {
      // The relay's answer began: a failure of what followed names it.
      throw _withRelayId(error, _relayRequestId(streamed.headers));
    }
  }

  /// Reads the answer [streamed] into events, inside [abortState].
  ///
  /// An error status is read and thrown as a failure. Returns without an
  /// event when the caller aborted. Every other way out is a throw, which
  /// the caller marks with the relay's request id.
  Stream<ModelStreamEvent> _readStream(
    http.StreamedResponse streamed,
    _RequestAbort abortState,
  ) async* {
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
      throw _timedOut(error, true);
    } on http.ClientException catch (error) {
      // A timeout that already fired surfaces as the timeout, even when the
      // abort it triggered raises through a client-injected path (D3).
      if (abortState.timedOut) throw _timedOut(error, true);
      throw _transportFailed(error, true);
    } on FormatException catch (error) {
      throw ProviderException(
        'Provider response was not valid JSON.',
        cause: error,
      );
    } catch (error) {
      if (!isPlatformTransportError(error)) rethrow;
      if (abortState.timedOut) throw _timedOut(error, true);
      throw _transportFailed(error, true);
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
      // The relay answered: the failure names the request it answered.
      failure: _withRelayRequestId(
        classifyHttpFailure(
          statusCode: statusCode,
          body: body,
          headers: headers,
          mode: config.mode,
        ),
        _relayRequestId(headers),
      ),
    );
  }

  Future<http.Response> _post(
    String body, {
    required bool refresh,
    RequestExchange? exchange,
  }) async {
    // `complete()` takes no caller abort, so the trigger is internal only;
    // the timeout completes it and cancels the in-flight request.
    final abortState = _RequestAbort(null);
    // The relay's request id once this attempt's answer began: a failure
    // after that point names it, one before it names none.
    String? relayRequestId;
    // Whether the response headers arrived. A timeout or transport failure
    // before that point had no answer.
    var answerBegan = false;
    ProviderException failed(ProviderException error) =>
        _withRelayId(error, relayRequestId);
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
      _addConversationHeader(request, exchange);
      // One budget over send plus body read, like `.post().timeout` before.
      final response = await () async {
        final streamed = await _client.send(request);
        answerBegan = true;
        relayRequestId = _relayRequestId(streamed.headers);
        exchange?.noteRelayRequestId(streamed.headers);
        return http.Response.fromStream(streamed);
      }().timeout(timeout);
      return response;
    } on TimeoutException catch (error) {
      abortState.timedOut = true;
      abortState.complete();
      throw failed(_timedOut(error, answerBegan));
    } on http.ClientException catch (error) {
      abortState.complete();
      if (abortState.timedOut) throw failed(_timedOut(error, answerBegan));
      throw failed(_transportFailed(error, answerBegan));
    } catch (error) {
      // The request never opened (for example a token-provider failure):
      // still release the trigger before propagating.
      abortState.complete();
      if (error is ProviderException || !isPlatformTransportError(error)) {
        rethrow;
      }
      if (abortState.timedOut) throw failed(_timedOut(error, answerBegan));
      throw failed(_transportFailed(error, answerBegan));
    }
  }

  /// Opens the stream, or returns null when [abortState.trigger] won the
  /// race (a caller abort), so the cancelled generator can exit without an
  /// error that no one is listening for.
  Future<http.StreamedResponse?> _openStream(
    String body,
    _RequestAbort abortState, {
    required bool refresh,
    RequestExchange? exchange,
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
      _addConversationHeader(httpRequest, exchange);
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
      exchange?.noteRelayRequestId(response.headers);
      return response;
    } on TimeoutException catch (error) {
      abortState.timedOut = true;
      abortState.complete();
      throw _timedOut(error, false);
    } on http.ClientException catch (error) {
      abortState.complete();
      // A timeout that already fired surfaces as the timeout, even when the
      // abort it triggered raised the error (D3); a caller abort ends as a
      // cancel; anything else keeps today's transport classification.
      if (abortState.timedOut) throw _timedOut(error, false);
      if (abortState.callerAborted) return null;
      throw _transportFailed(error, false);
    } catch (error) {
      // The request never opened (for example a token-provider failure):
      // still release the trigger before propagating.
      abortState.complete();
      if (error is ProviderException || !isPlatformTransportError(error)) {
        rethrow;
      }
      if (abortState.timedOut) throw _timedOut(error, false);
      if (abortState.callerAborted) return null;
      throw _transportFailed(error, false);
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
        if (error is http.ClientException || isPlatformTransportError(error)) {
          // A timeout that already fired surfaces as the timeout, even when
          // the abort it triggered raised the error (D3); an abort the
          // caller caused ends as a cancel, not an error (FR-008).
          if (abortState.timedOut) {
            done.completeError(_timedOut(error, true));
          } else if (abortState.callerAborted) {
            done.complete(null);
          } else {
            done.completeError(_transportFailed(error, true));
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
        _timedOut(
          TimeoutException('Provider request timed out.', timeout),
          true,
        ),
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

  /// Names the conversation a chat [request] belongs to, through the
  /// exchange record of [exchange] attached to it, and sends the permission
  /// to record message text when the app allows it.
  ///
  /// Only in proxy mode, and only when the record holds a conversation id:
  /// the relay then joins the requests, and so the cost, of one chat. The
  /// permission header goes only beside that id, and only when the
  /// conversation allows it. Neither header is ever sent to a provider
  /// directly.
  void _addConversationHeader(
    http.BaseRequest request,
    RequestExchange? exchange,
  ) {
    if (config.mode != ProviderMode.proxy) return;
    final conversationId = exchange?.conversationId?.call();
    if (conversationId != null) {
      request.headers['X-ShikKit-Conversation-Id'] = conversationId;
      if (exchange?.recordMessages?.call() == true) {
        request.headers['X-ShikKit-Record-Messages'] = 'true';
      }
    }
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

  /// Sends one allowance list request; see [getAllowances].
  Future<AllowanceListAnswer> _getAllowances({
    required bool refresh,
    Future<void>? abort,
  }) async {
    Future<Object?> race<T>(Future<T> future) {
      final done = Completer<Object?>();
      if (abort != null) {
        unawaited(
          abort.then(
            (_) {
              if (!done.isCompleted) done.complete(_allowanceAborted);
            },
            onError: (Object _, StackTrace _) {
              if (!done.isCompleted) done.complete(_allowanceAborted);
            },
          ),
        );
      }
      unawaited(
        future.then(
          (value) {
            if (!done.isCompleted) done.complete(value);
          },
          onError: (Object error, StackTrace stackTrace) {
            if (!done.isCompleted) done.completeError(error, stackTrace);
          },
        ),
      );
      return done.future;
    }

    final String token;
    try {
      final tokenResult = await race<String?>(_bearerToken(refresh: refresh));
      if (identical(tokenResult, _allowanceAborted)) {
        return const AllowanceListNoAnswer();
      }
      final value = tokenResult as String?;
      if (value == null || value.isEmpty) {
        return const AllowanceListNoToken();
      }
      token = value;
    } catch (_) {
      return const AllowanceListNoToken();
    }
    final headers = <String, String>{...?config.headers};
    headers['Authorization'] = 'Bearer $token';
    final request = http.AbortableRequest(
      'GET',
      _underBase(config.baseUrl, 'allowances'),
      abortTrigger: abort,
    )..headers.addAll(headers);
    final http.StreamedResponse response;
    try {
      final send = _client.send(request);
      final sent = await race<http.StreamedResponse>(send);
      if (identical(sent, _allowanceAborted)) {
        unawaited(
          send.then((lateResponse) {
            lateResponse.stream.listen((_) {}, onError: (Object _) {}).cancel();
          }, onError: (Object _) {}),
        );
        return const AllowanceListNoAnswer();
      }
      response = sent as http.StreamedResponse;
    } catch (_) {
      return const AllowanceListNoAnswer();
    }
    final builder = BytesBuilder(copy: false);
    var total = 0;
    final done = Completer<Object?>();
    late StreamSubscription<List<int>> subscription;
    subscription = response.stream.listen(
      (chunk) {
        if (done.isCompleted) return;
        total += chunk.length;
        if (total > _allowancesMaxBytes) {
          done.complete(_allowanceTooLarge);
          unawaited(subscription.cancel());
          return;
        }
        builder.add(chunk);
      },
      onError: (Object error) {
        if (!done.isCompleted) done.complete(_allowanceNoAnswer);
      },
      onDone: () {
        if (done.isCompleted) return;
        done.complete(utf8.decode(builder.takeBytes(), allowMalformed: true));
      },
      cancelOnError: true,
    );
    if (abort != null) {
      unawaited(
        abort.then(
          (_) {
            if (done.isCompleted) return;
            done.complete(_allowanceAborted);
            unawaited(subscription.cancel());
          },
          onError: (Object _, StackTrace _) {
            if (done.isCompleted) return;
            done.complete(_allowanceAborted);
            unawaited(subscription.cancel());
          },
        ),
      );
    }
    final body = await done.future;
    if (identical(body, _allowanceAborted)) {
      return const AllowanceListNoAnswer();
    }
    if (identical(body, _allowanceTooLarge)) {
      return const AllowanceListTooLarge();
    }
    if (identical(body, _allowanceNoAnswer)) {
      return const AllowanceListNoAnswer();
    }
    return AllowanceListAnswered(response.statusCode, body as String);
  }

  /// Sends one activity report; see [postActivityReport].
  Future<ActivityReportAnswer> _postReport(
    String body, {
    required bool refresh,
    bool Function()? stillWanted,
  }) async {
    final String? token;
    try {
      token = await _bearerToken(refresh: refresh).timeout(_reportTimeout);
    } on ProviderException {
      return const ActivityReportNoToken();
    } catch (_) {
      // The sign-in call gave no token in time.
      return const ActivityReportNoAnswer();
    }
    if (stillWanted != null && !stillWanted()) {
      return const ActivityReportWithdrawn();
    }
    final headers = <String, String>{
      ...?config.headers,
      'Content-Type': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };
    final abortState = _RequestAbort(null);
    try {
      final request =
          http.AbortableRequest(
              'POST',
              _underBase(config.baseUrl, 'events'),
              abortTrigger: abortState.trigger,
            )
            ..headers.addAll(headers)
            ..body = body;
      // One budget over send plus body read.
      final response = await () async {
        final streamed = await _client.send(request);
        return http.Response.fromStream(streamed);
      }().timeout(_reportTimeout);
      return ActivityReportAnswered(response.statusCode);
    } on TimeoutException {
      abortState.timedOut = true;
      abortState.complete();
      return const ActivityReportNoAnswer();
    } catch (_) {
      // The request never opened, or the transport failed.
      abortState.complete();
      return const ActivityReportNoAnswer();
    }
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
  required ProviderMode mode,
}) {
  final omitMaxTokens =
      mode == ProviderMode.proxy && _maxTokensUnset[request] == true;
  final body = <String, Object?>{
    'model': model,
    'messages': [
      for (final message in request.promptMessages) _messageJson(message),
    ],
    if (!omitMaxTokens) 'max_tokens': request.maxTokens,
  };
  if (request.tools.isNotEmpty) {
    body['tools'] = [for (final tool in request.tools) tool.toToolDefinition()];
    body['tool_choice'] = request.actionsAllowed ? 'auto' : 'none';
  }
  if (stream) {
    body['stream'] = true;
    body['stream_options'] = {'include_usage': true};
  }
  return body;
}

/// The timeout failure. [error] is usually the [TimeoutException]; when the
/// D3 guard fires it is the abort-induced [http.ClientException] instead.
/// [answerBegan] is whether the response headers had arrived.
ProviderException _timedOut(Object error, bool answerBegan) {
  return ProviderException(
    'Provider request timed out.',
    cause: error,
    failure: ProviderFailure(
      ProviderFailureKind.unavailable,
      noAnswer: !answerBegan,
    ),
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

/// [failure] as one that came from the relay's answer [relayRequestId].
///
/// The same [failure] when there is no id: a call that failed before any
/// answer began names no request.
ProviderFailure _withRelayRequestId(
  ProviderFailure failure,
  String? relayRequestId,
) {
  if (relayRequestId == null) return failure;
  return ProviderFailure(
    failure.kind,
    resetAt: failure.resetAt,
    statusCode: failure.statusCode,
    detail: failure.detail,
    relayRequestId: relayRequestId,
    noAnswer: failure.noAnswer,
  );
}

/// [error] as a failure of the relay's answer [relayRequestId].
ProviderException _withRelayId(
  ProviderException error,
  String? relayRequestId,
) {
  if (relayRequestId == null) return error;
  return ProviderException(
    error.message,
    statusCode: error.statusCode,
    cause: error.cause,
    failure: _withRelayRequestId(error.failure, relayRequestId),
  );
}

ProviderException _transportFailed(Object error, bool answerBegan) {
  final message = error is http.ClientException
      ? error.message
      : error.toString();
  return ProviderException(
    'Provider request failed: $message',
    cause: error,
    failure: ProviderFailure(
      ProviderFailureKind.unavailable,
      detail: message.length <= 200 ? message : message.substring(0, 200),
      noAnswer: !answerBegan,
    ),
  );
}

/// `{base}/chat/completions`, with one slash however [baseUrl] ends.
Uri _completionsUri(Uri baseUrl) => _underBase(baseUrl, 'chat/completions');

/// `{base}/tail`, with one slash however [baseUrl] ends.
Uri _underBase(Uri baseUrl, String tail) {
  final basePath = baseUrl.path;
  final path = basePath.endsWith('/') ? '$basePath$tail' : '$basePath/$tail';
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
