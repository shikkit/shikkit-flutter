import 'package:flutter/material.dart';

import '../controller/chat_entry.dart';
import '../l10n/shikkit_localizations.dart';
import '../l10n/shikkit_strings.dart';
import '../theme/agent_chat_theme.dart';
import 'action_card.dart';

/// The recorded status of a restored action as tone pair, border and glyph.
///
/// Shared by the past row and the restored result card's caption, so the
/// two never disagree. Status is never conveyed by color alone: the glyph
/// and the spoken line pair with the tone.
({Color background, Color foreground, BorderSide side, IconData icon})
pastActionStatusColors(
  AgentChatTheme theme,
  ColorScheme scheme,
  ActionEntryStatus status,
  int toneIndex,
) {
  final tones = theme.actionToneColors!;
  // The same tone pairs as the live card: succeeded rotates, failed and
  // declined keep their legible states.
  return switch (status) {
    ActionEntryStatus.succeeded => (
      background: tones.surfaceFor(toneIndex),
      foreground: tones.onFor(toneIndex),
      side: BorderSide.none,
      icon: Icons.check_rounded,
    ),
    ActionEntryStatus.failed => (
      background: scheme.errorContainer,
      foreground: scheme.onErrorContainer,
      side: BorderSide(color: scheme.error.withValues(alpha: 0.45)),
      icon: Icons.error_outline_rounded,
    ),
    ActionEntryStatus.declined => (
      background: Colors.transparent,
      foreground: scheme.onSurfaceVariant,
      side: BorderSide(color: scheme.outline),
      icon: Icons.block_rounded,
    ),
    ActionEntryStatus.running => (
      background: tones.surfaceFor(toneIndex),
      foreground: tones.onFor(toneIndex),
      side: BorderSide.none,
      icon: Icons.hourglass_top,
    ),
  };
}

/// The spoken line for a restored action's recorded status.
String pastActionStatusLine(
  ShikKitStrings strings,
  String label,
  ActionEntryStatus status,
) {
  return switch (status) {
    ActionEntryStatus.succeeded => strings.actionDone(label),
    ActionEntryStatus.failed => strings.actionFailed(label),
    ActionEntryStatus.declined => strings.actionDeclined(label),
    ActionEntryStatus.running => strings.actionRunning(label),
  };
}

/// The glyph tile shared by the past row and the restored card's caption.
Widget pastActionStatusTile(
  AgentChatTheme theme,
  Color background,
  Color foreground,
  BorderSide side,
  IconData icon,
) {
  return DecoratedBox(
    decoration: ShapeDecoration(
      color: background,
      shape: actionTileShapeWithSide(theme, side),
    ),
    child: SizedBox(
      width: 32,
      height: 32,
      child: Center(
        child: ExcludeSemantics(child: Icon(icon, size: 18, color: foreground)),
      ),
    ),
  );
}

/// One action restored from an earlier visit.
///
/// Unlike [ActionCard], the row carries its own card surface — restored
/// actions never join a live action chain. It shows the
/// `pastActionRow(label, time)` line with the status glyph and tone of the
/// live card, says its recorded status in semantics, never by color alone,
/// and closes with a Refresh control that runs the action again — but only
/// when [onRefresh] is set: a row whose action is not registered read-only
/// carries no control at all, so a data change can never be repeated by
/// accident (CR-0028). The label is the current presentation label, else
/// the humanized action name; the stored label is never shown.
class PastActionRow extends StatelessWidget {
  /// Creates a row for a finished, restored [entry].
  ///
  /// A null [onRefresh] builds the row without its Refresh control.
  const PastActionRow({
    super.key,
    required this.entry,
    required this.label,
    required this.time,
    this.toneIndex = 0,
    required this.onRefresh,
    this.refreshEnabled = true,
  });

  /// The restored action. Only its terminal status, glyph state, is read.
  final ActionEntry entry;

  /// Display name, resolved by the caller.
  final String label;

  /// Formatted activity time, resolved by the caller.
  final String time;

  /// Position of this action among the restored ones, for tone rotation.
  final int toneIndex;

  /// Runs this row's action again with its stored arguments, or null for
  /// an action that must not be offered Refresh.
  final VoidCallback? onRefresh;

  /// False only while a run is in progress.
  final bool refreshEnabled;

  @override
  Widget build(BuildContext context) {
    final theme = AgentChatTheme.of(context);
    final strings = ShikKitLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final status = pastActionStatusColors(
      theme,
      scheme,
      entry.status,
      toneIndex,
    );
    final line = strings.pastActionRow(label, time);
    final statusLine = pastActionStatusLine(strings, label, entry.status);

    // The row's own status reading keeps its label; the Refresh control
    // stays a separate node so both are reachable. Without one the row
    // ends at its line — no disabled stand-in that would suggest Refresh.
    final refresh = onRefresh;
    return Semantics(
      label: '$statusLine, $time',
      explicitChildNodes: true,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: theme.cardColor,
          shape: theme.cardShape!,
        ),
        child: Padding(
          padding: const EdgeInsetsDirectional.symmetric(
            horizontal: 16,
            vertical: 8,
          ),
          child: Row(
            children: [
              Expanded(
                child: ExcludeSemantics(
                  child: Row(
                    children: [
                      pastActionStatusTile(
                        theme,
                        status.background,
                        status.foreground,
                        status.side,
                        status.icon,
                      ),
                      SizedBox(width: theme.gap),
                      Flexible(child: Text(line, style: theme.labelStyle)),
                    ],
                  ),
                ),
              ),
              if (refresh != null)
                _RefreshControl(
                  label: label,
                  refreshLabel: strings.refreshLabel,
                  onRefresh: refresh,
                  enabled: refreshEnabled,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The Refresh control closing a past action row.
///
/// A text button of the kit's strings, sized to at least 48 dp and naming
/// its action to screen readers through its tooltip.
class _RefreshControl extends StatelessWidget {
  const _RefreshControl({
    required this.label,
    required this.refreshLabel,
    required this.onRefresh,
    required this.enabled,
  });

  /// Action display name, for the screen-reader label.
  final String label;

  /// The kit's Refresh text.
  final String refreshLabel;

  /// Runs the action again.
  final VoidCallback onRefresh;

  /// False only while a run is in progress.
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      child: Semantics(
        label: '$label, $refreshLabel',
        button: true,
        enabled: enabled,
        onTap: enabled ? onRefresh : null,
        excludeSemantics: true,
        child: TextButton(
          onPressed: enabled ? onRefresh : null,
          style: TextButton.styleFrom(
            foregroundColor: scheme.primary,
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsetsDirectional.symmetric(horizontal: 12),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.refresh_rounded, size: 18),
              const SizedBox(width: 6),
              Text(refreshLabel),
            ],
          ),
        ),
      ),
    );
  }
}
