import 'package:flutter/material.dart';

import '../controller/quick_reply.dart';
import '../l10n/shikkit_localizations.dart';
import '../theme/agent_chat_theme.dart';

/// How the bar shows a quick reply whose action is unavailable.
enum UnavailableQuickReply {
  /// The chip is not shown. This is the default.
  hide,

  /// The chip is shown disabled.
  disable,
}

/// Horizontal row of quick-reply chips.
///
/// The row scrolls in the ambient direction, so the first chip sits on the
/// right when the direction is right-to-left. [enabled] is false while a run
/// is in progress. A reply whose [QuickReply.isAvailable] returns false is
/// disabled on its own. A reply whose action [isActionAvailable] reports as
/// unavailable is hidden or disabled per [unavailable].
class QuickReplyBar extends StatelessWidget {
  /// Creates a bar for [replies].
  const QuickReplyBar({
    super.key,
    required this.replies,
    required this.enabled,
    required this.onSelected,
    this.isActionAvailable,
    this.unavailable = UnavailableQuickReply.hide,
  });

  /// Chips to show, in order.
  final List<QuickReply> replies;

  /// When false, every chip is disabled.
  final bool enabled;

  /// Called when the user taps an enabled chip.
  final ValueChanged<QuickReply> onSelected;

  /// Reports whether an action may run now. Null treats every action as
  /// available.
  final bool Function(String actionName)? isActionAvailable;

  /// How chips of unavailable actions are shown.
  final UnavailableQuickReply unavailable;

  @override
  Widget build(BuildContext context) {
    final checkAvailability = isActionAvailable;
    var shown = replies;
    if (checkAvailability != null &&
        unavailable == UnavailableQuickReply.hide) {
      shown = [
        for (final reply in replies)
          if (checkAvailability(reply.actionName)) reply,
      ];
    }
    if (shown.isEmpty) return const SizedBox.shrink();
    final theme = AgentChatTheme.of(context);
    final strings = ShikKitLocalizations.of(context);
    final inset = (theme.padding ?? EdgeInsets.zero).resolve(
      Directionality.of(context),
    );
    final gap = theme.gap ?? 0;

    return Semantics(
      header: true,
      label: strings.quickRepliesHeading,
      explicitChildNodes: true,
      child: SizedBox(
        height: 48,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsetsDirectional.fromSTEB(
            inset.left,
            0,
            inset.right,
            0,
          ),
          itemCount: shown.length,
          separatorBuilder: (context, index) => SizedBox(width: gap),
          itemBuilder: (context, index) {
            final reply = shown[index];
            final actionAvailable =
                checkAvailability?.call(reply.actionName) ?? true;
            final available = reply.isAvailable?.call() ?? true;
            final canTap = enabled && actionAvailable && available;
            final shape = theme.chipShape;
            final scheme = Theme.of(context).colorScheme;
            final labelColor = canTap
                ? scheme.onSurface
                : scheme.onSurface.withValues(alpha: 0.38);
            return Align(
              alignment: AlignmentDirectional.centerStart,
              // 40 dp visible chip inside the 48 dp row: the remaining 4 dp
              // read as invisible inset, so the tap target holds 48.
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 40),
                child: ActionChip(
                  label: Text(
                    reply.labelOf(context),
                    style: TextStyle(color: labelColor),
                  ),
                  avatar: reply.icon == null
                      ? null
                      : Icon(reply.icon, color: labelColor),
                  backgroundColor: canTap
                      ? scheme.surface
                      : scheme.onSurface.withValues(alpha: 0.12),
                  shape: shape is OutlinedBorder ? shape : null,
                  padding: theme.chipPadding,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onPressed: canTap ? () => onSelected(reply) : null,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
