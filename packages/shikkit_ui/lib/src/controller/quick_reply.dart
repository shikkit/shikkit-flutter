import 'package:flutter/widgets.dart';

/// A preset action the user can run from the chat.
///
/// [label] is a [String] or a `String Function(BuildContext)`.
class QuickReply {
  /// Creates a quick reply.
  const QuickReply({
    required this.id,
    required this.label,
    required this.actionName,
    this.arguments = const {},
    this.icon,
    this.isAvailable,
  });

  /// Stable identity of this reply.
  final String id;

  /// Visible label: a [String], or a `String Function(BuildContext)`.
  final Object label;

  /// Registered action this reply runs.
  final String actionName;

  /// Arguments sent with the action.
  final Map<String, Object?> arguments;

  /// Optional icon shown on the chip.
  final IconData? icon;

  /// When this returns false, the chip is disabled. Null means available.
  final bool Function()? isAvailable;

  /// Resolves [label] for [context].
  String labelOf(BuildContext context) {
    final value = label;
    if (value is String) return value;
    if (value is String Function(BuildContext)) return value(context);
    throw ArgumentError(
      'QuickReply.label must be a String or String Function(BuildContext).',
    );
  }
}
