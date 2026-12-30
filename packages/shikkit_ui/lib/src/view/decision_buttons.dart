import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../theme/agent_chat_theme.dart' show ConfirmationButtonsLayout;

/// The confirmation's accept and reject buttons, drawn by the kit in the
/// chosen arrangement.
///
/// Each button keeps a touch area of at least 48 by 48 in layout, whatever
/// the button style asks for, and forwards taps in that margin to the drawn
/// button. The kit owns the labels, the order (accept first), and the
/// enabled state; a disabled button ignores taps and reads as disabled.
class DecisionButtons extends StatelessWidget {
  /// Creates the two decision buttons.
  const DecisionButtons({
    super.key,
    required this.acceptLabel,
    required this.rejectLabel,
    required this.acceptStyle,
    required this.rejectStyle,
    required this.acceptLabelColor,
    required this.rejectLabelColor,
    required this.layout,
    required this.gap,
    required this.enabled,
    required this.onAccept,
    required this.onReject,
  });

  /// Label of the accept button.
  final String acceptLabel;

  /// Label of the reject button.
  final String rejectLabel;

  /// Final style of the accept button.
  final ButtonStyle acceptStyle;

  /// Final style of the reject button.
  final ButtonStyle rejectStyle;

  /// Explicit label colour of the accept button, or null when the style owns
  /// the colour.
  final Color? acceptLabelColor;

  /// Explicit label colour of the reject button, or null when the style owns
  /// the colour.
  final Color? rejectLabelColor;

  /// Arrangement of the two buttons.
  final ConfirmationButtonsLayout layout;

  /// Space between the buttons, also used between stacked rows.
  final double gap;

  /// Whether a tap still makes a decision.
  final bool enabled;

  /// Called when accept is tapped while [enabled].
  final VoidCallback onAccept;

  /// Called when reject is tapped while [enabled].
  final VoidCallback onReject;

  Widget _button({
    required String label,
    required ButtonStyle style,
    required Color? labelColor,
    required VoidCallback onPressed,
  }) {
    return MergeSemantics(
      child: _TouchTarget(
        child: TextButton(
          style: style,
          onPressed: enabled ? onPressed : null,
          child: labelColor == null
              ? Text(label)
              : Text(label, style: TextStyle(color: labelColor)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final accept = _button(
      label: acceptLabel,
      style: acceptStyle,
      labelColor: acceptLabelColor,
      onPressed: onAccept,
    );
    final reject = _button(
      label: rejectLabel,
      style: rejectStyle,
      labelColor: rejectLabelColor,
      onPressed: onReject,
    );
    return switch (layout) {
      ConfirmationButtonsLayout.sideBySide => OverflowBar(
        spacing: gap,
        overflowSpacing: gap,
        overflowAlignment: OverflowBarAlignment.start,
        children: [accept, reject],
      ),
      ConfirmationButtonsLayout.stacked => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          accept,
          SizedBox(height: gap),
          reject,
        ],
      ),
      ConfirmationButtonsLayout.fullWidth => _FullWidthButtons(
        gap: gap,
        textDirection: Directionality.of(context),
        children: [accept, reject],
      ),
    };
  }
}

/// Keeps at least a 48 by 48 layout box around a decision button and sends
/// taps in the margin to the drawn button.
class _TouchTarget extends SingleChildRenderObjectWidget {
  const _TouchTarget({super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderTouchTarget();
}

class _RenderTouchTarget extends RenderShiftedBox {
  _RenderTouchTarget([super.child]);

  static const Size _minimum = Size(48, 48);

  BoxConstraints _childConstraints(
    RenderBox child,
    BoxConstraints constraints,
  ) {
    if (!constraints.hasBoundedWidth ||
        constraints.minWidth == constraints.maxWidth) {
      return constraints;
    }
    // A button whose natural width fits lets the label lay out on its own
    // width, the same layout it gets inside an unbounded row. A button that
    // does not fit stays bounded so its label can wrap instead of overflowing.
    if (child.getMaxIntrinsicWidth(constraints.maxHeight) <=
        constraints.maxWidth) {
      return BoxConstraints(
        minWidth: constraints.minWidth,
        maxWidth: double.infinity,
        minHeight: constraints.minHeight,
        maxHeight: constraints.maxHeight,
      );
    }
    return constraints;
  }

  Size _computeSize(BoxConstraints constraints, ChildLayouter layoutChild) {
    final child = this.child;
    if (child == null) {
      return constraints.constrain(_minimum);
    }
    final childSize = layoutChild(child, _childConstraints(child, constraints));
    return constraints.constrain(
      Size(
        math.max(childSize.width, _minimum.width),
        math.max(childSize.height, _minimum.height),
      ),
    );
  }

  @override
  double computeMinIntrinsicWidth(double height) {
    final child = this.child;
    final childWidth = child?.getMinIntrinsicWidth(height) ?? 0;
    return math.max(childWidth, _minimum.width);
  }

  @override
  double computeMaxIntrinsicWidth(double height) {
    final child = this.child;
    final childWidth = child?.getMaxIntrinsicWidth(height) ?? 0;
    return math.max(childWidth, _minimum.width);
  }

  @override
  double computeMinIntrinsicHeight(double width) {
    final child = this.child;
    final childHeight = child?.getMinIntrinsicHeight(width) ?? 0;
    return math.max(childHeight, _minimum.height);
  }

  @override
  double computeMaxIntrinsicHeight(double width) {
    final child = this.child;
    final childHeight = child?.getMaxIntrinsicHeight(width) ?? 0;
    return math.max(childHeight, _minimum.height);
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    return _computeSize(constraints, ChildLayoutHelper.dryLayoutChild);
  }

  @override
  double? computeDryBaseline(
    covariant BoxConstraints constraints,
    TextBaseline baseline,
  ) {
    final child = this.child;
    if (child == null) return null;
    final baselineOffset = child.getDryBaseline(constraints, baseline);
    if (baselineOffset == null) return null;
    final childSize = child.getDryLayout(constraints);
    final size = getDryLayout(constraints);
    return baselineOffset + (size.height - childSize.height) / 2;
  }

  @override
  void performLayout() {
    size = _computeSize(constraints, ChildLayoutHelper.layoutChild);
    final child = this.child;
    if (child != null) {
      final childParentData = child.parentData! as BoxParentData;
      childParentData.offset = Offset(
        (size.width - child.size.width) / 2,
        (size.height - child.size.height) / 2,
      );
    }
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!size.contains(position)) return false;
    if (super.hitTest(result, position: position)) return true;
    final child = this.child;
    if (child == null) return false;
    final center = Offset(child.size.width / 2, child.size.height / 2);
    return result.addWithRawTransform(
      transform: MatrixUtils.forceToPoint(center),
      position: center,
      hitTest: (BoxHitTestResult result, Offset hitPosition) {
        assert(hitPosition == center);
        return child.hitTest(result, position: center);
      },
    );
  }
}

/// Side-by-side buttons that share the available width equally when both fit
/// their share, and fall back to the stacked layout otherwise.
class _FullWidthButtons extends MultiChildRenderObjectWidget {
  const _FullWidthButtons({
    required this.gap,
    required this.textDirection,
    required super.children,
  });

  final double gap;
  final TextDirection textDirection;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _RenderFullWidthButtons(gap: gap, textDirection: textDirection);
  }

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderFullWidthButtons renderObject,
  ) {
    renderObject
      ..gap = gap
      ..textDirection = textDirection;
  }
}

class _FullWidthParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderFullWidthButtons extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _FullWidthParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _FullWidthParentData> {
  _RenderFullWidthButtons({
    required double gap,
    required TextDirection textDirection,
  }) : _gap = gap,
       _textDirection = textDirection;

  static const double _epsilon = 0.001;

  double _gap;
  double get gap => _gap;
  set gap(double value) {
    if (_gap == value) return;
    _gap = value;
    markNeedsLayout();
  }

  TextDirection _textDirection;
  TextDirection get textDirection => _textDirection;
  set textDirection(TextDirection value) {
    if (_textDirection == value) return;
    _textDirection = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _FullWidthParentData) {
      child.parentData = _FullWidthParentData();
    }
  }

  Size _naturalSize(RenderBox child) {
    return child.getDryLayout(const BoxConstraints());
  }

  bool _fitsShare(BoxConstraints constraints, Size first, Size second) {
    if (!constraints.hasBoundedWidth) return false;
    final share = (constraints.maxWidth - gap) / 2;
    return share >= 0 &&
        first.width <= share + _epsilon &&
        second.width <= share + _epsilon;
  }

  BoxConstraints _stackedChildConstraints(BoxConstraints constraints) {
    return BoxConstraints(
      maxWidth: constraints.hasBoundedWidth
          ? constraints.maxWidth
          : double.infinity,
    );
  }

  @override
  double computeMinIntrinsicWidth(double height) {
    var width = 0.0;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      width = math.max(width, child.getMinIntrinsicWidth(height));
    }
    return width;
  }

  @override
  double computeMaxIntrinsicWidth(double height) {
    var width = 0.0;
    var count = 0;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      width += child.getMaxIntrinsicWidth(height);
      count++;
    }
    return count > 1 ? width + gap * (count - 1) : width;
  }

  @override
  double computeMinIntrinsicHeight(double width) {
    return _intrinsicHeight(width, useMax: false);
  }

  @override
  double computeMaxIntrinsicHeight(double width) {
    return _intrinsicHeight(width, useMax: true);
  }

  double _intrinsicHeight(double width, {required bool useMax}) {
    final first = firstChild;
    final second = lastChild;
    if (first == null || second == null || identical(first, second)) {
      return first == null
          ? 0
          : (useMax
                ? first.getMaxIntrinsicHeight(width)
                : first.getMinIntrinsicHeight(width));
    }
    double naturalWidth(RenderBox child) =>
        child.getMaxIntrinsicWidth(double.infinity);
    double heightOf(RenderBox child, double available) => useMax
        ? child.getMaxIntrinsicHeight(available)
        : child.getMinIntrinsicHeight(available);
    final firstWidth = naturalWidth(first);
    final secondWidth = naturalWidth(second);
    if (width.isFinite) {
      final share = (width - gap) / 2;
      if (share >= 0 &&
          firstWidth <= share + _epsilon &&
          secondWidth <= share + _epsilon) {
        return math.max(heightOf(first, share), heightOf(second, share));
      }
    }
    final available = width.isFinite
        ? width
        : math.max(firstWidth, secondWidth);
    return heightOf(first, available) + gap + heightOf(second, available);
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final first = firstChild;
    final second = lastChild;
    if (first == null || second == null) return constraints.smallest;
    final firstNatural = _naturalSize(first);
    final secondNatural = _naturalSize(second);
    if (_fitsShare(constraints, firstNatural, secondNatural)) {
      final height = math.max(firstNatural.height, secondNatural.height);
      return constraints.constrain(Size(constraints.maxWidth, height));
    }
    final childConstraints = _stackedChildConstraints(constraints);
    final firstSize = first.getDryLayout(childConstraints);
    final secondSize = second.getDryLayout(childConstraints);
    final width = math.max(firstSize.width, secondSize.width);
    final height = firstSize.height + gap + secondSize.height;
    return constraints.constrain(Size(width, height));
  }

  @override
  void performLayout() {
    final first = firstChild;
    final second = lastChild;
    if (first == null || second == null) {
      size = constraints.smallest;
      return;
    }
    final firstNatural = _naturalSize(first);
    final secondNatural = _naturalSize(second);
    if (_fitsShare(constraints, firstNatural, secondNatural)) {
      final share = (constraints.maxWidth - gap) / 2;
      final height = math.max(firstNatural.height, secondNatural.height);
      final childConstraints = BoxConstraints.tight(Size(share, height));
      first.layout(childConstraints, parentUsesSize: true);
      second.layout(childConstraints, parentUsesSize: true);
      size = constraints.constrain(Size(constraints.maxWidth, height));
      final firstData = first.parentData! as BoxParentData;
      final secondData = second.parentData! as BoxParentData;
      if (textDirection == TextDirection.ltr) {
        firstData.offset = Offset.zero;
        secondData.offset = Offset(share + gap, 0);
      } else {
        firstData.offset = Offset(size.width - share, 0);
        secondData.offset = Offset.zero;
      }
      return;
    }
    final childConstraints = _stackedChildConstraints(constraints);
    first.layout(childConstraints, parentUsesSize: true);
    second.layout(childConstraints, parentUsesSize: true);
    final width = math.max(first.size.width, second.size.width);
    final height = first.size.height + gap + second.size.height;
    size = constraints.constrain(Size(width, height));
    final firstData = first.parentData! as BoxParentData;
    final secondData = second.parentData! as BoxParentData;
    if (textDirection == TextDirection.ltr) {
      firstData.offset = Offset.zero;
      secondData.offset = Offset(0, first.size.height + gap);
    } else {
      firstData.offset = Offset(size.width - first.size.width, 0);
      secondData.offset = Offset(
        size.width - second.size.width,
        first.size.height + gap,
      );
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    return defaultHitTestChildren(result, position: position);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    defaultPaint(context, offset);
  }
}
