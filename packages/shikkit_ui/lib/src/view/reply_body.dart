/// Draws a formatted assistant reply from blocks read by `reply_blocks.dart`.
///
/// Internal to the package, not exported. Formatting only changes appearance:
/// no span carries a recognizer and nothing can be tapped or loaded.
library;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../text/bidi.dart';
import '../text/reply_blocks.dart';
import '../theme/agent_chat_theme.dart';

/// Draws [blocks] inside the assistant bubble.
class ReplyBody extends StatefulWidget {
  /// Creates a reply body.
  const ReplyBody({
    super.key,
    required this.blocks,
    required this.theme,
    required this.textColor,
    this.fadeStart,
    this.fadeProgress,
  });

  /// Blocks read from the reply text.
  final List<ReplyBlock> blocks;

  /// Resolved chat theme.
  final AgentChatTheme theme;

  /// Assistant text color.
  final Color textColor;

  /// Offset into the visible text where the newest words start fading in.
  final int? fadeStart;

  /// Fade progress, from 0 (transparent) to 1 (settled).
  final double? fadeProgress;

  @override
  State<ReplyBody> createState() => _ReplyBodyState();
}

class _ReplyBodyState extends State<ReplyBody> {
  final _NewlineSelectionContainerDelegate _selection =
      _NewlineSelectionContainerDelegate();

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  TextStyle get _baseStyle => (widget.theme.messageStyle ?? const TextStyle())
      .copyWith(color: widget.textColor);

  TextStyle _codeStyle({required bool inline}) {
    final base = widget.theme.codeStyle ?? const TextStyle();
    final fallbacks = base.fontFamilyFallback;
    var style = base.copyWith(
      fontFamilyFallback: fallbacks != null && fallbacks.isNotEmpty
          ? fallbacks
          : const ['Menlo', 'Courier', 'Noto Sans Arabic', 'Geeza Pro'],
    );
    if (style.color == null) style = style.copyWith(color: widget.textColor);
    if (inline) {
      style = style.copyWith(backgroundColor: widget.theme.codeBackground);
    }
    return style;
  }

  TextStyle _fadedStyle(TextStyle style, double progress) {
    final base = style.color ?? widget.textColor;
    final color = Color.lerp(base.withValues(alpha: 0), base, progress) ?? base;
    return style.copyWith(color: color);
  }

  void _addFadedText(
    List<InlineSpan> spans,
    String text,
    TextStyle style,
    int globalStart,
  ) {
    if (text.isEmpty) return;
    final fadeStart = widget.fadeStart;
    final progress = widget.fadeProgress;
    if (fadeStart == null || progress == null) {
      spans.add(TextSpan(text: text, style: style));
      return;
    }
    final globalEnd = globalStart + text.length;
    if (globalEnd <= fadeStart) {
      spans.add(TextSpan(text: text, style: style));
      return;
    }
    if (globalStart >= fadeStart) {
      spans.add(TextSpan(text: text, style: _fadedStyle(style, progress)));
      return;
    }
    final cut = fadeStart - globalStart;
    if (cut > 0) {
      spans.add(TextSpan(text: text.substring(0, cut), style: style));
    }
    if (cut < text.length) {
      spans.add(
        TextSpan(
          text: text.substring(cut),
          style: _fadedStyle(style, progress),
        ),
      );
    }
  }

  List<InlineSpan> _inlineSpans(
    ReplyBlock block, {
    required bool heading,
    required int blockOffset,
  }) {
    final base = heading
        ? _baseStyle.copyWith(fontWeight: FontWeight.bold)
        : _baseStyle;
    final spans = <InlineSpan>[];
    var offset = blockOffset;
    for (final span in block.spans) {
      _addFadedText(
        spans,
        span.text,
        _styleFor(span, base, heading: heading),
        offset,
      );
      offset += span.text.length;
    }
    return spans;
  }

  TextStyle _styleFor(ReplySpan span, TextStyle base, {required bool heading}) {
    if (span.code) {
      var style = _codeStyle(inline: true);
      if (span.bold || heading) {
        style = style.copyWith(fontWeight: FontWeight.bold);
      }
      if (span.italic) style = style.copyWith(fontStyle: FontStyle.italic);
      return style;
    }
    var style = base;
    if (span.bold) style = style.copyWith(fontWeight: FontWeight.bold);
    if (span.italic) style = style.copyWith(fontStyle: FontStyle.italic);
    return style;
  }

  @override
  Widget build(BuildContext context) {
    final blocks = widget.blocks;
    if (blocks.isEmpty) return const SizedBox.shrink();
    final ambient = Directionality.of(context);
    final replyDirection = detectTextDirection(
      blocks.map((block) => block.text).join('\n'),
      ambient,
    );
    if (blocks.length == 1 &&
        (blocks.single.kind == ReplyBlockKind.paragraph ||
            blocks.single.kind == ReplyBlockKind.heading)) {
      final block = blocks.single;
      final heading = block.kind == ReplyBlockKind.heading;
      return SelectableText.rich(
        TextSpan(
          style: heading
              ? _baseStyle.copyWith(fontWeight: FontWeight.bold)
              : _baseStyle,
          children: _inlineSpans(block, heading: heading, blockOffset: 0),
        ),
        style: _baseStyle,
        textAlign: TextAlign.start,
        textDirection: detectTextDirection(block.text, ambient),
      );
    }
    final children = <Widget>[];
    var offset = 0;
    ReplyBlock? previous;
    // Whether the outermost list being drawn is bulleted.
    bool? bulletList;
    for (final block in blocks) {
      final child = _blockWidget(
        context,
        block,
        ambient: ambient,
        replyDirection: replyDirection,
        blockOffset: offset,
      );
      children.add(
        Padding(
          padding: EdgeInsets.only(
            top: _spaceBetween(previous, block, bulletList),
          ),
          child: child,
        ),
      );
      offset += block.text.length;
      previous = block;
      if (block.kind != ReplyBlockKind.listItem) {
        bulletList = null;
      } else if (block.level == 0) {
        bulletList = block.marker == '•';
      }
    }
    return SelectionArea(
      child: SelectionContainer(
        delegate: _selection,
        child: IntrinsicWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: children,
          ),
        ),
      ),
    );
  }

  /// The space above [block], as the design kit sets it: none above the first
  /// block, between the items of one list, or under a heading before its text.
  double _spaceBetween(
    ReplyBlock? previous,
    ReplyBlock block,
    bool? bulletList,
  ) {
    if (previous == null) return 0;
    if (previous.kind == ReplyBlockKind.heading &&
        block.kind == ReplyBlockKind.paragraph) {
      return 0;
    }
    if (previous.kind == ReplyBlockKind.listItem &&
        block.kind == ReplyBlockKind.listItem) {
      final startsList =
          block.level == 0 &&
          bulletList != null &&
          bulletList != (block.marker == '•');
      if (!startsList) return 0;
    }
    return (widget.theme.tightGap ?? 2) * 4;
  }

  Widget _blockWidget(
    BuildContext context,
    ReplyBlock block, {
    required TextDirection ambient,
    required TextDirection replyDirection,
    required int blockOffset,
  }) {
    switch (block.kind) {
      case ReplyBlockKind.paragraph:
      case ReplyBlockKind.heading:
        final heading = block.kind == ReplyBlockKind.heading;
        return Text.rich(
          TextSpan(
            style: heading
                ? _baseStyle.copyWith(fontWeight: FontWeight.bold)
                : _baseStyle,
            children: _inlineSpans(
              block,
              heading: heading,
              blockOffset: blockOffset,
            ),
          ),
          style: _baseStyle,
          textDirection: detectTextDirection(block.text, ambient),
          textAlign: TextAlign.start,
        );
      case ReplyBlockKind.listItem:
        return _ListItemRow(
          block: block,
          theme: widget.theme,
          baseStyle: _baseStyle,
          replyDirection: replyDirection,
          itemDirection: detectTextDirection(block.text, ambient),
          inlineSpans: _inlineSpans(
            block,
            heading: false,
            blockOffset: blockOffset,
          ),
        );
      case ReplyBlockKind.code:
        final style = _codeStyle(inline: false);
        final codeSpans = <InlineSpan>[];
        _addFadedText(codeSpans, block.text, style, blockOffset);
        return Container(
          padding: EdgeInsets.symmetric(
            horizontal: widget.theme.gap ?? 12,
            vertical: (widget.theme.tightGap ?? 2) * 4,
          ),
          decoration: BoxDecoration(
            color: widget.theme.codeBackground,
            border: Border.all(color: widget.theme.hairlineColor!),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Text.rich(
              TextSpan(style: style, children: codeSpans),
              style: style,
              textDirection: TextDirection.ltr,
              textAlign: TextAlign.start,
              softWrap: true,
            ),
          ),
        );
    }
  }
}

class _ListItemRow extends StatefulWidget {
  const _ListItemRow({
    required this.block,
    required this.theme,
    required this.baseStyle,
    required this.replyDirection,
    required this.itemDirection,
    required this.inlineSpans,
  });

  final ReplyBlock block;
  final AgentChatTheme theme;
  final TextStyle baseStyle;
  final TextDirection replyDirection;
  final TextDirection itemDirection;
  final List<InlineSpan> inlineSpans;

  @override
  State<_ListItemRow> createState() => _ListItemRowState();
}

class _ListItemRowState extends State<_ListItemRow> {
  late _ListSelectionContainerDelegate _selection;

  @override
  void initState() {
    super.initState();
    _selection = _ListSelectionContainerDelegate(widget.replyDirection);
  }

  @override
  void didUpdateWidget(_ListItemRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    _selection.direction = widget.replyDirection;
  }

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final block = widget.block;
    final marker = block.marker;
    final bullet = marker == '•';
    final Widget markerWidget;
    if (marker == null) {
      markerWidget = const SizedBox.shrink();
    } else if (bullet) {
      markerWidget = SelectionContainer.disabled(
        child: ExcludeSemantics(
          child: Text(
            marker,
            style: widget.baseStyle,
            textDirection: TextDirection.ltr,
          ),
        ),
      );
    } else {
      markerWidget = Text(
        marker,
        style: widget.baseStyle,
        textDirection: detectTextDirection(marker, TextDirection.ltr),
      );
    }
    final textAlign = widget.replyDirection == widget.itemDirection
        ? TextAlign.start
        : TextAlign.end;
    return Padding(
      padding: EdgeInsetsDirectional.only(
        start: (widget.theme.gap ?? 12) * block.level,
      ).resolve(widget.replyDirection),
      child: SelectionContainer(
        delegate: _selection,
        child: Row(
          textDirection: widget.replyDirection,
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            markerWidget,
            SizedBox(width: (widget.theme.tightGap ?? 2) + 4),
            Expanded(
              child: Text.rich(
                TextSpan(style: widget.baseStyle, children: widget.inlineSpans),
                style: widget.baseStyle,
                textDirection: widget.itemDirection,
                textAlign: textAlign,
                softWrap: true,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NewlineSelectionContainerDelegate
    extends StaticSelectionContainerDelegate {
  @override
  SelectedContent? getSelectedContent() {
    final selections = <SelectedContent>[
      for (final Selectable selectable in selectables)
        if (selectable.getSelectedContent() case final SelectedContent data)
          data,
    ];
    if (selections.isEmpty) return null;
    return SelectedContent(
      plainText: selections.map((selection) => selection.plainText).join('\n'),
    );
  }
}

class _ListSelectionContainerDelegate extends StaticSelectionContainerDelegate {
  _ListSelectionContainerDelegate(this.direction);

  TextDirection direction;

  @override
  Comparator<Selectable> get compareOrder => (a, b) {
    final rectA = _boxOf(a);
    final rectB = _boxOf(b);
    final vertical = rectA.top.compareTo(rectB.top);
    if (vertical != 0) return vertical;
    return direction == TextDirection.ltr
        ? rectA.left.compareTo(rectB.left)
        : rectB.right.compareTo(rectA.right);
  };

  static Rect _boxOf(Selectable selectable) {
    final boxes = selectable.boundingBoxes;
    if (boxes.isEmpty) return Rect.zero;
    var rect = boxes.first;
    for (final box in boxes.skip(1)) {
      rect = rect.expandToInclude(box);
    }
    return MatrixUtils.transformRect(selectable.getTransformTo(null), rect);
  }

  @override
  SelectedContent? getSelectedContent() {
    final selections = <SelectedContent>[
      for (final Selectable selectable in selectables)
        if (selectable.getSelectedContent() case final SelectedContent data)
          data,
    ];
    if (selections.isEmpty) return null;
    return SelectedContent(
      plainText: selections.map((selection) => selection.plainText).join(' '),
    );
  }
}
