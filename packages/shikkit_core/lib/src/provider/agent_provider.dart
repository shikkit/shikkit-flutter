import 'messages.dart';

/// Normalized completion API used by the agent loop.
abstract interface class AgentProvider {
  /// Completes [request] and returns a normalized response.
  Future<ModelResponse> complete(ModelRequest request);
}

/// Provider that can deliver a completion as it is generated.
abstract interface class StreamingAgentProvider implements AgentProvider {
  /// Streams [request] until one [ModelCompleted] event.
  ///
  /// Text arrives as [ModelTextDelta] events. Completing [abort] asks the
  /// provider to stop the underlying request.
  Stream<ModelStreamEvent> completeStream(
    ModelRequest request, {
    Future<void>? abort,
  });
}

/// One event from [StreamingAgentProvider.completeStream].
sealed class ModelStreamEvent {
  /// Creates a stream event.
  const ModelStreamEvent();
}

/// A piece of assistant text from a streaming completion.
final class ModelTextDelta extends ModelStreamEvent {
  /// Creates a delta carrying [text].
  const ModelTextDelta(this.text);

  /// Newly arrived assistant text.
  final String text;
}

/// The streaming completion finished and has been assembled.
final class ModelCompleted extends ModelStreamEvent {
  /// Creates the final event for [response].
  const ModelCompleted(this.response);

  /// Assembled text, tool calls, finish reason, and usage.
  final ModelResponse response;
}
