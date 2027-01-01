/// Widget-owned copy for the assistant chat.
///
/// Parameterized members are methods. Their constructor values are patterns
/// with `{label}` or `{status}` placeholders, filled in by the method so a
/// translation is never built by concatenating fragments.
library;

part 'strings_en.dart';
part 'strings_ar.dart';

/// Every string the chat widgets display.
class ShikKitStrings {
  /// Creates a complete set of strings.
  const ShikKitStrings({
    required this.inputHint,
    required this.sendLabel,
    required this.stopLabel,
    required this.jumpToLatestLabel,
    required this.emptyStateTitle,
    required this.emptyStateBody,
    required this.thinking,
    required this.responding,
    required String runningAction,
    required this.waitingForConfirmation,
    required this.stopped,
    required this.incomplete,
    required this.truncatedNote,
    required this.errorGeneric,
    required this.connectionFailed,
    required this.noReply,
    required this.replyUnfinished,
    required this.replyFiltered,
    required this.errorRetryLabel,
    required this.stepLimitReached,
    required this.signInRequired,
    required this.budgetExceeded,
    required this.limitReached,
    required String limitReachedUntil,
    required String usageLeftIn,
    required String usageLeftUntil,
    required String durationHoursMinutes,
    required String durationMinutes,
    required String actionDoneNoReply,
    required String confirmationTitle,
    required this.confirmationBody,
    required this.argumentsHeading,
    required this.acceptLabel,
    required this.rejectLabel,
    required this.statusApproved,
    required this.statusRejected,
    required this.statusNotApproved,
    required this.statusFailed,
    required this.showMore,
    required this.showLess,
    required String actionRunning,
    required String actionDone,
    required String actionFailed,
    required String actionDeclined,
    required this.quickRepliesHeading,
    required this.semanticsUserMessage,
    required this.semanticsAssistantMessage,
    required this.semanticsReplyComplete,
    required String semanticsStatusChanged,
    required this.newChatLabel,
    required this.earlierConversation,
    required String pastActionRow,
    required this.refreshLabel,
    required this.actionUnavailable,
  }) : _runningAction = runningAction,
       _confirmationTitle = confirmationTitle,
       _limitReachedUntil = limitReachedUntil,
       _usageLeftIn = usageLeftIn,
       _usageLeftUntil = usageLeftUntil,
       _durationHoursMinutes = durationHoursMinutes,
       _durationMinutes = durationMinutes,
       _actionDoneNoReply = actionDoneNoReply,
       _actionRunning = actionRunning,
       _actionDone = actionDone,
       _actionFailed = actionFailed,
       _actionDeclined = actionDeclined,
       _semanticsStatusChanged = semanticsStatusChanged,
       _pastActionRow = pastActionRow;

  /// English copy.
  static const ShikKitStrings en = _shikKitStringsEn;

  /// Arabic copy.
  static const ShikKitStrings ar = _shikKitStringsAr;

  /// Hint in the message field.
  final String inputHint;

  /// Label for the send control.
  final String sendLabel;

  /// Label for the stop control.
  final String stopLabel;

  /// Label for the control that scrolls to the newest message.
  final String jumpToLatestLabel;

  /// Title shown when the transcript is empty.
  final String emptyStateTitle;

  /// Body shown when the transcript is empty.
  final String emptyStateBody;

  /// Banner while a model call has not yet produced text.
  final String thinking;

  /// Banner while assistant text is streaming.
  final String responding;

  final String _runningAction;

  /// Banner while an action is running. [label] is the action's display name.
  String runningAction(String label) => _fill(_runningAction, label);

  /// Banner while a confirmation is waiting.
  final String waitingForConfirmation;

  /// Marker for a reply the user stopped.
  final String stopped;

  /// Marker for a reply that stopped because the run failed.
  final String incomplete;

  /// Note shown when a reply was cut short by a length limit.
  final String truncatedNote;

  /// Generic failure message.
  final String errorGeneric;

  /// Message shown when a request failed before any answer began.
  final String connectionFailed;

  /// Caption under a restored message that has no reply.
  final String noReply;

  /// Message shown when the assistant's reply was cut off or empty.
  final String replyUnfinished;

  /// Message shown when the provider blocked the assistant's reply.
  final String replyFiltered;

  /// Label for the retry control.
  final String errorRetryLabel;

  /// Message shown when a run reaches its step limit.
  final String stepLimitReached;

  /// Message shown when the user is signed out.
  final String signInRequired;

  /// Explains that no further replies will be sent.
  final String budgetExceeded;

  /// Message shown when the usage limit stopped the reply.
  ///
  /// The strip offers no retry for this failure.
  final String limitReached;

  final String _limitReachedUntil;

  /// The limit message with the local continue [time], for a relay that
  /// reported when the limit resets.
  String limitReachedUntil(String time) =>
      _limitReachedUntil.replaceAll('{time}', time);

  final String _usageLeftIn;

  /// Share of the usage limit left, renewing in [time].
  String usageLeftIn(int percent, String time) => _usageLeftIn
      .replaceAll('{percent}', '$percent')
      .replaceAll('{time}', time);

  final String _usageLeftUntil;

  /// Share of the usage limit left, renewing at the given [time].
  String usageLeftUntil(int percent, String time) => _usageLeftUntil
      .replaceAll('{percent}', '$percent')
      .replaceAll('{time}', time);

  final String _durationHoursMinutes;

  /// A duration in [hours] and [minutes], such as `1h 20m`.
  String durationHoursMinutes(int hours, int minutes) => _durationHoursMinutes
      .replaceAll('{hours}', '$hours')
      .replaceAll('{minutes}', '$minutes');

  final String _durationMinutes;

  /// A duration in [minutes], such as `45m`.
  String durationMinutes(int minutes) =>
      _durationMinutes.replaceAll('{minutes}', '$minutes');

  final String _actionDoneNoReply;

  /// Message shown when [label] succeeded but the assistant reply failed.
  String actionDoneNoReply(String label) => _fill(_actionDoneNoReply, label);

  final String _confirmationTitle;

  /// Title of a confirmation card. [label] is the action's display name.
  String confirmationTitle(String label) => _fill(_confirmationTitle, label);

  /// Explains that the action runs only after acceptance.
  final String confirmationBody;

  /// Heading above the argument list.
  final String argumentsHeading;

  /// Label for the accept control.
  final String acceptLabel;

  /// Label for the reject control.
  final String rejectLabel;

  /// Status line after the user accepts.
  final String statusApproved;

  /// Status line after the user rejects.
  final String statusRejected;

  /// Status line when the card closes without a decision.
  final String statusNotApproved;

  /// Status line when the action fails.
  final String statusFailed;

  /// Control that expands a long argument value.
  final String showMore;

  /// Control that collapses a long argument value.
  final String showLess;

  final String _actionRunning;

  /// Line shown while [label] is running.
  String actionRunning(String label) => _fill(_actionRunning, label);

  final String _actionDone;

  /// Line shown after [label] finishes.
  String actionDone(String label) => _fill(_actionDone, label);

  final String _actionFailed;

  /// Line shown after [label] fails.
  String actionFailed(String label) => _fill(_actionFailed, label);

  final String _actionDeclined;

  /// Line shown after [label] is declined.
  String actionDeclined(String label) => _fill(_actionDeclined, label);

  /// Semantic heading for the quick-reply row.
  final String quickRepliesHeading;

  /// Semantic label for a user message.
  final String semanticsUserMessage;

  /// Semantic label for an assistant message.
  final String semanticsAssistantMessage;

  /// Announcement when a reply finishes.
  final String semanticsReplyComplete;

  final String _semanticsStatusChanged;

  /// Announcement when the visible status becomes [status].
  String semanticsStatusChanged(String status) =>
      _semanticsStatusChanged.replaceAll('{status}', status);

  /// Tooltip for the control that starts a new chat.
  final String newChatLabel;

  /// Caption of the divider above the rows of an earlier conversation.
  final String earlierConversation;

  final String _pastActionRow;

  /// Line for one earlier action: [label] and its recorded [time].
  String pastActionRow(String label, String time) =>
      _pastActionRow.replaceAll('{label}', label).replaceAll('{time}', time);

  /// Label for the control that runs an earlier action again.
  final String refreshLabel;

  /// Message shown when a quick reply or other run started by the interface
  /// is refused because its action is unavailable.
  final String actionUnavailable;

  /// Returns a copy with the given values replaced.
  ///
  /// [runningAction], [confirmationTitle], [limitReachedUntil],
  /// [usageLeftIn], [usageLeftUntil], [durationHoursMinutes],
  /// [durationMinutes], [actionDoneNoReply], [actionRunning], [actionDone],
  /// [actionFailed], [actionDeclined], [semanticsStatusChanged], and
  /// [pastActionRow] replace the pattern, not a single filled-in sentence.
  ShikKitStrings copyWith({
    String? inputHint,
    String? sendLabel,
    String? stopLabel,
    String? jumpToLatestLabel,
    String? emptyStateTitle,
    String? emptyStateBody,
    String? thinking,
    String? responding,
    String? runningAction,
    String? waitingForConfirmation,
    String? stopped,
    String? incomplete,
    String? truncatedNote,
    String? errorGeneric,
    String? connectionFailed,
    String? noReply,
    String? replyUnfinished,
    String? replyFiltered,
    String? errorRetryLabel,
    String? stepLimitReached,
    String? signInRequired,
    String? budgetExceeded,
    String? limitReached,
    String? limitReachedUntil,
    String? usageLeftIn,
    String? usageLeftUntil,
    String? durationHoursMinutes,
    String? durationMinutes,
    String? actionDoneNoReply,
    String? confirmationTitle,
    String? confirmationBody,
    String? argumentsHeading,
    String? acceptLabel,
    String? rejectLabel,
    String? statusApproved,
    String? statusRejected,
    String? statusNotApproved,
    String? statusFailed,
    String? showMore,
    String? showLess,
    String? actionRunning,
    String? actionDone,
    String? actionFailed,
    String? actionDeclined,
    String? quickRepliesHeading,
    String? semanticsUserMessage,
    String? semanticsAssistantMessage,
    String? semanticsReplyComplete,
    String? semanticsStatusChanged,
    String? newChatLabel,
    String? earlierConversation,
    String? pastActionRow,
    String? refreshLabel,
    String? actionUnavailable,
  }) {
    return ShikKitStrings(
      inputHint: inputHint ?? this.inputHint,
      sendLabel: sendLabel ?? this.sendLabel,
      stopLabel: stopLabel ?? this.stopLabel,
      jumpToLatestLabel: jumpToLatestLabel ?? this.jumpToLatestLabel,
      emptyStateTitle: emptyStateTitle ?? this.emptyStateTitle,
      emptyStateBody: emptyStateBody ?? this.emptyStateBody,
      thinking: thinking ?? this.thinking,
      responding: responding ?? this.responding,
      runningAction: runningAction ?? _runningAction,
      waitingForConfirmation:
          waitingForConfirmation ?? this.waitingForConfirmation,
      stopped: stopped ?? this.stopped,
      incomplete: incomplete ?? this.incomplete,
      truncatedNote: truncatedNote ?? this.truncatedNote,
      errorGeneric: errorGeneric ?? this.errorGeneric,
      connectionFailed: connectionFailed ?? this.connectionFailed,
      noReply: noReply ?? this.noReply,
      replyUnfinished: replyUnfinished ?? this.replyUnfinished,
      replyFiltered: replyFiltered ?? this.replyFiltered,
      errorRetryLabel: errorRetryLabel ?? this.errorRetryLabel,
      stepLimitReached: stepLimitReached ?? this.stepLimitReached,
      signInRequired: signInRequired ?? this.signInRequired,
      budgetExceeded: budgetExceeded ?? this.budgetExceeded,
      limitReached: limitReached ?? this.limitReached,
      limitReachedUntil: limitReachedUntil ?? _limitReachedUntil,
      usageLeftIn: usageLeftIn ?? _usageLeftIn,
      usageLeftUntil: usageLeftUntil ?? _usageLeftUntil,
      durationHoursMinutes: durationHoursMinutes ?? _durationHoursMinutes,
      durationMinutes: durationMinutes ?? _durationMinutes,
      actionDoneNoReply: actionDoneNoReply ?? _actionDoneNoReply,
      confirmationTitle: confirmationTitle ?? _confirmationTitle,
      confirmationBody: confirmationBody ?? this.confirmationBody,
      argumentsHeading: argumentsHeading ?? this.argumentsHeading,
      acceptLabel: acceptLabel ?? this.acceptLabel,
      rejectLabel: rejectLabel ?? this.rejectLabel,
      statusApproved: statusApproved ?? this.statusApproved,
      statusRejected: statusRejected ?? this.statusRejected,
      statusNotApproved: statusNotApproved ?? this.statusNotApproved,
      statusFailed: statusFailed ?? this.statusFailed,
      showMore: showMore ?? this.showMore,
      showLess: showLess ?? this.showLess,
      actionRunning: actionRunning ?? _actionRunning,
      actionDone: actionDone ?? _actionDone,
      actionFailed: actionFailed ?? _actionFailed,
      actionDeclined: actionDeclined ?? _actionDeclined,
      quickRepliesHeading: quickRepliesHeading ?? this.quickRepliesHeading,
      semanticsUserMessage: semanticsUserMessage ?? this.semanticsUserMessage,
      semanticsAssistantMessage:
          semanticsAssistantMessage ?? this.semanticsAssistantMessage,
      semanticsReplyComplete:
          semanticsReplyComplete ?? this.semanticsReplyComplete,
      semanticsStatusChanged: semanticsStatusChanged ?? _semanticsStatusChanged,
      newChatLabel: newChatLabel ?? this.newChatLabel,
      earlierConversation: earlierConversation ?? this.earlierConversation,
      pastActionRow: pastActionRow ?? _pastActionRow,
      refreshLabel: refreshLabel ?? this.refreshLabel,
      actionUnavailable: actionUnavailable ?? this.actionUnavailable,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ShikKitStrings &&
        inputHint == other.inputHint &&
        sendLabel == other.sendLabel &&
        stopLabel == other.stopLabel &&
        jumpToLatestLabel == other.jumpToLatestLabel &&
        emptyStateTitle == other.emptyStateTitle &&
        emptyStateBody == other.emptyStateBody &&
        thinking == other.thinking &&
        responding == other.responding &&
        _runningAction == other._runningAction &&
        waitingForConfirmation == other.waitingForConfirmation &&
        stopped == other.stopped &&
        incomplete == other.incomplete &&
        truncatedNote == other.truncatedNote &&
        errorGeneric == other.errorGeneric &&
        connectionFailed == other.connectionFailed &&
        noReply == other.noReply &&
        replyUnfinished == other.replyUnfinished &&
        replyFiltered == other.replyFiltered &&
        errorRetryLabel == other.errorRetryLabel &&
        stepLimitReached == other.stepLimitReached &&
        signInRequired == other.signInRequired &&
        budgetExceeded == other.budgetExceeded &&
        limitReached == other.limitReached &&
        _limitReachedUntil == other._limitReachedUntil &&
        _usageLeftIn == other._usageLeftIn &&
        _usageLeftUntil == other._usageLeftUntil &&
        _durationHoursMinutes == other._durationHoursMinutes &&
        _durationMinutes == other._durationMinutes &&
        _actionDoneNoReply == other._actionDoneNoReply &&
        _confirmationTitle == other._confirmationTitle &&
        confirmationBody == other.confirmationBody &&
        argumentsHeading == other.argumentsHeading &&
        acceptLabel == other.acceptLabel &&
        rejectLabel == other.rejectLabel &&
        statusApproved == other.statusApproved &&
        statusRejected == other.statusRejected &&
        statusNotApproved == other.statusNotApproved &&
        statusFailed == other.statusFailed &&
        showMore == other.showMore &&
        showLess == other.showLess &&
        _actionRunning == other._actionRunning &&
        _actionDone == other._actionDone &&
        _actionFailed == other._actionFailed &&
        _actionDeclined == other._actionDeclined &&
        quickRepliesHeading == other.quickRepliesHeading &&
        semanticsUserMessage == other.semanticsUserMessage &&
        semanticsAssistantMessage == other.semanticsAssistantMessage &&
        semanticsReplyComplete == other.semanticsReplyComplete &&
        _semanticsStatusChanged == other._semanticsStatusChanged &&
        newChatLabel == other.newChatLabel &&
        earlierConversation == other.earlierConversation &&
        _pastActionRow == other._pastActionRow &&
        refreshLabel == other.refreshLabel &&
        actionUnavailable == other.actionUnavailable;
  }

  @override
  int get hashCode => Object.hashAll([
    inputHint,
    sendLabel,
    stopLabel,
    jumpToLatestLabel,
    emptyStateTitle,
    emptyStateBody,
    thinking,
    responding,
    _runningAction,
    waitingForConfirmation,
    stopped,
    incomplete,
    truncatedNote,
    errorGeneric,
    connectionFailed,
    noReply,
    replyUnfinished,
    replyFiltered,
    errorRetryLabel,
    stepLimitReached,
    signInRequired,
    budgetExceeded,
    limitReached,
    _limitReachedUntil,
    _usageLeftIn,
    _usageLeftUntil,
    _durationHoursMinutes,
    _durationMinutes,
    _actionDoneNoReply,
    _confirmationTitle,
    confirmationBody,
    argumentsHeading,
    acceptLabel,
    rejectLabel,
    statusApproved,
    statusRejected,
    statusNotApproved,
    statusFailed,
    showMore,
    showLess,
    _actionRunning,
    _actionDone,
    _actionFailed,
    _actionDeclined,
    quickRepliesHeading,
    semanticsUserMessage,
    semanticsAssistantMessage,
    semanticsReplyComplete,
    _semanticsStatusChanged,
    newChatLabel,
    earlierConversation,
    _pastActionRow,
    refreshLabel,
    actionUnavailable,
  ]);

  static String _fill(String pattern, String label) {
    return pattern.replaceAll('{label}', label);
  }
}
