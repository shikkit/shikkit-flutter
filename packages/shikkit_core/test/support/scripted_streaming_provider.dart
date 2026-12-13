import 'dart:async';

import 'package:shikkit_core/shikkit_core.dart';

/// One scripted streaming turn: text chunks, then a final [ModelResponse].
///
/// [gates] pauses delivery. Index `i` is awaited before chunk `i`. An extra
/// entry at index `chunks.length` is awaited before the final completion
/// event. A null entry does not pause. The test resumes a gate by completing
/// its completer.
class ScriptedStreamResponse {
  /// Creates a turn that emits [chunks] and then [response].
  const ScriptedStreamResponse({
    this.chunks = const <String>[],
    required this.response,
    this.gates = const <Completer<void>?>[],
  });

  /// Text fragments, emitted in order as one text delta each.
  final List<String> chunks;

  /// Payload of the final completion event.
  ///
  /// May include tool calls, a finish reason, and [ModelUsage].
  final ModelResponse response;

  /// Optional pause points, aligned with [chunks] plus a trailing slot.
  final List<Completer<void>?> gates;

  /// Gate awaited before the event at [index], or null when none was scripted.
  ///
  /// [index] equal to `chunks.length` is the pause before the final response.
  Completer<void>? gateAt(int index) {
    if (index < 0 || index >= gates.length) return null;
    return gates[index];
  }
}

/// Streaming provider whose turns are fully scripted by the test.
///
/// Each [completeStream] records the request, then takes the next
/// [ScriptedStreamResponse]. It yields one text delta per chunk and then one
/// completion carrying [ScriptedStreamResponse.response]. A gate holds the
/// stream until the test completes it. When [abort] completes, the stream
/// stops and closes without further events.
///
/// [complete] serves the same queue and returns the scripted [ModelResponse]
/// without emitting chunks. It ignores gates.
class ScriptedStreamingProvider
    implements AgentProvider, StreamingAgentProvider {
  /// Creates a provider that serves [responses] in order.
  ScriptedStreamingProvider(Iterable<ScriptedStreamResponse> responses)
    : _responses = List<ScriptedStreamResponse>.of(responses);

  final List<ScriptedStreamResponse> _responses;
  final Completer<void> _aborted = Completer<void>();

  /// Requests in call order, from both [complete] and [completeStream].
  final List<ModelRequest> requests = [];

  /// True once an [abort] future passed to [completeStream] completes.
  bool get aborted => _aborted.isCompleted;

  /// Completes when the loop aborts an in-flight [completeStream] call.
  Future<void> get whenAborted => _aborted.future;

  @override
  Future<ModelResponse> complete(ModelRequest request) {
    requests.add(request);
    return Future<ModelResponse>.value(_take().response);
  }

  @override
  Stream<ModelStreamEvent> completeStream(
    ModelRequest request, {
    Future<void>? abort,
  }) async* {
    requests.add(request);
    if (abort != null) {
      unawaited(
        abort.then(
          (_) {
            _markAborted();
          },
          onError: (Object _, StackTrace _) {
            _markAborted();
          },
        ),
      );
    }
    final scripted = _take();
    for (var i = 0; i < scripted.chunks.length; i++) {
      if (await _paused(scripted.gateAt(i), abort)) return;
      yield ModelTextDelta(scripted.chunks[i]);
    }
    if (await _paused(scripted.gateAt(scripted.chunks.length), abort)) return;
    yield ModelCompleted(scripted.response);
  }

  ScriptedStreamResponse _take() {
    if (_responses.isEmpty) {
      throw StateError('ScriptedStreamingProvider response queue is empty.');
    }
    return _responses.removeAt(0);
  }

  void _markAborted() {
    if (!_aborted.isCompleted) _aborted.complete();
  }

  /// Waits for [gate] when one is set. Returns true when [abort] wins.
  ///
  /// With no gate, returns true only when [abort] has already completed, so
  /// a pending abort does not block the next event.
  Future<bool> _paused(Completer<void>? gate, Future<void>? abort) async {
    if (gate == null) return _abortAlreadyDone(abort);
    if (abort == null) {
      await gate.future;
      return false;
    }
    final abortedNow = await Future.any<bool>([
      gate.future.then((_) => false),
      abort.then((_) => true, onError: (Object _, StackTrace _) => true),
    ]);
    if (abortedNow) _markAborted();
    return abortedNow;
  }

  Future<bool> _abortAlreadyDone(Future<void>? abort) async {
    if (abort == null) return false;
    var done = false;
    unawaited(
      abort.then(
        (_) {
          done = true;
        },
        onError: (Object _, StackTrace _) {
          done = true;
        },
      ),
    );
    await Future<void>.value();
    if (done) _markAborted();
    return done;
  }
}

/// Non-streaming provider that runs scripted steps in order.
///
/// Each step is a zero-argument function returning a future [ModelResponse],
/// the same shape as the per-file fakes in the confirmation and loop tests.
/// The next [complete] records the request, then invokes the next step.
/// A step may return a response or throw.
class ScriptedProvider implements AgentProvider {
  /// Creates a provider that invokes [steps] in order.
  ScriptedProvider(Iterable<Future<ModelResponse> Function()> steps)
    : _steps = List<Future<ModelResponse> Function()>.of(steps);

  final List<Future<ModelResponse> Function()> _steps;

  /// Requests in call order. History is the list the loop passed in.
  final List<ModelRequest> requests = [];

  @override
  Future<ModelResponse> complete(ModelRequest request) {
    requests.add(request);
    if (_steps.isEmpty) {
      throw StateError('ScriptedProvider response queue is empty.');
    }
    return _steps.removeAt(0)();
  }
}
