/// Visible state of an assistant chat, driving the banner and the composer.
enum ChatPhase {
  /// The user is signed out. Sending is unavailable.
  signedOut,

  /// No run is in progress.
  idle,

  /// A model call is in progress and no reply text has arrived.
  thinking,

  /// Assistant text is streaming.
  responding,

  /// An approved action is running.
  runningAction,

  /// A confirmation card is waiting for a decision.
  awaitingConfirmation,

  /// The last run stopped because of a provider error or a step limit.
  error,

  /// The conversation budget is exhausted. Sending stays unavailable.
  budgetExceeded,
}
