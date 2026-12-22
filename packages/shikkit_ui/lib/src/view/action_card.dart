import 'package:flutter/material.dart';

import '../controller/chat_entry.dart';
import '../l10n/shikkit_localizations.dart';
import '../theme/agent_chat_theme.dart';
import 'message_bubble.dart' show EnterMotion, motionEnabled;

/// Turns `lookup_status` into `Lookup status`.
String humanizeActionName(String actionName) {
  final words = actionName.split('_').where((part) => part.isNotEmpty).toList();
  if (words.isEmpty) return actionName;
  final first = words.first;
  words[0] = first[0].toUpperCase() + first.substring(1);
  return words.join(' ');
}

/// The theme's status tile shape, carrying [side] when the state draws a
/// border. A non-rectangular host shape is used as given. Shared by the
/// live action card and the past action row.
ShapeBorder actionTileShapeWithSide(AgentChatTheme theme, BorderSide side) {
  final shape = theme.actionTileShape!;
  if (side == BorderSide.none || shape is! RoundedRectangleBorder) {
    return shape;
  }
  return RoundedRectangleBorder(borderRadius: shape.borderRadius, side: side);
}

/// Default action row: a tone tile with the status glyph and a localized
/// status line.
///
/// The row itself is flat — the message list groups consecutive action rows
/// into one chain container, which supplies the card surface and spacing.
/// [toneIndex] rotates the tile through the theme's three action tone pairs so
/// consecutive actions do not read as identical gray rows.
class ActionCard extends StatefulWidget {
  /// Creates a card for [entry].
  const ActionCard({
    super.key,
    required this.entry,
    this.label,
    this.toneIndex = 0,
  });

  /// Action to display. Raw [ActionEntry.result] is never shown.
  final ActionEntry entry;

  /// Display name. Falls back to [humanizeActionName] when null.
  final String? label;

  /// Position of this action in its chain, for tone rotation.
  final int toneIndex;

  @override
  State<ActionCard> createState() => _ActionCardState();
}

class _ActionCardState extends State<ActionCard> {
  @override
  void initState() {
    super.initState();
    widget.entry.addListener(_onEntry);
  }

  @override
  void didUpdateWidget(ActionCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.entry, widget.entry)) return;
    oldWidget.entry.removeListener(_onEntry);
    widget.entry.addListener(_onEntry);
  }

  @override
  void dispose() {
    widget.entry.removeListener(_onEntry);
    super.dispose();
  }

  void _onEntry() {
    if (!mounted) return;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = AgentChatTheme.of(context);
    final strings = ShikKitLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final label = widget.label ?? humanizeActionName(widget.entry.actionName);
    final tones = theme.actionToneColors!;
    // Running and succeeded rotate through the tone pairs; failed and declined
    // keep their own tonal states so the outcome is legible at a glance. Every
    // state pairs its glyph with the label line — never color alone.
    final (line, background, foreground, side) = switch (widget.entry.status) {
      ActionEntryStatus.running => (
        strings.actionRunning(label),
        tones.surfaceFor(widget.toneIndex),
        tones.onFor(widget.toneIndex),
        BorderSide.none,
      ),
      ActionEntryStatus.succeeded => (
        strings.actionDone(label),
        tones.surfaceFor(widget.toneIndex),
        tones.onFor(widget.toneIndex),
        BorderSide.none,
      ),
      ActionEntryStatus.failed => (
        strings.actionFailed(label),
        scheme.errorContainer,
        scheme.onErrorContainer,
        BorderSide(color: scheme.error.withValues(alpha: 0.45)),
      ),
      ActionEntryStatus.declined => (
        strings.actionDeclined(label),
        Colors.transparent,
        scheme.onSurfaceVariant,
        BorderSide(color: scheme.outline),
      ),
    };

    return Row(
      children: [
        DecoratedBox(
          decoration: ShapeDecoration(
            color: background,
            shape: actionTileShapeWithSide(theme, side),
          ),
          child: SizedBox(
            width: 32,
            height: 32,
            child: Center(child: _statusGlyph(context, theme, foreground)),
          ),
        ),
        SizedBox(width: theme.gap),
        Flexible(child: Text(line, style: theme.labelStyle)),
      ],
    );
  }

  /// The status glyph in the tone tile: a spinner while running, a distinct
  /// glyph for each terminal state. The terminal glyph fades in over the
  /// motion `fast` duration; under reduced motion it appears instantly.
  Widget _statusGlyph(BuildContext context, AgentChatTheme theme, Color color) {
    if (widget.entry.status != ActionEntryStatus.running) {
      final icon = switch (widget.entry.status) {
        ActionEntryStatus.succeeded => Icons.check_rounded,
        ActionEntryStatus.failed => Icons.error_outline_rounded,
        ActionEntryStatus.declined => Icons.block_rounded,
        ActionEntryStatus.running => Icons.hourglass_top,
      };
      return ExcludeSemantics(
        child: EnterMotion(
          duration: theme.motion!.fast,
          curve: theme.motion!.standardCurve,
          child: Icon(icon, size: 18, color: color),
        ),
      );
    }
    // Reduced motion: a static three-quarter ring instead of the spin.
    final spinning = motionEnabled(context, theme);
    return SizedBox(
      width: 16,
      height: 16,
      child: CircularProgressIndicator(
        strokeWidth: 2,
        color: color,
        value: spinning ? null : 0.75,
      ),
    );
  }
}
