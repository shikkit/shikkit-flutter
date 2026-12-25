import 'dart:async';

import 'package:shikkit_annotations/shikkit_annotations.dart';

import '../events/agent_event.dart' show ActionOutcome;
import 'param_schema.dart';

final RegExp _toolName = RegExp(r'^[a-zA-Z0-9_]{1,64}$');

/// How an action that returned ended, as its outcome function reports it.
enum ReturnedOutcome {
  /// The action did what it was asked to.
  succeeded,

  /// The action ran and did not do it.
  failed,

  /// The result does not say.
  unknown,
}

/// One action the model may call.
class AgentTool {
  /// Creates a tool.
  ///
  /// [name] must match `[a-zA-Z0-9_]{1,64}`.
  AgentTool({
    required String name,
    required this.description,
    required List<ParamSpec> params,
    required this.handler,
    this.risk = Risk.read,
    this.requiresConfirmation = false,
    this.resultMapper,
    this.resultView,
    this.availableWhen,
    this.confirmationText,
    this.outcomeOf,
    this.reportDetails,
  }) : name = _checkName(name),
       params = List<ParamSpec>.unmodifiable(params);

  static String _checkName(String name) {
    if (!_toolName.hasMatch(name)) {
      throw ArgumentError.value(name, 'name', 'must match [a-zA-Z0-9_]{1,64}');
    }
    return name;
  }

  /// Tool name sent to the model.
  final String name;

  /// Plain-language description sent to the model.
  final String description;

  /// Parameters. This list is the schema and the validator source.
  final List<ParamSpec> params;

  /// Runs the action after validation and any confirmation.
  final FutureOr<Object?> Function(Map<String, Object?> args, ActionContext ctx)
  handler;

  /// How much the action can change host state.
  final Risk risk;

  /// When true, the host must confirm before [handler] runs.
  final bool requiresConfirmation;

  /// Shrinks a handler result before it is sent back to the model.
  final Object? Function(Object? result)? resultMapper;

  /// Which parts of a mapped result are sent back to the model.
  final ResultView? resultView;

  /// When this returns false, the tool is not offered. Null means always offered.
  final FutureOr<bool> Function()? availableWhen;

  /// User-facing default shown on the confirmation card.
  ///
  /// Never sent to the model. Must accurately describe what the action does.
  /// Null, empty, and whitespace-only values are treated as not provided when
  /// the card resolves its text.
  final String? confirmationText;

  /// Says how the action ended from the value its handler returned.
  ///
  /// It runs once per returned result, with the raw value before any result
  /// mapping, for actions the model asked for and actions started from the
  /// interface. It is not run when the handler threw, when the user
  /// declined, or when the action did not run. Without it a returned result
  /// counts as [ReturnedOutcome.succeeded]; when it throws, the outcome is
  /// unknown and the chat goes on.
  ///
  /// It changes only what the model is told later about this result: an old
  /// result that is replaced by a short note keeps the outcome, and a
  /// summary of earlier conversation lists it. The result the model first
  /// receives, [ActionOutcome.status], the events and the result cards are
  /// not changed. Give it to an action that reports a refusal by returning,
  /// or the model is told the action succeeded.
  final ReturnedOutcome Function(Object? result)? outcomeOf;

  /// Picks small values of [ActionOutcome.result] for this action's activity
  /// report.
  ///
  /// It runs once, after the action ended as succeeded, failed or declined,
  /// and only while activity reports are on and can be sent. It gets the
  /// outcome with the raw result. What it returns must be flat: at most 20
  /// entries, keys in the form of an action name, and values that are a
  /// bool, a finite number or a string of at most 200 characters. An entry
  /// that breaks a rule is left out whole; a throw sends the report without
  /// values. Both are reported to the cost diagnostics as a
  /// `ShapingFailed`.
  ///
  /// Never put names, phone numbers or free text in these values: the report
  /// leaves the device. The values are never given to the model, never
  /// shown to the user and never saved.
  final Map<String, Object?>? Function(ActionOutcome outcome)? reportDetails;

  /// True when the host must confirm this call before it runs.
  ///
  /// Critical actions always need confirmation.
  bool get needsConfirmation => requiresConfirmation || risk == Risk.critical;

  /// Returns a copy with [resultMapper], [resultView], [availableWhen],
  /// [outcomeOf] or [reportDetails] replaced.
  ///
  /// Omitted arguments keep the current value. Name, description, parameters,
  /// handler, risk, and [requiresConfirmation] stay as they are, so
  /// [needsConfirmation] does not change.
  AgentTool copyWith({
    Object? Function(Object? result)? resultMapper,
    ResultView? resultView,
    FutureOr<bool> Function()? availableWhen,
    ReturnedOutcome Function(Object? result)? outcomeOf,
    Map<String, Object?>? Function(ActionOutcome outcome)? reportDetails,
  }) {
    return AgentTool(
      name: name,
      description: description,
      params: params,
      handler: handler,
      risk: risk,
      requiresConfirmation: requiresConfirmation,
      resultMapper: resultMapper ?? this.resultMapper,
      resultView: resultView ?? this.resultView,
      availableWhen: availableWhen ?? this.availableWhen,
      confirmationText: confirmationText,
      outcomeOf: outcomeOf ?? this.outcomeOf,
      reportDetails: reportDetails ?? this.reportDetails,
    );
  }

  /// OpenAI-style function tool definition.
  Map<String, Object?> toToolDefinition() {
    return {
      'type': 'function',
      'function': {
        'name': name,
        'description': description,
        'parameters': ParamSpec.parametersSchema(params),
      },
    };
  }
}
