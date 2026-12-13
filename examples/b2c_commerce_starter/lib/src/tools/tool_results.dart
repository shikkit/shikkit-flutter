/// Raw result for a tool status that is not a successful catalog or cart read.
///
/// Cards use the default presentation for this type. [toModelView] is the
/// compact map sent to the model.
class ToolNotice {
  /// Creates a notice. [data] is copied into the model view after [message].
  const ToolNotice({required this.status, this.message, this.data});

  /// Status string from the tool contract, such as `not_seen`.
  final String status;

  /// Safe text for the shopper and the model.
  final String? message;

  /// Extra status fields, such as `max` or `alternatives`.
  final Map<String, Object?>? data;

  /// Model view: `status`, then [message] when set, then [data].
  Map<String, Object?> toModelView() {
    return {
      'status': status,
      if (message != null) 'message': message,
      ...?data,
    };
  }
}
