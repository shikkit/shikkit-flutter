import 'dart:async';

import 'package:shikkit_core/shikkit_core.dart';
// The chat package needs to tell "unregistered" and "no condition" apart
// without a fourth public name in the core package.
// ignore: implementation_imports
import 'package:shikkit_core/src/loop/agent_conversation.dart';
import 'package:flutter/foundation.dart';

import 'chat_entry.dart';
import 'chat_phase.dart';
import 'chat_stop_details.dart';
import 'quick_reply.dart';

/// Owns the transcript, the visible phase, and one streamed conversation run.
///
/// Text deltas update the streaming [AssistantMessageEntry] only. This
/// notifier fires for phase changes and for entries being added or removed.
class AgentChatController extends ChangeNotifier {
  /// Creates a controller for [conversation].
  ///
  /// [onActionCompleted] is called once for each action whose handler finishes.
  /// [onDiagnostic] reports quick-reply argument validation and failures from
  /// [onActionCompleted]. A confirmation-required call waits until
  /// [resolveConfirmation], [stop], [dispose], or the last view leaving.
  AgentChatController({
    required AgentConversation conversation,
    this.onActionCompleted,
    this.onDiagnostic,
  }) : _conversation = conversation {
    _outcomeSubscription = _conversation.actionOutcomes.listen(
      _onActionOutcome,
    );
    unawaited(refreshAuth());
  }

  final AgentConversation _conversation;

  /// Host refresh hook.
  ///
  /// Called once after each executed action, without awaiting the returned
  /// future. Sync throws and future errors go to [onDiagnostic].
  final FutureOr<void> Function(ActionOutcome outcome)? onActionCompleted;

  /// Developer-facing failure hook.
  ///
  /// Invalid quick-reply arguments are reported here. The transcript shows a
  /// generic failure instead of the validation text.
  final void Function(Object error, StackTrace stackTrace)? onDiagnostic;

  final List<ChatEntry> _entries = [];
  ChatPhase _phase = ChatPhase.idle;
  ChatStopDetails? _lastStop;
  TurnCancellation? _token;
  var _viewCount = 0;
  var _attachedOnce = false;
  var _retryable = false;
  String? _lastDoneAction;
  var _disposed = false;
  var _quickReply = false;
  var _id = 0;
  var _releaseOutcomesAfterRun = false;
  var _notifications = 0;
  var _pendingTapCheck = false;
  StreamSubscription<ActionOutcome>? _outcomeSubscription;

  /// Availability snapshot of quick-reply actions: absent means pending,
  /// which reads as unavailable.
  final Map<String, bool> _actionAvailability = {};

  /// Generation of the newest read started for each action name, so a late
  /// answer from an older read is dropped.
  final Map<String, int> _actionReads = {};

  /// Action names each attached bar last registered, by view token.
  final Map<Object, Set<String>> _barActions = {};

  /// Visible phase of the chat.
  ChatPhase get phase => _phase;

  /// Why the last turn stopped, with its classified provider failure.
  ///
  /// Null until the first turn ends or a sign-in check reports signed out.
  /// Cleared when a send, retry, or quick reply can start a turn; a relay
  /// rejection carries [ChatStopDetails.failure] while a local sign-out does
  /// not, so the two are distinguishable. Never read by the default widgets;
  /// observable through the same notifications as the phase.
  ChatStopDetails? get lastStop => _lastStop;

  /// Transcript, in order. The list cannot be modified by callers.
  List<ChatEntry> get entries => List.unmodifiable(_entries);

  /// True when the user can send a message.
  ///
  /// A send is also allowed in the error phase, so a failure never leaves the
  /// user unable to keep chatting; the new turn ends the offer to retry.
  /// Still false while a tapped quick reply's availability condition is being
  /// checked, so a slow condition cannot open a second run.
  bool get canSend =>
      (_phase == ChatPhase.idle || _phase == ChatPhase.error) &&
      !_pendingTapCheck;

  /// True when a model call can be cancelled.
  bool get canStop =>
      _phase == ChatPhase.thinking ||
      _phase == ChatPhase.responding ||
      _phase == ChatPhase.awaitingConfirmation;

  /// True when [retry] will continue the last failed turn.
  ///
  /// Also false while a tapped quick reply's availability condition is being
  /// checked.
  bool get canRetry =>
      _phase == ChatPhase.error && _retryable && !_pendingTapCheck;

  /// True while a model call, action, or confirmation is in progress.
  bool get _busy =>
      _phase == ChatPhase.thinking ||
      _phase == ChatPhase.responding ||
      _phase == ChatPhase.runningAction ||
      _phase == ChatPhase.awaitingConfirmation;

  /// True after [dispose].
  bool get isDisposed => _disposed;

  /// Re-checks [AgentConversation.isSignedIn].
  ///
  /// A signed-out result moves the phase to [ChatPhase.signedOut]. Signing
  /// back in leaves that phase for [ChatPhase.idle].
  Future<void> refreshAuth() async {
    final signedIn = await _conversation.isSignedIn();
    if (_disposed) return;
    if (!signedIn) {
      if (_phase == ChatPhase.budgetExceeded) return;
      final stopBefore = _lastStop;
      final notificationsBefore = _notifications;
      _lastStop = const ChatStopDetails(reason: TurnStopReason.unauthenticated);
      _setPhase(ChatPhase.signedOut);
      _notifyLastStopChange(
        stopBefore: stopBefore,
        notificationsBefore: notificationsBefore,
      );
      return;
    }
    if (_phase == ChatPhase.signedOut) {
      _setPhase(ChatPhase.idle);
    }
  }

  /// Sends [text] when the field is non-blank and [canSend] is true.
  ///
  /// A signed-out check runs first and does not add a user entry or contact
  /// the provider. Blank text and sends while [canSend] is false are ignored.
  Future<void> send(String text) async {
    if (_disposed || text.trim().isEmpty) return;
    final stopBefore = _lastStop;
    final notificationsBefore = _notifications;
    if (_phase == ChatPhase.idle || _phase == ChatPhase.signedOut) {
      _lastStop = null;
    }
    if (_phase == ChatPhase.error && !_pendingTapCheck) {
      // The send is accepted from the error phase: end the offer to retry
      // here, before the sign-in check is awaited, so a retry during that
      // await cannot start a run and drop this message. While a tap check is
      // pending this send is ignored, so both values stay.
      _lastStop = null;
      _retryable = false;
    }
    final signedIn = await _conversation.isSignedIn();
    if (_disposed) return;
    if (!signedIn) {
      if (_phase != ChatPhase.budgetExceeded) {
        _lastStop = const ChatStopDetails(
          reason: TurnStopReason.unauthenticated,
        );
        _setPhase(ChatPhase.signedOut);
      }
      _notifyLastStopChange(
        stopBefore: stopBefore,
        notificationsBefore: notificationsBefore,
      );
      return;
    }
    if (_phase == ChatPhase.signedOut) {
      _setPhase(ChatPhase.idle);
    }
    if (!canSend) return;
    _retryable = false;
    _lastDoneAction = null;
    _add(UserMessageEntry(id: _nextId(), text: text));
    _setPhase(ChatPhase.thinking);
    await _consume(_conversation.sendStream(text, cancellation: _beginTurn()));
  }

  /// Cancels the in-progress model call and keeps any partial reply.
  ///
  /// Pending confirmations are marked not approved and rejected before the
  /// token is cancelled, so their handlers do not run.
  void stop() {
    final wasInFlight = _token != null;
    final stopBefore = _lastStop;
    final notificationsBefore = _notifications;
    if (wasInFlight) {
      _lastStop = const ChatStopDetails(reason: TurnStopReason.cancelled);
    }
    _rejectPendingConfirmations();
    _token?.cancel();
    if (_disposed) return;
    _markStopped(notice: true);
    if (_phase == ChatPhase.budgetExceeded || _phase == ChatPhase.signedOut) {
      _notifyLastStopChange(
        stopBefore: stopBefore,
        notificationsBefore: notificationsBefore,
      );
      return;
    }
    _setPhase(ChatPhase.idle);
    _notifyLastStopChange(
      stopBefore: stopBefore,
      notificationsBefore: notificationsBefore,
    );
  }

  /// Continues the last turn after a provider error.
  ///
  /// Removes the incomplete reply and error notice of that failed turn only:
  /// entries before the turn's user message stay on screen. Does nothing when
  /// [canRetry] is false, including after a step limit or a spent budget.
  Future<void> retry() async {
    if (_disposed || !canRetry) return;
    // canRetry implies the error phase, so the retry can start a turn: clear
    // the failure value like a new send, silently here so the single phase
    // notification below covers both.
    _lastStop = null;
    final lastUser = _entries.lastIndexWhere(
      (entry) => entry is UserMessageEntry,
    );
    final kept = <ChatEntry>[];
    for (var i = 0; i < _entries.length; i++) {
      final entry = _entries[i];
      final removable =
          i > lastUser &&
          ((entry is AssistantMessageEntry &&
                  entry.status == AssistantMessageStatus.incomplete) ||
              (entry is NoticeEntry && entry.kind == NoticeKind.error));
      if (!removable) kept.add(entry);
    }
    _entries
      ..clear()
      ..addAll(kept);
    _retryable = false;
    _lastDoneAction = null;
    _setPhase(ChatPhase.thinking);
    await _consume(_conversation.continueTurn(cancellation: _beginTurn()));
  }

  /// Runs [reply] directly, with no model call.
  ///
  /// Ignored while a turn or action is already in progress, and while a
  /// tapped reply's availability condition is still being checked. Still runs
  /// when the phase is [ChatPhase.budgetExceeded]. A confirmation-required
  /// action waits on the same gate as a chat-initiated call.
  Future<void> runQuickReply(QuickReply reply) async {
    if (_disposed || _busy || _pendingTapCheck) return;
    final stopBefore = _lastStop;
    final notificationsBefore = _notifications;
    if (_phase == ChatPhase.idle || _phase == ChatPhase.signedOut) {
      _lastStop = null;
    }
    final signedIn = await _conversation.isSignedIn();
    if (_disposed || _busy || _pendingTapCheck) {
      _notifyLastStopChange(
        stopBefore: stopBefore,
        notificationsBefore: notificationsBefore,
      );
      return;
    }
    if (!signedIn) {
      if (_phase != ChatPhase.budgetExceeded) {
        _lastStop = const ChatStopDetails(
          reason: TurnStopReason.unauthenticated,
        );
        _setPhase(ChatPhase.signedOut);
      }
      _notifyLastStopChange(
        stopBefore: stopBefore,
        notificationsBefore: notificationsBefore,
      );
      return;
    }

    final token = _beginTurn();
    final Stream<AgentEvent> events;
    try {
      events = _conversation.runActionStream(
        reply.actionName,
        reply.arguments,
        cancellation: token,
      );
    } catch (error, stackTrace) {
      if (identical(_token, token)) _token = null;
      _lastStop = const ChatStopDetails(reason: TurnStopReason.providerError);
      _reportDiagnostic(error, stackTrace);
      _notifyLastStopChange(
        stopBefore: stopBefore,
        notificationsBefore: notificationsBefore,
      );
      return;
    }

    _quickReply = true;
    // Before the first event the run only waits on the condition, so send,
    // retry, and another tap must not start a second run meanwhile.
    _pendingTapCheck = _needsActionCheck(reply.actionName) == true;
    try {
      await _consume(events);
    } finally {
      _quickReply = false;
      _pendingTapCheck = false;
    }
    if (_disposed) return;
    if (_phase == ChatPhase.thinking ||
        _phase == ChatPhase.runningAction ||
        _phase == ChatPhase.awaitingConfirmation) {
      _setPhase(ChatPhase.idle);
    }
  }

  /// Approves or rejects the pending confirmation [entryId].
  ///
  /// The first call wins. A missing entry, or one that is already
  /// [ConfirmationStatus.approved], [ConfirmationStatus.rejected], or
  /// [ConfirmationStatus.notApproved], is ignored.
  void resolveConfirmation(String entryId, {required bool approve}) {
    if (_disposed) return;
    ConfirmationEntry? match;
    for (final entry in _entries) {
      if (entry is ConfirmationEntry && entry.id == entryId) {
        match = entry;
      }
    }
    if (match == null || match.status != ConfirmationStatus.pending) return;
    final decision = match.decision;
    if (approve) {
      match.status = ConfirmationStatus.approved;
      decision?.approve();
    } else {
      match.status = ConfirmationStatus.rejected;
      decision?.reject();
    }
  }

  /// Records that a view is showing this controller.
  void attach() {
    if (_disposed) return;
    _viewCount++;
    _attachedOnce = true;
  }

  /// Records that a view left.
  ///
  /// When the last view is gone, the next microtask cancels like [stop]
  /// unless an action is still running. A same-frame reparent that attaches
  /// again before that microtask does not cancel.
  void detach() {
    if (_disposed || _viewCount == 0) return;
    _viewCount--;
    if (_viewCount != 0) return;
    scheduleMicrotask(() {
      if (_disposed || _viewCount > 0) return;
      if (_phase == ChatPhase.runningAction) {
        _token?.cancel();
        return;
      }
      stop();
    });
  }

  /// Cancels the run, rejects pending confirmations, and ignores later events.
  ///
  /// The outcome subscription stays until an in-flight handler has delivered
  /// its outcome when a run is still active. Otherwise it is cancelled here.
  @override
  void dispose() {
    final runActive = _token != null;
    _rejectPendingConfirmations();
    _disposed = true;
    _markStopped(notice: false);
    _token?.cancel();
    if (runActive) {
      _releaseOutcomesAfterRun = true;
    } else {
      unawaited(_cancelOutcomes());
    }
    super.dispose();
  }

  TurnCancellation _beginTurn() {
    final token = TurnCancellation();
    _token = token;
    return token;
  }

  Future<void> _consume(Stream<AgentEvent> events) async {
    final token = _token;
    try {
      await for (final event in events) {
        if (_disposed) break;
        _onEvent(event);
      }
    } catch (error) {
      if (_disposed) return;
      _lastStop = ChatStopDetails(
        reason: TurnStopReason.providerError,
        failure: error is ProviderException ? error.failure : null,
      );
      _failProvider();
    } finally {
      if (identical(_token, token)) _token = null;
      _releaseHeldOutcomes();
      if (!_disposed) _rereadBarActions();
    }
  }

  void _onActionOutcome(ActionOutcome outcome) {
    try {
      _invokeActionCompleted(outcome);
    } finally {
      _releaseHeldOutcomes();
    }
  }

  void _invokeActionCompleted(ActionOutcome outcome) {
    final callback = onActionCompleted;
    if (callback == null) return;
    try {
      final result = callback(outcome);
      if (result is Future<void>) {
        unawaited(
          result.then<void>(
            (_) {},
            onError: (Object error, StackTrace stackTrace) {
              _reportDiagnostic(error, stackTrace);
            },
          ),
        );
      }
    } catch (error, stackTrace) {
      _reportDiagnostic(error, stackTrace);
    }
  }

  void _releaseHeldOutcomes() {
    if (!_releaseOutcomesAfterRun) return;
    _releaseOutcomesAfterRun = false;
    unawaited(_cancelOutcomes());
  }

  Future<void> _cancelOutcomes() {
    final subscription = _outcomeSubscription;
    _outcomeSubscription = null;
    if (subscription == null) return Future<void>.value();
    return subscription.cancel();
  }

  void _onEvent(AgentEvent event) {
    // The first event means a tapped reply's condition has answered.
    _pendingTapCheck = false;
    switch (event) {
      case ThinkingStarted():
        _setPhase(ChatPhase.thinking);
      case TextDelta(:final text):
        _onTextDelta(text);
      case TextCompleted(:final truncated):
        _onTextCompleted(truncated);
      case ActionStarted(
        :final toolCallId,
        :final actionName,
        :final arguments,
      ):
        _onActionStarted(toolCallId, actionName, arguments);
      case ConfirmationRequested(:final request, :final decision):
        _onConfirmation(request, decision);
      case ActionFinished(:final outcome):
        _onActionFinished(outcome);
      case TurnFinished(:final result):
        _onTurnFinished(result);
    }
  }

  void _onTextDelta(String text) {
    if (text.isEmpty) return;
    final current = _streaming;
    if (current == null) {
      final created = AssistantMessageEntry(id: _nextId());
      _entries.add(created);
      if (_phase != ChatPhase.budgetExceeded) {
        _phase = ChatPhase.responding;
      }
      _notify();
      created.appendText(text);
      return;
    }
    current.appendText(text);
    _setPhase(ChatPhase.responding);
  }

  void _onTextCompleted(bool truncated) {
    final current = _streaming;
    if (current == null) return;
    current.truncated = truncated;
    current.status = AssistantMessageStatus.complete;
    _setPhase(ChatPhase.thinking);
  }

  void _onConfirmation(
    ConfirmationRequest request,
    ConfirmationDecision decision,
  ) {
    // A run cancelled while a condition was still pending can ask after the
    // stop. Nothing would run, so no card is shown.
    if (_token?.isCancelled ?? false) {
      decision.reject();
      return;
    }
    _entries.add(
      ConfirmationEntry(id: _nextId(), request: request, decision: decision),
    );
    final before = _phase;
    _setPhase(ChatPhase.awaitingConfirmation);
    if (_phase == before) _notify();
  }

  void _onActionStarted(
    String toolCallId,
    String actionName,
    Map<String, Object?> arguments,
  ) {
    final action = ActionEntry(
      id: _nextId(),
      toolCallId: toolCallId,
      actionName: actionName,
      arguments: arguments,
    );
    _entries.add(action);
    for (final entry in _entries) {
      if (entry is ConfirmationEntry &&
          entry.request.toolCallId == toolCallId) {
        entry.action = action;
      }
    }
    if (_phase != ChatPhase.budgetExceeded) {
      _phase = ChatPhase.runningAction;
    }
    _notify();
    // The tool handler continues on a later microtask. Cancelling here, once
    // the last view has already detached, stops the follow-up model call and
    // still lets this handler finish.
    if (_attachedOnce && _viewCount == 0) {
      _token?.cancel();
    }
  }

  void _onActionFinished(ActionOutcome outcome) {
    ActionEntry? match;
    for (final entry in _entries) {
      if (entry is ActionEntry && entry.toolCallId == outcome.toolCallId) {
        match = entry;
      }
    }
    if (match != null) {
      match.result = outcome.result;
      match.status = switch (outcome.status) {
        ActionStatus.succeeded => ActionEntryStatus.succeeded,
        ActionStatus.failed ||
        ActionStatus.invalidArguments => ActionEntryStatus.failed,
        ActionStatus.declined => ActionEntryStatus.declined,
      };
    }
    if (_quickReply &&
        (outcome.status == ActionStatus.failed ||
            outcome.status == ActionStatus.invalidArguments)) {
      if (outcome.status == ActionStatus.invalidArguments) {
        _reportDiagnostic(
          outcome.error ?? 'Invalid arguments.',
          StackTrace.current,
        );
      }
      _entries.add(NoticeEntry(id: _nextId(), kind: NoticeKind.error));
      if (_phase != ChatPhase.budgetExceeded) {
        _retryable = false;
        _lastDoneAction = null;
        _phase = ChatPhase.error;
      }
      _notify();
      return;
    }
    _setPhase(ChatPhase.thinking);
    if (_attachedOnce && _viewCount == 0) {
      _token?.cancel();
    }
  }

  void _onTurnFinished(TurnResult result) {
    final stopBefore = _lastStop;
    final notificationsBefore = _notifications;
    // A user cancel must always win: a trailing TurnFinished(completed) —
    // today only the quick-reply path can send one after a stop — must never
    // overwrite the cancelled value stop() recorded.
    if (!(result.stopReason == TurnStopReason.completed &&
        _lastStop?.reason == TurnStopReason.cancelled)) {
      _lastStop = ChatStopDetails(
        reason: result.stopReason,
        failure: result.failure,
      );
    }
    switch (result.stopReason) {
      case TurnStopReason.completed:
        final current = _streaming;
        if (current != null) {
          current.status = AssistantMessageStatus.complete;
        }
        // While a quick reply runs, the trailing TurnFinished only records
        // lastStop: phase, notices, and retry state are owned by
        // _onActionFinished, including its budgetExceeded handling.
        if (!(_quickReply &&
            (_phase == ChatPhase.error ||
                _phase == ChatPhase.budgetExceeded))) {
          _setPhase(ChatPhase.idle);
        }
      case TurnStopReason.providerError:
      case TurnStopReason.limitReached:
        // A failed quick reply owns its error phase, notice, and non-retryable
        // state (all set when the action finished); the trailing result only
        // carries the stop value, not a second provider failure. Any quick
        // reply phase — error or budgetExceeded — counts. A reached usage
        // limit cannot succeed on a retry, so that failure is not retryable.
        if (!_quickReply) {
          _failProvider(
            retryable: result.stopReason != TurnStopReason.limitReached,
          );
        }
      case TurnStopReason.maxSteps:
        _retryable = false;
        _add(NoticeEntry(id: _nextId(), kind: NoticeKind.maxSteps));
        _setPhase(ChatPhase.error);
      case TurnStopReason.budgetExceeded:
        _retryable = false;
        _entries.add(
          NoticeEntry(id: _nextId(), kind: NoticeKind.budgetExceeded),
        );
        _phase = ChatPhase.budgetExceeded;
        _notify();
      case TurnStopReason.unauthenticated:
        _retryable = false;
        _setPhase(ChatPhase.signedOut);
      case TurnStopReason.cancelled:
        _markStopped(notice: true);
        _setPhase(ChatPhase.idle);
    }
    _notifyLastStopChange(
      stopBefore: stopBefore,
      notificationsBefore: notificationsBefore,
    );
  }

  void _failProvider({bool retryable = true}) {
    final current = _streaming;
    if (current != null) {
      current.status = AssistantMessageStatus.incomplete;
    }
    _retryable = retryable;
    if (retryable) {
      // A failure the user can retry may have landed after an action
      // succeeded; the banner names that action instead of the generic
      // error. A usage limit keeps its own notice and never names one.
      _lastDoneAction = _lastSucceededActionAfterLastUserMessage();
    }
    _entries.add(NoticeEntry(id: _nextId(), kind: NoticeKind.error));
    _phase = ChatPhase.error;
    _notify();
  }

  /// The most recent succeeded action after the last user message, or null.
  ///
  /// Read when a retryable provider failure ends the turn, so the banner
  /// names what actually finished. Actions before the last user message
  /// belong to earlier turns and are never named.
  String? _lastSucceededActionAfterLastUserMessage() {
    final lastUser = _entries.lastIndexWhere(
      (entry) => entry is UserMessageEntry,
    );
    for (var i = _entries.length - 1; i > lastUser; i--) {
      final entry = _entries[i];
      if (entry is ActionEntry && entry.status == ActionEntryStatus.succeeded) {
        return entry.actionName;
      }
    }
    return null;
  }

  AssistantMessageEntry? get _streaming {
    for (var i = _entries.length - 1; i >= 0; i--) {
      final entry = _entries[i];
      if (entry is AssistantMessageEntry &&
          entry.status == AssistantMessageStatus.streaming) {
        return entry;
      }
    }
    return null;
  }

  void _rejectPendingConfirmations() {
    for (final entry in _entries) {
      if (entry is ConfirmationEntry &&
          entry.status == ConfirmationStatus.pending) {
        entry.status = ConfirmationStatus.notApproved;
        entry.decision?.reject();
      }
    }
  }

  void _markStopped({required bool notice}) {
    var marked = false;
    for (final entry in _entries) {
      if (entry is AssistantMessageEntry &&
          entry.status == AssistantMessageStatus.streaming) {
        entry.status = AssistantMessageStatus.stopped;
        marked = true;
      }
    }
    if (!notice || !marked || _disposed) return;
    if (_entries.whereType<NoticeEntry>().any(
      (entry) => entry.kind == NoticeKind.stopped,
    )) {
      return;
    }
    _entries.add(NoticeEntry(id: _nextId(), kind: NoticeKind.stopped));
    _notify();
  }

  void _reportDiagnostic(Object error, StackTrace stackTrace) {
    final report = onDiagnostic;
    if (report == null) return;
    try {
      report(error, stackTrace);
    } catch (_) {
      // A host listener must not break the chat.
      return;
    }
  }

  /// Whether [name] has an availability condition to check.
  ///
  /// Null when the check itself fails — the conversation's registry is
  /// private, and a stand-in object has none — which reads as unavailable.
  bool? _needsActionCheck(String name) {
    try {
      // ignore: invalid_use_of_internal_member
      return actionAvailabilityNeedsCheck(_conversation, name);
    } catch (error, stackTrace) {
      _reportDiagnostic(error, stackTrace);
      return null;
    }
  }

  /// Starts one availability read of [name].
  ///
  /// A pending condition reads as unavailable, so a hidden action is never
  /// briefly offered. The previous value stays until this read answers; an
  /// answer from an older read is dropped by its generation. Listeners hear
  /// only a value change, never after dispose, and never synchronously from
  /// a registration.
  void _readActionAvailability(String name) {
    final generation = (_actionReads[name] ?? 0) + 1;
    _actionReads[name] = generation;
    () async {
      var available = false;
      try {
        available = await _conversation.isActionAvailable(name);
      } catch (error, stackTrace) {
        if (_disposed) return;
        _reportDiagnostic(error, stackTrace);
      }
      if (_disposed) return;
      if (_actionReads[name] != generation) return;
      final before = _actionAvailability[name] ?? false;
      _actionAvailability[name] = available;
      if (before != available) _notify();
    }();
  }

  /// Re-reads every action name a showing bar registered.
  ///
  /// Called when a run ends. Old values stay until the new answers arrive.
  void _rereadBarActions() {
    final names = <String>{};
    for (final registered in _barActions.values) {
      names.addAll(registered);
    }
    for (final name in names) {
      if (_needsActionCheck(name) == true) _readActionAvailability(name);
    }
  }

  void _add(ChatEntry entry) {
    _entries.add(entry);
    _notify();
  }

  void _setPhase(ChatPhase next) {
    if (_disposed) return;
    if (_phase == ChatPhase.budgetExceeded) return;
    if (_phase == next) return;
    _phase = next;
    _notify();
  }

  void _notify() {
    if (_disposed) return;
    _notifications++;
    notifyListeners();
  }

  /// Fires the one notification a [lastStop] change still needs when no
  /// phase notification covered it.
  ///
  /// [stopBefore] and [notificationsBefore] are captured when the call
  /// started. No notification when the value ended where it began, and none
  /// after dispose.
  void _notifyLastStopChange({
    required ChatStopDetails? stopBefore,
    required int notificationsBefore,
  }) {
    if (_disposed) return;
    if (_lastStop == stopBefore) return;
    if (_notifications != notificationsBefore) return;
    _notify();
  }

  String _nextId() {
    final id = _id;
    _id = id + 1;
    return 'e$id';
  }
}

/// Registers the quick-reply [actionNames] a bar identified by [viewToken]
/// shows on [controller].
///
/// Called when the bar first appears and whenever its set of action names
/// changes. Only names this bar did not register before, whose actions
/// declare an availability condition, are read; every other name is available
/// without a read. A name no showing bar holds is pending again until its
/// read answers. Registration never notifies listeners synchronously.
void registerChatBarActions(
  AgentChatController controller,
  Object viewToken,
  Set<String> actionNames,
) {
  final added = actionNames.difference(
    controller._barActions[viewToken] ?? const {},
  );
  final shown = {for (final names in controller._barActions.values) ...names};
  controller._barActions[viewToken] = Set<String>.of(actionNames);
  for (final name in added) {
    if (controller._needsActionCheck(name) != true) continue;
    if (!shown.contains(name)) controller._actionAvailability.remove(name);
    controller._readActionAvailability(name);
  }
}

/// Drops the bar [viewToken] registered on [controller].
void unregisterChatBarActions(
  AgentChatController controller,
  Object viewToken,
) {
  controller._barActions.remove(viewToken);
}

/// Whether [actionName] may run now, from [controller]'s snapshot.
///
/// A name whose action is unregistered or declares no availability condition
/// is available at once, exactly as before the snapshot existed. A name with
/// a condition is unavailable until its read answers; a read that fails is
/// unavailable too.
bool chatBarActionAvailable(AgentChatController controller, String actionName) {
  final needsCheck = controller._needsActionCheck(actionName);
  if (needsCheck == null) return false;
  if (!needsCheck) return true;
  return controller._actionAvailability[actionName] ?? false;
}

/// The action the error banner names when the reply after it failed, or null.
///
/// Set when a provider failure other than the usage limit ends a turn in
/// which an action succeeded after the last user message; cleared when a
/// send, retry, or quick reply starts a new turn. The banner reads this, not
/// the transcript, so a failed quick reply never names an earlier success.
/// Hidden from the package export: hosts read
/// [AgentChatController.lastStop] instead.
String? chatLastDoneAction(AgentChatController controller) {
  return controller._lastDoneAction;
}
