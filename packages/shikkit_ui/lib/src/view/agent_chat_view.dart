import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../controller/agent_chat_controller.dart';
import '../controller/chat_entry.dart';
import '../controller/chat_phase.dart';
import '../controller/quick_reply.dart';
import '../l10n/shikkit_localizations.dart';
import '../l10n/shikkit_strings.dart';
import '../presentation/action_presentation.dart';
import '../text/reply_blocks.dart';
import '../theme/agent_chat_theme.dart';
import 'action_card.dart' show humanizeActionName;
import 'composer.dart';
import 'message_bubble.dart' show EnterMotion;
import 'message_list.dart';
import 'quick_reply_bar.dart';
import 'status_banner.dart';
import 'usage_indicator.dart';
import 'usage_tracker.dart';

/// Embedded chat. Does not own or dispose [controller].
class AgentChatView extends StatefulWidget {
  /// Creates an embedded chat.
  const AgentChatView({
    super.key,
    required this.controller,
    this.actions = const {},
    this.quickReplies = const [],
    this.theme,
    this.strings,
    this.title,
    this.emptyState,
    this.showStopButton = true,
    this.unavailableQuickReplies = UnavailableQuickReply.hide,
    this.usageIndicator = UsageIndicator.hidden,
  });

  /// Transcript and run controller. The host disposes it.
  final AgentChatController controller;

  /// Per-action labels and result cards.
  final Map<String, ActionPresentation> actions;

  /// Preset actions shown above the composer.
  final List<QuickReply> quickReplies;

  /// How chips of unavailable actions are shown.
  ///
  /// Such chips are hidden by default; [UnavailableQuickReply.disable] shows
  /// them disabled instead. Availability is read when the bar appears and
  /// again after each run.
  final UnavailableQuickReply unavailableQuickReplies;

  /// Overrides the ambient [AgentChatTheme].
  final AgentChatTheme? theme;

  /// Overrides string lookup for this subtree.
  final ShikKitStrings? strings;

  /// Unused here. [AgentChatScreen] shows it in the app bar.
  final String? title;

  /// Shown while [AgentChatController.entries] is empty.
  final Widget? emptyState;

  /// When false, the composer never replaces send with stop.
  final bool showStopButton;

  /// Whether and when the composer shows how much of the usage limit is left.
  ///
  /// The default, [UsageIndicator.hidden], shows no ring and sends no request
  /// for the usage.
  final UsageIndicator usageIndicator;

  @override
  State<AgentChatView> createState() => _AgentChatViewState();
}

class _AgentChatViewState extends State<AgentChatView> {
  final Set<String> _announcedReplies = {};
  final List<AssistantMessageEntry> _watchedReplies = [];
  Set<String> _registeredBarActions = {};
  UsageTracker? _usageTracker;

  @override
  void initState() {
    super.initState();
    widget.controller.attach();
    widget.controller.addListener(_onController);
    _syncBarActions();
    _syncUsageTracker();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Labels resolve against the ambient localizations, so re-register on
    // every dependency change. Registrations merge and stay after this
    // view leaves.
    _registerPresentations();
  }

  @override
  void didUpdateWidget(AgentChatView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final controllerChanged = !identical(
      oldWidget.controller,
      widget.controller,
    );
    if (controllerChanged) {
      if (!oldWidget.controller.isDisposed) {
        oldWidget.controller.removeListener(_onController);
        oldWidget.controller.detach();
        unregisterChatBarActions(oldWidget.controller, this);
      }
      _stopWatchingReplies();
      widget.controller.attach();
      widget.controller.addListener(_onController);
      _watchReplies();
      _registeredBarActions = {};
    }
    _syncBarActions();
    _registerPresentations();
    if (controllerChanged ||
        oldWidget.usageIndicator != widget.usageIndicator) {
      _syncUsageTracker(controllerChanged: controllerChanged);
    }
  }

  void _syncUsageTracker({bool controllerChanged = false}) {
    if (widget.usageIndicator == UsageIndicator.hidden) {
      _usageTracker?.dispose();
      _usageTracker = null;
      return;
    }
    if (!controllerChanged && _usageTracker != null) return;
    _usageTracker?.dispose();
    final tracker = UsageTracker(
      controller: widget.controller,
      conversation: chatConversationOf(widget.controller),
    );
    _usageTracker = tracker;
    tracker.start();
  }

  /// Hands the actions map and its resolved labels to the controller, for
  /// the labels stored in saved rows. Hidden from the package export.
  void _registerPresentations() {
    final labels = <String, String>{};
    for (final entry in widget.actions.entries) {
      String label;
      try {
        label = entry.value.label?.call(context) ?? '';
      } catch (_) {
        label = '';
      }
      labels[entry.key] = label.isEmpty ? humanizeActionName(entry.key) : label;
    }
    registerChatPresentations(widget.controller, widget.actions, labels);
  }

  @override
  void dispose() {
    _usageTracker?.dispose();
    _usageTracker = null;
    _stopWatchingReplies();
    if (!widget.controller.isDisposed) {
      widget.controller.removeListener(_onController);
      unregisterChatBarActions(widget.controller, this);
    }
    widget.controller.detach();
    super.dispose();
  }

  /// Registers the bar's action names whenever that set changes.
  ///
  /// The state compares against its own copy of the last registered set: the
  /// host may mutate the list it passed in place, so the old widget's list
  /// cannot be trusted to hold the previous names.
  void _syncBarActions() {
    final names = {for (final reply in widget.quickReplies) reply.actionName};
    final registered = _registeredBarActions;
    if (names.length == registered.length && names.containsAll(registered)) {
      return;
    }
    _registeredBarActions = names;
    registerChatBarActions(widget.controller, this, names);
  }

  void _onController() {
    if (!mounted || widget.controller.isDisposed) return;
    _watchReplies();
    setState(() {});
  }

  void _watchReplies() {
    final restored = chatRestoredEntryIds(widget.controller);
    for (final entry in widget.controller.entries) {
      if (entry is! AssistantMessageEntry || _watchedReplies.contains(entry)) {
        continue;
      }
      // Restored replies are not news: they are never announced.
      if (restored.contains(entry.id)) continue;
      _watchedReplies.add(entry);
      entry.addListener(_onReply);
    }
    _announceCompletedReplies();
  }

  void _onReply() {
    if (!mounted || widget.controller.isDisposed) return;
    _announceCompletedReplies();
  }

  /// Speaks each finished reply once. The view is mounted for the whole turn,
  /// including when the reply completes before its bubble is built, so a burst
  /// of text deltas does not announce and a later scroll does not repeat it.
  void _announceCompletedReplies() {
    final strings = ShikKitLocalizations.of(context);
    final direction = Directionality.of(context);
    for (final entry in _watchedReplies) {
      if (entry.status != AssistantMessageStatus.complete) continue;
      if (!_announcedReplies.add(entry.id)) continue;
      // Flutter 3.32 floor: sendAnnouncement does not exist yet. announce is
      // that API's wrapper target and defaults to Assertiveness.polite, which
      // this call site relied on. Remove this ignore when the floor reaches
      // Flutter 3.38.
      // ignore: deprecated_member_use
      SemanticsService.announce(
        '${strings.semanticsReplyComplete} ${_spokenReply(entry.text)}',
        direction,
        assertiveness: Assertiveness.polite,
      );
    }
  }

  String _spokenReply(String text) {
    final blocks = readReply(text, arriving: false);
    return blocks
        .map((block) {
          final marker = block.marker;
          if (block.kind == ReplyBlockKind.listItem &&
              marker != null &&
              marker != '•') {
            if (block.text.isEmpty) return marker;
            return '$marker ${block.text}';
          }
          return block.text;
        })
        .join('\n');
  }

  void _stopWatchingReplies() {
    for (final entry in _watchedReplies) {
      entry.removeListener(_onReply);
    }
    _watchedReplies.clear();
    _announcedReplies.clear();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final background = Theme.of(context).colorScheme.surface;
    Widget child = Material(
      color: background,
      child: Padding(
        padding: EdgeInsetsDirectional.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          children: [
            Expanded(
              // Wide viewports clamp the transcript to a reading-measure
              // column, centered. The Builder sits below the theme wrap so
              // a view-level `theme:` argument participates in the clamp.
              child: Builder(
                builder: (context) {
                  final theme = AgentChatTheme.of(context);
                  return Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: theme.maxContentWidth ?? 720,
                      ),
                      child: controller.entries.isEmpty
                          // First build fades the empty state in over the
                          // emphasis duration; at rest under reduced motion.
                          ? EnterMotion(
                              rise: 10,
                              duration: theme.motion!.emphasis,
                              child:
                                  widget.emptyState ??
                                  const _DefaultEmptyState(),
                            )
                          : MessageList(
                              controller: controller,
                              actions: widget.actions,
                            ),
                    ),
                  );
                },
              ),
            ),
            StatusBanner(controller: controller, actions: widget.actions),
            if (widget.quickReplies.isNotEmpty)
              QuickReplyBar(
                replies: widget.quickReplies,
                enabled: !_runInProgress(controller.phase),
                waiting: chatWaitingQuickReply(controller),
                isActionAvailable: (actionName) =>
                    chatBarActionAvailable(controller, actionName),
                unavailable: widget.unavailableQuickReplies,
                onSelected: (reply) {
                  unawaited(controller.runQuickReply(reply));
                },
              ),
            Composer(
              controller: controller,
              showStopButton: widget.showStopButton,
              tracker: _usageTracker,
              usageIndicator: widget.usageIndicator,
            ),
          ],
        ),
      ),
    );
    if (widget.theme != null) {
      child = AgentChatTheme.wrap(theme: widget.theme!, child: child);
    }
    if (widget.strings != null) {
      child = ShikKitLocalizations(strings: widget.strings!, child: child);
    }
    return child;
  }
}

bool _runInProgress(ChatPhase phase) {
  return phase == ChatPhase.thinking ||
      phase == ChatPhase.responding ||
      phase == ChatPhase.runningAction ||
      phase == ChatPhase.awaitingConfirmation;
}

/// Halo diameter: the design's "brand moment" graphic frame.
const double _emptyHaloSize = 148;

/// Core disc diameter inside the halo.
const double _emptyCoreSize = 60;

/// Spark glyph size on the core disc.
const double _emptySparkSize = 28;

/// Copy column width so the title and body keep readable line lengths.
const double _emptyCopyWidth = 480;

class _DefaultEmptyState extends StatelessWidget {
  const _DefaultEmptyState();

  @override
  Widget build(BuildContext context) {
    final theme = AgentChatTheme.of(context);
    final scheme = Theme.of(context).colorScheme;
    final strings = ShikKitLocalizations.of(context);
    // Centered when it fits, scrollable when it does not — at large text
    // scales the copy keeps its size and simply scrolls instead of
    // overflowing.
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(
              child: Padding(
                padding: theme.padding!,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Pure geometry derived from the ambient scheme — no
                    // asset, and decorative, so it stays out of the
                    // semantics tree.
                    ExcludeSemantics(
                      child: SizedBox(
                        width: _emptyHaloSize,
                        height: _emptyHaloSize,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            CustomPaint(
                              size: const Size.square(_emptyHaloSize),
                              painter: _EmptyHaloPainter(
                                primaryContainer: scheme.primaryContainer,
                                secondaryContainer: scheme.secondaryContainer,
                                tertiaryContainer: scheme.tertiaryContainer,
                                contour: scheme.onSurface.withValues(
                                  alpha: 0.09,
                                ),
                              ),
                            ),
                            DecoratedBox(
                              decoration: ShapeDecoration(
                                color: scheme.surface,
                                shape: const CircleBorder(),
                                shadows: [
                                  BoxShadow(
                                    color: theme.shadowColor!.withValues(
                                      alpha: 0.3,
                                    ),
                                    blurRadius: 6,
                                    offset: const Offset(0, 1),
                                  ),
                                ],
                              ),
                              child: SizedBox(
                                width: _emptyCoreSize,
                                height: _emptyCoreSize,
                                child: Center(
                                  child: Icon(
                                    Icons.auto_awesome_outlined,
                                    size: _emptySparkSize,
                                    color: theme.avatarForeground,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    SizedBox(height: theme.gap),
                    ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: _emptyCopyWidth,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            strings.emptyStateTitle,
                            style: theme.emptyTitleStyle,
                            textAlign: TextAlign.center,
                          ),
                          SizedBox(height: theme.tightGap),
                          Text(
                            strings.emptyStateBody,
                            style: theme.bodyStyle?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The empty-state halo: three overlapping container-toned blobs, each with a
/// 1 dp contour.
///
/// In a monochrome host scheme the three containers are identical, so the
/// contours carry the form and the graphic reads as topographic rings instead
/// of a blank disc — by design.
class _EmptyHaloPainter extends CustomPainter {
  const _EmptyHaloPainter({
    required this.primaryContainer,
    required this.secondaryContainer,
    required this.tertiaryContainer,
    required this.contour,
  });

  final Color primaryContainer;
  final Color secondaryContainer;
  final Color tertiaryContainer;

  /// On-surface contour drawn around each blob.
  final Color contour;

  @override
  void paint(Canvas canvas, Size size) {
    final span = size.shortestSide;
    final center = Offset(size.width / 2, size.height / 2);
    void blob(Color fill, double fraction, Offset drift) {
      final radius = span * fraction / 2;
      final blobCenter = center + drift * span;
      canvas.drawCircle(blobCenter, radius, Paint()..color = fill);
      canvas.drawCircle(
        blobCenter,
        radius,
        Paint()
          ..color = contour
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }

    blob(primaryContainer, 1, Offset.zero);
    blob(secondaryContainer, 0.92, const Offset(0.02, -0.02));
    blob(tertiaryContainer, 0.88, const Offset(-0.03, 0.03));
  }

  @override
  bool shouldRepaint(_EmptyHaloPainter oldDelegate) {
    return oldDelegate.primaryContainer != primaryContainer ||
        oldDelegate.secondaryContainer != secondaryContainer ||
        oldDelegate.tertiaryContainer != tertiaryContainer ||
        oldDelegate.contour != contour;
  }
}
