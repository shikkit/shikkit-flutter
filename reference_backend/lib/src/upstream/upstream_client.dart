import 'dart:async';
import 'dart:convert';
import 'dart:io' show IOException;

import 'package:http/http.dart' as http;

import '../wire/request_record.dart';

/// Token counts from an upstream response, or from the estimate rule.
final class UpstreamUsage {
  /// [estimated] is true when the provider did not send usage.
  const UpstreamUsage({
    required this.promptTokens,
    required this.completionTokens,
    required this.estimated,
    this.relayed = false,
    this.failed = false,
    this.failure,
    this.stopped = false,
  });

  /// Prompt tokens, or request characters ÷ 4 when [estimated].
  final int promptTokens;

  /// Completion tokens, or when [estimated] the UTF-8 bytes of the model's
  /// text and of the names and arguments of its actions, divided by 4 and
  /// rounded up.
  final int completionTokens;

  /// True when these counts were not taken from a provider usage object.
  final bool estimated;

  /// True when at least one provider event with data was given to the
  /// caller. After a caller cancel, true when any chunk was given.
  final bool relayed;

  /// The relay ended the stream with its own error frame.
  final bool failed;

  /// Why the provider did not serve the request: the call was not accepted,
  /// or the reply broke or went silent before it had any usage. Null when
  /// the provider is not at fault, also after a caller cancel.
  ///
  /// [failed] can be false with a failure set: the caller cancelled right
  /// after the provider failed, so the relay's error frame was not sent.
  final FailureReason? failure;

  /// True when the caller cancelled a stream that had not reached its end
  /// marker and that the provider had not failed.
  final bool stopped;
}

/// Non-streaming upstream result.
final class UpstreamCompletion {
  /// [body] is the provider JSON, unchanged.
  const UpstreamCompletion({required this.body, required this.usage});

  /// Raw response body.
  final String body;

  /// Usage parsed from [body].
  final UpstreamUsage usage;
}

/// Streaming upstream result. [frames] yields each SSE event as it arrives.
final class UpstreamRelay {
  /// [established] completes true when the provider accepted the stream.
  UpstreamRelay(this.frames, this.usage, this.established);

  /// SSE events, including the `data:` prefix.
  final Stream<String> frames;

  /// Completes when the relay stops, including caller cancel.
  final Future<UpstreamUsage> usage;

  /// False when the provider rejected the call before any frame.
  final Future<bool> established;
}

/// Provider call failed, timed out, or returned an error status.
///
/// [reason] names the kind of failure for the request log line. It is fixed
/// from the provider's status, never from its text, and the message never
/// includes the upstream body.
final class UpstreamUnavailable implements Exception {
  /// A failure with no upstream text.
  const UpstreamUnavailable(this.reason);

  /// Why the call failed, as the request log line names it.
  final FailureReason reason;

  @override
  String toString() => 'UpstreamUnavailable';
}

/// Calls an OpenAI-compatible chat-completions endpoint with the provider key.
final class UpstreamClient {
  /// [apiKey] is sent as `Authorization: Bearer` and is not logged here.
  UpstreamClient({
    required this.apiKey,
    required this.baseUrl,
    required this.timeout,
    required this.idleTimeout,
    http.Client? httpClient,
  }) : _http = httpClient ?? http.Client(),
       _ownsClient = httpClient == null;

  /// Provider key. Not forwarded from the caller.
  final String apiKey;

  /// Upstream origin. Requests go to `{baseUrl}/chat/completions`.
  final Uri baseUrl;

  /// How long the relay waits for a non-streamed reply, for the answer to a
  /// streamed request, and for an error answer. A call it gives up on is
  /// cancelled.
  final Duration timeout;

  /// Maximum gap between stream bytes.
  final Duration idleTimeout;

  final http.Client _http;
  final bool _ownsClient;

  /// Sends [body] and returns the JSON completion.
  ///
  /// [callerHeaders] are ignored so the user's Authorization is never
  /// forwarded.
  ///
  /// Throws [UpstreamUnavailable] with the reason the request log line
  /// names: the provider's key, quota or busyness, a request it refused, a
  /// provider that is down or did not answer in time, or an accepted reply
  /// that is not a usable completion.
  ///
  /// [facts], when given, is told what the reply said about itself, once
  /// the body passed the usage checks: the cached part of the prompt tokens
  /// it reports, and its text, calls and finish reason.
  Future<UpstreamCompletion> complete(
    Map<String, Object?> body, {
    Map<String, String>? callerHeaders,
    ReplyFacts? facts,
  }) async {
    final abort = Completer<void>();
    // Set by the timer. The aborted request then surfaces as a client
    // error, like a connection that failed.
    var timedOut = false;
    // True once the provider accepted the call. After that, a body that
    // cannot be read is a reply that broke.
    var accepted = false;
    final timer = Timer(timeout, () {
      if (!abort.isCompleted) {
        timedOut = true;
        abort.complete();
      }
    });
    try {
      final response = await _http.send(_request(body, abort.future));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        // Fixed before the body is touched: a body that cannot be read
        // cannot change the reason.
        final reason = response.statusCode == 429
            ? await _quotaOrBusy(response.stream, timeout)
            : _reasonForStatus(response.statusCode);
        if (response.statusCode != 429) {
          try {
            await response.stream.drain<void>();
          } catch (_) {
            // A body that cannot be drained: the reason is already fixed.
          }
        }
        throw UpstreamUnavailable(reason);
      }
      accepted = true;
      final text = await response.stream.bytesToString().timeout(timeout);
      return UpstreamCompletion(
        body: text,
        usage: _usageFromBody(text, facts: facts),
      );
    } on UpstreamUnavailable {
      rethrow;
    } on TimeoutException {
      throw const UpstreamUnavailable(FailureReason.providerTimeout);
    } on http.ClientException {
      throw UpstreamUnavailable(
        _transportReason(timedOut: timedOut, accepted: accepted),
      );
    } on IOException {
      throw UpstreamUnavailable(
        _transportReason(timedOut: timedOut, accepted: accepted),
      );
    } on FormatException {
      // Before an answer this is the relay's own: a request it could not
      // build, such as a key that is not a legal header value.
      if (!accepted) rethrow;
      // The body is not UTF-8 or not JSON.
      throw const UpstreamUnavailable(FailureReason.replyBroken);
    } finally {
      timer.cancel();
    }
  }

  /// Relays an SSE response frame by frame.
  ///
  /// [callerHeaders] are ignored. Caller cancel and [idleTimeout] abort the
  /// provider request.
  ///
  /// A provider error (an event whose data is a JSON object with a top-level
  /// `error`) is never forwarded: the provider request is closed and the
  /// stream ends with one `upstream_unavailable` frame and no `[DONE]`.
  ///
  /// Every other stream the provider accepted ends one of two ways. Without
  /// usage and without `[DONE]`, after a drop, a close, a failure or the
  /// idle limit, also when nothing was sent: with one `upstream_unavailable`
  /// frame and no `[DONE]`. With usage and no `[DONE]`: with one
  /// `data: [DONE]` frame instead, and no error frame. Nothing is added
  /// after a caller cancel.
  ///
  /// The usage the relay stops with also says how it ended:
  /// [UpstreamUsage.failure] when the provider is at fault, and
  /// [UpstreamUsage.stopped] for a caller cancel before the end marker.
  ///
  /// [facts], when given, is told what each event said about the reply,
  /// after the provider-error check: from the objects already decoded, so
  /// no event is decoded twice and no frame waits for it. The usage chunk
  /// adds the cached part of the prompt tokens, once its counts are taken.
  UpstreamRelay relay(
    Map<String, Object?> body, {
    Map<String, String>? callerHeaders,
    ReplyFacts? facts,
  }) {
    final frames = StreamController<String>();
    final usage = Completer<UpstreamUsage>();
    final established = Completer<bool>();
    unawaited(_relay(body, frames, usage, established, facts: facts));
    return UpstreamRelay(frames.stream, usage.future, established.future);
  }

  /// Closes the HTTP client when this object created it.
  Future<void> close() async {
    if (_ownsClient) _http.close();
  }

  Future<void> _relay(
    Map<String, Object?> body,
    StreamController<String> frames,
    Completer<UpstreamUsage> usage,
    Completer<bool> established, {
    ReplyFacts? facts,
  }) async {
    final abort = Completer<void>();
    final encoded = jsonEncode(body);
    final reply = facts ?? ReplyFacts();
    var forwarded = false;
    var sawUsage = false;
    var sawDone = false;
    var sawData = false;
    var providerFailed = false;
    var failed = false;
    int? prompt;
    int? completion;
    var stop = _Stop.clean;
    // Why the provider did not serve the request. Set when the cause
    // happens and never overwritten, so a later caller cancel cannot hide
    // a provider that already failed. `stop` alone cannot say it: a cancel
    // replaces it.
    FailureReason? failure;
    // Whether the provider accepted the stream. A rejected call adds nothing.
    var accepted = false;

    // The provider's reply broke on the wire: a chunk that cannot be read,
    // or the connection. A reply that already has its usage or its end
    // marker ends as a finished one, so then the provider is not at fault.
    void broke() {
      if (stop != _Stop.clean) return;
      stop = _Stop.failed;
      if (!sawUsage && !sawDone) failure ??= FailureReason.replyBroken;
    }

    // One rule ends every accepted stream. The relay's own frames go to the
    // caller only: they are neither relayed output nor counted in the
    // estimate.
    void endStream() {
      if (stop == _Stop.cancelled || frames.isClosed) return;
      if (providerFailed || (!sawDone && !sawUsage)) {
        // Also after the usage chunk: a provider error is never a finished
        // stream, and the provider's end marker is never sent. A reply with
        // no usage and no end marker could not finish, with data or without.
        frames.add(_unavailableFrame());
        failed = true;
        failure ??= FailureReason.replyBroken;
        return;
      }
      if (!sawDone) {
        // The usage chunk is the last of the provider's data, so a close
        // after it is a finished stream. End it with the end marker.
        frames.add(_doneFrame);
      }
    }

    // The usage of this stream. A cancel after the end marker is how every
    // client ends a stream, so only a cancel before it is a stop.
    UpstreamUsage usageOf(
      int promptTokens,
      int completionTokens, {
      required bool estimated,
    }) {
      return UpstreamUsage(
        promptTokens: promptTokens,
        completionTokens: completionTokens,
        estimated: estimated,
        relayed: _relayed(stop, forwarded, sawData),
        failed: failed,
        failure: failure,
        stopped: stop == _Stop.cancelled && failure == null && !sawDone,
      );
    }

    void finish() {
      if (usage.isCompleted) return;
      if (sawUsage && prompt != null && completion != null) {
        usage.complete(usageOf(prompt!, completion!, estimated: false));
        return;
      }
      usage.complete(
        usageOf(
          encoded.length ~/ 4,
          (reply.writtenBytes + 3) ~/ 4,
          estimated: true,
        ),
      );
    }

    // Ends a relay that threw: the caller is answered and the usage is
    // completed. A stream the provider accepted ends as a reply that broke.
    void endCall() {
      if (!abort.isCompleted) abort.complete();
      if (!established.isCompleted) established.complete(false);
      if (accepted) endStream();
      finish();
      if (!frames.isClosed) unawaited(frames.close());
    }

    try {
      final answer = _http.send(_request(body, abort.future));
      final response = await answer.timeout(
        timeout,
        onTimeout: () {
          // A late answer still needs its body read and closed, so its
          // connection is not left open.
          unawaited(
            answer.then((late) {
              final subscription = late.stream.listen(
                null,
                onError: (Object _) {},
              );
              unawaited(subscription.cancel());
            }, onError: (Object _) {}),
          );
          throw TimeoutException('upstream request timed out', timeout);
        },
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        // Fixed before the body is touched, so a read that fails cannot
        // change it.
        failure = response.statusCode == 429
            ? await _quotaOrBusy(
                response.stream,
                timeout,
              ).timeout(timeout, onTimeout: () => FailureReason.providerBusy)
            : _reasonForStatus(response.statusCode);
        if (response.statusCode != 429) {
          final body = response.stream.listen(null, cancelOnError: true);
          try {
            await body.asFuture<void>().timeout(timeout);
          } finally {
            unawaited(body.cancel());
          }
        }
        if (!abort.isCompleted) abort.complete();
        if (!established.isCompleted) established.complete(false);
        finish();
        if (!frames.isClosed) await frames.close();
        return;
      }
      if (!established.isCompleted) established.complete(true);
      accepted = true;

      final pending = <int>[];
      final done = Completer<void>();
      Timer? idle;
      late final StreamSubscription<List<int>> subscription;
      void armIdle() {
        idle?.cancel();
        idle = Timer(idleTimeout, () {
          if (stop == _Stop.clean) stop = _Stop.idle;
          // Silence ends a reply that has its usage or its end marker as a
          // finished one. Any other is a provider that stopped answering.
          if (!sawUsage && !sawDone) {
            failure ??= FailureReason.providerTimeout;
          }
          if (!abort.isCompleted) abort.complete();
        });
      }

      // Ends the wait now: the idle timer stops, the provider request is
      // aborted and its events are no longer read.
      void stopReading() {
        idle?.cancel();
        if (!abort.isCompleted) abort.complete();
        unawaited(subscription.cancel());
        if (!done.isCompleted) done.complete();
      }

      subscription = response.stream.listen(
        (chunk) {
          // A chunk that cannot be read ends the stream as a failure. It
          // must not escape as an unhandled error.
          try {
            armIdle();
            pending.addAll(chunk);
            _drainEvents(pending, (frame) {
              // Nothing after a provider error or the end marker is read or
              // forwarded.
              if (providerFailed || sawDone) return;
              final payloads = _payloads(frame);
              var doneInFrame = false;
              for (final payload in payloads) {
                if (payload == '[DONE]') {
                  sawDone = true;
                  doneInFrame = true;
                  continue;
                }
                final object = _jsonObject(payload);
                if (object == null) continue;
                if (object['error'] != null) {
                  providerFailed = true;
                  failure ??= FailureReason.replyBroken;
                  stopReading();
                  return;
                }
                reply.observeStream(object);
                final usage = object['usage'];
                if (usage is! Map) continue;
                final promptTokens = usage['prompt_tokens'];
                final completionTokens = usage['completion_tokens'];
                if (promptTokens is int && completionTokens is int) {
                  prompt = promptTokens;
                  completion = completionTokens;
                  sawUsage = true;
                  // The counts are taken, so the cached part beside them
                  // can be read.
                  reply.observeUsage(usage, promptTokens: promptTokens);
                }
              }
              if (payloads.any((payload) => payload.isNotEmpty)) {
                sawData = true;
              }
              forwarded = true;
              if (!frames.isClosed) frames.add(frame);
              if (doneInFrame) stopReading();
            });
          } catch (_) {
            broke();
            stopReading();
          }
        },
        onError: (Object error, StackTrace stack) {
          idle?.cancel();
          // After the idle timer it is that timer's abort that ends the
          // stream, and the timer has already said who is at fault.
          broke();
          if (!done.isCompleted) done.complete();
        },
        onDone: () {
          idle?.cancel();
          if (!done.isCompleted) done.complete();
        },
        cancelOnError: true,
      );
      frames.onCancel = () async {
        stop = _Stop.cancelled;
        idle?.cancel();
        if (!abort.isCompleted) abort.complete();
        await subscription.cancel();
        if (!done.isCompleted) done.complete();
      };
      armIdle();
      await done.future;
      idle?.cancel();

      endStream();
      finish();
      if (!frames.isClosed) await frames.close();
    } on TimeoutException {
      // The provider did not answer in time.
      if (!accepted) failure ??= FailureReason.providerTimeout;
      endCall();
    } on http.ClientException {
      if (!accepted) failure ??= FailureReason.providerDown;
      endCall();
    } on IOException {
      if (!accepted) failure ??= FailureReason.providerDown;
      endCall();
    } catch (_) {
      // Neither the connection nor the provider: the relay itself.
      if (!accepted) failure ??= FailureReason.relayError;
      endCall();
    }
  }

  http.AbortableRequest _request(
    Map<String, Object?> body,
    Future<void> abort,
  ) {
    final request = http.AbortableRequest(
      'POST',
      _completionsUri(baseUrl),
      abortTrigger: abort,
    );
    request.headers['authorization'] = 'Bearer $apiKey';
    request.headers['content-type'] = 'application/json';
    request.body = jsonEncode(body);
    return request;
  }
}

enum _Stop { clean, idle, cancelled, failed }

Uri _completionsUri(Uri baseUrl) {
  final basePath = baseUrl.path;
  final path = basePath.endsWith('/')
      ? '${basePath}chat/completions'
      : '$basePath/chat/completions';
  return baseUrl.replace(path: path);
}

/// The usage of a 2xx completion body. Throws [UpstreamUnavailable] with
/// [FailureReason.replyBroken] when the body is not a usable completion.
///
/// [facts], when given, is told the cached count the body reports beside
/// its usage, and what it said about the reply, only once it passed those
/// checks.
UpstreamUsage _usageFromBody(String body, {ReplyFacts? facts}) {
  final decoded = jsonDecode(body);
  // A 2xx body that is not a completion is an accepted reply that broke.
  const broken = UpstreamUnavailable(FailureReason.replyBroken);
  if (decoded is! Map) throw broken;
  if (decoded['error'] != null) throw broken;
  final usage = decoded['usage'];
  if (usage is! Map) throw broken;
  final prompt = usage['prompt_tokens'];
  final completion = usage['completion_tokens'];
  if (prompt is! int || completion is! int) throw broken;
  if (facts != null) {
    facts
      ..observeUsage(usage, promptTokens: prompt)
      ..observeBody(decoded);
  }
  return UpstreamUsage(
    promptTokens: prompt,
    completionTokens: completion,
    estimated: false,
    relayed: true,
  );
}

/// Why a call that got no error status failed on the way: out of time, a
/// reply that broke after the provider accepted, or a provider that could not
/// be reached.
FailureReason _transportReason({
  required bool timedOut,
  required bool accepted,
}) {
  if (timedOut) return FailureReason.providerTimeout;
  return accepted ? FailureReason.replyBroken : FailureReason.providerDown;
}

/// Why the provider refused a call, from its status alone.
FailureReason _reasonForStatus(int status) => switch (status) {
  401 || 403 => FailureReason.providerKey,
  402 => FailureReason.providerQuota,
  429 => FailureReason.providerBusy,
  >= 400 && < 500 => FailureReason.providerRejected,
  _ => FailureReason.providerDown,
};

/// Largest 429 error body that is read.
const int _maxQuotaBodyBytes = 64 * 1024;

/// Why the provider answered 429: [FailureReason.providerQuota] when the
/// error body is JSON whose `error.code` is `insufficient_quota`, and
/// [FailureReason.providerBusy] otherwise.
///
/// Only that code is read. The body is read to at most
/// [_maxQuotaBodyBytes] bytes and for at most [timeout]; unreadable, not
/// JSON, larger or too slow all mean busy.
Future<FailureReason> _quotaOrBusy(
  Stream<List<int>> stream,
  Duration timeout,
) async {
  final watch = Stopwatch()..start();
  try {
    final bytes = <int>[];
    await for (final chunk in stream.timeout(timeout)) {
      if (watch.elapsed > timeout) return FailureReason.providerBusy;
      bytes.addAll(chunk);
      if (bytes.length > _maxQuotaBodyBytes) return FailureReason.providerBusy;
    }
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is Map) {
      final error = decoded['error'];
      if (error is Map && error['code'] == 'insufficient_quota') {
        return FailureReason.providerQuota;
      }
    }
  } catch (_) {
    // Unreadable, not UTF-8, not JSON, or too slow.
  }
  return FailureReason.providerBusy;
}

void _drainEvents(List<int> pending, void Function(String frame) emit) {
  while (true) {
    final end = _separator(pending);
    if (end < 0) return;
    final frame = utf8.decode(pending.sublist(0, end));
    pending.removeRange(0, end);
    emit(frame);
  }
}

/// The exclusive end of the first complete event in [data], or -1.
///
/// A blank line ends an event. Lines end with LF or CRLF (a lone CR is not
/// supported), so an event ends at the first LF followed by LF or by CR LF.
/// A buffer ending in LF or LF CR waits for more bytes.
int _separator(List<int> data) {
  for (var i = 0; i < data.length - 1; i++) {
    if (data[i] != 10) continue;
    if (data[i + 1] == 10) return i + 2;
    if (data[i + 1] == 13 && i + 2 < data.length && data[i + 2] == 10) {
      return i + 3;
    }
  }
  return -1;
}

bool _relayed(_Stop stop, bool forwarded, bool sawData) {
  if (stop == _Stop.cancelled) return forwarded;
  return sawData;
}

/// The JSON object [payload] decodes to, or null when it is not one.
Map? _jsonObject(String payload) {
  try {
    final decoded = jsonDecode(payload);
    return decoded is Map ? decoded : null;
  } on FormatException {
    // Not JSON: relayed unchanged, and it carries neither error nor usage.
  }
  return null;
}

/// The `data` payloads of one forwarded chunk, read the way the kit's
/// client reads them.
///
/// A chunk holds zero or more events. Lines are split on `\n`, `\r\n` or
/// `\r`. Comment lines and fields other than `data` are skipped, and one
/// leading space after the colon is stripped. The `data` lines of one event
/// are joined with `\n`, and a blank line ends an event.
List<String> _payloads(String chunk) {
  final payloads = <String>[];
  var dataLines = <String>[];
  for (final line in chunk.split(_lineEnd)) {
    if (line.isEmpty) {
      if (dataLines.isNotEmpty) payloads.add(dataLines.join('\n'));
      dataLines = [];
      continue;
    }
    if (line.startsWith(':')) continue;
    final colon = line.indexOf(':');
    final field = colon < 0 ? line : line.substring(0, colon);
    if (field != 'data') continue;
    var value = colon < 0 ? '' : line.substring(colon + 1);
    if (value.startsWith(' ')) value = value.substring(1);
    dataLines.add(value);
  }
  if (dataLines.isNotEmpty) payloads.add(dataLines.join('\n'));
  return payloads;
}

final RegExp _lineEnd = RegExp(r'\r\n|\r|\n');

String _unavailableFrame() {
  return 'data: {"error":{"code":"upstream_unavailable","message":"Upstream provider is unavailable."}}\n\n';
}

/// The end marker of a stream, as a frame.
const String _doneFrame = 'data: [DONE]\n\n';
