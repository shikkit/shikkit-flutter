import 'package:shikkit_core/shikkit_core.dart';
import 'package:flutter/foundation.dart';

/// One row in the chat transcript.
///
/// [id] and [createdAt] are assigned when the entry is created and never change.
sealed class ChatEntry {
  /// Creates an entry with a stable [id] and [createdAt].
  ChatEntry({required this.id, DateTime? createdAt})
    : createdAt = createdAt ?? DateTime.now();

  /// Stable identity of this entry.
  final String id;

  /// When this entry was created.
  final DateTime createdAt;
}

/// A message the user sent.
final class UserMessageEntry extends ChatEntry {
  /// Creates a user message.
  UserMessageEntry({required super.id, super.createdAt, required this.text});

  /// The message text.
  final String text;
}

/// How an assistant reply is progressing.
enum AssistantMessageStatus {
  /// Text is still arriving.
  streaming,

  /// The reply finished.
  complete,

  /// The user stopped the reply before it finished.
  stopped,

  /// The reply stopped because the run failed.
  incomplete,
}

/// An assistant reply. Text grows and [status] changes while listeners watch.
final class AssistantMessageEntry extends ChangeNotifier implements ChatEntry {
  /// Creates a reply, initially [AssistantMessageStatus.streaming].
  AssistantMessageEntry({
    required this.id,
    DateTime? createdAt,
    String text = '',
    AssistantMessageStatus status = AssistantMessageStatus.streaming,
    bool truncated = false,
  }) : createdAt = createdAt ?? DateTime.now(),
       _text = text,
       _status = status,
       _truncated = truncated;

  @override
  final String id;

  @override
  final DateTime createdAt;

  String _text;

  /// Text received so far.
  String get text => _text;

  AssistantMessageStatus _status;

  /// Progress of this reply.
  ///
  /// [AssistantMessageStatus.complete], [AssistantMessageStatus.stopped], and
  /// [AssistantMessageStatus.incomplete] are terminal and never change.
  AssistantMessageStatus get status => _status;

  set status(AssistantMessageStatus value) {
    if (_isTerminal || _status == value) return;
    _status = value;
    notifyListeners();
  }

  bool _truncated;

  /// True when the provider stopped because the reply hit its length limit.
  bool get truncated => _truncated;

  set truncated(bool value) {
    if (_truncated == value) return;
    _truncated = value;
    notifyListeners();
  }

  bool get _isTerminal => switch (_status) {
    AssistantMessageStatus.streaming => false,
    AssistantMessageStatus.complete ||
    AssistantMessageStatus.stopped ||
    AssistantMessageStatus.incomplete => true,
  };

  /// Appends [addition] while this reply is still streaming.
  ///
  /// Empty additions and additions after a terminal status are ignored.
  void appendText(String addition) {
    if (addition.isEmpty || _isTerminal) return;
    _text += addition;
    notifyListeners();
  }
}

/// How an action card is progressing.
enum ActionEntryStatus {
  /// The handler is running.
  running,

  /// The handler returned.
  succeeded,

  /// The handler threw.
  failed,

  /// The user did not approve the action.
  declined,
}

/// One action shown in the transcript.
final class ActionEntry extends ChangeNotifier implements ChatEntry {
  /// Creates an action, initially [ActionEntryStatus.running].
  ActionEntry({
    required this.id,
    DateTime? createdAt,
    required this.toolCallId,
    required this.actionName,
    Map<String, Object?> arguments = const {},
    ActionEntryStatus status = ActionEntryStatus.running,
    Object? result,
  }) : createdAt = createdAt ?? DateTime.now(),
       arguments = Map<String, Object?>.unmodifiable(arguments),
       _status = status,
       _result = result;

  @override
  final String id;

  @override
  final DateTime createdAt;

  /// Model tool-call id, or the quick-reply id.
  final String toolCallId;

  /// Registered action name.
  final String actionName;

  /// Arguments that passed validation.
  final Map<String, Object?> arguments;

  ActionEntryStatus _status;

  /// Progress of this action.
  ///
  /// [ActionEntryStatus.succeeded], [ActionEntryStatus.failed], and
  /// [ActionEntryStatus.declined] are terminal and never change.
  ActionEntryStatus get status => _status;

  set status(ActionEntryStatus value) {
    if (_isTerminal || _status == value) return;
    _status = value;
    notifyListeners();
  }

  Object? _result;

  /// Raw handler result, when the action has finished.
  Object? get result => _result;

  set result(Object? value) {
    if (_result == value) return;
    _result = value;
    notifyListeners();
  }

  bool get _isTerminal => switch (_status) {
    ActionEntryStatus.running => false,
    ActionEntryStatus.succeeded ||
    ActionEntryStatus.failed ||
    ActionEntryStatus.declined => true,
  };
}

/// How a confirmation card is progressing.
enum ConfirmationStatus {
  /// Waiting for the user.
  pending,

  /// The user accepted.
  approved,

  /// The user rejected.
  rejected,

  /// The card closed without a decision.
  notApproved,
}

/// A confirmation-required action waiting for the user.
final class ConfirmationEntry extends ChangeNotifier implements ChatEntry {
  /// Creates a pending confirmation for [request].
  ConfirmationEntry({
    required this.id,
    DateTime? createdAt,
    required this.request,
    this.decision,
    ConfirmationStatus status = ConfirmationStatus.pending,
    ActionEntry? action,
  }) : createdAt = createdAt ?? DateTime.now(),
       _status = status,
       _action = action;

  @override
  final String id;

  @override
  final DateTime createdAt;

  /// The call the user is being asked to approve.
  final ConfirmationRequest request;

  /// Core handle used to approve or reject [request] while pending.
  final ConfirmationDecision? decision;

  ConfirmationStatus _status;

  /// Progress of this confirmation.
  ///
  /// [ConfirmationStatus.approved], [ConfirmationStatus.rejected], and
  /// [ConfirmationStatus.notApproved] are terminal and never change.
  ConfirmationStatus get status => _status;

  set status(ConfirmationStatus value) {
    if (_isTerminal || _status == value) return;
    _status = value;
    notifyListeners();
  }

  ActionEntry? _action;

  /// The action created when this confirmation is approved.
  ActionEntry? get action => _action;

  set action(ActionEntry? value) {
    if (identical(_action, value)) return;
    _action = value;
    notifyListeners();
  }

  bool get _isTerminal => switch (_status) {
    ConfirmationStatus.pending => false,
    ConfirmationStatus.approved ||
    ConfirmationStatus.rejected ||
    ConfirmationStatus.notApproved => true,
  };
}

/// Why an inline notice is shown.
enum NoticeKind {
  /// The run failed.
  error,

  /// The conversation budget is exhausted.
  budgetExceeded,

  /// The run hit its step limit.
  maxSteps,

  /// The user is signed out.
  signedOut,

  /// The user stopped the run.
  stopped,
}

/// An inline notice in the transcript.
final class NoticeEntry extends ChatEntry {
  /// Creates a notice of [kind].
  NoticeEntry({required super.id, super.createdAt, required this.kind});

  /// What the notice is about.
  final NoticeKind kind;
}
