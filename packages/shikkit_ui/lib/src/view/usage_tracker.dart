import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shikkit_core/shikkit_core.dart';

import '../controller/agent_chat_controller.dart';
import '../controller/chat_phase.dart';

/// Clock the usage indicator reads for its text and its timer.
///
/// Internal test seam, hidden from the package export. Tests move it with
/// [relayAllowancesClock] and `tester.pump`.
DateTime Function() usageClock = DateTime.now;

/// Holds the latest usable usage share for one chat view.
///
/// Internal to the view layer, hidden from the package export. It makes one
/// read at a time and stops its timer when the number is dropped or the view
/// leaves.
class UsageTracker extends ChangeNotifier {
  /// Creates a tracker for [controller] over [conversation].
  UsageTracker({required this.controller, required this.conversation}) {
    _turnEnded = chatUsageTurnEnded(controller);
    _dropped = chatUsageDropped(controller);
    _newChat = chatUsageNewChat(controller);
    _turnEnded.addListener(_onTurnEnded);
    _dropped.addListener(_onDropped);
    _newChat.addListener(_onNewChat);
  }

  /// The controller whose turn ends and chat changes this tracker follows.
  final AgentChatController controller;

  /// The conversation whose usage is read.
  final AgentConversation conversation;

  late final Listenable _turnEnded;
  late final Listenable _dropped;
  late final Listenable _newChat;

  RelayUsage? _usage;

  /// The held usage share, or null when none is known.
  RelayUsage? get usage => _usage;

  Timer? _timer;
  var _inFlight = false;
  var _again = false;
  var _generation = 0;
  var _started = false;
  var _waitingForHistory = false;
  var _disposed = false;

  /// Starts reading when the indicator is shown.
  ///
  /// While the controller is loading a saved chat or clearing for a new one,
  /// the first read waits until that settles.
  void start() {
    if (_disposed || _started) return;
    _started = true;
    if (chatUsageAwaitsHistory(controller)) {
      _waitingForHistory = true;
      controller.addListener(_onController);
      return;
    }
    _startRead();
  }

  void _onController() {
    if (_disposed || !_waitingForHistory) return;
    if (chatUsageAwaitsHistory(controller)) return;
    controller.removeListener(_onController);
    _waitingForHistory = false;
    _startRead();
  }

  void _onTurnEnded() {
    if (_disposed || !_started || _waitingForHistory) return;
    if (_inFlight) {
      _again = true;
      return;
    }
    _startRead();
  }

  void _onDropped() {
    if (_disposed) return;
    _usage = null;
    _timer?.cancel();
    _timer = null;
    _generation++;
    _again = false;
    _notify();
  }

  void _onNewChat() {
    if (_disposed || !_started) return;
    if (_waitingForHistory) {
      controller.removeListener(_onController);
      _waitingForHistory = false;
    }
    final generation = _generation;
    unawaited(() async {
      bool signedIn;
      try {
        signedIn = await conversation.isSignedIn();
      } catch (_) {
        signedIn = false;
      }
      if (_disposed ||
          _generation != generation ||
          !signedIn ||
          controller.phase == ChatPhase.signedOut) {
        return;
      }
      if (_inFlight) {
        _again = true;
        return;
      }
      _startRead();
    }());
  }

  void _startRead() {
    if (_disposed || _inFlight || !_started || _waitingForHistory) return;
    _inFlight = true;
    final generation = _generation;
    unawaited(_read(generation));
  }

  Future<void> _read(int generation) async {
    RelayUsage? answer;
    try {
      answer = await conversation.readUsage();
    } catch (_) {
      answer = null;
    }
    _onAnswer(generation, answer);
  }

  void _onAnswer(int generation, RelayUsage? answer) {
    if (_disposed) return;
    _inFlight = false;
    if (generation != _generation) {
      if (_again) {
        _again = false;
        _startRead();
      }
      return;
    }
    if (_again) {
      _again = false;
      _startRead();
      return;
    }
    _usage = answer;
    if (answer == null) {
      _timer?.cancel();
      _timer = null;
    } else {
      _scheduleTimer();
    }
    _notify();
  }

  void _scheduleTimer() {
    _timer?.cancel();
    final held = _usage;
    if (held == null || _disposed) return;
    final now = usageClock();
    final remaining = held.resetsAt.difference(now);
    Duration delay;
    if (remaining <= Duration.zero) {
      delay = Duration.zero;
    } else {
      final millis = remaining.inMilliseconds;
      final rem = millis % Duration.millisecondsPerMinute;
      delay = rem == 0
          ? const Duration(minutes: 1)
          : Duration(milliseconds: rem);
      if (delay > const Duration(minutes: 1)) {
        delay = const Duration(minutes: 1);
      }
      if (delay > remaining) delay = remaining;
    }
    _timer = Timer(delay, _onTimer);
  }

  void _onTimer() {
    _timer = null;
    if (_disposed) return;
    final held = _usage;
    if (held != null && !held.resetsAt.isAfter(usageClock())) {
      _usage = null;
      _notify();
      if (_inFlight) {
        _again = true;
      } else {
        _startRead();
      }
      return;
    }
    _notify();
    _scheduleTimer();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    _turnEnded.removeListener(_onTurnEnded);
    _dropped.removeListener(_onDropped);
    _newChat.removeListener(_onNewChat);
    if (_waitingForHistory) {
      controller.removeListener(_onController);
      _waitingForHistory = false;
    }
    super.dispose();
  }
}
