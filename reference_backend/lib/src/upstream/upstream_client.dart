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
  });

  /// Prompt tokens, or request characters ÷ 4 when [estimated].
  final int promptTokens;

  /// Completion tokens, or relayed characters ÷ 4 when [estimated].
  final int completionTokens;

  /// True when these counts were not taken from a provider usage object.
  final bool estimated;

  /// True when at least one stream frame was given to the caller.
  final bool relayed;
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
  /// provider request. A drop after output that delivered no usage appends
  /// one `upstream_unavailable` frame and does not append `[DONE]`. A stream
  /// that delivered usage and ends without `[DONE]` is ended with one
  /// `data: [DONE]` frame instead, and no error frame.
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
    int? prompt;
    int? completion;
    var stop = _Stop.clean;

    void finish() {
      if (usage.isCompleted) return;
      if (sawUsage && prompt != null && completion != null) {
        usage.complete(
          UpstreamUsage(
            promptTokens: prompt!,
            completionTokens: completion!,
            estimated: false,
            relayed: emitted.isNotEmpty,
          ),
        );
        return;
      }
      final relayed = emitted.where((frame) => !_isUnavailableFrame(frame));
      usage.complete(
        UpstreamUsage(
          promptTokens: encoded.length ~/ 4,
          completionTokens: relayed.join().length ~/ 4,
          estimated: true,
          relayed: emitted.isNotEmpty,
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

      subscription = response.stream.listen(
        (chunk) {
          armIdle();
          pending.addAll(chunk);
          _drainEvents(pending, (frame) {
            _observe(frame, (nextPrompt, nextCompletion, doneFrame) {
              if (nextPrompt != null) {
                prompt = nextPrompt;
                completion = nextCompletion;
                sawUsage = true;
              }
              if (doneFrame) sawDone = true;
            });
            emitted.add(frame);
            if (!frames.isClosed) frames.add(frame);
          });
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

      if (stop != _Stop.cancelled &&
          !sawDone &&
          !sawUsage &&
          emitted.isNotEmpty &&
          !frames.isClosed) {
        final failure = _unavailableFrame();
        emitted.add(failure);
        frames.add(failure);
      }
      if (stop != _Stop.cancelled && sawUsage && !sawDone && !frames.isClosed) {
        // CR-0006: the usage chunk is the last of the provider's data, so a
        // close after it is a finished stream. End it with the end marker.
        final end = _doneFrame;
        emitted.add(end);
        frames.add(end);
      }
      finish();
      if (!frames.isClosed) await frames.close();
    } on TimeoutException {
      if (!established.isCompleted) established.complete(false);
      finish();
      if (!frames.isClosed) await frames.close();
    } on http.ClientException {
      if (!established.isCompleted) established.complete(false);
      finish();
      if (!frames.isClosed) await frames.close();
    } catch (_) {
      if (!established.isCompleted) established.complete(false);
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

void _observe(
  String frame,
  void Function(int? prompt, int? completion, bool done) report,
) {
  final payload = _payload(frame);
  if (payload == '[DONE]') {
    report(null, null, true);
    return;
  }
  try {
    final decoded = jsonDecode(payload);
    if (decoded is! Map) {
      report(null, null, false);
      return;
    }
    final usage = decoded['usage'];
    if (usage is! Map) {
      report(null, null, false);
      return;
    }
    final prompt = usage['prompt_tokens'];
    final completion = usage['completion_tokens'];
    if (prompt is int && completion is int) {
      report(prompt, completion, false);
      return;
    }
  } on FormatException {
    // Non-JSON frames are relayed unchanged and carry no usage.
  }
  report(null, null, false);
}

String _unavailableFrame() {
  return 'data: {"error":{"code":"upstream_unavailable","message":"Upstream provider is unavailable."}}\n\n';
}

/// The end marker of a stream, as a frame.
const String _doneFrame = 'data: [DONE]\n\n';

bool _isUnavailableFrame(String frame) {
  final payload = _payload(frame);
  if (!payload.startsWith('{')) return false;
  try {
    final decoded = jsonDecode(payload);
    if (decoded is! Map) return false;
    final error = decoded['error'];
    if (error is! Map) return false;
    return error['code'] == 'upstream_unavailable';
  } on FormatException {
    return false;
  }
}

String _payload(String frame) {
  final trimmed = frame.trim();
  if (trimmed.startsWith('data:')) return trimmed.substring(5).trim();
  return trimmed;
}
