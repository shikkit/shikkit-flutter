import 'package:flutter/widgets.dart';

/// The host's way to save and read one action's result between visits.
///
/// A finished result is stored only when the action's presentation carries
/// a codec: [toJson] reduces the raw handler result to a JSON value, which
/// is stored with the saved chat, and [fromJson] rebuilds it on restore so
/// [ActionPresentation.resultCard] can draw the full card. Values that
/// cannot be encoded, or cannot be read back, are left out and reported to
/// the controller's diagnostic callback; the past-action row is shown
/// instead. Codecs reach the controller only through [AgentChatView]'s
/// `actions`, so a controller used without a view stores no result.
class ResultCodec {
  /// Creates a codec.
  const ResultCodec({required this.toJson, required this.fromJson});

  /// Reduces a finished handler result to a JSON value, or null for none.
  ///
  /// A throw, or a value `jsonEncode` refuses, stores no result.
  final Object? Function(Object? result) toJson;

  /// Rebuilds a stored value for the result card, or null for none.
  ///
  /// A throw or a null answer shows the past-action row instead.
  final Object? Function(Object? json) fromJson;
}

/// How one registered action is labeled and, later, how its result is drawn.
class ActionPresentation {
  /// Creates a presentation. Unset fields fall back to the default card.
  const ActionPresentation({
    this.label,
    this.argumentLabels = const {},
    this.resultCard,
    this.resultCodec,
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

  /// How a finished result of this action is saved and read back.
  ///
  /// Null (the default) stores no result: the restored action appears as
  /// the compact past row. Works only through `AgentChatView`, which hands
  /// presentations to the controller.
  final ResultCodec? resultCodec;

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
  ///
  /// [toolCallId] is optional: the chat fills it in, and a host that builds
  /// this view itself in a test may leave it out.
  const ActionResultView({
    required this.actionName,
    required this.arguments,
    required this.result,
    required this.status,
    this.toolCallId,
  });

  /// Registered action name.
  final String actionName;

  /// Arguments that were sent.
  final Map<String, Object?> arguments;

  /// Handler return value.
  final Object? result;

  /// Whether the handler returned or threw.
  final ActionResultStatus status;

  /// Id of the tool call this result belongs to, as the assistant knows it.
  ///
  /// Null when the view was built without one. A card of an action restored
  /// from a saved chat has an id of the form `restored-N`, which belongs to
  /// no action of this visit. Pass it to `AgentConversation.reportOutcome` to
  /// tie the outcome the app reports to this action.
  final String? toolCallId;
}

/// Terminal status of an [ActionResultView].
enum ActionResultStatus {
  /// The handler returned.
  succeeded,

  /// The handler threw.
  failed,
}
