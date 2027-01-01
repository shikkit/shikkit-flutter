import 'dart:async';
import 'dart:convert';

import 'package:shikkit_core/shikkit_core.dart';
// The chat package needs to tell "unregistered" and "no condition" apart
// without a fourth public name in the core package.
// ignore: implementation_imports
import 'package:shikkit_core/src/loop/agent_conversation.dart';
import 'package:flutter/foundation.dart';

import '../presentation/action_presentation.dart';
import 'chat_entry.dart';
import 'chat_persistence.dart';
import 'chat_phase.dart';
import 'chat_stop_details.dart';
import 'quick_reply.dart';

/// The newest controller that asked to replace a conversation's history, and
/// the one whose chat that history currently is. A host may reuse one
/// conversation, so an older controller must neither overwrite what a newer
/// one holds nor save it as its own.
final Expando<Object> _historyClaims = Expando();
final Expando<Object> _historyHolders = Expando();

/// Internal notifier for an accepted send or quick reply.
///
/// The transcript list listens so it can follow the newest content again when
/// the user sends from a scrolled-up position.
class _SendSignal extends ChangeNotifier {
  void fire() => notifyListeners();
}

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
  ///
  /// [persistence] keeps one user's chat between visits. At
  /// [ConversationRestore.show] the earlier rows are restored and the
  /// assistant starts fresh; at [ConversationRestore.resume] the earlier
  /// history is also continued. Without it, or at
  /// [ConversationRestore.off], the store sees no calls at all.
  AgentChatController({
    required AgentConversation conversation,
    this.onActionCompleted,
    this.onDiagnostic,
    ChatPersistence? persistence,
  }) : _conversation = conversation,
       _persistence = persistence {
    _outcomeSubscription = _conversation.actionOutcomes.listen(
      _onActionOutcome,
    );
    // ignore: invalid_use_of_internal_member
    final relayChanges = relayListChanges(_conversation);
    if (relayChanges != null) {
      _relayListSubscription = relayChanges.listen((_) {
        if (!_disposed) _notify();
      });
    }
    if (_storing) {
      _historyClaims[_conversation] = _identity;
      _restoreEpoch = chatRestoreEpoch(persistence!);
      unawaited(_restoreSavedConversation());
    }
    // The check runs on its own here, with no caller to tell: a failure goes
    // to the host's diagnostics instead of escaping as an unhandled error.
    unawaited(
      refreshAuth().then<void>(
        (_) {},
        onError: (Object error, StackTrace stackTrace) {
          _reportDiagnostic(error, stackTrace);
        },
      ),
    );
  }

  final AgentConversation _conversation;

  /// This controller's mark in the history claim and holder tables.
  final Object _identity = Object();

  /// Restore settings, or null when nothing is stored.
  final ChatPersistence? _persistence;

  /// Whether this controller reads and writes a stored record.
  bool get _storing {
    final persistence = _persistence;
    return persistence != null && persistence.mode != ConversationRestore.off;
  }

  /// True from construction until the stored record has been read and the
  /// conversation's history replaced.
  var _restoreLoading = false;

  /// The pair's epoch noted when restoring began, read before every save so
  /// a chat another controller cleared never comes back.
  ///
  /// Minus one after a load the store could not answer, a value the pair
  /// never holds, so that visit saves nothing over the unread record.
  var _restoreEpoch = 0;

  /// The one run that waits for loading to settle before starting.
  Future<void> Function()? _waitingRun;

  /// Generation of the shown chat. New chat moves it, and events, restores
  /// and store writes belonging to an older generation are dropped.
  var _chatGeneration = 0;

  /// While non-null, a New chat is waiting for its cancelled run to end so
  /// the model history can be cleared. Runs requested meanwhile wait.
  Future<void>? _newChatDrain;

  /// Ids of the entries restored from a stored record.
  final Set<String> _restoredIds = {};

  /// Ids of restored user entries followed by no reply or action.
  final Set<String> _noReplyIds = {};

  /// Stored labels of restored action entries, by entry id.
  final Map<String, String> _restoredLabels = {};

  /// Encoded results of restored action entries, by entry id.
  final Map<String, Object?> _restoredResults = {};

  /// Results of this visit's finished actions, encoded once through a
  /// registered codec, by entry id. A present key with a null value marks
  /// an encoding that was attempted and left out, so it is never retried
  /// or reported twice.
  final Map<String, Object?> _encodedResults = {};

  /// Restored entries whose stored result a codec already tried to decode,
  /// whether it succeeded or failed, so a failure is reported once.
  final Set<String> _restoredDecoded = {};

  /// Counter behind `restored-<n>` tool-call ids, so a new run never
  /// updates an old row.
  var _restoredActionCount = 0;

  /// Presentations registered by showing views, merged and kept.
  final Map<String, ActionPresentation> _presentations = {};

  /// Resolved display labels registered by showing views, by action name.
  final Map<String, String> _presentationLabels = {};

  /// Host refresh hook.
  ///
  /// Called once after each executed action, without awaiting the returned
  /// future. Sync throws and future errors go to [onDiagnostic].
  final FutureOr<void> Function(ActionOutcome outcome)? onActionCompleted;

  /// Developer-facing failure hook.
  ///
  /// Invalid quick-reply arguments are reported here. The transcript shows a
  /// generic failure instead of the validation text. So is a sign-in check
  /// that fails inside [send] or [runQuickReply], or the check made when the
  /// controller is created: those calls then end without running anything.
  final void Function(Object error, StackTrace stackTrace)? onDiagnostic;

  final List<ChatEntry> _entries = [];
  ChatPhase _phase = ChatPhase.idle;
  ChatStopDetails? _lastStop;
  TurnCancellation? _token;

  /// The newest run, from the moment it begins.
  ///
  /// Never cleared by a run ending: a stopped run can still report events
  /// while the next one waits, and only the newest run may change the phase,
  /// [lastStop], the notices, the offer to retry or a pending tap check.
  TurnCancellation? _newestRun;

  /// Completes when the run [_consume] currently drains has fully unwound,
  /// including the window after [send] where the stream has not begun yet.
  /// New chat waits for it before clearing the model history.
  Completer<void>? _runSettled;
  var _viewCount = 0;
  var _attachedOnce = false;
  var _retryable = false;
  String? _lastDoneAction;
  var _disposed = false;

  /// The run a quick reply started, while that run is in flight.
  ///
  /// Null when no quick reply runs. Only the run that set it clears it, so a
  /// newer run never inherits it. While it is set and not cancelled another
  /// tap is ignored: it would queue the same action behind the first.
  TurnCancellation? _quickReply;

  /// Whether a tapped reply's run has begun and is neither finished nor
  /// cancelled.
  bool get _quickReplyInFlight => _quickReply?.isCancelled == false;

  final _SendSignal _sendSignal = _SendSignal();
  final _SendSignal _usageTurnEndedSignal = _SendSignal();
  final _SendSignal _usageDroppedSignal = _SendSignal();
  final _SendSignal _usageNewChatSignal = _SendSignal();
  var _usageEpoch = 0;
  var _usageNewChatPending = false;

  var _id = 0;
  var _releaseOutcomesAfterRun = false;
  var _notifications = 0;
  var _pendingTapCheck = false;

  /// True while a send or a quick reply waits for its sign-in check.
  ///
  /// The turn belongs to that call meanwhile: no second run can be accepted
  /// before the first one is known to be allowed.
  var _checkingSignIn = false;
  StreamSubscription<ActionOutcome>? _outcomeSubscription;
  StreamSubscription<void>? _relayListSubscription;

  /// The tapped quick reply while its availability check is pending.
  QuickReply? _waitingQuickReply;

  /// Whether the last UI-started quick-reply run was refused as unavailable.
  var _refusedAsUnavailable = false;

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
  /// checked, so a slow condition cannot open a second run, while a send or
  /// a quick reply waits for its sign-in check, and while a run waits for a
  /// restore to settle or for an earlier run to end: at most one run ever
  /// waits.
  bool get canSend =>
      (_phase == ChatPhase.idle || _phase == ChatPhase.error) &&
      !_pendingTapCheck &&
      !_checkingSignIn &&
      _waitingRun == null;

  /// True when a model call can be cancelled.
  bool get canStop =>
      _phase == ChatPhase.thinking ||
      _phase == ChatPhase.responding ||
      _phase == ChatPhase.awaitingConfirmation;

  /// True when [retry] will continue the last failed turn.
  ///
  /// Also false while a tapped quick reply's availability condition is being
  /// checked, and while a send or a quick reply waits for its sign-in check.
  bool get canRetry =>
      _phase == ChatPhase.error &&
      _retryable &&
      !_pendingTapCheck &&
      !_checkingSignIn;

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
  /// back in leaves that phase for [ChatPhase.idle]. Unlike [send], a check
  /// that fails throws to the caller.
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
  /// Sent while an earlier run is still ending, for example right after
  /// [stop], the message appears at once and runs after that run has ended.
  Future<void> send(String text) async {
    if (_disposed || text.trim().isEmpty || _checkingSignIn) return;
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
    // The turn is this call's while its check runs. One that could not be
    // accepted when it was made is never accepted later.
    final couldAccept = canSend || _phase == ChatPhase.signedOut;
    final bool signedIn;
    if (couldAccept) _checkingSignIn = true;
    try {
      signedIn = await _conversation.isSignedIn();
    } on Object catch (error, stackTrace) {
      // A failed check is the host's to look into. It is reported, and the
      // chat stays usable.
      _reportDiagnostic(error, stackTrace);
      _notify();
      return;
    } finally {
      // Only the call that took the turn gives it back.
      if (couldAccept) _checkingSignIn = false;
    }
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
    if (!couldAccept || !canSend) return;
    _retryable = false;
    _refusedAsUnavailable = false;
    _lastDoneAction = null;
    _add(UserMessageEntry(id: _nextId(), text: text));
    _sendSignal.fire();
    _setPhase(ChatPhase.thinking);
    final token = _beginTurn();
    Stream<AgentEvent> open() =>
        _conversation.sendStream(text, cancellation: token);
    if (_restoreLoading || _newChatDrain != null) {
      // The message is already on screen; its run starts when loading or a
      // new chat's history clear settles, after the restored rows are
      // inserted before it.
      final generation = _chatGeneration;
      _waitingRun = () async {
        if (_disposed || _chatGeneration != generation) return;
        await _consume(
          open,
          token: token,
          waitsForConversation: true,
          opensWhenCancelled: true,
        );
      };
      return;
    }
    // Stopped while it waits, the message is still handed to the
    // conversation: the history keeps it and no model call is made.
    await _consume(
      open,
      token: token,
      waitsForConversation: true,
      opensWhenCancelled: true,
    );
  }

  /// Cancels the in-progress model call and keeps any partial reply.
  ///
  /// Pending confirmations are marked not approved and rejected before the
  /// token is cancelled, so their handlers do not run.
  void stop() {
    final wasInFlight = _token != null;
    final stopBefore = _lastStop;
    final notificationsBefore = _notifications;
    final wasWaiting = _waitingQuickReply != null || _pendingTapCheck;
    if (wasInFlight) {
      _lastStop = const ChatStopDetails(reason: TurnStopReason.cancelled);
    }
    _rejectPendingConfirmations();
    _token?.cancel();
    // A tapped reply's check may still answer later. It must not keep Send
    // and Retry off.
    _pendingTapCheck = false;
    _waitingQuickReply = null;
    if (_disposed) return;
    _markStopped(notice: true);
    if (_phase == ChatPhase.budgetExceeded || _phase == ChatPhase.signedOut) {
      _notifyLastStopChange(
        stopBefore: stopBefore,
        notificationsBefore: notificationsBefore,
      );
      if (wasWaiting && _notifications == notificationsBefore) _notify();
      return;
    }
    _setPhase(ChatPhase.idle);
    _notifyLastStopChange(
      stopBefore: stopBefore,
      notificationsBefore: notificationsBefore,
    );
    if (wasWaiting && _notifications == notificationsBefore) _notify();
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
    final token = _beginTurn();
    await _consume(
      () => _conversation.continueTurn(cancellation: token),
      token: token,
    );
  }

  /// Runs [reply] directly, with no model call.
  ///
  /// Ignored while a turn or action is already in progress, while an earlier
  /// tapped reply's run is in flight, and while a tapped reply's
  /// availability condition is still being checked. Still runs when the
  /// phase is [ChatPhase.budgetExceeded]. A confirmation-required action
  /// waits on the same gate as a chat-initiated call. A tap made while a
  /// restore is loading waits for it to settle, like a send. Tapped right
  /// after Stop, it waits for the stopped run of the same chat and can be
  /// stopped while it waits.
  Future<void> runQuickReply(QuickReply reply) {
    return _runQuickReply(reply, notifySend: true);
  }

  Future<void> _runQuickReply(
    QuickReply reply, {
    required bool notifySend,
  }) async {
    if (_disposed ||
        _busy ||
        _quickReplyInFlight ||
        _checkingSignIn ||
        _pendingTapCheck ||
        _waitingRun != null) {
      return;
    }
    final stopBefore = _lastStop;
    final notificationsBefore = _notifications;
    if (_phase == ChatPhase.idle || _phase == ChatPhase.signedOut) {
      _lastStop = null;
    }
    // The turn is this call's while its check runs.
    final bool signedIn;
    _checkingSignIn = true;
    try {
      signedIn = await _conversation.isSignedIn();
    } on Object catch (error, stackTrace) {
      // A failed check is the host's to look into. It is reported, and the
      // chat stays usable.
      _reportDiagnostic(error, stackTrace);
      _notify();
      return;
    } finally {
      _checkingSignIn = false;
    }
    if (_disposed ||
        _busy ||
        _quickReplyInFlight ||
        _checkingSignIn ||
        _pendingTapCheck ||
        _waitingRun != null) {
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

    _refusedAsUnavailable = false;
    if (notifySend) _sendSignal.fire();
    final token = _beginTurn();
    _quickReply = token;
    if (_restoreLoading || _newChatDrain != null) {
      final generation = _chatGeneration;
      _waitingRun = () async {
        if (_disposed || _chatGeneration != generation) return;
        await _runQuickReplyStream(
          reply,
          token,
          stopBefore,
          notificationsBefore,
        );
      };
      return;
    }
    await _runQuickReplyStream(reply, token, stopBefore, notificationsBefore);
  }

  Future<void> _runQuickReplyStream(
    QuickReply reply,
    TurnCancellation token,
    ChatStopDetails? stopBefore,
    int notificationsBefore,
  ) async {
    // Behind this chat's own stopped run the reply waits, shown as thinking
    // so Stop can end it like any waiting message. A run another screen
    // left is not waited for: the open below then fails as before.
    final previous = _runSettled;
    if (previous != null && !previous.isCompleted) {
      _setPhase(ChatPhase.thinking);
    }
    try {
      await _consume(
        () {
          final events = _conversation.runActionStream(
            reply.actionName,
            reply.arguments,
            cancellation: token,
          );
          // Before the first event the run only waits on the condition, so
          // send, retry, and another tap must not start a second run
          // meanwhile. A run a newer one has replaced owns no tap check.
          _pendingTapCheck =
              identical(_newestRun, token) &&
              _needsActionCheck(reply.actionName) == true;
          if (_pendingTapCheck) {
            _waitingQuickReply = reply;
            _notify();
          } else {
            _waitingQuickReply = null;
          }
          return events;
        },
        token: token,
        onOpenError: (error, stackTrace) {
          _lastStop = const ChatStopDetails(
            reason: TurnStopReason.providerError,
          );
          _reportDiagnostic(error, stackTrace);
          _notifyLastStopChange(
            stopBefore: stopBefore,
            notificationsBefore: notificationsBefore,
          );
        },
      );
    } finally {
      if (identical(_quickReply, token)) _quickReply = null;
      // A newer run owns the tap check now.
      if (identical(_newestRun, token)) {
        final wasWaiting = _waitingQuickReply != null;
        _pendingTapCheck = false;
        _waitingQuickReply = null;
        if (wasWaiting && !_disposed) _notify();
      }
    }
    if (_disposed) return;
    // A newer run owns the phase now.
    if (!identical(_newestRun, token)) return;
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
  /// A controller that stored its chat keeps draining an active run only to
  /// record finished actions, then saves. The next visit of the same user
  /// reads the record after that save, waiting for it at most the store call
  /// limit.
  @override
  void dispose() {
    // A run still waiting for a restore never starts after this, so it holds
    // nothing open.
    final runActive =
        _runSettled != null || (_token != null && _waitingRun == null);
    final relayChanges = _relayListSubscription;
    _relayListSubscription = null;
    if (relayChanges != null) unawaited(relayChanges.cancel());
    _rejectPendingConfirmations();
    _disposed = true;
    _waitingQuickReply = null;
    _markStopped(notice: false);
    _token?.cancel();
    if (runActive) {
      _releaseOutcomesAfterRun = true;
      if (_storing && !_restoreLoading) {
        // The next visit of this user waits for that save before it reads.
        chatTrackLeaveSave(_persistence!, _drainAndSave());
      }
    } else {
      unawaited(_cancelOutcomes());
    }
    _sendSignal.dispose();
    _usageTurnEndedSignal.dispose();
    _usageDroppedSignal.dispose();
    _usageNewChatSignal.dispose();
    super.dispose();
  }

  /// Clears the shown chat and starts a new one.
  ///
  /// The transcript is cleared at once; a running turn is cancelled and its
  /// later events ignored, and the model history is cleared once that turn
  /// has ended. When a record is stored it is cleared too and an empty one
  /// saved, so nothing of the old chat comes back even if the clear fails.
  /// Sends made while the history clear waits are queued behind it, one
  /// waiting run at most. The offer to retry is dropped and the `error`
  /// phase becomes [ChatPhase.idle], while [ChatPhase.signedOut] and
  /// [ChatPhase.budgetExceeded] stay: usage totals and the budget guard are
  /// never reset by a new chat. Without persistence, or at
  /// [ConversationRestore.off], the store sees no call at all. When the usage
  /// indicator is shown and the user is signed in, the usage is read once
  /// when the new chat is ready.
  ///
  /// The new chat is another user's chat as far as activity reports go: the
  /// reports of the chat before end here at once. Events still waiting are
  /// never posted, and nothing of a run that is still ending or of an action
  /// still running is reported, while the actions themselves end as before.
  /// The reports of the new chat start once its history is in place. On a
  /// disposed controller the call starts no chat, but still ends the reports.
  Future<void> startNewChat() async {
    // Before the disposed check: an app may make this call at sign-out after
    // the chat screen closed.
    _dropUsage();
    // ignore: invalid_use_of_internal_member
    endConversationActivityReports(_conversation);
    if (_disposed) return;
    _usageNewChatPending = true;
    _chatGeneration++;
    final generation = _chatGeneration;
    _rejectPendingConfirmations();
    _token?.cancel();
    _entries.clear();
    _restoredIds.clear();
    _noReplyIds.clear();
    _restoredLabels.clear();
    _restoredResults.clear();
    _restoredDecoded.clear();
    _encodedResults.clear();
    _waitingRun = null;
    _pendingTapCheck = false;
    _waitingQuickReply = null;
    _refusedAsUnavailable = false;
    _historyClaims[_conversation] = _identity;
    _retryable = false;
    _lastDoneAction = null;
    switch (_phase) {
      case ChatPhase.signedOut:
      case ChatPhase.budgetExceeded:
        break;
      case ChatPhase.error:
        _lastStop = null;
        _setPhase(ChatPhase.idle);
      default:
        _setPhase(ChatPhase.idle);
    }
    _notify();

    if (_storing) {
      // Clear the stored record, then save an empty one, at once: the old
      // text is overwritten even when the clear fails, and the epoch advance
      // is immediate, so a save queued or made later by this or an older
      // chat of the pair — including the drain-save of a controller that
      // was disposed mid-run — is skipped. This controller's own saves
      // continue from the empty record.
      final persistence = _persistence!;
      final before = chatRestoreEpoch(persistence);
      final cleared = chatClearStoredConversation(persistence);
      _restoreEpoch = before + 1;
      unawaited(
        cleared.then<void>(
          (_) {},
          onError: (Object error, StackTrace stackTrace) {
            _reportDiagnostic(error, stackTrace);
          },
        ),
      );
      final now = chatRestoreClock();
      unawaited(
        chatSaveStoredConversation(
          persistence,
          StoredConversation(savedAt: now, lastActivityAt: now),
          notedEpoch: _restoreEpoch,
        ).then<void>(
          (_) {},
          onError: (Object error, StackTrace stackTrace) {
            _reportDiagnostic(error, stackTrace);
          },
        ),
      );
    }

    await _drainCancelledRun();
    if (_disposed || _chatGeneration != generation) {
      // A newer New chat owns the store now.
      return;
    }
    _fireNewChatReady();
    _fireWaitingRun();
  }

  /// Clears the model history once this controller's cancelled run has
  /// fully unwound, then releases the waiting run.
  ///
  /// The cancelled run may still be starting — New chat can cancel it before
  /// its stream has begun, so the conversation shows nothing active yet.
  /// Waiting for this controller's own run keeps the clear behind it and
  /// stops a waiting run from racing the cancelled one for the model.
  Future<void> _drainCancelledRun() {
    final runSettled = _runSettled;
    final Future<void> drained = () async {
      if (runSettled != null) await runSettled.future;
      await _replaceConversationHistory(null);
    }();
    _newChatDrain = drained;
    return drained.whenComplete(() {
      if (identical(_newChatDrain, drained)) _newChatDrain = null;
    });
  }

  /// Removes this chat's stored record from its store.
  ///
  /// The shown rows, the model history and a running turn are left exactly
  /// as they are, and the call works after [dispose]. Until
  /// [startNewChat] establishes a new chat, turns of this controller are no
  /// longer saved, so what was removed cannot come back through a later
  /// save. At [ConversationRestore.off] the store is still cleared:
  /// nothing was being written, but what an earlier visit left is removed.
  /// Without persistence there is nothing to remove.
  ///
  /// The call also ends the activity reports of this chat, with or without
  /// persistence, because the user may have changed: events still waiting
  /// are never posted, and nothing of a run that is still ending or of an
  /// action still running is reported, while the actions themselves end as
  /// before. [AgentChatView] leaving is not enough for that; an app calls
  /// this, or [startNewChat], before the next user signs in. The reports
  /// start again with the next new chat or restored chat.
  Future<void> forgetConversation() {
    _dropUsage();
    // A sign-out cancels a new chat's read that has not started.
    _usageNewChatPending = false;
    // ignore: invalid_use_of_internal_member
    endConversationActivityReports(_conversation);
    final persistence = _persistence;
    if (persistence == null) return Future<void>.value();
    return chatClearStoredConversation(persistence).then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {
        _reportDiagnostic(error, stackTrace);
      },
    );
  }

  /// Fires the usage signal once a new chat is ready.
  void _fireNewChatReady() {
    if (_disposed ||
        !_usageNewChatPending ||
        _restoreLoading ||
        _newChatDrain != null) {
      return;
    }
    _usageNewChatPending = false;
    if (_phase != ChatPhase.signedOut) {
      _usageNewChatSignal.fire();
    }
  }

  /// Starts the one waiting run once loading and any history clear have
  /// settled, and tells listeners the wait may have ended.
  void _fireWaitingRun() {
    if (_restoreLoading || _newChatDrain != null) return;
    final run = _waitingRun;
    _waitingRun = null;
    _notify();
    if (run != null) unawaited(run());
  }

  /// Reads the stored record and applies the D6 load-outcome table.
  ///
  /// Whatever the load answers, the conversation's history is replaced with
  /// an empty list after any earlier run on it has ended, so a host may
  /// reuse one [AgentConversation] across controllers or users. Rows are
  /// restored only for a record that survives validation and retention; a
  /// damaged or expired record is cleared. An unreachable store is only
  /// reported, and that visit then saves nothing over the record it could
  /// not read. A run that arrived while loading starts once loading settles,
  /// with the restored rows before it.
  Future<void> _restoreSavedConversation() async {
    final persistence = _persistence!;
    final generation = _chatGeneration;
    _restoreLoading = true;
    StoredConversation? record;
    Object? error;
    StackTrace? errorStack;
    try {
      record = await chatLoadStoredConversation(persistence);
    } on Object catch (caught, caughtStack) {
      error = caught;
      errorStack = caughtStack;
    }

    var valid = record;
    if (error != null) {
      _reportDiagnostic(error, errorStack ?? StackTrace.current);
      if (error is FormatException) {
        // Damaged data: clear it so the next save replaces it.
        _clearStoredRecord();
      } else if (_chatGeneration == generation) {
        // Any other failure, including the queue's timeout: the store may
        // only be unreachable, so the record is left alone, and this visit
        // must not save a shorter chat over it. The pair's epoch is never
        // negative, so no later save is made until a new chat notes a real
        // value: that chat has a record of its own to save.
        _restoreEpoch = -1;
      }
      valid = null;
    } else if (record != null) {
      if (record.schemaVersion != 1 ||
          chatRestoreClock().difference(record.lastActivityAt) >
              persistence.retention) {
        // A future format, or a record past retention: quietly cleared.
        _clearStoredRecord();
        valid = null;
      } else {
        try {
          // A custom store can build records without validating them, so
          // every loaded record is round-tripped before any row or history
          // is trusted.
          valid = StoredConversation.fromJson(record.toJson());
        } on Object catch (caught, caughtStack) {
          _reportDiagnostic(caught, caughtStack);
          _clearStoredRecord();
          valid = null;
        }
      }
    }

    if (_chatGeneration != generation ||
        !chatRestoreEpochCurrent(persistence, _restoreEpoch)) {
      // A new chat or a forget happened while loading, here or on another
      // controller of the same pair: nothing of the old chat comes back.
      valid = null;
    }
    valid = await _replaceConversationHistory(valid, restoring: generation);
    _restoreLoading = false;
    if (_disposed) return;
    // A new chat may also have happened while an earlier run was ending.
    if (valid != null && _chatGeneration == generation) {
      _insertRestoredRows(valid);
    }
    _fireNewChatReady();
    _notify();
    if (_newChatDrain == null) {
      final run = _waitingRun;
      _waitingRun = null;
      if (run != null) unawaited(run());
    }
  }

  /// Replaces the conversation's history, after its active run has ended.
  ///
  /// At `resume` a valid record's history is imported and the assistant
  /// continues from it; every other outcome empties the history, so a host
  /// may reuse one [AgentConversation] across controllers or users. A
  /// record the importer rejects is cleared and reported as a null return:
  /// the chat starts fresh.
  ///
  /// Nothing is touched when a newer controller has claimed the
  /// conversation, or when this is a load ([restoring] is its generation) and
  /// this controller was disposed. A record that a new chat or a forget
  /// overtook while waiting is dropped.
  Future<StoredConversation?> _replaceConversationHistory(
    StoredConversation? record, {
    int? restoring,
  }) async {
    while (true) {
      // A host may reuse one conversation: wait for the run an earlier
      // controller left behind, then replace what it holds.
      // ignore: invalid_use_of_internal_member
      await whenConversationRunSettled(_conversation);
      final claim = _historyClaims[_conversation];
      if (claim != null && !identical(claim, _identity)) return null;
      if (restoring != null) {
        if (_disposed) return null;
        if (_chatGeneration != restoring ||
            !chatRestoreEpochCurrent(_persistence!, _restoreEpoch)) {
          record = null;
        }
      }
      try {
        final resumed =
            _persistence?.mode == ConversationRestore.resume && record != null;
        final history = resumed ? record.history : const <Message>[];
        // ignore: invalid_use_of_internal_member
        _conversation.importHistory(
          history,
          from: record?.lastActivityAt ?? chatRestoreClock(),
          // A resumed chat keeps the conversation id it was saved with, so
          // its reports stay one conversation. A chat only shown again is a
          // new conversation, and so is a new chat: both get a new id.
          conversationId: resumed ? record.conversationId : null,
        );
        _dropUsage();
        _historyHolders[_conversation] = _identity;
        if (_barActions.isNotEmpty) _readRelayListIfDue();
        return record;
      } on StateError {
        // Another run began in the settling window; wait for that one.
      } on FormatException {
        // Stored data the importer refuses is cleared so the next save
        // replaces it, and the chat starts fresh.
        _clearStoredRecord();
        record = null;
      }
    }
  }

  /// Puts the record's rows at the front of the transcript, as ordinary
  /// entries whose restored identity, stored label and encoded result stay
  /// private to this controller.
  void _insertRestoredRows(StoredConversation record) {
    final restored = <ChatEntry>[];
    for (final row in record.rows) {
      final at = DateTime.parse(row['at']! as String);
      switch (row['kind']! as String) {
        case 'user':
          restored.add(
            UserMessageEntry(
              id: _nextId(),
              createdAt: at,
              text: row['text']! as String,
            ),
          );
        case 'assistant':
          restored.add(
            AssistantMessageEntry(
              id: _nextId(),
              createdAt: at,
              text: row['text']! as String,
              status: switch (row['ended']) {
                'stopped' => AssistantMessageStatus.stopped,
                'incomplete' => AssistantMessageStatus.incomplete,
                _ => AssistantMessageStatus.complete,
              },
              truncated: (row['truncated'] as bool?) ?? false,
            ),
          );
        case 'action':
          _restoredActionCount++;
          final entry = ActionEntry(
            id: _nextId(),
            createdAt: at,
            toolCallId: 'restored-$_restoredActionCount',
            actionName: row['name']! as String,
            arguments: (row['arguments']! as Map).cast<String, Object?>(),
            status: switch (row['status']! as String) {
              'succeeded' => ActionEntryStatus.succeeded,
              'failed' => ActionEntryStatus.failed,
              _ => ActionEntryStatus.declined,
            },
          );
          _restoredLabels[entry.id] = row['label']! as String;
          final result = row['result'];
          if (result != null) {
            _restoredResults[entry.id] = result;
          }
          restored.add(entry);
      }
    }
    for (final entry in restored) {
      _restoredIds.add(entry.id);
    }
    final missingReply = <String>{};
    for (var i = 0; i < restored.length; i++) {
      final entry = restored[i];
      if (entry is! UserMessageEntry) continue;
      var answered = false;
      for (var j = i + 1; j < restored.length; j++) {
        final next = restored[j];
        if (next is UserMessageEntry) break;
        if (next is AssistantMessageEntry || next is ActionEntry) {
          answered = true;
          break;
        }
      }
      if (!answered) missingReply.add(entry.id);
    }
    _noReplyIds
      ..clear()
      ..addAll(missingReply);
    _entries.insertAll(0, restored);
    _decodeRestoredResults();
  }

  /// Decodes the stored results of restored actions through registered
  /// codecs, at most once per entry.
  ///
  /// A codec may register after loading (views attach late, or bring one
  /// the first registration lacked), so this also runs from presentation
  /// registration. It never notifies listeners: the view that registered
  /// builds right after, and any other view rebuilds on the next
  /// notification. A decode that throws or answers null is reported and
  /// leaves the past row in place.
  void _decodeRestoredResults() {
    for (final entry in _entries) {
      if (entry is! ActionEntry) continue;
      if (!_restoredResults.containsKey(entry.id)) continue;
      if (_restoredDecoded.contains(entry.id)) continue;
      final codec = _presentations[entry.actionName]?.resultCodec;
      if (codec == null) continue;
      _restoredDecoded.add(entry.id);
      try {
        final decoded = codec.fromJson(_restoredResults[entry.id]);
        // Only a decoded non-null result can carry the full card.
        if (decoded != null) entry.result = decoded;
      } catch (error, stackTrace) {
        _reportDiagnostic(error, stackTrace);
      }
    }
  }

  /// This visit's encoded result of a finished action, or null for none.
  ///
  /// Encoded once per entry through the registered codec and cached: the
  /// codec's answer, or its failure, is never asked for twice. A restored
  /// entry never re-encodes — its stored value is written back unchanged.
  Object? _encodedResultFor(ActionEntry entry) {
    if (entry.result == null) return null;
    if (_encodedResults.containsKey(entry.id)) {
      return _encodedResults[entry.id];
    }
    if (_restoredIds.contains(entry.id)) return null;
    final codec = _presentations[entry.actionName]?.resultCodec;
    if (codec == null) return null;
    Object? encoded;
    try {
      encoded = codec.toJson(entry.result);
      // Stored rows must survive the record round trip, so the value has
      // to be a JSON value.
      jsonEncode(encoded);
    } catch (error, stackTrace) {
      _reportDiagnostic(error, stackTrace);
      _encodedResults[entry.id] = null;
      return null;
    }
    _encodedResults[entry.id] = encoded;
    return encoded;
  }

  /// Clears the stored record, re-noting the pair's epoch so this
  /// controller's own saves are not skipped by the clear it triggered.
  void _clearStoredRecord() {
    final persistence = _persistence!;
    final before = chatRestoreEpoch(persistence);
    final cleared = chatClearStoredConversation(persistence);
    // A forget that already stopped this controller saving stays in force.
    if (_restoreEpoch == before) _restoreEpoch = before + 1;
    unawaited(
      cleared.then<void>(
        (_) {},
        onError: (Object error, StackTrace stackTrace) {
          _reportDiagnostic(error, stackTrace);
        },
      ),
    );
  }

  /// Saves the current transcript and history without delaying the chat.
  ///
  /// Completes when the save has landed, or at once when it was skipped:
  /// another controller cleared the pair or put its own history in this
  /// conversation. A failing save is reported, never thrown.
  Future<void> _scheduleSave() {
    final persistence = _persistence;
    if (!_storing) return Future<void>.value();
    // Another controller has since put its own history in this conversation.
    final holder = _historyHolders[_conversation];
    if (holder != null && !identical(holder, _identity)) {
      return Future<void>.value();
    }
    final record = _buildRecord();
    return chatSaveStoredConversation(
      persistence!,
      record,
      notedEpoch: _restoreEpoch,
    ).then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {
        _reportDiagnostic(error, stackTrace);
      },
    );
  }

  /// Builds the record to save from the finished rows and the exported
  /// history. Kinds outside the record format — pending confirmations,
  /// notices, streaming and empty replies, running actions — are never
  /// written; stopped and incomplete replies with text carry `ended`, and no
  /// raw result is stored without a codec.
  StoredConversation _buildRecord() {
    final rows = <Map<String, Object?>>[];
    DateTime? lastActivity;
    for (final entry in _entries) {
      DateTime at;
      switch (entry) {
        case UserMessageEntry(:final text):
          at = entry.createdAt.toUtc();
          rows.add({'kind': 'user', 'text': text, 'at': at.toIso8601String()});
        case AssistantMessageEntry(
          :final text,
          :final truncated,
          :final status,
        ):
          if (status == AssistantMessageStatus.streaming || text.isEmpty) {
            continue;
          }
          final ended = switch (status) {
            AssistantMessageStatus.stopped => 'stopped',
            AssistantMessageStatus.incomplete => 'incomplete',
            _ => null,
          };
          at = entry.createdAt.toUtc();
          rows.add({
            'kind': 'assistant',
            'text': text,
            'at': at.toIso8601String(),
            if (truncated) 'truncated': true,
            'ended': ?ended,
          });
        case ActionEntry(:final actionName, :final arguments, :final status):
          if (status == ActionEntryStatus.running) continue;
          at = entry.createdAt.toUtc();
          final row = <String, Object?>{
            'kind': 'action',
            'name': actionName,
            'label':
                _restoredLabels[entry.id] ??
                _presentationLabels[actionName] ??
                actionName,
            'arguments': arguments,
            'status': switch (status) {
              ActionEntryStatus.succeeded => 'succeeded',
              ActionEntryStatus.failed => 'failed',
              ActionEntryStatus.declined => 'declined',
              ActionEntryStatus.running => 'running',
            },
            'at': at.toIso8601String(),
          };
          final encoded = _restoredIds.contains(entry.id)
              ? _restoredResults[entry.id]
              : _encodedResultFor(entry);
          if (encoded != null) {
            row['result'] = encoded;
          }
          rows.add(row);
        default:
          // Confirmations and notices are never stored.
          continue;
      }
      if (lastActivity == null || at.isAfter(lastActivity)) {
        lastActivity = at;
      }
    }
    return StoredConversation(
      savedAt: chatRestoreClock(),
      lastActivityAt: lastActivity ?? chatRestoreClock(),
      rows: rows,
      history: _conversation.exportHistory(),
      // Only a chat that reports stores its conversation id; the import of a
      // resumed chat gives it back.
      conversationId: _conversation.activityReports == null
          ? null
          : _conversation.conversationId,
    );
  }

  /// Keeps recording the finished actions of a run this controller leaves
  /// behind, then saves them.
  Future<void> _drainAndSave() async {
    final drain = _conversation.observedEvents.listen((event) {
      if (event is ActionFinished) _recordFinishedAction(event.outcome);
    });
    try {
      // A new chat still waiting to clear the history must finish first, or
      // the old history would be saved with it.
      final newChat = _newChatDrain;
      if (newChat != null) {
        await newChat;
      } else {
        // ignore: invalid_use_of_internal_member
        await whenConversationRunSettled(_conversation);
      }
    } finally {
      unawaited(drain.cancel());
    }
    await _scheduleSave();
  }

  /// Records a finished action onto its entry.
  ///
  /// Changes no phase and notifies nobody: the caller owns both. Also the
  /// only thing kept from a run a newer one has replaced, and what a
  /// controller draining a run after dispose still records.
  void _recordFinishedAction(ActionOutcome outcome) {
    ActionEntry? match;
    for (final entry in _entries) {
      if (entry is ActionEntry && entry.toolCallId == outcome.toolCallId) {
        match = entry;
      }
    }
    if (match == null) return;
    match.result = outcome.result;
    match.status = switch (outcome.status) {
      ActionStatus.succeeded => ActionEntryStatus.succeeded,
      ActionStatus.failed ||
      ActionStatus.invalidArguments => ActionEntryStatus.failed,
      ActionStatus.declined => ActionEntryStatus.declined,
    };
  }

  TurnCancellation _beginTurn() {
    final token = TurnCancellation();
    _token = token;
    _newestRun = token;
    return token;
  }

  /// Drains one run into the transcript.
  ///
  /// Runs take turns. This one opens once the run before it on this
  /// controller has fully unwound and, when [waitsForConversation] is set,
  /// once no run is active on the conversation either, including one a
  /// closed screen left. It never opens after [dispose] or a new chat.
  ///
  /// [token] is the run's own cancellation. A stopped message still opens
  /// ([opensWhenCancelled]), so the conversation keeps the message in its
  /// history; a stopped quick reply or retry does not. A stream that fails
  /// to open goes to [onOpenError] when given, and otherwise ends the turn
  /// like a provider failure.
  Future<void> _consume(
    Stream<AgentEvent> Function() open, {
    required TurnCancellation token,
    bool waitsForConversation = false,
    bool opensWhenCancelled = false,
    void Function(Object error, StackTrace stackTrace)? onOpenError,
  }) async {
    final generation = _chatGeneration;
    final usageEpoch = _usageEpoch;
    final previous = _runSettled;
    final settled = _runSettled = Completer<void>();
    var opened = false;
    try {
      if (previous != null) await previous.future;
      if (waitsForConversation) {
        try {
          // ignore: invalid_use_of_internal_member
          await whenConversationRunSettled(_conversation);
        } catch (_) {
          // A stand-in conversation has no run to wait for.
        }
      }
      if (_disposed || _chatGeneration != generation) return;
      if (token.isCancelled && !opensWhenCancelled) return;
      final Stream<AgentEvent> events;
      try {
        events = open();
      } on Object catch (error, stackTrace) {
        if (onOpenError == null) rethrow;
        onOpenError(error, stackTrace);
        return;
      }
      opened = true;
      await for (final event in events) {
        if (_disposed || _chatGeneration != generation) break;
        _onEvent(event, token);
      }
    } catch (error) {
      // A run the next one replaced no longer owns the chat: what it reports
      // or throws changes nothing.
      if (_disposed ||
          _chatGeneration != generation ||
          !identical(_newestRun, token)) {
        return;
      }
      _lastStop = ChatStopDetails(
        reason: TurnStopReason.providerError,
        failure: error is ProviderException ? error.failure : null,
      );
      _failProvider();
    } finally {
      final stale = _disposed || _chatGeneration != generation;
      if (identical(_token, token)) _token = null;
      if (identical(_runSettled, settled)) _runSettled = null;
      settled.complete();
      _releaseHeldOutcomes();
      if (!_disposed && opened) {
        if (!stale && _usageEpoch == usageEpoch) {
          _usageTurnEndedSignal.fire();
        }
        _rereadBarActions();
        _readRelayListIfDue();
        if (!stale) {
          // The turn ended: store the finished transcript without delaying
          // the chat on the save. A run a newer chat cancelled saves
          // nothing; that chat owns the record now.
          unawaited(_scheduleSave());
        }
      }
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

  void _onEvent(AgentEvent event, TurnCancellation token) {
    if (!identical(_newestRun, token)) {
      // A stopped run that the next one has replaced. Only the result of
      // work that had started is kept, on its own row. A confirmation it
      // asks for now is refused, because nothing of it may run.
      switch (event) {
        case ActionFinished(:final outcome):
          _recordFinishedAction(outcome);
          _notify();
        case ConfirmationRequested(:final decision):
          decision.reject();
        default:
          break;
      }
      return;
    }
    // The first event means a tapped reply's condition has answered.
    _pendingTapCheck = false;
    _waitingQuickReply = null;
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
        _onActionStarted(toolCallId, actionName, arguments, token);
      case ConfirmationRequested(:final request, :final decision):
        _onConfirmation(request, decision, token);
      case ActionFinished(:final outcome):
        _onActionFinished(outcome, token);
      case TurnFinished(:final result):
        _onTurnFinished(result, token);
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
    TurnCancellation token,
  ) {
    // A run cancelled while a condition was still pending can ask after the
    // stop. Nothing would run, so no card is shown.
    if (token.isCancelled) {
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
    TurnCancellation token,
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
    if (_attachedOnce && _viewCount == 0) token.cancel();
  }

  void _onActionFinished(ActionOutcome outcome, TurnCancellation token) {
    _recordFinishedAction(outcome);
    if (identical(_quickReply, token) &&
        (outcome.status == ActionStatus.failed ||
            outcome.status == ActionStatus.invalidArguments)) {
      // ignore: invalid_use_of_internal_member
      _refusedAsUnavailable = isActionUnavailableOutcome(outcome);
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
    if (_attachedOnce && _viewCount == 0) token.cancel();
  }

  void _onTurnFinished(TurnResult result, TurnCancellation token) {
    final quickReply = identical(_quickReply, token);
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
        if (!(quickReply &&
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
        if (!quickReply) {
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

  /// Drops any held usage number after the chat changes.
  void _dropUsage() {
    _usageEpoch++;
    if (!_disposed) _usageDroppedSignal.fire();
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
  /// a registration. While a relay reader exists the snapshot holds only
  /// actions with an own condition; the cached list is combined separately.
  void _readActionAvailability(String name) {
    final withReader = _relayReads();
    if (withReader && !_actionHasOwnCondition(name)) {
      _actionAvailability.remove(name);
      return;
    }
    final generation = (_actionReads[name] ?? 0) + 1;
    _actionReads[name] = generation;
    () async {
      var available = false;
      try {
        available = withReader
            ? await _actionOwnConditionAllows(name)
            : await _conversation.isActionAvailable(name);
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

  /// Whether a relay reader is configured for this conversation.
  bool _relayReads() {
    try {
      // ignore: invalid_use_of_internal_member
      return relaySwitchesAreRead(_conversation);
    } catch (error, stackTrace) {
      _reportDiagnostic(error, stackTrace);
      return false;
    }
  }

  /// Whether [name]'s tool declares its own availability condition.
  bool _actionHasOwnCondition(String name) {
    try {
      // ignore: invalid_use_of_internal_member
      return actionHasOwnCondition(_conversation, name);
    } catch (error, stackTrace) {
      _reportDiagnostic(error, stackTrace);
      return false;
    }
  }

  /// Runs [name]'s own availability condition, without the relay.
  Future<bool> _actionOwnConditionAllows(String name) async {
    try {
      // ignore: invalid_use_of_internal_member
      return await actionOwnConditionAllows(_conversation, name);
    } catch (error, stackTrace) {
      _reportDiagnostic(error, stackTrace);
      return false;
    }
  }

  /// Whether the relay's cached list allows [name].
  bool _relayAllows(String name) {
    try {
      // ignore: invalid_use_of_internal_member
      return actionAllowedByRelay(_conversation, name);
    } catch (error, stackTrace) {
      _reportDiagnostic(error, stackTrace);
      return false;
    }
  }

  /// Starts a due list read when one exists, without waiting for it.
  void _readRelayListIfDue() {
    if (_disposed) return;
    try {
      // ignore: invalid_use_of_internal_member
      readDueRelayList(_conversation);
    } catch (error, stackTrace) {
      _reportDiagnostic(error, stackTrace);
    }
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
  controller._readRelayListIfDue();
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
  if (controller._relayReads()) {
    final ownAllowed = controller._actionHasOwnCondition(actionName)
        ? (controller._actionAvailability[actionName] ?? false)
        : true;
    return ownAllowed && controller._relayAllows(actionName);
  }
  return controller._actionAvailability[actionName] ?? false;
}

/// The tapped quick reply whose availability check is pending, or null.
///
/// Hidden from the package export: [AgentChatView] passes it to
/// [QuickReplyBar].
QuickReply? chatWaitingQuickReply(AgentChatController controller) {
  return controller._waitingQuickReply;
}

/// Whether the last UI-started quick-reply run was refused as unavailable.
///
/// Hidden from the package export: the status banner reads it to show
/// [ShikKitStrings.actionUnavailable] instead of the general error.
bool chatRefusedAsUnavailable(AgentChatController controller) {
  return controller._refusedAsUnavailable;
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

/// Clock the restore path reads: record expiry and save stamps.
///
/// A test seam, hidden from the package export like the functions around
/// it. Entry creation times stay on the wall clock.
@visibleForTesting
DateTime Function() chatRestoreClock = DateTime.now;

/// Current reading of [chatRestoreClock], for the view layer.
///
/// Hidden from the package export. The view reads the same clock the
/// controller does, so a past row's day boundary matches record expiry.
DateTime chatRestoreNow() => chatRestoreClock();

/// Ids of the entries restored from a stored record, live.
///
/// The transcript renders its "Earlier conversation" divider above the
/// oldest of these and breaks grouping and action chains at the boundary.
/// Hidden from the package export.
Set<String> chatRestoredEntryIds(AgentChatController controller) {
  return controller._restoredIds;
}

/// Fires when an accepted send or quick reply adds content to the transcript.
///
/// Hidden from the package export: [MessageList] listens to it to follow the
/// newest content after a send from a scrolled-up list.
Listenable chatSendSignal(AgentChatController controller) {
  return controller._sendSignal;
}

/// Fires when a turn ends and a usage read may start.
///
/// Hidden from the package export: [UsageTracker] listens to it.
Listenable chatUsageTurnEnded(AgentChatController controller) {
  return controller._usageTurnEndedSignal;
}

/// Fires when the chat changed and a held usage number must be dropped.
///
/// Hidden from the package export: [UsageTracker] listens to it.
Listenable chatUsageDropped(AgentChatController controller) {
  return controller._usageDroppedSignal;
}

/// Fires once when a new chat is ready and its usage may be read.
///
/// Hidden from the package export: [UsageTracker] listens to it.
Listenable chatUsageNewChat(AgentChatController controller) {
  return controller._usageNewChatSignal;
}

/// The conversation behind [controller].
///
/// Hidden from the package export: the view and tracker read the usage from it.
AgentConversation chatConversationOf(AgentChatController controller) {
  return controller._conversation;
}

/// Whether [controller] is loading a saved chat or a new chat is not ready.
///
/// Hidden from the package export: a first usage read waits while true.
bool chatUsageAwaitsHistory(AgentChatController controller) {
  return controller._restoreLoading ||
      controller._newChatDrain != null ||
      controller._usageNewChatPending;
}

/// Ids of restored user messages with no reply or action after them.
///
/// Hidden from the package export: the transcript draws the "No reply arrived"
/// caption under those bubbles only.
Set<String> chatRestoredNoReplyIds(AgentChatController controller) {
  return controller._noReplyIds;
}

/// Hands a view's [actions] map and resolved [labels] to [controller].
///
/// Registrations are merged across views and kept after the views leave, so
/// saves keep storing presentation labels while the chat is open. A
/// registration may bring the first codec for a restored action, so stored
/// results are decoded here too — without notifying listeners, exactly like
/// [registerChatBarActions]. Hidden from the package export.
void registerChatPresentations(
  AgentChatController controller,
  Map<String, ActionPresentation> actions,
  Map<String, String> labels,
) {
  controller._presentations.addAll(actions);
  controller._presentationLabels.addAll(labels);
  controller._decodeRestoredResults();
}

/// Whether a Refresh control may be offered for the restored [entry].
///
/// True only while the action's name is registered in [controller]'s
/// conversation as a read-only action: a data-changing action — write or
/// critical, confirmation or not — and an unregistered name are never
/// offered Refresh (CR-0028). The current registration decides, so a chat
/// saved under an older classification needs no conversion. A failing
/// check — the conversation's registry is private, and a stand-in object
/// has none — reports and reads as no Refresh. Hidden from the package
/// export: hosts read the rendered rows, not this.
bool chatOffersRefresh(AgentChatController controller, ActionEntry entry) {
  try {
    // ignore: invalid_use_of_internal_member
    return actionIsReadOnly(controller._conversation, entry.actionName);
  } catch (error, stackTrace) {
    controller._reportDiagnostic(error, stackTrace);
    return false;
  }
}

/// Runs the action of one restored [entry] again through the quick-reply
/// path.
///
/// The past row's Refresh control calls this, and only for an action that
/// [chatOffersRefresh] accepts: a registered read-only one. Nothing runs
/// while a turn is in progress or while a run waits for a restore to
/// settle; an unavailable action is refused by that same path, which asks
/// for confirmation again where the action requires it. Hidden from the
/// package export.
void chatRefreshPastAction(AgentChatController controller, ActionEntry entry) {
  if (controller._disposed || controller._busy) return;
  if (!chatOffersRefresh(controller, entry)) return;
  unawaited(
    controller._runQuickReply(
      QuickReply(
        id: 'refresh-${entry.id}',
        label: entry.actionName,
        actionName: entry.actionName,
        arguments: entry.arguments,
      ),
      notifySend: false,
    ),
  );
}

/// The restore mode [controller] was built with, or null without
/// persistence.
///
/// Hidden from the package export: the screen reads it to decide whether
/// New chat applies.
ConversationRestore? chatRestoreMode(AgentChatController controller) {
  return controller._persistence?.mode;
}
