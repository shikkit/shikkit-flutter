import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../controller/chat_entry.dart';
import '../l10n/shikkit_localizations.dart';
import '../text/bidi.dart';
import '../text/reply_blocks.dart';
import '../theme/agent_chat_theme.dart';
import 'reply_body.dart';
import 'status_banner.dart' show formatChatTime;

/// Loop length of the typing-dots and caret affordances. View-code constants,
/// not theme tokens: the motion tokens cover transitions, not loop periods.
const Duration _typingLoop = Duration(milliseconds: 1200);
const Duration _caretLoop = Duration(milliseconds: 600);

/// Stagger between consecutive typing dots.
const Duration _dotStagger = Duration(milliseconds: 150);

/// One transcript bubble. Listens to [entry] so a text delta rebuilds only this
/// bubble.
class MessageBubble extends StatefulWidget {
  /// Creates a bubble for [entry].
  const MessageBubble({
    super.key,
    required this.entry,
    this.continuesGroup = false,
    this.bottomGap,
    this.noReply = false,
  });

  /// User or assistant message to display.
  final ChatEntry entry;

  /// Whether the same sender's previous message opened the time group this
  /// bubble belongs to.
  ///
  /// True reduces the aligned-side top corner too, and hides the timestamp
  /// caption (the group's first bubble carries it).
  final bool continuesGroup;

  /// Space left below this row. Null resolves to the theme's between-group
  /// gap; the message list passes the tight gap between grouped bubbles.
  final double? bottomGap;

  /// Whether to show the "No reply arrived" caption under this user message.
  ///
  /// Set only for restored user messages followed by neither a reply nor an
  /// action; live messages and unanswered assistant bubbles never show it.
  final bool noReply;

  @override
  State<MessageBubble> createState() => _MessageBubbleState();
}

class _MessageBubbleState extends State<MessageBubble>
    with TickerProviderStateMixin {
  /// Visible text at the last settled render. A growth while streaming arms
  /// a chunk fade at the common prefix of the old and new visible text.
  String _previousVisibleText = '';

  /// Index where the currently fading token chunk begins, or -1 when the whole
  /// text is settled.
  int _chunkStart = -1;

  /// Whether a freshly armed chunk still needs its controller started (in
  /// build, where theme access is legal).
  bool _chunkArmed = false;

  AnimationController? _chunkFade;

  /// Blocks read from an assistant reply, kept between reads.
  List<ReplyBlock> _replyBlocks = const <ReplyBlock>[];

  @override
  void initState() {
    super.initState();
    _readReply();
    _resetChunkState();
    _listen(widget.entry);
  }

  @override
  void didUpdateWidget(MessageBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.entry, widget.entry)) return;
    _unlisten(oldWidget.entry);
    _listen(widget.entry);
    _readReply();
    _resetChunkState();
  }

  void _readReply() {
    final entry = widget.entry;
    if (entry is! AssistantMessageEntry) {
      _replyBlocks = const <ReplyBlock>[];
      return;
    }
    _replyBlocks = readReply(
      entry.text,
      arriving: entry.status == AssistantMessageStatus.streaming,
    );
  }

  bool get _isPlainParagraph {
    if (_replyBlocks.length != 1) return false;
    final block = _replyBlocks.single;
    if (block.kind != ReplyBlockKind.paragraph) return false;
    if (block.text != _entryText) return false;
    for (final span in block.spans) {
      if (span.bold || span.italic || span.code) return false;
    }
    return true;
  }

  /// Whether the reply is drawn from its blocks rather than its raw text.
  ///
  /// A reply still arriving with no blocks yet holds only the start of a mark,
  /// so nothing of its raw text is drawn.
  bool get _drawsBlocks {
    if (widget.entry is! AssistantMessageEntry) return false;
    if (_replyBlocks.isEmpty) return _streaming;
    return !_isPlainParagraph;
  }

  @override
  void dispose() {
    _chunkFade?.dispose();
    _unlisten(widget.entry);
    super.dispose();
  }

  String get _entryText => switch (widget.entry) {
    UserMessageEntry(:final text) => text,
    AssistantMessageEntry(:final text) => text,
    _ => '',
  };

  String get _visibleText {
    if (widget.entry is! AssistantMessageEntry) return _entryText;
    if (!_drawsBlocks) return _entryText;
    return _replyBlocks.map((block) => block.text).join();
  }

  int _commonPrefixLength(String previous, String next) {
    final limit = previous.length < next.length ? previous.length : next.length;
    var index = 0;
    while (index < limit &&
        previous.codeUnitAt(index) == next.codeUnitAt(index)) {
      index++;
    }
    return index;
  }

  bool get _streaming =>
      widget.entry is AssistantMessageEntry &&
      (widget.entry as AssistantMessageEntry).status ==
          AssistantMessageStatus.streaming;

  void _listen(ChatEntry entry) {
    if (entry is ChangeNotifier) {
      (entry as ChangeNotifier).addListener(_onEntry);
    }
  }

  void _unlisten(ChatEntry entry) {
    if (entry is ChangeNotifier) {
      (entry as ChangeNotifier).removeListener(_onEntry);
    }
  }

  void _onEntry() {
    if (!mounted) return;
    _readReply();
    final visible = _visibleText;
    // The first chunk has no fade: the bubble is built with that text already
    // present, so there is nothing older to fade against.
    if (_streaming &&
        _previousVisibleText.isNotEmpty &&
        visible.length > _previousVisibleText.length) {
      _chunkStart = _commonPrefixLength(_previousVisibleText, visible);
      _chunkArmed = true;
    }
    _previousVisibleText = visible;
    if (!_streaming) _resetChunkState();
    setState(() {});
  }

  void _resetChunkState() {
    _chunkStart = -1;
    _chunkArmed = false;
    _previousVisibleText = _visibleText;
    _chunkFade?.stop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AgentChatTheme.of(context);
    final entry = widget.entry;
    final user = entry is UserMessageEntry;
    final text = _entryText;
    final streaming = _streaming && text.isNotEmpty;
    final markerKind = switch (entry) {
      AssistantMessageEntry(:final status, :final truncated) =>
        switch (status) {
          AssistantMessageStatus.stopped => _MarkerKind.stopped,
          AssistantMessageStatus.incomplete => _MarkerKind.incomplete,
          AssistantMessageStatus.complete when truncated =>
            _MarkerKind.truncated,
          _ => null,
        },
      _ => null,
    };
    final bubbleColor = user
        ? theme.userBubbleColor!
        : theme.assistantBubbleColor!;
    final textColor = user ? theme.userTextColor! : theme.assistantTextColor!;
    final visibleText = _visibleText;
    if (_chunkArmed) {
      _chunkArmed = false;
      if (_chunkStart >= 0 &&
          _chunkStart < visibleText.length &&
          motionEnabled(context, theme)) {
        final fade = _chunkFade ??= AnimationController(vsync: this);
        fade.duration = theme.motion!.fast;
        fade
          ..value = 0
          ..forward();
      }
    }

    return Align(
      alignment: user
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: Padding(
        padding: EdgeInsetsDirectional.only(
          bottom: widget.bottomGap ?? theme.gap ?? 0,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: theme.bubbleMaxWidth ?? 560),
          child: Column(
            crossAxisAlignment: user
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            children: [
              // Quiet time caption above the group's first bubble only.
              if (!widget.continuesGroup)
                Padding(
                  padding: EdgeInsetsDirectional.only(bottom: theme.tightGap!),
                  child: Text(
                    formatChatTime(context, entry.createdAt),
                    style: theme.captionStyle!.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              DecoratedBox(
                decoration: ShapeDecoration(
                  color: bubbleColor,
                  shape: bubbleShapeFor(
                    theme,
                    user: user,
                    continuesGroup: widget.continuesGroup,
                  ),
                ),
                child: Padding(
                  padding: theme.padding!,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_streaming && text.isEmpty)
                        // Thinking, before the first delta: the bubble carries
                        // typing dots instead of text.
                        ExcludeSemantics(
                          child: _TypingDots(
                            theme: theme,
                            color: _quietAccent(theme, bubbleColor),
                          ),
                        )
                      else ...[
                        if (_drawsBlocks)
                          _formattedBody(theme, textColor, visibleText)
                        else
                          _bodyText(context, theme, text, textColor),
                        if (streaming)
                          ExcludeSemantics(
                            child: Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: _StreamingCaret(
                                theme: theme,
                                color: _quietAccent(theme, bubbleColor),
                              ),
                            ),
                          ),
                      ],
                      if (markerKind != null) ...[
                        SizedBox(height: theme.tightGap! + 4),
                        _MarkerRow(kind: markerKind, theme: theme),
                      ],
                    ],
                  ),
                ),
              ),
              if (user && widget.noReply)
                Padding(
                  padding: EdgeInsetsDirectional.only(
                    top: theme.tightGap! * 2,
                    start: theme.tightGap! * 2,
                    end: theme.tightGap! * 2,
                  ),
                  child: Text(
                    ShikKitLocalizations.of(context).noReply,
                    style: theme.captionStyle!.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _formattedBody(
    AgentChatTheme theme,
    Color textColor,
    String visibleText,
  ) {
    final fade = _chunkFade;
    final fading =
        _streaming &&
        _chunkStart >= 0 &&
        _chunkStart < visibleText.length &&
        fade != null &&
        fade.isAnimating;
    if (!fading) {
      return ReplyBody(
        blocks: _replyBlocks,
        theme: theme,
        textColor: textColor,
      );
    }
    return AnimatedBuilder(
      animation: fade,
      builder: (context, _) {
        if (fade.status == AnimationStatus.completed) {
          return ReplyBody(
            blocks: _replyBlocks,
            theme: theme,
            textColor: textColor,
          );
        }
        return ReplyBody(
          blocks: _replyBlocks,
          theme: theme,
          textColor: textColor,
          fadeStart: _chunkStart,
          fadeProgress: theme.motion!.standardCurve.transform(fade.value),
        );
      },
    );
  }

  /// The message body: plain [SelectableText], or — while a token chunk is
  /// fading in — the same text split so only the newest chunk animates.
  Widget _bodyText(
    BuildContext context,
    AgentChatTheme theme,
    String text,
    Color textColor,
  ) {
    final direction = detectTextDirection(text, Directionality.of(context));
    final style = theme.messageStyle?.copyWith(color: textColor);
    final fade = _chunkFade;
    final fading =
        _streaming &&
        _chunkStart >= 0 &&
        _chunkStart < text.length &&
        fade != null &&
        fade.isAnimating;
    if (!fading) {
      return SelectableText(
        text,
        style: style,
        textAlign: TextAlign.start,
        textDirection: direction,
      );
    }
    return AnimatedBuilder(
      animation: fade,
      builder: (context, _) {
        if (fade.status == AnimationStatus.completed) {
          return SelectableText(
            text,
            style: style,
            textAlign: TextAlign.start,
            textDirection: direction,
          );
        }
        return SelectableText.rich(
          TextSpan(
            style: style,
            children: [
              TextSpan(text: text.substring(0, _chunkStart)),
              TextSpan(
                text: text.substring(_chunkStart),
                style: TextStyle(
                  color: Color.lerp(
                    textColor.withValues(alpha: 0),
                    textColor,
                    theme.motion!.standardCurve.transform(fade.value),
                  ),
                ),
              ),
            ],
          ),
          textAlign: TextAlign.start,
          textDirection: direction,
        );
      },
    );
  }
}

/// Whether motion may play: the platform's reduced-motion setting gates every
/// animation unless the host opted out of the gate.
bool motionEnabled(BuildContext context, AgentChatTheme theme) {
  if (theme.respectDisableAnimations == false) return true;
  return !MediaQuery.disableAnimationsOf(context);
}

/// One-shot enter transition driven by the theme's motion tokens: a fade,
/// optionally a small rise, and optionally a scale from [origin]. Under
/// reduced motion — or when [enabled] is false — the child renders at rest on
/// the first frame.
///
/// The transition runs once, on mount; rebuilds never re-run it. Exits are
/// instant by design: an outgoing affordance that lingered mid-fade would
/// keep a stale widget and semantics node alive under its replacement.
class EnterMotion extends StatefulWidget {
  /// Creates a fade/rise/scale enter transition around [child].
  const EnterMotion({
    super.key,
    required this.child,
    this.rise,
    this.scale,
    this.origin = Alignment.bottomCenter,
    this.duration,
    this.curve,
    this.enabled = true,
  });

  /// The entering widget.
  final Widget child;

  /// Pixels the child travels upward while entering.
  final double? rise;

  /// Starting scale factor, e.g. .92 for the jump pill.
  final double? scale;

  /// Origin of the scale transform.
  final Alignment origin;

  /// Entry duration; defaults to the motion `base` token.
  final Duration? duration;

  /// Entry curve; defaults to the motion `enterCurve` token.
  final Curve? curve;

  /// When false, the child never animates — for callers that mount the same
  /// subtree both as a new arrival and as a scroll reveal, where only the
  /// arrival deserves motion.
  final bool enabled;

  @override
  State<EnterMotion> createState() => _EnterMotionState();
}

class _EnterMotionState extends State<EnterMotion>
    with SingleTickerProviderStateMixin {
  AnimationController? _enter;
  var _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (!widget.enabled) return;
    final theme = AgentChatTheme.of(context);
    if (!motionEnabled(context, theme)) return;
    final enter = _enter ??= AnimationController(vsync: this);
    enter.duration = widget.duration ?? theme.motion!.base;
    enter.forward(from: 0);
  }

  @override
  void dispose() {
    _enter?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enter = _enter;
    if (enter == null || enter.isCompleted) return widget.child;
    final motion = AgentChatTheme.of(context).motion!;
    final curve = widget.curve ?? motion.enterCurve;
    return AnimatedBuilder(
      animation: enter,
      builder: (context, child) {
        final t = curve.transform(enter.value);
        Widget result = child!;
        if (widget.scale case final scale?) {
          result = Transform.scale(
            scale: scale + (1 - scale) * t,
            alignment: widget.origin,
            child: result,
          );
        }
        if (widget.rise case final rise?) {
          result = Transform.translate(
            offset: Offset(0, rise * (1 - t)),
            child: result,
          );
        }
        // The floor keeps a hair of alpha at t = 0: a fully transparent
        // Opacity drops its subtree from the semantics tree, and an entering
        // live region (status strip, resolution chip) must be there on the
        // first frame.
        return Opacity(opacity: t < 0.01 ? 0.01 : t, child: result);
      },
      child: widget.child,
    );
  }
}

/// The typing/caret accent: the thinking tone blended into [over] so the
/// affordance stays tonal — solid primary belongs to the person's own
/// surfaces, never to assistant-side affordances.
Color _quietAccent(AgentChatTheme theme, Color over) {
  return Color.alphaBlend(theme.thinkingColor!.withValues(alpha: 0.55), over);
}

/// Three pulsing dots: the thinking affordance before the first text delta.
///
/// Static fallback (reduced motion): the three dots at rest opacities.
class _TypingDots extends StatefulWidget {
  const _TypingDots({required this.theme, required this.color});

  final AgentChatTheme theme;

  final Color color;

  @override
  State<_TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<_TypingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _loop = AnimationController(
    vsync: this,
    duration: _typingLoop,
  );
  var _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (motionEnabled(context, widget.theme)) {
      _loop.repeat();
    }
  }

  @override
  void dispose() {
    _loop.dispose();
    super.dispose();
  }

  /// Opacity of dot [index] at loop time [t]: each dot fades .4 → 1 over the
  /// loop, staggered by [_dotStagger].
  double _dotOpacity(int index, double t) {
    final begin =
        index * _dotStagger.inMilliseconds / _typingLoop.inMilliseconds;
    final raw = ((t - begin) / (1 - begin)).clamp(0.0, 1.0);
    return 0.4 + 0.6 * widget.theme.motion!.standardCurve.transform(raw);
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color;
    if (!_loop.isAnimating) {
      // Static fallback: resting opacities, still three distinct dots.
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < 3; i++)
            Padding(
              padding: EdgeInsetsDirectional.only(end: i < 2 ? 4 : 0),
              child: Opacity(opacity: 0.45 + 0.25 * i, child: _dot(color)),
            ),
        ],
      );
    }
    return AnimatedBuilder(
      animation: _loop,
      builder: (context, _) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < 3; i++)
              Padding(
                padding: EdgeInsetsDirectional.only(end: i < 2 ? 4 : 0),
                child: Opacity(
                  opacity: _dotOpacity(i, _loop.value),
                  child: _dot(color),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _dot(Color color) {
    return Container(
      width: 6,
      height: 6,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

/// The streaming caret: a thin bar whose opacity fades smoothly between full
/// and near transparent — blended, not blinked.
///
/// Static fallback (reduced motion): a solid caret.
class _StreamingCaret extends StatefulWidget {
  const _StreamingCaret({required this.theme, required this.color});

  final AgentChatTheme theme;

  final Color color;

  @override
  State<_StreamingCaret> createState() => _StreamingCaretState();
}

class _StreamingCaretState extends State<_StreamingCaret>
    with SingleTickerProviderStateMixin {
  late final AnimationController _loop = AnimationController(
    vsync: this,
    duration: _caretLoop,
  );
  var _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (motionEnabled(context, widget.theme)) {
      _loop.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _loop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fontSize = widget.theme.messageStyle?.fontSize ?? 16;
    Widget bar(Color color) {
      return Container(
        width: 2,
        height: fontSize * 1.1,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(1),
        ),
      );
    }

    final color = widget.color;
    if (!_loop.isAnimating) return bar(color);
    return AnimatedBuilder(
      animation: _loop,
      builder: (context, _) {
        return Opacity(
          opacity: 0.08 + 0.92 * Curves.easeInOut.transform(_loop.value),
          child: bar(color),
        );
      },
    );
  }
}

/// Which terminal marker a reply ended with.
enum _MarkerKind { stopped, incomplete, truncated }

/// Terminal markers ("Stopped" / "Incomplete" / "Truncated") as a quiet
/// caption + icon meta row inside the bubble — a distinct row, never appended
/// body text. 28 dp minimum, non-interactive, always glyph + label.
class _MarkerRow extends StatelessWidget {
  const _MarkerRow({required this.kind, required this.theme});

  final _MarkerKind kind;
  final AgentChatTheme theme;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final strings = ShikKitLocalizations.of(context);
    final (label, icon) = switch (kind) {
      _MarkerKind.stopped => (strings.stopped, Icons.stop_circle_outlined),
      _MarkerKind.incomplete => (
        strings.incomplete,
        Icons.warning_amber_rounded,
      ),
      _MarkerKind.truncated => (
        strings.truncatedNote,
        Icons.more_horiz_rounded,
      ),
    };
    // Tonal pairs keep each state legible without color alone.
    final (background, foreground) = switch (kind) {
      _MarkerKind.stopped => (
        scheme.surfaceContainerHighest,
        scheme.onSurfaceVariant,
      ),
      _MarkerKind.incomplete => (
        theme.statusBudgetSurface!,
        theme.statusBudgetOn!,
      ),
      _MarkerKind.truncated => (Colors.transparent, scheme.onSurfaceVariant),
    };
    return Container(
      constraints: const BoxConstraints(minHeight: 28),
      padding: const EdgeInsetsDirectional.only(
        start: 8,
        end: 12,
        top: 4,
        bottom: 4,
      ),
      decoration: ShapeDecoration(
        color: background,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: kind == _MarkerKind.truncated
              ? BorderSide(color: scheme.outline)
              : BorderSide.none,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(child: Icon(icon, size: 16, color: foreground)),
          const SizedBox(width: 6),
          Text(label, style: theme.captionStyle!.copyWith(color: foreground)),
        ],
      ),
    );
  }
}

/// The tail rule: derives role geometry from the resolved [AgentChatTheme]'s
/// bubble shape.
///
/// A directional [RoundedRectangleBorder] drops its aligned-side bottom corner
/// (end for the user, start for the assistant) — and the aligned-side top
/// corner too when [continuesGroup] — to `min(tailRadius, r)`. Any other shape
/// is returned as given for both roles; a host's custom shape is never
/// rewritten.
ShapeBorder bubbleShapeFor(
  AgentChatTheme theme, {
  required bool user,
  required bool continuesGroup,
}) {
  final shape = theme.bubbleShape!;
  if (shape is! RoundedRectangleBorder) {
    return shape;
  }
  final radius = shape.borderRadius;
  if (radius is! BorderRadiusDirectional) {
    return shape;
  }
  final tailRadius = theme.tailRadius ?? 6;
  Radius tailOf(Radius corner) =>
      Radius.circular(math.min(tailRadius, corner.x));
  final BorderRadiusDirectional adjusted;
  if (user) {
    adjusted = BorderRadiusDirectional.only(
      topStart: radius.topStart,
      topEnd: continuesGroup ? tailOf(radius.topEnd) : radius.topEnd,
      bottomStart: radius.bottomStart,
      bottomEnd: tailOf(radius.bottomEnd),
    );
  } else {
    adjusted = BorderRadiusDirectional.only(
      topStart: continuesGroup ? tailOf(radius.topStart) : radius.topStart,
      topEnd: radius.topEnd,
      bottomStart: tailOf(radius.bottomStart),
      bottomEnd: radius.bottomEnd,
    );
  }
  return RoundedRectangleBorder(borderRadius: adjusted, side: shape.side);
}
