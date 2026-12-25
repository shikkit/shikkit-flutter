import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// Token counts from an upstream response, or from the estimate rule.
final class UpstreamUsage {
  /// [estimated] is true when the provider did not send usage.
  const UpstreamUsage({
    required this.promptTokens,
    required this.completionTokens,
    required this.estimated,
    this.relayed = false,
    this.failed = false,
  });

  /// Prompt tokens, or request characters ÷ 4 when [estimated].
  final int promptTokens;

  /// Completion tokens, or relayed characters ÷ 4 when [estimated].
  final int completionTokens;

  /// True when these counts were not taken from a provider usage object.
  final bool estimated;

  /// True when at least one provider event with data was given to the
  /// caller. After a caller cancel, true when any chunk was given.
  final bool relayed;

  /// The relay ended the stream with its own error frame.
  final bool failed;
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
/// The message never includes the upstream body.
final class UpstreamUnavailable implements Exception {
  /// A failure with no upstream text.
  const UpstreamUnavailable();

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

  /// How long [complete] may wait for the provider.
  final Duration timeout;

  /// Maximum gap between stream bytes.
  final Duration idleTimeout;

  final http.Client _http;
  final bool _ownsClient;

  /// Sends [body] and returns the JSON completion.
  ///
  /// [callerHeaders] are ignored so the user's Authorization is never forwarded.
  Future<UpstreamCompletion> complete(
    Map<String, Object?> body, {
    Map<String, String>? callerHeaders,
  }) async {
    final abort = Completer<void>();
    final timer = Timer(timeout, () {
      if (!abort.isCompleted) abort.complete();
    });
    try {
      final response = await _http.send(_request(body, abort.future));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.stream.drain<void>();
        throw const UpstreamUnavailable();
      }
      final text = await response.stream.bytesToString().timeout(timeout);
      return UpstreamCompletion(body: text, usage: _usageFromBody(text));
    } on UpstreamUnavailable {
      rethrow;
    } on TimeoutException {
      throw const UpstreamUnavailable();
    } on http.ClientException {
      throw const UpstreamUnavailable();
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
  UpstreamRelay relay(
    Map<String, Object?> body, {
    Map<String, String>? callerHeaders,
  }) {
    final frames = StreamController<String>();
    final usage = Completer<UpstreamUsage>();
    final established = Completer<bool>();
    unawaited(_relay(body, frames, usage, established));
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
    Completer<bool> established,
  ) async {
    final abort = Completer<void>();
    final encoded = jsonEncode(body);
    final emitted = <String>[];
    var sawUsage = false;
    var sawDone = false;
    var sawData = false;
    var providerFailed = false;
    var failed = false;
    int? prompt;
    int? completion;
    var stop = _Stop.clean;
    // Whether the provider accepted the stream. A rejected call adds nothing.
    var accepted = false;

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
        return;
      }
      if (!sawDone) {
        // The usage chunk is the last of the provider's data, so a close
        // after it is a finished stream. End it with the end marker.
        frames.add(_doneFrame);
      }
    }

    void finish() {
      if (usage.isCompleted) return;
      if (sawUsage && prompt != null && completion != null) {
        usage.complete(
          UpstreamUsage(
            promptTokens: prompt!,
            completionTokens: completion!,
            estimated: false,
            relayed: _relayed(stop, emitted, sawData),
            failed: failed,
          ),
        );
        return;
      }
      usage.complete(
        UpstreamUsage(
          promptTokens: encoded.length ~/ 4,
          completionTokens: emitted.join().length ~/ 4,
          estimated: true,
          relayed: _relayed(stop, emitted, sawData),
          failed: failed,
        ),
      );
    }

    try {
      final response = await _http
          .send(_request(body, abort.future))
          .timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.stream.drain<void>();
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
              // Nothing after a provider error is read or forwarded.
              if (providerFailed) return;
              final payloads = _payloads(frame);
              for (final payload in payloads) {
                if (payload == '[DONE]') {
                  sawDone = true;
                  continue;
                }
                final object = _jsonObject(payload);
                if (object == null) continue;
                if (object['error'] != null) {
                  providerFailed = true;
                  stopReading();
                  return;
                }
                final usage = object['usage'];
                if (usage is! Map) continue;
                final promptTokens = usage['prompt_tokens'];
                final completionTokens = usage['completion_tokens'];
                if (promptTokens is int && completionTokens is int) {
                  prompt = promptTokens;
                  completion = completionTokens;
                  sawUsage = true;
                }
              }
              if (payloads.any((payload) => payload.isNotEmpty)) {
                sawData = true;
              }
              emitted.add(frame);
              if (!frames.isClosed) frames.add(frame);
            });
          } catch (_) {
            if (stop == _Stop.clean) stop = _Stop.failed;
            stopReading();
          }
        },
        onError: (Object error, StackTrace stack) {
          idle?.cancel();
          if (stop == _Stop.clean) stop = _Stop.failed;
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
      if (!established.isCompleted) established.complete(false);
      if (accepted) endStream();
      finish();
      if (!frames.isClosed) await frames.close();
    } on http.ClientException {
      if (!established.isCompleted) established.complete(false);
      if (accepted) endStream();
      finish();
      if (!frames.isClosed) await frames.close();
    } catch (_) {
      if (!established.isCompleted) established.complete(false);
      if (accepted) endStream();
      finish();
      if (!frames.isClosed) await frames.close();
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

UpstreamUsage _usageFromBody(String body) {
  final decoded = jsonDecode(body);
  if (decoded is! Map) throw const UpstreamUnavailable();
  if (decoded['error'] != null) throw const UpstreamUnavailable();
  final usage = decoded['usage'];
  if (usage is! Map) throw const UpstreamUnavailable();
  final prompt = usage['prompt_tokens'];
  final completion = usage['completion_tokens'];
  if (prompt is! int || completion is! int) throw const UpstreamUnavailable();
  return UpstreamUsage(
    promptTokens: prompt,
    completionTokens: completion,
    estimated: false,
    relayed: true,
  );
}

void _drainEvents(List<int> pending, void Function(String frame) emit) {
  while (true) {
    final split = _separator(pending);
    if (split < 0) return;
    final frame = utf8.decode(pending.sublist(0, split + 2));
    pending.removeRange(0, split + 2);
    emit(frame);
  }
}

int _separator(List<int> data) {
  for (var i = 0; i < data.length - 1; i++) {
    if (data[i] == 10 && data[i + 1] == 10) return i;
  }
  return -1;
}

bool _relayed(_Stop stop, List<String> emitted, bool sawData) {
  if (stop == _Stop.cancelled) return emitted.isNotEmpty;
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
