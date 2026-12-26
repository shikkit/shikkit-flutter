import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderProxyBox;

import '../controller/agent_chat_controller.dart';
import '../controller/chat_entry.dart';
import '../controller/chat_phase.dart';
import '../l10n/shikkit_localizations.dart';
import '../presentation/action_presentation.dart';
import '../presentation/result_card_registry.dart';
import '../theme/agent_chat_theme.dart';
import 'confirmation_card.dart';
import 'message_bubble.dart';
import 'status_banner.dart' show formatChatTimestamp;

/// Consecutive same-sender messages within this window form one time group.
///
/// Presentation only: a view-code constant, not a theme token; entry order
/// and `ChatEntry` data are untouched.
const Duration messageGroupWindow = Duration(seconds: 60);

/// Whether [a] and [b] sit on the same side of the earlier-conversation
/// boundary: both restored, or both of this visit.
bool _sameRestoreSide(Set<String> restoredIds, ChatEntry a, ChatEntry b) {
  return restoredIds.contains(a.id) == restoredIds.contains(b.id);
}

/// Whether the message entry at [index] continues its sender's time group.
///
/// The previous message entry — skipping interstitial action, confirmation,
/// and notice rows, which do not break a same-sender burst — must be from the
/// same sender and within [messageGroupWindow]. A message from the other
/// party always breaks the group, and so does the earlier-conversation
/// boundary: with [restoredIds], a restored message never groups with one of
/// the current visit, in either direction.
@visibleForTesting
bool continuesMessageGroup(
  List<ChatEntry> entries,
  int index, {
  Set<String> restoredIds = const {},
}) {
  final entry = entries[index];
  if (entry is! UserMessageEntry && entry is! AssistantMessageEntry) {
    return false;
  }
  for (var i = index - 1; i >= 0; i--) {
    final previous = entries[i];
    if (previous is UserMessageEntry || previous is AssistantMessageEntry) {
      if (!_sameRestoreSide(restoredIds, previous, entry)) return false;
      return previous.runtimeType == entry.runtimeType &&
          entry.createdAt.difference(previous.createdAt) <= messageGroupWindow;
    }
  }
  return false;
}

/// Space below the message entry at [index]: the tight gap when the next row
/// is the same group's next bubble, the between-group gap otherwise. A
/// step across the earlier-conversation boundary is always a between-group
/// gap.
@visibleForTesting
double gapBelowMessage(
  AgentChatTheme theme,
  List<ChatEntry> entries,
  int index, {
  Set<String> restoredIds = const {},
}) {
  final entry = entries[index];
  if (index + 1 >= entries.length) return theme.gap!;
  final next = entries[index + 1];
  if (!_sameRestoreSide(restoredIds, next, entry)) return theme.gap!;
  if (next.runtimeType != entry.runtimeType) return theme.gap!;
  if (next.createdAt.difference(entry.createdAt) > messageGroupWindow) {
    return theme.gap!;
  }
  return theme.tightGap!;
}

/// Whether a model call, action, or confirmation is in progress.
///
/// The same phases the quick-reply bar and the embedded view treat as a
/// run; a past row's Refresh control is disabled while one runs.
bool _runInProgress(ChatPhase phase) {
  return phase == ChatPhase.thinking ||
      phase == ChatPhase.responding ||
      phase == ChatPhase.runningAction ||
      phase == ChatPhase.awaitingConfirmation;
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
  void initState() {
    super.initState();
    _listen(widget.controller);
  }

  @override
  void didUpdateWidget(MessageList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.controller, widget.controller)) return;
    _unlisten(oldWidget.controller);
    _listen(widget.controller);
  }

  void _listen(AgentChatController controller) {
    if (controller.isDisposed) return;
    chatSendSignal(controller).addListener(_onSendSignal);
  }

  void _unlisten(AgentChatController controller) {
    if (controller.isDisposed) return;
    chatSendSignal(controller).removeListener(_onSendSignal);
  }

  void _onSendSignal() {
    if (!mounted) return;
    _jump();
  }

  @override
  void dispose() {
    _unlisten(widget.controller);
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
    final restoredIds = chatRestoredEntryIds(widget.controller);
    // Wide viewports breathe more: the transcript's horizontal inset grows
    // from 16 to 24 once the window reaches 600 dp.
    final horizontal = MediaQuery.sizeOf(context).width >= 600 ? 24.0 : 16.0;
    // Entry id to position in [entries], built when the list first asks for
    // one during this build.
    Map<String, int>? positionOfId;
    int? listIndexOf(Key key) {
      if (key is! ValueKey<String>) return null;
      final positions = positionOfId ??= {
        for (var i = 0; i < entries.length; i++) entries[i].id: i,
      };
      final listIndex = positions[key.value];
      return listIndex == null ? null : entries.length - 1 - listIndex;
    }

    return Stack(
      children: [
        NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: ListView.builder(
            controller: _scroll,
            reverse: true,
            padding: EdgeInsetsDirectional.symmetric(horizontal: horizontal),
            itemCount: entries.length,
            // Each new row takes index 0 of this reversed list and moves
            // every other row one index on. A row is found again by the id
            // in its key, so it is kept, with the state of a card in it,
            // rather than replaced by a new row built at that index.
            findChildIndexCallback: listIndexOf,
            itemBuilder: (context, index) {
              final listIndex = entries.length - 1 - index;
              final entry = entries[listIndex];
              final restored = restoredIds.contains(entry.id);
              // A run of consecutive action entries renders as one chain
              // item, anchored at the run's oldest member; the skipped
              // members would only duplicate it below. The chain keeps the
              // anchor entry's key so per-entry lookups still find it.
              // Restored actions never chain, and the earlier-conversation
              // boundary breaks any chain.
              if (entry is ActionEntry &&
                  !restored &&
                  listIndex > 0 &&
                  entries[listIndex - 1] is ActionEntry &&
                  _sameRestoreSide(
                    restoredIds,
                    entries[listIndex - 1],
                    entry,
                  )) {
                return const SizedBox.shrink();
              }
              // The divider sits above the oldest restored row, heading the
              // earlier conversation.
              final startsRestoredBlock =
                  restored &&
                  (listIndex == 0 ||
                      !_sameRestoreSide(
                        restoredIds,
                        entries[listIndex - 1],
                        entry,
                      ));
              Widget tile = _tile(context, entries, listIndex, entry);
              if (startsRestoredBlock) {
                tile = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [_earlierDivider(context), tile],
                );
              }
              return KeyedSubtree(key: ValueKey(entry.id), child: tile);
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
    final restoredIds = chatRestoredEntryIds(widget.controller);
    return switch (entry) {
      UserMessageEntry() || AssistantMessageEntry() => EnterMotion(
        // A new row fades in only when the list was following the newest
        // entry at the moment it mounted; rows revealed by scrolling render
        // at rest. Fade only — the reading-rhythm geometry (gaps, tail-rule
        // corners) must hold from the very first frame.
        enabled: _following,
        child: MessageBubble(
          entry: entry,
          continuesGroup: continuesMessageGroup(
            entries,
            listIndex,
            restoredIds: restoredIds,
          ),
          bottomGap: gapBelowMessage(
            AgentChatTheme.of(context),
            entries,
            listIndex,
            restoredIds: restoredIds,
          ),
          noReply: chatRestoredNoReplyIds(widget.controller).contains(entry.id),
        ),
      ),
      ActionEntry() =>
        restoredIds.contains(entry.id)
            ? _pastRow(context, entries, listIndex, entry, restoredIds)
            : _actionChain(context, entries, listIndex),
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

  /// One restored action: a past row, with its Refresh control only when
  /// the action is registered read-only, or the full result card when a
  /// codec decoded its stored result. Always a self-contained card, never
  /// part of a live chain.
  Widget _pastRow(
    BuildContext context,
    List<ChatEntry> entries,
    int listIndex,
    ActionEntry entry,
    Set<String> restoredIds,
  ) {
    final theme = AgentChatTheme.of(context);
    var ordinal = 0;
    for (var i = 0; i <= listIndex && i < entries.length; i++) {
      final candidate = entries[i];
      if (candidate is ActionEntry && restoredIds.contains(candidate.id)) {
        ordinal++;
      }
    }
    return Padding(
      padding: EdgeInsetsDirectional.only(bottom: theme.gap ?? 0),
      child: _KeptCard(
        child: resolveRestoredAction(
          context,
          entry: entry,
          actions: widget.actions,
          label: actionDisplayLabel(context, entry.actionName, widget.actions),
          time: formatChatTimestamp(
            context,
            entry.createdAt,
            now: chatRestoreNow(),
          ),
          onRefresh: chatOffersRefresh(widget.controller, entry)
              ? () => chatRefreshPastAction(widget.controller, entry)
              : null,
          refreshEnabled: !_runInProgress(widget.controller.phase),
          toneIndex: ordinal - 1,
        ),
      ),
    );
  }

  /// The "Earlier conversation" heading: the transcript meta-row shape —
  /// hairline rules around a quiet caption — with header semantics.
  Widget _earlierDivider(BuildContext context) {
    final theme = AgentChatTheme.of(context);
    final strings = ShikKitLocalizations.of(context);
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
      padding: EdgeInsetsDirectional.only(
        top: theme.tightGap ?? 0,
        bottom: theme.gap ?? 0,
      ),
      child: Semantics(
        header: true,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 28),
          child: Row(
            children: [
              rule(),
              Padding(
                padding: const EdgeInsetsDirectional.symmetric(horizontal: 8),
                child: Text(
                  strings.earlierConversation,
                  style: theme.captionStyle!.copyWith(color: muted),
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(width: 8),
              rule(),
            ],
          ),
        ),
      ),
    );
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
    final restoredIds = chatRestoredEntryIds(widget.controller);
    final run = <ActionEntry>[];
    for (var i = listIndex; i < entries.length; i++) {
      final entry = entries[i];
      if (entry is! ActionEntry) break;
      // The earlier-conversation boundary ends a chain; restored actions
      // render as past rows of their own.
      if (i > listIndex && restoredIds.contains(entry.id)) break;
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
                  child: _KeptCard(
                    child: resolveActionCard(
                      context,
                      entry: run[i],
                      actions: widget.actions,
                      toneIndex: i,
                    ),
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

/// Keeps the card that is its child for as long as the chat is shown.
///
/// An app's card may hold what the user typed in a field of its own. The list
/// builds only the rows near the screen and drops a row once it has scrolled
/// far away. A card wrapped here is set aside instead, with its state, and
/// put back when its row returns. The wrapper draws nothing: it passes the
/// card its constraints and takes the card's size.
class _KeptCard extends StatefulWidget {
  const _KeptCard({required this.child});

  /// The card, with the state to keep.
  final Widget child;

  @override
  State<_KeptCard> createState() => _KeptCardState();
}

class _KeptCardState extends State<_KeptCard>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    // Asks the list to keep this subtree. What it returns is not a widget.
    super.build(context);
    return _KeptCardPlace(child: _KeptCardSize(child: widget.child));
  }
}

// Flutter 3.32.0 to 3.32.5 clear the relayout boundary of a kept row when the
// list sets it aside. A card with a LayoutBuilder then fails on its next
// layout, with "Null check operator used on a null value", each time its data
// changes while it is away. Two pass-through objects stand between the row
// and the card. The inner one is its own relayout boundary, so the clearing
// stops there and everything below it keeps a boundary. The outer one gives
// the row the card's size without making the inner one depend on it. Both go
// away when the Flutter floor reaches 3.32.6.

/// Gives its parent the size its child kept from its last layout.
///
/// Private to [_KeptCard].
class _KeptCardPlace extends SingleChildRenderObjectWidget {
  const _KeptCardPlace({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _RenderKeptCardPlace();
  }
}

class _RenderKeptCardPlace extends RenderProxyBox {
  @override
  void performLayout() {
    final inner = child;
    if (inner == null) {
      size = constraints.smallest;
      return;
    }
    // Laid out without `parentUsesSize`, which keeps the inner object a
    // relayout boundary. Its size is therefore read from the copy it keeps,
    // not from the object itself.
    inner.layout(constraints);
    size = constraints.constrain((inner as _RenderKeptCardSize).laidOutSize);
  }
}

/// Keeps a copy of its size after each layout and stays a relayout boundary.
///
/// Private to [_KeptCard].
class _KeptCardSize extends SingleChildRenderObjectWidget {
  const _KeptCardSize({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _RenderKeptCardSize();
  }
}

class _RenderKeptCardSize extends RenderProxyBox {
  Size _laidOutSize = Size.zero;

  /// Copy of [size] from the last layout.
  Size get laidOutSize => _laidOutSize;

  @override
  void performLayout() {
    final card = child;
    if (card == null) {
      size = constraints.smallest;
      return;
    }
    card.layout(constraints, parentUsesSize: true);
    size = card.size;
    _laidOutSize = Size.copy(size);
  }

  @override
  void markNeedsLayout() {
    super.markNeedsLayout();
    // This object is a relayout boundary, so the call above stops here. The
    // row around the card still has to learn that the card's size may change.
    // Until this object is in a tree, it has no parent to tell.
    if (parent != null) markParentNeedsLayout();
  }
}
