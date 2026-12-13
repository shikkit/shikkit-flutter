import 'package:flutter/widgets.dart';

/// How one registered action is labeled and, later, how its result is drawn.
class ActionPresentation {
  /// Creates a presentation. Unset fields fall back to the default card.
  const ActionPresentation({
    this.label,
    this.argumentLabels = const {},
    this.resultCard,
    this.confirmationDetail,
    this.confirmationText,
  });

  /// Display name for the action. Falls back to the humanized action name.
  final String Function(BuildContext context)? label;

  /// Display names for argument keys.
  final Map<String, String Function(BuildContext context)> argumentLabels;

  /// Custom result body for a succeeded or failed action.
  final Widget Function(BuildContext context, ActionResultView result)?
  resultCard;

  /// Optional replacement for the confirmation card's arguments block.
  ///
  /// A non-null widget replaces that block only. The card title, the
  /// what-will-happen line, and the accept and reject controls stay.
  /// Returning null, or throwing, keeps the standard arguments block.
  /// The builder runs once per confirmation entry, and the widget it returns
  /// is kept after the card is resolved. [ConfirmationDetailContext] has no
  /// decision handle, so this widget cannot accept or reject the call.
  final Widget? Function(
    BuildContext context,
    ConfirmationDetailContext detail,
  )?
  confirmationDetail;

  /// User-facing text for the current language, or null when there is none.
  ///
  /// Null, empty, and whitespace-only results fall through to
  /// [ConfirmationRequest.confirmationText] (the tool's
  /// `confirmationText`), then to the description. A throw is treated like
  /// null.
  final String? Function(BuildContext context)? confirmationText;
}

/// Host data for [ActionPresentation.confirmationDetail].
///
/// [arguments] are the validated arguments of the pending call. This object
/// does not carry the decision handle, so a detail widget cannot accept or
/// reject the call.
class ConfirmationDetailContext {
  /// Creates context for one pending confirmation.
  const ConfirmationDetailContext({
    required this.actionName,
    required this.arguments,
  });

  /// Registered action name.
  final String actionName;

  /// Validated arguments of the pending call.
  final Map<String, Object?> arguments;
}

/// Outcome passed to [ActionPresentation.resultCard].
class ActionResultView {
  /// Creates a view of one finished action.
  const ActionResultView({
    required this.actionName,
    required this.arguments,
    required this.result,
    required this.status,
  });

  /// Registered action name.
  final String actionName;

  /// Arguments that were sent.
  final Map<String, Object?> arguments;

  /// Handler return value.
  final Object? result;

  /// Whether the handler returned or threw.
  final ActionResultStatus status;
}

/// Terminal status of an [ActionResultView].
enum ActionResultStatus {
  /// The handler returned.
  succeeded,

  /// The handler threw.
  failed,
}
