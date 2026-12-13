/// Approves or denies one confirmation-required tool call.
///
/// Return `true` to run that call. Returning `false` or throwing declines it.
typedef ConfirmationHandler =
    Future<bool> Function(ConfirmationRequest request);

/// One confirmation-required tool call waiting for the host to approve it.
class ConfirmationRequest {
  /// Creates a request for a single tool call.
  const ConfirmationRequest({
    required this.toolCallId,
    required this.actionName,
    required this.description,
    required this.arguments,
    required this.idempotencyKey,
    this.confirmationText,
  });

  /// Identifier of the model tool call.
  final String toolCallId;

  /// Registered name of the action.
  final String actionName;

  /// Plain-language description of the action.
  final String description;

  /// Arguments that passed validation.
  final Map<String, Object?> arguments;

  /// Stable retry key for this tool call.
  ///
  /// The handler receives this same value on its action context.
  final String idempotencyKey;

  /// User-facing text copied from the tool, or null. [description] stays the
  /// model-facing text.
  final String? confirmationText;
}
