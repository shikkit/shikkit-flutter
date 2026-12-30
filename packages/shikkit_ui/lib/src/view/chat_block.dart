import 'package:flutter/material.dart';

/// Draws one framed block or its plain, container-less form.
///
/// Both the decorated box and the padding are always present, so switching
/// between a container and [plain] never changes the element tree around the
/// child (a kept result card keeps its state). The block never clips content
/// to its rounded corners: the border is painted, not laid out.
class ChatBlock extends StatelessWidget {
  /// Creates a block around [child].
  const ChatBlock({
    super.key,
    required this.padding,
    required this.child,
    this.background,
    this.shape,
    this.shadows,
  });

  /// Fill behind the content; ignored when [shape] and [background] are null.
  final Color? background;

  /// Outline shape of the frame; null with [background] means no container.
  final ShapeBorder? shape;

  /// Inner space between the frame edge and the content.
  final EdgeInsetsGeometry padding;

  /// Elevation shadows, painted only with a container.
  final List<BoxShadow>? shadows;

  /// Content inside the block.
  final Widget child;

  bool get _hasContainer => shape != null || background != null;

  @override
  Widget build(BuildContext context) {
    final decoration = _hasContainer
        ? ShapeDecoration(
            color: background,
            shape: shape ?? const RoundedRectangleBorder(),
            shadows: shadows,
          )
        : const BoxDecoration();
    return DecoratedBox(
      decoration: decoration,
      child: Padding(padding: padding, child: child),
    );
  }
}
