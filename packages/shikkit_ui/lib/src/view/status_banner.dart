import 'package:flutter/material.dart';
import 'package:shikkit_core/shikkit_core.dart';

import '../controller/agent_chat_controller.dart';
import '../controller/chat_entry.dart';
import '../controller/chat_phase.dart';
import '../l10n/shikkit_localizations.dart';
import '../l10n/shikkit_strings.dart';
import '../presentation/action_presentation.dart';
import '../presentation/result_card_registry.dart';
import '../theme/agent_chat_theme.dart';
import 'message_bubble.dart';

/// Local time of day for [moment], in the device's 12- or 24-hour setting.
///
/// Uses [MaterialLocalizations]; without them it falls back to `HH:mm`.
/// Internal to the view layer, not exported: the bubble time, the usage-limit
/// strip and the past action rows all share it.
String formatChatTime(BuildContext context, DateTime moment) {
  final local = moment.toLocal();
  final material = Localizations.of<MaterialLocalizations>(
    context,
    MaterialLocalizations,
  );
  if (material != null) {
    return material.formatTimeOfDay(
      TimeOfDay.fromDateTime(local),
      alwaysUse24HourFormat: MediaQuery.of(context).alwaysUse24HourFormat,
    );
  }
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  return '$hour:$minute';
}

/// Time of day for [moment], prefixed with the medium date when its local
/// calendar day differs from [now].
///
/// The time comes from [formatChatTime]; without Material localizations no
/// date is ever prefixed. Shared by the usage-limit strip and the past
/// action rows of a restored transcript.
String formatChatTimestamp(
  BuildContext context,
  DateTime moment, {
  required DateTime now,
}) {
  final local = moment.toLocal();
  final material = Localizations.of<MaterialLocalizations>(
    context,
    MaterialLocalizations,
  );
  final time = formatChatTime(context, moment);
  final sameDay =
      local.year == now.year &&
      local.month == now.month &&
      local.day == now.day;
  if (material == null || sameDay) return time;
  return '${material.formatMediumDate(local)} $time';
}

/// Phase feedback: a slim elevated strip for the exceptional states, and a
/// quiet inline presence row for the routine ones.
///
/// The strip (error, budget exceeded, signed out) is the only elevated status
/// surface — tonal container pairs, never raw hues, with Retry on error.
/// Routine phases (thinking, responding, running action, awaiting
/// confirmation) read as one quiet row at the transcript's foot: typing-dots
/// glyph plus label on the phase tone, no strip, no slab.
///
/// A running action that finishes in the same frame it starts stays visible
/// for that frame, so the running line is still on screen after the turn
/// advances.
class StatusBanner extends StatefulWidget {
  /// Creates a banner bound to [controller].
  const StatusBanner({
    super.key,
    required this.controller,
    this.actions = const {},
  });

  /// Phase, retry, and action name source.
  final AgentChatController controller;

  /// Labels for the running-action line.
  final Map<String, ActionPresentation> actions;

  @override
  State<StatusBanner> createState() => _StatusBannerState();
}

class _StatusBannerState extends State<StatusBanner> {
  var _holdRunning = false;
  String? _heldLabel;
  var _clearScheduled = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onController);
  }

  @override
  void didUpdateWidget(StatusBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.controller, widget.controller)) return;
    if (!oldWidget.controller.isDisposed) {
      oldWidget.controller.removeListener(_onController);
    }
    widget.controller.addListener(_onController);
    // The new controller may never notify, so a hold armed against the old
    // one must not outlive the swap.
    _holdRunning = false;
    _heldLabel = null;
  }

  @override
  void dispose() {
    if (!widget.controller.isDisposed) {
      widget.controller.removeListener(_onController);
    }
    super.dispose();
  }

  void _scheduleClear() {
    if (_clearScheduled) return;
    _clearScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _clearScheduled = false;
      if (!mounted) return;
      if (_holdRunning && widget.controller.phase != ChatPhase.runningAction) {
        setState(() => _holdRunning = false);
      }
    });
  }

  void _onController() {
    if (!mounted || widget.controller.isDisposed) return;
    if (widget.controller.phase == ChatPhase.runningAction) {
      _holdRunning = true;
      _heldLabel = _latestActionLabel();
    }
    // A tool longer than one frame outlives the clear armed when it started,
    // so every later notification arms a fresh clear. The callback no-ops
    // until the phase leaves runningAction.
    if (_holdRunning) {
      _scheduleClear();
    }
    setState(() {});
  }

  String? _latestActionLabel() {
    for (var i = widget.controller.entries.length - 1; i >= 0; i--) {
      final entry = widget.controller.entries[i];
      if (entry is ActionEntry) {
        return actionDisplayLabel(context, entry.actionName, widget.actions);
      }
    }
    return _heldLabel;
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final theme = AgentChatTheme.of(context);
    final strings = ShikKitLocalizations.of(context);
    final holding = _holdRunning && _heldLabel != null;
    final errorNotice = controller.phase == ChatPhase.error && !holding
        ? _errorNotice(context, strings, controller)
        : null;
    final text = holding
        ? strings.runningAction(_heldLabel!)
        : switch (controller.phase) {
            ChatPhase.thinking => strings.thinking,
            ChatPhase.responding => strings.responding,
            ChatPhase.runningAction => strings.runningAction(
              _latestActionLabel() ?? _heldLabel ?? '',
            ),
            ChatPhase.awaitingConfirmation => strings.waitingForConfirmation,
            ChatPhase.error => errorNotice!.$1,
            ChatPhase.budgetExceeded => strings.budgetExceeded,
            ChatPhase.signedOut => strings.signInRequired,
            ChatPhase.idle => null,
          };
    if (text == null) return const SizedBox.shrink();

    final isStrip =
        !holding &&
        switch (controller.phase) {
          ChatPhase.error ||
          ChatPhase.budgetExceeded ||
          ChatPhase.signedOut => true,
          _ => false,
        };
    // Inherited from the pre-restyle banner: the status surface is a live
    // region whether it renders as a strip or as an inline presence row.
    return Semantics(
      liveRegion: true,
      container: true,
      child: isStrip
          ? _strip(
              context,
              theme,
              strings,
              controller.phase,
              text,
              announce: errorNotice?.$2 ?? false,
            )
          : _presenceRow(context, theme, text),
    );
  }

  /// The error-phase copy and whether it is one of the explained failures
  /// (limit reached, action done) that carry the status-prefix semantics
  /// label. First match wins: a limit with a future reset time, the bare
  /// limit, an unavailable action, a succeeded action whose reply failed,
  /// a failure before any answer began, an empty reply cause, then the
  /// generic failure.
  (String, bool) _errorNotice(
    BuildContext context,
    ShikKitStrings strings,
    AgentChatController controller,
  ) {
    final stop = controller.lastStop;
    if (stop?.reason == TurnStopReason.limitReached) {
      final resetAt = stop!.resetAt;
      if (resetAt != null && resetAt.isAfter(DateTime.now())) {
        return (
          strings.limitReachedUntil(_formatResetTime(context, resetAt)),
          true,
        );
      }
      return (strings.limitReached, true);
    }
    if (chatRefusedAsUnavailable(controller)) {
      return (strings.actionUnavailable, true);
    }
    final doneAction = chatLastDoneAction(controller);
    if (doneAction != null) {
      return (
        strings.actionDoneNoReply(
          actionDisplayLabel(context, doneAction, widget.actions),
        ),
        true,
      );
    }
    if (stop?.failure?.noAnswer == true) {
      return (strings.connectionFailed, false);
    }
    switch (stop?.failure?.emptyReply) {
      case EmptyReplyReason.filtered:
        return (strings.replyFiltered, false);
      case EmptyReplyReason.cut || EmptyReplyReason.other:
        return (strings.replyUnfinished, false);
      case null:
        break;
    }
    return (strings.errorGeneric, false);
  }

  /// Local continue time for [resetUtc], on the shared transcript format.
  String _formatResetTime(BuildContext context, DateTime resetUtc) {
    return formatChatTimestamp(context, resetUtc, now: DateTime.now());
  }

  /// The exceptional-state surface: a slim elevated strip in a tonal
  /// container pair, glyph plus label, with Retry on error. Copy-only for
  /// signed out — the kit has no sign-in callback to wire.
  Widget _strip(
    BuildContext context,
    AgentChatTheme theme,
    ShikKitStrings strings,
    ChatPhase phase,
    String text, {
    bool announce = false,
  }) {
    final (surface, on, icon) = switch (phase) {
      ChatPhase.error => (
        theme.statusErrorSurface!,
        theme.statusErrorOn!,
        Icons.error_outline_rounded,
      ),
      ChatPhase.budgetExceeded => (
        theme.statusBudgetSurface!,
        theme.statusBudgetOn!,
        Icons.account_balance_wallet_outlined,
      ),
      _ => (
        theme.statusAuthSurface!,
        theme.statusAuthOn!,
        Icons.logout_rounded,
      ),
    };
    final showRetry = phase == ChatPhase.error && widget.controller.canRetry;
    return Padding(
      padding: EdgeInsetsDirectional.symmetric(horizontal: 16, vertical: 4),
      // The strip rises in over the motion base duration; it clears
      // instantly. Under reduced motion it renders at rest.
      child: EnterMotion(
        rise: 10,
        child: Material(
          color: surface,
          elevation: theme.statusElevation ?? 1,
          shadowColor: theme.shadowColor,
          shape: theme.statusShape,
          child: Padding(
            padding: theme.statusPadding!,
            child: Row(
              children: [
                ExcludeSemantics(child: Icon(icon, size: 18, color: on)),
                SizedBox(width: theme.tightGap! + 6),
                Expanded(
                  // The explained failures announce with the status prefix,
                  // like every other status change in this live region.
                  child: announce
                      ? Semantics(
                          label: strings.semanticsStatusChanged(text),
                          excludeSemantics: true,
                          child: Text(
                            text,
                            style: theme.labelStyle?.copyWith(color: on),
                          ),
                        )
                      : Text(
                          text,
                          style: theme.labelStyle?.copyWith(color: on),
                        ),
                ),
                if (showRetry)
                  TextButton(
                    onPressed: widget.controller.retry,
                    style: TextButton.styleFrom(foregroundColor: on),
                    child: Text(strings.errorRetryLabel),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The routine-phase surface: one quiet inline row — typing-dots glyph and
  /// label on the phase tone. No strip, no slab, never elevated.
  Widget _presenceRow(BuildContext context, AgentChatTheme theme, String text) {
    final controller = widget.controller;
    final styles = resolveChatStyles(context);
    final holding = _holdRunning && _heldLabel != null;
    final waiting =
        !holding && controller.phase == ChatPhase.awaitingConfirmation;
    final color = holding
        ? styles.statusRunning
        : switch (controller.phase) {
            ChatPhase.thinking || ChatPhase.responding => theme.thinkingColor!,
            ChatPhase.runningAction => styles.statusRunning,
            ChatPhase.awaitingConfirmation => styles.statusWaiting,
            ChatPhase.idle => theme.thinkingColor!,
            _ => theme.thinkingColor!,
          };
    // The token foreground applies only on the full-tone rows. The
    // awaiting-confirmation row sits on the waiting surface, so it uses the
    // waiting text color; a consumer-set white would be unreadable there.
    final fallback =
        theme.labelStyle?.color ?? Theme.of(context).colorScheme.onSurface;
    final foreground = waiting
        ? styles.statusWaitingOn
        : theme.statusForegroundColor ?? fallback;
    final content = Padding(
      padding: EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(child: _PresenceDots(color: foreground)),
          SizedBox(width: theme.tightGap! + 6),
          Flexible(
            child: Text(
              text,
              style: theme.labelStyle?.copyWith(color: foreground),
            ),
          ),
        ],
      ),
    );
    final radius = styles.statusRowRadius;
    final resolvedRadius = radius.resolve(Directionality.of(context));
    return Padding(
      padding: EdgeInsetsDirectional.symmetric(horizontal: 16, vertical: 4),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: resolvedRadius == BorderRadius.zero
            ? ColoredBox(color: color, child: content)
            : DecoratedBox(
                decoration: BoxDecoration(color: color, borderRadius: radius),
                child: content,
              ),
      ),
    );
  }
}

/// Three pulsing dots for the routine presence row. Static fallback (reduced
/// motion): the three dots at rest opacities.
class _PresenceDots extends StatefulWidget {
  const _PresenceDots({required this.color});

  final Color color;

  @override
  State<_PresenceDots> createState() => _PresenceDotsState();
}

class _PresenceDotsState extends State<_PresenceDots>
    with SingleTickerProviderStateMixin {
  static const _loop = Duration(milliseconds: 1200);
  static const _stagger = Duration(milliseconds: 150);

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _loop,
  );
  var _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (motionEnabled(context, AgentChatTheme.of(context))) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AgentChatTheme.of(context);
    final curve = theme.motion!.standardCurve;
    Widget dot(int index, double opacity) {
      return Padding(
        padding: EdgeInsetsDirectional.only(end: index < 2 ? 4 : 0),
        child: Opacity(
          opacity: opacity,
          child: Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: widget.color,
              shape: BoxShape.circle,
            ),
          ),
        ),
      );
    }

    if (!_controller.isAnimating) {
      // Static fallback: resting opacities, still three distinct dots.
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [for (var i = 0; i < 3; i++) dot(i, 0.45 + 0.25 * i)],
      );
    }
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < 3; i++)
              dot(i, 0.4 + 0.6 * curve.transform(_phase(i, _controller.value))),
          ],
        );
      },
    );
  }

  /// Loop position of dot [index] at loop time [t], staggered so each dot
  /// fades .4 → 1 in turn.
  double _phase(int index, double t) {
    final begin = index * _stagger.inMilliseconds / _loop.inMilliseconds;
    final raw = ((t - begin) / (1 - begin)).clamp(0.0, 1.0);
    return raw;
  }
}
