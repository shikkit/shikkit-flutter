import 'result_view.dart';
import 'risk.dart';

/// Marks a top-level function as an assistant action.
class AgentAction {
  /// Creates an action annotation.
  ///
  /// [description] is shown to the model. [name] defaults to the function name
  /// when the generator emits the tool. [resultMapper] is an optional top-level
  /// function `Object? Function(Object? result)` that shrinks the value sent
  /// back to the model. [resultView] selects which parts of that value are sent.
  /// [confirmationText] is the user-facing sentence shown on the
  /// confirmation card instead of [description].
  const AgentAction({
    required this.description,
    this.risk = Risk.read,
    this.requiresConfirmation = false,
    this.name,
    this.resultMapper,
    this.resultView,
    this.confirmationText,
  });

  /// What the action does, in plain language.
  final String description;

  /// How much the action can change host state.
  final Risk risk;

  /// When true, the action runs only after the host confirms it.
  final bool requiresConfirmation;

  /// Tool name. When null, generation uses the function name.
  final String? name;

  /// Optional tear-off that maps a handler result before it is sent to the model.
  final Function? resultMapper;

  /// Optional view applied to the mapped result before it is sent to the model.
  final ResultView? resultView;

  /// Plain sentence shown to the user on the confirmation card. Never sent to
  /// the model. Must accurately describe what the action does.
  final String? confirmationText;
}
