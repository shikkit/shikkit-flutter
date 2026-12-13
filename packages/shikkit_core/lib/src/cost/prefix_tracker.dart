import 'dart:convert';

import '../provider/messages.dart';

/// Estimates how much of a request repeats the previous request's leading portion.
///
/// Each request is split into stable segments: the system text, the
/// tool-definition block, then one segment per history message. The returned
/// count is the identical leading characters divided by 4. A mismatch ends
/// the comparison, so a later match does not count. The first call returns 0.
///
/// This is a local estimate. It does not read provider usage and it does not
/// change the request.
class PrefixTracker {
  List<String>? _previous;

  /// Reused tokens of [request] versus the previous one passed here.
  int reusedTokens(ModelRequest request) {
    final segments = _segments(request);
    final previous = _previous;
    _previous = segments;
    if (previous == null) return 0;
    var chars = 0;
    final limit = segments.length < previous.length
        ? segments.length
        : previous.length;
    for (var i = 0; i < limit; i++) {
      if (segments[i] != previous[i]) break;
      chars += segments[i].length;
    }
    return chars ~/ 4;
  }
}

List<String> _segments(ModelRequest request) {
  return [
    request.system ?? '',
    jsonEncode([for (final tool in request.tools) tool.toToolDefinition()]),
    for (final message in request.history) _messageSegment(message),
  ];
}

String _messageSegment(Message message) {
  return jsonEncode({
    'role': message.role.name,
    'content': message.content,
    'toolCallId': message.toolCallId,
    'toolCalls': [
      if (message.toolCalls != null)
        for (final call in message.toolCalls!)
          {'id': call.id, 'name': call.name, 'arguments': call.argumentsJson},
    ],
  });
}
