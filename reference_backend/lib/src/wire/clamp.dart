import 'dart:convert';

/// A request the backend may forward, or a refusal.
sealed class ClampResult {}

/// Sanitized chat-completions body.
final class ClampedRequest extends ClampResult {
  /// [body] contains only allow-listed fields. [isStream] follows `stream`.
  ClampedRequest(this.body, {required this.isStream});

  /// Body to send upstream.
  final Map<String, Object?> body;

  /// True when the client asked for an SSE response.
  final bool isStream;
}

/// Why [clampChatRequest] refused.
enum ClampRefusalKind {
  /// Body bytes or the input estimate exceed the ceiling.
  tooLarge,

  /// JSON is missing, not an object, or has no message list.
  invalidRequest,
}

/// A typed refusal from [clampChatRequest].
final class ClampRefusal extends ClampResult {
  /// [kind] selects `request_too_large` or `invalid_request`.
  ClampRefusal(this.kind);

  /// Which refusal to return.
  final ClampRefusalKind kind;
}

/// Parses a raw chat-completions body.
///
/// Returns null when the text is not JSON, not an object, or has no
/// `messages` list. Only the shape is checked here; sizes and `max_tokens`
/// are checked by [clampParsedChatRequest].
Map<String, Object?>? parseChatRequest(String rawBody) {
  final Object? decoded;
  try {
    decoded = jsonDecode(rawBody);
  } on FormatException {
    return null;
  }
  if (decoded is! Map) return null;
  final body = Map<String, Object?>.from(decoded);
  if (body['messages'] is! List) return null;
  return body;
}

/// Validates and clamps a raw chat-completions body.
///
/// Oversized bodies are [ClampRefusalKind.tooLarge] before JSON is parsed.
/// The input estimate is `jsonEncode(messages).length + jsonEncode(tools).length`
/// characters, integer-divided by 4. Equal to [maxInputTokens] is allowed.
ClampResult clampChatRequest(
  String rawBody, {
  required String model,
  required int maxOutputTokens,
  required int maxInputTokens,
  required int maxRequestBytes,
  String? reasoningEffort,
  String outputLimitField = 'max_tokens',
}) {
  if (utf8.encode(rawBody).length > maxRequestBytes) {
    return ClampRefusal(ClampRefusalKind.tooLarge);
  }
  final body = parseChatRequest(rawBody);
  if (body == null) return ClampRefusal(ClampRefusalKind.invalidRequest);
  return clampParsedChatRequest(
    body,
    model: model,
    maxOutputTokens: maxOutputTokens,
    maxInputTokens: maxInputTokens,
    reasoningEffort: reasoningEffort,
    outputLimitField: outputLimitField,
  );
}

/// Validates and clamps a body returned by [parseChatRequest].
///
/// The input estimate is `jsonEncode(messages).length + jsonEncode(tools).length`
/// characters, integer-divided by 4. Equal to [maxInputTokens] is allowed.
ClampResult clampParsedChatRequest(
  Map<String, Object?> body, {
  required String model,
  required int maxOutputTokens,
  required int maxInputTokens,
  String? reasoningEffort,
  String outputLimitField = 'max_tokens',
}) {
  final messages = body['messages'];
  if (messages is! List) {
    return ClampRefusal(ClampRefusalKind.invalidRequest);
  }

  var chars = jsonEncode(messages).length;
  if (body.containsKey('tools')) {
    chars += jsonEncode(body['tools']).length;
  }
  if (chars ~/ 4 > maxInputTokens) {
    return ClampRefusal(ClampRefusalKind.tooLarge);
  }

  final requested = body['max_tokens'];
  final int maxTokens;
  if (requested == null) {
    maxTokens = maxOutputTokens;
  } else if (requested is int) {
    maxTokens = requested < maxOutputTokens ? requested : maxOutputTokens;
  } else {
    return ClampRefusal(ClampRefusalKind.invalidRequest);
  }

  final stream = body['stream'] == true;
  final forwarded = <String, Object?>{
    'model': model,
    'messages': messages,
    outputLimitField: maxTokens,
  };
  if (body.containsKey('tools')) forwarded['tools'] = body['tools'];
  if (body.containsKey('tool_choice')) {
    forwarded['tool_choice'] = body['tool_choice'];
  }
  if (body.containsKey('stream')) forwarded['stream'] = body['stream'];
  if (body.containsKey('temperature')) {
    forwarded['temperature'] = body['temperature'];
  }
  if (stream) {
    forwarded['stream_options'] = {'include_usage': true};
  }
  if (reasoningEffort != null) {
    forwarded['reasoning_effort'] = reasoningEffort;
  }
  return ClampedRequest(forwarded, isStream: stream);
}
