import 'dart:async';

/// Single-shot approval for one confirmation-required action.
///
/// The first [approve] or [reject] wins. Later calls are ignored.
class ConfirmationDecision {
  final Completer<bool> _completer = Completer<bool>();
  var _decided = false;

  /// Approves the action. Ignored when a decision was already made.
  void approve() => _decide(true);

  /// Rejects the action. Ignored when a decision was already made.
  void reject() => _decide(false);

  /// Whether [approve] or [reject] has already been called.
  bool get isDecided => _decided;

  /// Completes once with `true` for approval and `false` for rejection.
  Future<bool> get future => _completer.future;

  void _decide(bool approved) {
    if (_decided) return;
    _decided = true;
    _completer.complete(approved);
  }
}
