import 'package:shikkit_core/shikkit_core.dart';

/// Start of the fixed system text of the request that writes a summary of
/// earlier conversation. The conversation sends nothing else with it.
const summarySystemPrefix = 'You keep the memory of a chat assistant.';

/// True for the request the conversation makes to write a summary.
bool isSummaryRequest(ModelRequest request) {
  final system = request.system;
  return system != null && system.startsWith(summarySystemPrefix);
}

Never _failSummary() {
  throw ProviderException('scripted summary failure');
}

/// Wraps [inner] and fails every summary request, as a provider outage would.
///
/// A summary request is known by its system text (see [isSummaryRequest]).
/// It is recorded in [summaryRequests] and answered with a throw; the
/// conversation then falls back to shortening and dropping older turns, as it
/// does without a summary. Every other call reaches [inner] unchanged, so a
/// fixed queue of scripted replies keeps its order. The wrapper is not a
/// [StreamingAgentProvider] even when [inner] is: the conversation always
/// asks for summaries without streaming.
class SummaryFailingProvider implements AgentProvider {
  /// Creates a wrapper around [inner].
  SummaryFailingProvider(this._inner);

  final AgentProvider _inner;

  /// Summary requests in call order.
  final List<ModelRequest> summaryRequests = [];

  @override
  Future<ModelResponse> complete(ModelRequest request) {
    if (isSummaryRequest(request)) {
      summaryRequests.add(request);
      _failSummary();
    }
    return _inner.complete(request);
  }
}

/// [SummaryFailingProvider] around a provider that also streams.
///
/// Streamed chat calls reach [inner] unchanged. A summary request never
/// streams, so it always takes [complete] and fails there.
class SummaryFailingStreamingProvider implements StreamingAgentProvider {
  /// Creates a wrapper around [inner].
  SummaryFailingStreamingProvider(this._inner);

  final StreamingAgentProvider _inner;

  /// Summary requests in call order.
  final List<ModelRequest> summaryRequests = [];

  @override
  Future<ModelResponse> complete(ModelRequest request) {
    if (isSummaryRequest(request)) {
      summaryRequests.add(request);
      _failSummary();
    }
    return _inner.complete(request);
  }

  @override
  Stream<ModelStreamEvent> completeStream(
    ModelRequest request, {
    Future<void>? abort,
  }) {
    return _inner.completeStream(request, abort: abort);
  }
}
