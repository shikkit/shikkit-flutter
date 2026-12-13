import 'dart:async';

/// Runs a close action at most once, however many times [request] is called.
///
/// Internal to the reference relay: every `SIGINT` and `SIGTERM` calls
/// [request], and two stop signals close together must stop the server once,
/// exit normally and print no error. The started flag is set before the first
/// await, so a second request in the same turn returns without closing again.
final class OnceShutdown {
  OnceShutdown(this._close);

  final Future<void> Function() _close;
  var _started = false;
  final Completer<void> _done = Completer<void>();

  /// Completes when the close action has finished, with its error if it
  /// threw. A caller that awaits this ends loudly on a failed close.
  Future<void> get done => _done.future;

  /// Runs the close action if it has not started yet; returns at once
  /// otherwise. Never throws: a signal listener must not leave an unawaited
  /// failing future behind.
  Future<void> request() async {
    if (_started) return;
    _started = true;
    Object? error;
    StackTrace? stackTrace;
    try {
      await _close();
    } catch (caught, caughtStack) {
      error = caught;
      stackTrace = caughtStack;
    } finally {
      if (error != null) {
        _done.completeError(error, stackTrace!);
      } else {
        _done.complete();
      }
    }
  }
}
