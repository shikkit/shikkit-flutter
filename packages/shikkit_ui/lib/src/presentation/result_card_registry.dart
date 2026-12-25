import 'package:shikkit_core/shikkit_core.dart';
import 'package:flutter/material.dart';

import '../controller/chat_entry.dart';
import '../l10n/shikkit_localizations.dart';
import '../theme/agent_chat_theme.dart';
import '../view/action_card.dart';
import '../view/past_action_row.dart';
import 'action_presentation.dart';

/// Display name for [actionName].
///
/// Uses [ActionPresentation.label] when one is registered. Otherwise the
/// humanized action name.
String actionDisplayLabel(
  BuildContext context,
  String actionName,
  Map<String, ActionPresentation> actions,
) {
  final label = actions[actionName]?.label;
  if (label == null) return humanizeActionName(actionName);
  return label(context);
}

/// Display name for an argument [key].
///
/// Uses [ActionPresentation.argumentLabels] when that key is registered.
/// Otherwise the key itself.
String argumentDisplayLabel(
  BuildContext context,
  String actionName,
  String key,
  Map<String, ActionPresentation> actions,
) {
  final label = actions[actionName]?.argumentLabels[key];
  if (label == null) return key;
  return label(context);
}

/// The what-will-happen line on the confirmation card.
///
/// Resolution order: [ActionPresentation.confirmationText], then
/// [ConfirmationRequest.confirmationText], then
/// [ConfirmationRequest.description]. A candidate counts as provided only
/// when it is non-null and not blank; the first provided candidate is shown
/// unmodified, not trimmed. A presentation callback that throws counts as not
/// provided. The description is the last candidate and is returned as-is,
/// even when blank.
String confirmationLine(
  BuildContext context,
  ConfirmationRequest request,
  Map<String, ActionPresentation> actions,
) {
  final presented = actions[request.actionName]?.confirmationText;
  if (presented != null) {
    try {
      final text = presented(context);
      if (text != null && text.trim().isNotEmpty) return text;
    } catch (_) {
      // A throw counts as not provided.
    }
  }
  final carried = request.confirmationText;
  if (carried != null && carried.trim().isNotEmpty) return carried;
  return request.description;
}

/// Widget for one [ActionEntry].
///
/// Looks up [actions] by action name. A registered [ActionPresentation.resultCard]
/// is called inside `try/catch` only after the entry has succeeded or failed.
/// Any throw, a missing card, or a running or declined entry falls back to
/// [ActionCard]. Confirmation entries are not resolved here. [toneIndex] is
/// the entry's position in its action chain, for tone rotation.
Widget resolveActionCard(
  BuildContext context, {
  required ActionEntry entry,
  required Map<String, ActionPresentation> actions,
  int toneIndex = 0,
}) {
  final fallback = ActionCard(
    entry: entry,
    label: actionDisplayLabel(context, entry.actionName, actions),
    toneIndex: toneIndex,
  );
  final builder = actions[entry.actionName]?.resultCard;
  final view = _resultView(entry);
  if (builder == null || view == null) return fallback;
  try {
    return _ResultCardBoundary(child: builder(context, view));
  } catch (_) {
    return fallback;
  }
}

ActionResultView? _resultView(ActionEntry entry) {
  final status = switch (entry.status) {
    ActionEntryStatus.succeeded => ActionResultStatus.succeeded,
    ActionEntryStatus.failed => ActionResultStatus.failed,
    ActionEntryStatus.running || ActionEntryStatus.declined => null,
  };
  if (status == null) return null;
  return ActionResultView(
    actionName: entry.actionName,
    arguments: entry.arguments,
    result: entry.result,
    status: status,
    toolCallId: entry.toolCallId,
  );
}

/// Widget for one restored action.
///
/// A decoded non-null result plus a registered [ActionPresentation.resultCard]
/// shows the full card under the `pastActionRow` caption, with no Refresh
/// control; anything else — no codec, a null or throwing decode, a missing
/// card, a declined status, or a card that throws — shows the compact
/// [PastActionRow]. [label] and [time] are the resolved display name and
/// formatted activity time; [onRefresh] runs the action again, and the
/// control is disabled only while a run is in progress ([refreshEnabled]
/// false). A null [onRefresh] — an action that is not registered read-only —
/// shows the row with no Refresh control at all (CR-0028).
Widget resolveRestoredAction(
  BuildContext context, {
  required ActionEntry entry,
  required Map<String, ActionPresentation> actions,
  required String label,
  required String time,
  required VoidCallback? onRefresh,
  required bool refreshEnabled,
  int toneIndex = 0,
}) {
  final row = PastActionRow(
    entry: entry,
    label: label,
    time: time,
    toneIndex: toneIndex,
    onRefresh: onRefresh,
    refreshEnabled: refreshEnabled,
  );
  final builder = actions[entry.actionName]?.resultCard;
  final view = _resultView(entry);
  if (builder == null || view == null || entry.result == null) return row;
  try {
    return _RestoredResultCard(
      entry: entry,
      label: label,
      time: time,
      toneIndex: toneIndex,
      child: builder(context, view),
    );
  } catch (_) {
    return row;
  }
}

/// A restored action's full result card: the past-row caption on top, the
/// host's card below, on one card surface.
class _RestoredResultCard extends StatelessWidget {
  const _RestoredResultCard({
    required this.entry,
    required this.label,
    required this.time,
    required this.toneIndex,
    required this.child,
  });

  /// The restored action, for its recorded status.
  final ActionEntry entry;

  /// Display name, resolved by the caller.
  final String label;

  /// Formatted activity time, resolved by the caller.
  final String time;

  /// Position of this action among the restored ones, for tone rotation.
  final int toneIndex;

  /// Host result card body.
  final Widget child;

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
    final statusLine = pastActionStatusLine(strings, label, entry.status);

    return DecoratedBox(
      decoration: ShapeDecoration(
        color: theme.cardColor,
        shape: theme.cardShape!,
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.only(top: 8, bottom: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              label: '$statusLine, $time',
              excludeSemantics: true,
              child: Padding(
                padding: const EdgeInsetsDirectional.symmetric(horizontal: 16),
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
                    Flexible(
                      child: Text(
                        strings.pastActionRow(label, time),
                        style: theme.labelStyle,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsetsDirectional.symmetric(
                horizontal: 16,
                vertical: 8,
              ),
              child: _ResultCardBoundary(child: child),
            ),
          ],
        ),
      ),
    );
  }
}

/// Keeps a custom result card's build failures inside this subtree.
///
/// A throwing descendant becomes an [ErrorWidget]. That box is given tight
/// constraints: the framework's error box otherwise grows to 100000 pixels and
/// pushes the rest of the transcript out of the list.
class _ResultCardBoundary extends StatelessWidget {
  const _ResultCardBoundary({required this.child});

  final Widget child;

  @override
  StatelessElement createElement() => _ResultCardElement(this);

  @override
  Widget build(BuildContext context) => child;
}

class _ResultCardElement extends StatelessElement {
  _ResultCardElement(super.widget);

  @override
  void performRebuild() {
    final previous = ErrorWidget.builder;
    ErrorWidget.builder = (details) {
      return SizedBox.square(
        dimension: 1,
        child: ErrorWidget(details.exception),
      );
    };
    try {
      super.performRebuild();
    } finally {
      ErrorWidget.builder = previous;
    }
  }
}
