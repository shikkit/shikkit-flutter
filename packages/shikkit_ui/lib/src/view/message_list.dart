import 'package:flutter/material.dart';

import '../controller/agent_chat_controller.dart';
import '../controller/chat_entry.dart';
import '../l10n/shikkit_localizations.dart';
import '../presentation/action_presentation.dart';
import '../presentation/result_card_registry.dart';
import '../theme/agent_chat_theme.dart';
import 'confirmation_card.dart';
import 'message_bubble.dart';

/// Consecutive same-sender messages within this window form one time group.
///
/// Presentation only: a view-code constant, not a theme token; entry order
/// and `ChatEntry` data are untouched.
const Duration messageGroupWindow = Duration(seconds: 60);

/// Whether the message entry at [index] continues its sender's time group.
///
/// The previous message entry — skipping interstitial action, confirmation,
/// and notice rows, which do not break a same-sender burst — must be from the
/// same sender and within [messageGroupWindow]. A message from the other
/// party always breaks the group.
@visibleForTesting
bool continuesMessageGroup(List<ChatEntry> entries, int index) {
  final entry = entries[index];
  if (entry is! UserMessageEntry && entry is! AssistantMessageEntry) {
    return false;
  }
  for (var i = index - 1; i >= 0; i--) {
    final previous = entries[i];
    if (previous is UserMessageEntry || previous is AssistantMessageEntry) {
      return previous.runtimeType == entry.runtimeType &&
          entry.createdAt.difference(previous.createdAt) <= messageGroupWindow;
    }
  }
  return false;
}

/// Space below the message entry at [index]: the tight gap when the next row
/// is the same group's next bubble, the between-group gap otherwise.
@visibleForTesting
double gapBelowMessage(
  AgentChatTheme theme,
  List<ChatEntry> entries,
  int index,
) {
  final entry = entries[index];
  if (index + 1 >= entries.length) return theme.gap!;
  final next = entries[index + 1];
  if (next.runtimeType != entry.runtimeType) return theme.gap!;
  if (next.createdAt.difference(entry.createdAt) > messageGroupWindow) {
    return theme.gap!;
  }
  return theme.tightGap!;
}

/// Reverse transcript that follows the newest row until the user scrolls away.
class MessageList extends StatefulWidget {
  /// Creates a list bound to [controller].
  const MessageList({
    super.key,
    required this.controller,
    this.actions = const {},
  });

  /// Entries to render.
  final AgentChatController controller;

  /// Per-action labels and result cards.
  final Map<String, ActionPresentation> actions;

  @override
  State<MessageList> createState() => _MessageListState();
}

class _MessageListState extends State<MessageList> {
  final ScrollController _scroll = ScrollController();
  var _following = true;
  var _userDragging = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool get _atBottom {
    if (!_scroll.hasClients) return true;
    return _scroll.offset <= _scroll.position.minScrollExtent + 1;
  }

  void _jump() {
    setState(() => _following = true);
    if (!_scroll.hasClients) return;
    _scroll.jumpTo(_scroll.position.minScrollExtent);
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      _userDragging = true;
    }
    if (notification is ScrollUpdateNotification &&
        _userDragging &&
        _following &&
        !_atBottom) {
      setState(() => _following = false);
    }
    if (notification is ScrollEndNotification) {
      _userDragging = false;
      if (_atBottom && !_following) {
        setState(() => _following = true);
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = AgentChatTheme.of(context);
    final strings = ShikKitLocalizations.of(context);
    final entries = widget.controller.entries;
    // Wide viewports breathe more: the transcript's horizontal inset grows
    // from 16 to 24 once the window reaches 600 dp.
    final horizontal = MediaQuery.sizeOf(context).width >= 600 ? 24.0 : 16.0;
    return Stack(
      children: [
        NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: ListView.builder(
            controller: _scroll,
            reverse: true,
            padding: EdgeInsetsDirectional.symmetric(horizontal: horizontal),
            itemCount: entries.length,
            itemBuilder: (context, index) {
              final listIndex = entries.length - 1 - index;
              final entry = entries[listIndex];
              // A run of consecutive action entries renders as one chain
              // item, anchored at the run's oldest member; the skipped
              // members would only duplicate it below. The chain keeps the
              // anchor entry's key so per-entry lookups still find it.
              if (entry is ActionEntry &&
                  listIndex > 0 &&
                  entries[listIndex - 1] is ActionEntry) {
                return const SizedBox.shrink();
              }
              return KeyedSubtree(
                key: ValueKey(entry.id),
                child: _tile(context, entries, listIndex, entry),
              );
            },
          ),
        ),
        if (!_following)
          // The only re-follow affordance: an elevated pill floating over
          // the transcript's foot. Copy-only — no unread badge in v1. It
          // pops in with a fade and a scale from the bottom center (which
          // keeps its bottom edge pinned) and leaves instantly.
          Align(
            alignment: AlignmentDirectional.bottomCenter,
            child: Padding(
              padding: const EdgeInsetsDirectional.only(bottom: 8),
              child: EnterMotion(
                scale: 0.92,
                child: Material(
                  color: theme.jumpSurface,
                  elevation: theme.jumpElevation ?? 2,
                  shadowColor: theme.shadowColor,
                  shape: const StadiumBorder(),
                  child: TextButton(
                    onPressed: _jump,
                    style: TextButton.styleFrom(
                      foregroundColor: theme.jumpOn,
                      shape: const StadiumBorder(),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.arrow_downward, size: 18),
                        SizedBox(width: theme.tightGap! + 4),
                        Text(strings.jumpToLatestLabel),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _tile(
    BuildContext context,
    List<ChatEntry> entries,
    int listIndex,
    ChatEntry entry,
  ) {
    final strings = ShikKitLocalizations.of(context);
    return switch (entry) {
      UserMessageEntry() || AssistantMessageEntry() => EnterMotion(
        // A new row fades in only when the list was following the newest
        // entry at the moment it mounted; rows revealed by scrolling render
        // at rest. Fade only — the reading-rhythm geometry (gaps, tail-rule
        // corners) must hold from the very first frame.
        enabled: _following,
        child: MessageBubble(
          entry: entry,
          continuesGroup: continuesMessageGroup(entries, listIndex),
          bottomGap: gapBelowMessage(
            AgentChatTheme.of(context),
            entries,
            listIndex,
          ),
        ),
      ),
      ActionEntry() => _actionChain(context, entries, listIndex),
      ConfirmationEntry() => ConfirmationCard(
        entry: entry,
        actions: widget.actions,
        onAccept: () =>
            widget.controller.resolveConfirmation(entry.id, approve: true),
        onReject: () =>
            widget.controller.resolveConfirmation(entry.id, approve: false),
      ),
      NoticeEntry(:final kind) => switch (kind) {
        NoticeKind.maxSteps => _notice(
          strings.stepLimitReached,
          Icons.info_outline_rounded,
        ),
        NoticeKind.stopped => _notice(
          strings.stopped,
          Icons.stop_circle_outlined,
        ),
        NoticeKind.error ||
        NoticeKind.budgetExceeded ||
        NoticeKind.signedOut => const SizedBox.shrink(),
      },
    };
  }

  /// The run of consecutive action entries starting at [listIndex], rendered
  /// as one visually grouped chain container. Presentation only: entry order
  /// and data are untouched, and each row still resolves through the registry,
  /// so host custom cards render unmodified inside the container.
  Widget _actionChain(
    BuildContext context,
    List<ChatEntry> entries,
    int listIndex,
  ) {
    final theme = AgentChatTheme.of(context);
    final run = <ActionEntry>[];
    for (var i = listIndex; i < entries.length; i++) {
      final entry = entries[i];
      if (entry is! ActionEntry) break;
      run.add(entry);
    }
    return Padding(
      padding: EdgeInsetsDirectional.only(bottom: theme.gap ?? 0),
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: theme.cardColor,
          shape: theme.cardShape!,
        ),
        child: Padding(
          padding: const EdgeInsetsDirectional.only(bottom: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < run.length; i++) ...[
                if (i > 0)
                  Padding(
                    padding: const EdgeInsetsDirectional.symmetric(
                      horizontal: 16,
                    ),
                    child: ColoredBox(
                      color: theme.hairlineColor!,
                      child: const SizedBox(height: 1),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsetsDirectional.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: resolveActionCard(
                    context,
                    entry: run[i],
                    actions: widget.actions,
                    toneIndex: i,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// A quiet transcript-level meta row: hairline rules, a glyph, and a
  /// caption — 28 dp minimum, non-interactive, and visibly distinct from
  /// body text.
  Widget _notice(String text, IconData icon) {
    final theme = AgentChatTheme.of(context);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    Widget rule() {
      return Expanded(
        child: ColoredBox(
          color: theme.hairlineColor!,
          child: const SizedBox(height: 1),
        ),
      );
    }

    return Padding(
      padding: EdgeInsetsDirectional.only(bottom: theme.gap ?? 0),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 28),
        child: Row(
          children: [
            rule(),
            Padding(
              padding: const EdgeInsetsDirectional.symmetric(horizontal: 8),
              child: ExcludeSemantics(
                child: Icon(icon, size: 16, color: muted),
              ),
            ),
            Flexible(
              child: Text(
                text,
                style: theme.captionStyle!.copyWith(color: muted),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(width: 8),
            rule(),
          ],
        ),
      ),
    );
  }
}
