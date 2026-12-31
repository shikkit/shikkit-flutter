import '../tools/agent_tool.dart';

/// Role of one normalized chat message.
enum MessageRole {
  /// Instructions for the model.
  system,

  /// A person using the host app.
  user,

  /// The model.
  assistant,

  /// A tool result. This is data, not new instructions.
  tool,
}

/// One function call requested by the model.
class ToolCall {
  /// Creates a tool call.
  const ToolCall({
    required this.id,
    required this.name,
    required this.argumentsJson,
  });

  /// Call id the provider assigned.
  final String id;

  /// Tool name.
  final String name;

  /// JSON object encoded as a string.
  final String argumentsJson;
}

/// One chat message in the normalized format.
class Message {
  /// Creates a message.
  const Message({
    required this.role,
    this.content,
    this.toolCalls,
    this.toolCallId,
  });

  /// Who produced the message.
  final MessageRole role;

  /// Text content. Null when the assistant only requested tool calls.
  final String? content;

  /// Tool calls attached to an assistant message.
  final List<ToolCall>? toolCalls;

  /// Tool call this result answers. Set on [MessageRole.tool] messages.
  final String? toolCallId;
}

/// Token counts reported by a provider.
class ModelUsage {
  /// Creates a usage record.
  const ModelUsage({
    required this.promptTokens,
    required this.completionTokens,
    this.cachedPromptTokens,
  });

  /// Tokens in the prompt.
  final int promptTokens;

  /// Tokens in the completion.
  final int completionTokens;

  /// Cached part of [promptTokens], when the provider reported it.
  ///
  /// Null means the provider did not report a usable cached count. That is
  /// unavailable, not zero. A cached count larger than [promptTokens] is
  /// stored as null.
  final int? cachedPromptTokens;
}

/// One model completion request.
///
/// The prompt is assembled as the system text, then tool definitions, then
/// [history].
class ModelRequest {
  /// Creates a request.
  const ModelRequest({
    this.system,
    this.tools = const [],
    this.history = const [],
    this.actionsAllowed = true,
    required this.maxTokens,
  });

  /// System text. Sent before tool definitions and [history].
  final String? system;

  /// Tools the model may call. Sent after [system] and before [history].
  final List<AgentTool> tools;

  /// Earlier messages. Sent after the system text and tool definitions.
  final List<Message> history;

  /// Whether the model may call [tools].
  ///
  /// False means the tools are offered but the model is told not to call
  /// them.
  final bool actionsAllowed;

  /// Upper bound on completion tokens.
  ///
  /// Sent as `max_tokens`, except in proxy mode for a chat request the
  /// conversation marked as carrying no developer-set limit: then the relay's
  /// ceiling applies and `max_tokens` is left out.
  final int maxTokens;

  /// System message, when present, followed by [history].
  List<Message> get promptMessages {
    return [
      if (system != null && system!.isNotEmpty)
        Message(role: MessageRole.system, content: system),
      ...history,
    ];
  }
}

/// Normalized completion from a provider.
class ModelResponse {
  /// Creates a response.
  const ModelResponse({
    this.content,
    this.toolCalls = const [],
    this.finishReason,
    this.usage,
    this.relayRequestId,
  });

  /// Assistant text, when the model returned any.
  final String? content;

  /// Tool calls the model requested.
  final List<ToolCall> toolCalls;

  /// Provider finish reason, such as `stop` or `length`.
  final String? finishReason;

  /// Provider usage, when the response included it.
  final ModelUsage? usage;

  /// The relay's `X-ShikKit-Request-Id` for this call, when it sent one.
  ///
  /// Null when the endpoint sent no such header, or when the value was not a
  /// usable id. The client sends nothing because of this field.
  final String? relayRequestId;
}
