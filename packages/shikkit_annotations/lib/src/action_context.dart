/// Runtime data passed to an action that needs a stable retry key.
class ActionContext {
  /// Creates context for one tool call.
  const ActionContext({required this.idempotencyKey, required this.toolCallId});

  /// Stable key for this tool call. Retries of the same call reuse it.
  final String idempotencyKey;

  /// Identifier of the model tool call that triggered the action.
  final String toolCallId;
}
