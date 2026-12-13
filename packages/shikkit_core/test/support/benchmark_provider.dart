import 'dart:convert';

import 'package:shikkit_core/shikkit_core.dart';

/// Deterministic provider for the cost benchmark (research R12).
///
/// [complete] serves the next scripted response and replaces its usage.
/// Prompt tokens are the serialized request length divided by 4, using the
/// same message and tool JSON the loop uses to measure a request. Cached
/// prompt tokens are the identical leading run shared with the previous
/// request, divided by 4, then rounded down to a 128-token increment, and
/// only when that shared run is above 1024 tokens. Completion tokens are the
/// scripted response text divided by 4, with a floor of 1, so both runs of
/// one script report the same output.
class BenchmarkProvider implements AgentProvider {
  /// Creates a provider that serves [responses] in order.
  BenchmarkProvider(Iterable<ModelResponse> responses)
    : _responses = List<ModelResponse>.of(responses);

  final List<ModelResponse> _responses;
  String? _previousSerialized;

  /// Requests in call order.
  final List<ModelRequest> requests = [];

  @override
  Future<ModelResponse> complete(ModelRequest request) {
    requests.add(request);
    if (_responses.isEmpty) {
      throw StateError('BenchmarkProvider response queue is empty.');
    }
    final scripted = _responses.removeAt(0);
    final serialized = benchmarkSerializedRequest(request);
    final previous = _previousSerialized;
    _previousSerialized = serialized;
    final shared = previous == null
        ? 0
        : benchmarkSharedTokens(previous, serialized);
    return Future<ModelResponse>.value(
      ModelResponse(
        content: scripted.content,
        toolCalls: scripted.toolCalls,
        finishReason: scripted.finishReason,
        usage: ModelUsage(
          promptTokens: benchmarkPromptTokens(serialized),
          completionTokens: benchmarkCompletionTokens(scripted),
          cachedPromptTokens: benchmarkCachedPromptTokens(shared),
        ),
      ),
    );
  }
}

/// JSON of [request] in the loop's request-size layout.
///
/// Messages (system, then history) come first and tool definitions follow,
/// matching `AgentConversation`'s character count. The length of this string
/// divided by 4 is the benchmark prompt-token count.
String benchmarkSerializedRequest(ModelRequest request) {
  return jsonEncode({
    'messages': [
      for (final message in request.promptMessages)
        {
          'role': message.role.name,
          'content': message.content,
          'toolCallId': message.toolCallId,
          'toolCalls': [
            if (message.toolCalls != null)
              for (final call in message.toolCalls!)
                {
                  'id': call.id,
                  'name': call.name,
                  'arguments': call.argumentsJson,
                },
          ],
        },
    ],
    'tools': [for (final tool in request.tools) tool.toToolDefinition()],
  });
}

/// Prompt tokens for a [benchmarkSerializedRequest] string.
int benchmarkPromptTokens(String serialized) => serialized.length ~/ 4;

/// Tokens in the identical leading run of [previous] and [current].
int benchmarkSharedTokens(String previous, String current) {
  final limit = previous.length < current.length
      ? previous.length
      : current.length;
  var index = 0;
  while (index < limit &&
      previous.codeUnitAt(index) == current.codeUnitAt(index)) {
    index++;
  }
  return index ~/ 4;
}

/// Cached tokens for a shared leading run of [sharedTokens].
///
/// A run of 1024 tokens or fewer is reported as zero. A longer run is
/// rounded down to a multiple of 128, which can land on 1024.
int benchmarkCachedPromptTokens(int sharedTokens) {
  if (sharedTokens <= 1024) return 0;
  return (sharedTokens ~/ 128) * 128;
}

/// Completion tokens for a scripted [response]. At least 1.
int benchmarkCompletionTokens(ModelResponse response) {
  var chars = response.content?.length ?? 0;
  for (final call in response.toolCalls) {
    chars += call.name.length + call.argumentsJson.length;
  }
  final tokens = chars ~/ 4;
  return tokens < 1 ? 1 : tokens;
}
