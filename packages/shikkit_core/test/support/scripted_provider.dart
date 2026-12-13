import 'package:shikkit_core/shikkit_core.dart';

/// Provider that returns a fixed queue of [ModelResponse]s.
///
/// Each [complete] records the request, then takes the next scripted response.
/// [usageFor] replaces that response's usage when it returns non-null.
/// [cachedFor] is evaluated for every request. Feature 001 [ModelUsage] has no
/// cached-token field, so the callback's value is kept on [cachedTokens]
/// rather than copied onto the response.
class ScriptedProvider implements AgentProvider {
  /// Creates a provider that serves [responses] in order.
  ScriptedProvider(
    Iterable<ModelResponse> responses, {
    this.usageFor,
    this.cachedFor,
  }) : _responses = List<ModelResponse>.of(responses);

  final List<ModelResponse> _responses;

  /// Optional usage for a request. Null keeps the scripted response's usage.
  final ModelUsage? Function(ModelRequest request)? usageFor;

  /// Optional cached-token count for a request.
  ///
  /// The return value is recorded on [cachedTokens]. It is not attached to
  /// [ModelResponse], which cannot represent cached tokens yet.
  final int? Function(ModelRequest request)? cachedFor;

  /// Requests in call order.
  final List<ModelRequest> requests = [];

  /// Values returned by [cachedFor], one per [complete] call.
  ///
  /// An entry is null when [cachedFor] is omitted or returns null.
  final List<int?> cachedTokens = [];

  @override
  Future<ModelResponse> complete(ModelRequest request) {
    requests.add(request);
    if (_responses.isEmpty) {
      throw StateError('ScriptedProvider response queue is empty.');
    }
    final scripted = _responses.removeAt(0);
    cachedTokens.add(cachedFor?.call(request));
    final usage = usageFor?.call(request);
    if (usage == null) return Future<ModelResponse>.value(scripted);
    return Future<ModelResponse>.value(
      ModelResponse(
        content: scripted.content,
        toolCalls: scripted.toolCalls,
        finishReason: scripted.finishReason,
        usage: usage,
      ),
    );
  }
}
