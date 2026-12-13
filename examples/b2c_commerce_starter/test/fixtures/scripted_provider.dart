import 'dart:convert';

import 'package:shikkit_core/shikkit_core.dart';

/// Provider that returns scripted responses in order.
///
/// Each step receives the [ModelRequest] that triggered it. Every request is
/// appended to [requests] before the step runs, so tests can assert on system
/// text, tools, and history.
class ScriptedProvider implements AgentProvider {
  /// Creates a provider that plays [steps] in order.
  ScriptedProvider(this._steps);

  final List<Future<ModelResponse> Function(ModelRequest request)> _steps;

  /// Requests in call order.
  final List<ModelRequest> requests = [];

  @override
  Future<ModelResponse> complete(ModelRequest request) {
    requests.add(request);
    return _steps.removeAt(0)(request);
  }
}

/// A [ModelResponse] whose only action is a tool call.
///
/// [args] is encoded as the tool call's JSON object.
ModelResponse toolCall(String id, String name, Map<String, Object?> args) {
  return ModelResponse(
    toolCalls: [ToolCall(id: id, name: name, argumentsJson: jsonEncode(args))],
  );
}

/// A [ModelResponse] that speaks [text] and calls no tools.
ModelResponse say(String text) => ModelResponse(content: text);
