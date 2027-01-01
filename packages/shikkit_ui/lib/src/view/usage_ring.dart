import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shikkit_core/shikkit_core.dart';

import '../l10n/shikkit_localizations.dart';
import '../theme/agent_chat_theme.dart';
import 'status_banner.dart' show formatChatTimestamp;
import 'usage_tracker.dart' show usageClock;

/// Size of the tappable area around the ring.
const double usageRingTargetSize = 48;

/// Diameter of the painted ring.
const double _ringSize = 20;

/// How long the bubble stays open after a keyboard show.
const Duration _bubbleDuration = Duration(seconds: 5);

/// The small ring that shows how much of the usage limit is left.
///
/// Internal to the view layer, hidden from the package export. It paints the
/// share left as an arc and shows the text bubble on tap, hover or focus.
class UsageRing extends StatefulWidget {
  /// Creates a ring for [usage].
  const UsageRing({super.key, required this.usage});

  /// The held usage share to show.
  final RelayUsage usage;

  @override
  State<UsageRing> createState() => _UsageRingState();
}

class _UsageRingState extends State<UsageRing> {
  final GlobalKey<TooltipState> _tooltipKey = GlobalKey<TooltipState>();
  final FocusNode _focusNode = FocusNode(debugLabel: 'usage-ring');
  Timer? _dismissTimer;

  @override
  void dispose() {
    _dismissTimer?.cancel();
    _focusNode.dispose();
    super.dispose();
  }

  void _showByKeyboard() {
    _tooltipKey.currentState?.ensureTooltipVisible();
    _dismissTimer?.cancel();
    _dismissTimer = Timer(_bubbleDuration, () {
      if (!mounted) return;
      Tooltip.dismissAllToolTips();
    });
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space) {
      _showByKeyboard();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final strings = ShikKitLocalizations.of(context);
    final theme = AgentChatTheme.of(context);
    final scheme = Theme.of(context).colorScheme;
    final now = usageClock();
    final usage = widget.usage;
    final percentLeft = 100 - usage.usedPercent;
    final remaining = usage.resetsAt.difference(now);

    String timeText;
    if (remaining >= const Duration(hours: 24)) {
      timeText = strings.usageLeftUntil(
        percentLeft,
        formatChatTimestamp(context, usage.resetsAt, now: now),
      );
    } else {
      final minutes = math.max(
        1,
        (remaining.inMilliseconds / Duration.millisecondsPerMinute).ceil(),
      );
      final duration = minutes >= 60
          ? strings.durationHoursMinutes(minutes ~/ 60, minutes % 60)
          : strings.durationMinutes(minutes);
      timeText = strings.usageLeftIn(percentLeft, duration);
    }
    final label = strings.usageLeftUntil(
      percentLeft,
      formatChatTimestamp(context, usage.resetsAt, now: now),
    );

    final expired = !usage.resetsAt.isAfter(now);
    final Widget ring = SizedBox(
      width: usageRingTargetSize,
      height: usageRingTargetSize,
      child: Center(
        child: CustomPaint(
          size: const Size.square(_ringSize),
          painter: UsageRingPainter(
            shareLeft: percentLeft.toDouble(),
            mirrored: Directionality.of(context) == TextDirection.rtl,
            resetsAt: usage.resetsAt,
            now: now,
            fillColor: scheme.primary,
            trackColor: scheme.outline,
          ),
        ),
      ),
    );

    return TextFieldTapRegion(
      child: Semantics(
        label: label,
        container: true,
        child: ExcludeSemantics(
          child: Tooltip(
            key: _tooltipKey,
            message: timeText,
            preferBelow: false,
            triggerMode: TooltipTriggerMode.tap,
            showDuration: _bubbleDuration,
            excludeFromSemantics: true,
            margin: const EdgeInsets.symmetric(horizontal: 16),
            textStyle: theme.captionStyle?.copyWith(color: scheme.onSurface),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: scheme.outlineVariant),
              boxShadow: [
                BoxShadow(
                  color: theme.shadowColor!.withValues(alpha: 0.3),
                  blurRadius: 6,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
            child: Focus(
              focusNode: _focusNode,
              onFocusChange: (hasFocus) {
                if (hasFocus) _showByKeyboard();
              },
              onKeyEvent: _onKeyEvent,
              child: expired ? const SizedBox.shrink() : ring,
            ),
          ),
        ),
      ),
    );
  }
}

/// Paints the usage ring: a full track and the share left as an arc.
class UsageRingPainter extends CustomPainter {
  /// Creates a painter for a share left of [shareLeft] percent.
  const UsageRingPainter({
    required this.shareLeft,
    required this.mirrored,
    required this.resetsAt,
    required this.now,
    required this.fillColor,
    required this.trackColor,
  });

  /// Share left, from 0 to 100.
  final double shareLeft;

  /// Whether the arc is mirrored for right-to-left layouts.
  final bool mirrored;

  /// End of the usage window; nothing is painted once it has passed.
  final DateTime resetsAt;

  /// Clock reading used to decide whether the window has passed.
  final DateTime now;

  /// Color of the filled arc.
  final Color fillColor;

  /// Color of the full track.
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (!resetsAt.isAfter(now)) return;
    final center = Offset(size.width / 2, size.height / 2);
    const radius = 8.5;
    final track = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    canvas.drawCircle(center, radius, track);
    final fraction = shareLeft.clamp(0, 100) / 100;
    if (fraction <= 0) return;
    final fill = Paint()
      ..color = fillColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      (mirrored ? -1 : 1) * 2 * math.pi * fraction,
      false,
      fill,
    );
  }

  @override
  bool shouldRepaint(UsageRingPainter oldDelegate) {
    return oldDelegate.shareLeft != shareLeft ||
        oldDelegate.mirrored != mirrored ||
        oldDelegate.resetsAt != resetsAt ||
        oldDelegate.now != now ||
        oldDelegate.fillColor != fillColor ||
        oldDelegate.trackColor != trackColor;
  }
}
