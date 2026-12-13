import 'dart:async';

/// Cancels one streamed conversation run.
///
/// [cancel] is idempotent. Only stream entry points observe this token.
class TurnCancellation {
  final Completer<void> _completer = Completer<void>();
  var _cancelled = false;

  /// Marks this run cancelled. A second call does nothing.
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _completer.complete();
  }

  /// Whether [cancel] has been called.
  bool get isCancelled => _cancelled;

  /// Completes once when [cancel] is called.
  Future<void> get whenCancelled => _completer.future;
}
