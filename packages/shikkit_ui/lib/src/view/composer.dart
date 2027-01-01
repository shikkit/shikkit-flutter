import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../controller/agent_chat_controller.dart';
import '../controller/chat_entry.dart';
import '../controller/chat_phase.dart';
import '../l10n/shikkit_localizations.dart';
import '../theme/agent_chat_theme.dart';
import 'message_bubble.dart';
import 'usage_indicator.dart';
import 'usage_ring.dart';
import 'usage_tracker.dart';

/// Diameter of the send/stop disc — the visible part of the action slot.
const double _actionDiscSize = 40;

/// The action slot: disc plus inset, a fixed 48 dp target that never shifts
/// when the control it holds swaps.
const double _actionSlotSize = 48;

/// The most lines the writing field grows to.
const int _composerMaxLines = 4;

/// Multiline field with a send control, or a stop control while a reply runs.
///
/// The field is filled and borderless at rest; a 2 dp primary border arrives
/// with focus (both from the theme's `composerDecoration`). Send and Stop
/// share one fixed-size circular icon slot: the disc crossfades between them
/// with no layout shift, and the send label rides beside the slot.
class Composer extends StatefulWidget {
  /// Creates a composer for [controller].
  const Composer({
    super.key,
    required this.controller,
    this.showStopButton = true,
    this.tracker,
    this.usageIndicator = UsageIndicator.hidden,
  });

  /// Send, stop, and phase source.
  final AgentChatController controller;

  /// When false, the stop control stays hidden.
  final bool showStopButton;

  /// The held usage share, when the indicator is shown.
  final UsageTracker? tracker;

  /// Whether and when the usage ring is shown.
  final UsageIndicator usageIndicator;

  @override
  State<Composer> createState() => _ComposerState();
}

class _ComposerState extends State<Composer> {
  final TextEditingController _text = TextEditingController();

  /// The text of the send still waiting for its message to appear in the
  /// chat, with the ids the chat held when it was sent.
  ///
  /// Null when nothing waits. The field is cleared once a new message with
  /// that text appears, and only if it still holds exactly that text.
  ({String text, Set<String> ids})? _sent;

  /// Counts the sends made, so one that ends late cannot drop the memory of
  /// a newer one.
  var _sends = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onController);
    widget.tracker?.addListener(_onTracker);
    _text.addListener(_onText);
  }

  @override
  void didUpdateWidget(Composer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.tracker, widget.tracker)) {
      oldWidget.tracker?.removeListener(_onTracker);
      widget.tracker?.addListener(_onTracker);
    }
    if (identical(oldWidget.controller, widget.controller)) return;
    _sent = null;
    if (!oldWidget.controller.isDisposed) {
      oldWidget.controller.removeListener(_onController);
    }
    widget.controller.addListener(_onController);
  }

  @override
  void dispose() {
    widget.tracker?.removeListener(_onTracker);
    if (!widget.controller.isDisposed) {
      widget.controller.removeListener(_onController);
    }
    _text.removeListener(_onText);
    _text.dispose();
    super.dispose();
  }

  void _onTracker() {
    if (!mounted) return;
    setState(() {});
  }

  void _onController() {
    if (!mounted || widget.controller.isDisposed) return;
    final sent = _sent;
    if (sent != null) {
      final controller = widget.controller;
      // Rows of an earlier visit get ids of their own and may hold the same
      // text; they are not the message that was sent.
      final restored = chatRestoredEntryIds(controller);
      final shown = controller.entries.any(
        (entry) =>
            entry is UserMessageEntry &&
            entry.text == sent.text &&
            !sent.ids.contains(entry.id) &&
            !restored.contains(entry.id),
      );
      if (shown) {
        // Whatever was typed since is not that message: it stays.
        if (_text.text == sent.text) _text.clear();
        _sent = null;
      }
    }
    setState(() {});
  }

  void _onText() {
    if (!mounted) return;
    setState(() {});
  }

  void _send() {
    final controller = widget.controller;
    final text = _text.text;
    if (text.trim().isEmpty || !controller.canSend) return;
    final count = ++_sends;
    _sent = (
      text: text,
      ids: {for (final entry in controller.entries) entry.id},
    );
    // The text leaves the field only once its message is in the chat.
    unawaited(
      controller.send(text).whenComplete(() {
        // That send is over: its message was shown, or it never will be.
        if (_sends == count) _sent = null;
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = AgentChatTheme.of(context);
    final strings = ShikKitLocalizations.of(context);
    final controller = widget.controller;
    final showStop = widget.showStopButton && controller.canStop;
    final hideSend = controller.phase == ChatPhase.budgetExceeded;
    final canSubmit = controller.canSend && _text.text.trim().isNotEmpty;
    final held = widget.tracker?.usage;
    final now = usageClock();
    final showRing =
        held != null &&
        held.resetsAt.isAfter(now) &&
        usageIndicatorShows(widget.usageIndicator, held.usedPercent);
    final baseDecoration = theme.composerDecoration?.copyWith(
      hintText: strings.inputHint,
    );

    return Padding(
      padding: theme.composerPadding!,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                InputDecoration? decoration = baseDecoration;
                if (showRing && baseDecoration != null) {
                  final resolved = baseDecoration.applyDefaults(
                    Theme.of(context).inputDecorationTheme,
                  );
                  final placeholder = const SizedBox(
                    width: usageRingTargetSize,
                    height: 0,
                  );
                  final hostIcon = resolved.suffixIcon;
                  final Widget suffix = hostIcon == null
                      ? placeholder
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [hostIcon, placeholder],
                        );
                  BoxConstraints? suffixConstraints;
                  if (hostIcon == null) {
                    suffixConstraints = const BoxConstraints(
                      minWidth: usageRingTargetSize,
                      minHeight: 0,
                    );
                  } else {
                    final hostConstraints = resolved.suffixIconConstraints;
                    if (hostConstraints != null &&
                        hostConstraints.maxWidth.isFinite) {
                      suffixConstraints = hostConstraints.copyWith(
                        maxWidth:
                            hostConstraints.maxWidth + usageRingTargetSize,
                      );
                    } else {
                      suffixConstraints = hostConstraints;
                    }
                  }
                  decoration = baseDecoration.copyWith(
                    suffixIcon: suffix,
                    suffixIconConstraints: suffixConstraints,
                    hintMaxLines: _hintMaxLines(
                      context,
                      baseDecoration,
                      resolved,
                      constraints.maxWidth,
                    ),
                  );
                }
                return Stack(
                  fit: StackFit.passthrough,
                  children: [
                    TextField(
                      controller: _text,
                      minLines: 1,
                      maxLines: _composerMaxLines,
                      decoration: decoration,
                    ),
                    if (showRing)
                      PositionedDirectional(
                        top: 0,
                        bottom: 0,
                        end: 0,
                        width: usageRingTargetSize,
                        child: Align(
                          alignment: AlignmentDirectional.bottomEnd,
                          child: UsageRing(usage: held),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
          if (showStop || !hideSend) ...[
            SizedBox(width: theme.gap),
            TextButton(
              onPressed: showStop
                  ? controller.stop
                  : (canSubmit ? _send : null),
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(_actionSlotSize, _actionSlotSize),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  // Fixed-size slot: the disc swaps inside it with a fade on
                  // the incoming side only, so the control never moves and
                  // exactly one disc is ever in the tree. The label rides
                  // beside the slot and swaps with the mode.
                  _ActionSlot(
                    theme: theme,
                    isStop: showStop,
                    canSubmit: canSubmit,
                  ),
                  SizedBox(width: theme.tightGap! + 6),
                  Text(showStop ? strings.stopLabel : strings.sendLabel),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  int? _hintMaxLines(
    BuildContext context,
    InputDecoration base,
    InputDecoration resolved,
    double fieldWidth,
  ) {
    final hint = base.hintText;
    if (hint == null || hint.isEmpty) return null;
    final theme = Theme.of(context);
    final style = (theme.textTheme.bodyLarge ?? const TextStyle())
        .merge(resolved.hintStyle)
        .copyWith(overflow: null);
    final padding = _contentPadding(context, resolved);
    final gap = _inputGap(context, resolved);
    final textDirection = Directionality.of(context);
    final resolvedPadding = padding.resolve(textDirection);
    var available =
        fieldWidth - resolvedPadding.left - resolvedPadding.right - gap * 2;
    final hostIcon = resolved.suffixIcon;
    if (hostIcon != null) {
      final suffixWidth = _hostSuffixWidth(context, resolved, hostIcon);
      available =
          fieldWidth -
          (resolvedPadding.left + gap) -
          suffixWidth -
          (theme.useMaterial3 ? 4.0 : 0.0);
    }
    if (available <= 0) return 1;
    final painter = TextPainter(
      text: TextSpan(text: hint, style: style),
      textDirection: textDirection,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: null,
    )..layout(maxWidth: available);
    // Without the ring, the host's own limit applies, or else the field's.
    final lines = math.min(
      resolved.hintMaxLines ?? _composerMaxLines,
      math.max(1, painter.computeLineMetrics().length),
    );
    painter.dispose();
    return lines;
  }

  EdgeInsetsGeometry _contentPadding(
    BuildContext context,
    InputDecoration resolved,
  ) {
    final explicit = resolved.contentPadding;
    if (explicit != null) return explicit;
    if (resolved.isCollapsed ?? false) return EdgeInsets.zero;
    final isOutline =
        (resolved.border ?? const UnderlineInputBorder()).isOutline;
    final dense = resolved.isDense ?? false;
    final filled = resolved.filled ?? false;
    final m3 = Theme.of(context).useMaterial3;
    if (isOutline) {
      if (m3) {
        return dense
            ? const EdgeInsetsDirectional.fromSTEB(12, 16, 12, 8)
            : const EdgeInsetsDirectional.fromSTEB(12, 20, 12, 12);
      }
      return dense
          ? const EdgeInsetsDirectional.fromSTEB(12, 20, 12, 12)
          : const EdgeInsetsDirectional.fromSTEB(12, 24, 12, 16);
    }
    if (filled) {
      if (m3) {
        return dense
            ? const EdgeInsetsDirectional.fromSTEB(12, 4, 12, 4)
            : const EdgeInsetsDirectional.fromSTEB(12, 8, 12, 8);
      }
      return dense
          ? const EdgeInsetsDirectional.fromSTEB(12, 8, 12, 8)
          : const EdgeInsetsDirectional.fromSTEB(12, 12, 12, 12);
    }
    if (m3) {
      return dense
          ? const EdgeInsetsDirectional.fromSTEB(0, 4, 0, 4)
          : const EdgeInsetsDirectional.fromSTEB(0, 8, 0, 8);
    }
    return dense
        ? const EdgeInsetsDirectional.fromSTEB(0, 8, 0, 8)
        : const EdgeInsetsDirectional.fromSTEB(0, 12, 0, 12);
  }

  double _inputGap(BuildContext context, InputDecoration resolved) {
    if (!Theme.of(context).useMaterial3) return 0;
    final border = resolved.border;
    if (border is OutlineInputBorder) return border.gapPadding;
    if ((border?.isOutline ?? false) || (resolved.filled ?? false)) return 4;
    return 0;
  }

  double _hostSuffixWidth(
    BuildContext context,
    InputDecoration resolved,
    Widget icon,
  ) {
    double width = 24;
    if (icon is Icon) {
      width = icon.size ?? IconTheme.of(context).size ?? 24;
    } else if (icon is SizedBox && icon.width != null) {
      width = icon.width!;
    }
    final constraints =
        resolved.suffixIconConstraints ??
        const BoxConstraints(minWidth: 48, minHeight: 48);
    if (width < constraints.minWidth) width = constraints.minWidth;
    if (constraints.maxWidth.isFinite && width > constraints.maxWidth) {
      width = constraints.maxWidth;
    }
    return width;
  }
}

/// The fixed-size send/stop slot. The disc swaps instantly; the incoming disc
/// fades in over the motion `fast` duration (instantly under reduced motion).
///
/// Only the incoming side animates: an outgoing disc that lingered mid-fade
/// would leave a stale icon and semantics node under the control, so the old
/// disc leaves the tree in the same frame it is replaced.
class _ActionSlot extends StatefulWidget {
  const _ActionSlot({
    required this.theme,
    required this.isStop,
    required this.canSubmit,
  });

  final AgentChatTheme theme;

  /// Whether the slot holds the stop disc rather than the send disc.
  final bool isStop;

  /// Whether send may fire — dims the disc when it cannot.
  final bool canSubmit;

  @override
  State<_ActionSlot> createState() => _ActionSlotState();
}

class _ActionSlotState extends State<_ActionSlot>
    with SingleTickerProviderStateMixin {
  AnimationController? _enter;

  @override
  void didUpdateWidget(_ActionSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isStop == widget.isStop) return;
    final enter = _enter ??= AnimationController(vsync: this);
    enter.duration = widget.theme.motion!.fast;
    if (motionEnabled(context, widget.theme)) {
      enter.forward(from: 0);
    } else {
      enter.value = 1;
    }
  }

  @override
  void dispose() {
    _enter?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final Widget disc;
    if (widget.isStop) {
      disc = _disc(
        background: scheme.surfaceContainerHighest,
        foreground: scheme.onSurface,
        icon: Icons.stop_rounded,
      );
    } else {
      disc = _disc(
        background: widget.canSubmit
            ? scheme.primary
            : scheme.primary.withValues(alpha: 0.55),
        foreground: scheme.onPrimary,
        icon: Icons.send_outlined,
      );
    }
    final enter = _enter;
    return SizedBox(
      width: _actionSlotSize,
      height: _actionSlotSize,
      child: Center(
        child: enter == null
            ? disc
            : FadeTransition(opacity: enter, child: disc),
      ),
    );
  }

  Widget _disc({
    required Color background,
    required Color foreground,
    required IconData icon,
  }) {
    return Container(
      width: _actionDiscSize,
      height: _actionDiscSize,
      decoration: BoxDecoration(color: background, shape: BoxShape.circle),
      child: Icon(icon, color: foreground),
    );
  }
}
