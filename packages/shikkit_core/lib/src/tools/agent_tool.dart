import 'dart:async';

import 'package:shikkit_annotations/shikkit_annotations.dart';

import 'param_schema.dart';

final RegExp _toolName = RegExp(r'^[a-zA-Z0-9_]{1,64}$');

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

  /// True when the host must confirm this call before it runs.
  ///
  /// Critical actions always need confirmation.
  bool get needsConfirmation => requiresConfirmation || risk == Risk.critical;

  /// Returns a copy with [resultMapper], [resultView], or [availableWhen] replaced.
  ///
  /// Omitted arguments keep the current value. Name, description, parameters,
  /// handler, risk, and [requiresConfirmation] stay as they are, so
  /// [needsConfirmation] does not change.
  AgentTool copyWith({
    Object? Function(Object? result)? resultMapper,
    ResultView? resultView,
    FutureOr<bool> Function()? availableWhen,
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
