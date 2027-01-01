import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

Duration _lerpDuration(Duration a, Duration b, double t) {
  return Duration(
    microseconds: (a.inMicroseconds + (b.inMicroseconds - a.inMicroseconds) * t)
        .round(),
  );
}

/// Motion tokens for the chat's animated affordances.
///
/// Durations pair with the Material 3 emphasized curves by default; hosts can
/// override any of them via [AgentChatTheme.motion]. The disable-animations
/// gate lives on [AgentChatTheme.respectDisableAnimations] so a single flag
/// controls all motion.
@immutable
class AgentChatMotion {
  /// Creates motion tokens. Defaults follow the design system's motion table.
  const AgentChatMotion({
    this.fast = const Duration(milliseconds: 150),
    this.base = const Duration(milliseconds: 200),
    this.emphasis = const Duration(milliseconds: 300),
    this.enterCurve = Easing.emphasizedDecelerate,
    this.exitCurve = Easing.emphasizedAccelerate,
    this.standardCurve = Easing.standard,
  });

  /// Duration for quick feedback: crossfades, small swaps.
  final Duration fast;

  /// Duration for standard enters, exits, and fades.
  final Duration base;

  /// Duration for emphasized transitions the user should track.
  final Duration emphasis;

  /// Curve for entering elements.
  final Curve enterCurve;

  /// Curve for exiting elements.
  final Curve exitCurve;

  /// Curve for everything not explicitly entering or exiting.
  final Curve standardCurve;

  /// Returns a copy with the given fields replaced.
  AgentChatMotion copyWith({
    Duration? fast,
    Duration? base,
    Duration? emphasis,
    Curve? enterCurve,
    Curve? exitCurve,
    Curve? standardCurve,
  }) {
    return AgentChatMotion(
      fast: fast ?? this.fast,
      base: base ?? this.base,
      emphasis: emphasis ?? this.emphasis,
      enterCurve: enterCurve ?? this.enterCurve,
      exitCurve: exitCurve ?? this.exitCurve,
      standardCurve: standardCurve ?? this.standardCurve,
    );
  }

  /// Interpolates towards [other]; curves switch at the midpoint.
  AgentChatMotion lerpTo(AgentChatMotion? other, double t) {
    if (other == null || t == 0) return this;
    if (t == 1) return other;
    return AgentChatMotion(
      fast: _lerpDuration(fast, other.fast, t),
      base: _lerpDuration(base, other.base, t),
      emphasis: _lerpDuration(emphasis, other.emphasis, t),
      enterCurve: t < 0.5 ? enterCurve : other.enterCurve,
      exitCurve: t < 0.5 ? exitCurve : other.exitCurve,
      standardCurve: t < 0.5 ? standardCurve : other.standardCurve,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is AgentChatMotion &&
        fast == other.fast &&
        base == other.base &&
        emphasis == other.emphasis &&
        enterCurve == other.enterCurve &&
        exitCurve == other.exitCurve &&
        standardCurve == other.standardCurve;
  }

  @override
  int get hashCode => Object.hashAll([
    fast,
    base,
    emphasis,
    enterCurve,
    exitCurve,
    standardCurve,
  ]);
}

/// The three scheme-derived container/on pairs action tiles rotate through.
@immutable
class ActionToneColors {
  /// Creates the rotating set of action tones.
  const ActionToneColors({
    required this.primarySurface,
    required this.primaryOn,
    required this.secondarySurface,
    required this.secondaryOn,
    required this.tertiarySurface,
    required this.tertiaryOn,
  });

  /// Container color of the first tone.
  final Color primarySurface;

  /// Foreground on [primarySurface].
  final Color primaryOn;

  /// Container color of the second tone.
  final Color secondarySurface;

  /// Foreground on [secondarySurface].
  final Color secondaryOn;

  /// Container color of the third tone.
  final Color tertiarySurface;

  /// Foreground on [tertiarySurface].
  final Color tertiaryOn;

  /// Container color of the tone [index] rotates to.
  Color surfaceFor(int index) {
    return switch (index % 3) {
      1 => secondarySurface,
      2 => tertiarySurface,
      _ => primarySurface,
    };
  }

  /// Foreground color paired with [surfaceFor].
  Color onFor(int index) {
    return switch (index % 3) {
      1 => secondaryOn,
      2 => tertiaryOn,
      _ => primaryOn,
    };
  }

  /// Returns a copy with the given fields replaced.
  ActionToneColors copyWith({
    Color? primarySurface,
    Color? primaryOn,
    Color? secondarySurface,
    Color? secondaryOn,
    Color? tertiarySurface,
    Color? tertiaryOn,
  }) {
    return ActionToneColors(
      primarySurface: primarySurface ?? this.primarySurface,
      primaryOn: primaryOn ?? this.primaryOn,
      secondarySurface: secondarySurface ?? this.secondarySurface,
      secondaryOn: secondaryOn ?? this.secondaryOn,
      tertiarySurface: tertiarySurface ?? this.tertiarySurface,
      tertiaryOn: tertiaryOn ?? this.tertiaryOn,
    );
  }

  /// Interpolates towards [other].
  ActionToneColors lerpTo(ActionToneColors? other, double t) {
    if (other == null || t == 0) return this;
    if (t == 1) return other;
    return ActionToneColors(
      primarySurface: Color.lerp(primarySurface, other.primarySurface, t)!,
      primaryOn: Color.lerp(primaryOn, other.primaryOn, t)!,
      secondarySurface: Color.lerp(
        secondarySurface,
        other.secondarySurface,
        t,
      )!,
      secondaryOn: Color.lerp(secondaryOn, other.secondaryOn, t)!,
      tertiarySurface: Color.lerp(tertiarySurface, other.tertiarySurface, t)!,
      tertiaryOn: Color.lerp(tertiaryOn, other.tertiaryOn, t)!,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ActionToneColors &&
        primarySurface == other.primarySurface &&
        primaryOn == other.primaryOn &&
        secondarySurface == other.secondarySurface &&
        secondaryOn == other.secondaryOn &&
        tertiarySurface == other.tertiarySurface &&
        tertiaryOn == other.tertiaryOn;
  }

  @override
  int get hashCode => Object.hashAll([
    primarySurface,
    primaryOn,
    secondarySurface,
    secondaryOn,
    tertiarySurface,
    tertiaryOn,
  ]);
}

/// Visual style for one framed block of the chat.
///
/// The action block and the confirmation block each take one of these. A block
/// draws a background, a 1 dp border, a corner radius, inner padding, or no
/// container at all with [ChatBlockStyle.plain]. Content is never clipped to
/// the rounded corners.
@immutable
class ChatBlockStyle {
  /// Creates a block style that draws its container.
  ///
  /// Every field is optional. Unset fields resolve to today's values (the old
  /// card settings, then the defaults).
  const ChatBlockStyle({
    this.backgroundColor,
    this.borderColor,
    this.borderRadius,
    this.padding,
  }) : isPlain = false;

  /// Creates a block style with no container: no background, no border and no
  /// shadow. [padding] still applies, so content stands where it stood with a
  /// container of the same padding.
  const ChatBlockStyle.plain({this.padding})
    : backgroundColor = null,
      borderColor = null,
      borderRadius = null,
      isPlain = true;

  const ChatBlockStyle._({
    this.backgroundColor,
    this.borderColor,
    this.borderRadius,
    this.padding,
    required this.isPlain,
  });

  /// Fill behind the block's content.
  final Color? backgroundColor;

  /// Color of the block's 1 dp border. Transparent removes the border.
  final Color? borderColor;

  /// Corner radius of the block's frame.
  final BorderRadiusGeometry? borderRadius;

  /// Space between the block's edge and its content.
  final EdgeInsetsGeometry? padding;

  /// False by default; true only from [ChatBlockStyle.plain].
  ///
  /// A plain block wins over any background, border or radius set later
  /// through [copyWith].
  final bool isPlain;

  /// Returns a copy with the given fields replaced. [isPlain] is preserved.
  ChatBlockStyle copyWith({
    Color? backgroundColor,
    Color? borderColor,
    BorderRadiusGeometry? borderRadius,
    EdgeInsetsGeometry? padding,
  }) {
    return ChatBlockStyle._(
      backgroundColor: backgroundColor ?? this.backgroundColor,
      borderColor: borderColor ?? this.borderColor,
      borderRadius: borderRadius ?? this.borderRadius,
      padding: padding ?? this.padding,
      isPlain: isPlain,
    );
  }

  /// Interpolates towards [other].
  ///
  /// Each field interpolates when both sides set it, otherwise it switches at
  /// the midpoint. [isPlain] switches at the midpoint.
  ChatBlockStyle lerpTo(ChatBlockStyle? other, double t) {
    if (other == null || t == 0) return this;
    if (t == 1) return other;
    return ChatBlockStyle._(
      backgroundColor: backgroundColor != null && other.backgroundColor != null
          ? Color.lerp(backgroundColor, other.backgroundColor, t)
          : (t < 0.5 ? backgroundColor : other.backgroundColor),
      borderColor: borderColor != null && other.borderColor != null
          ? Color.lerp(borderColor, other.borderColor, t)
          : (t < 0.5 ? borderColor : other.borderColor),
      borderRadius: borderRadius != null && other.borderRadius != null
          ? BorderRadiusGeometry.lerp(borderRadius, other.borderRadius, t)
          : (t < 0.5 ? borderRadius : other.borderRadius),
      padding: padding != null && other.padding != null
          ? EdgeInsetsGeometry.lerp(padding, other.padding, t)
          : (t < 0.5 ? padding : other.padding),
      isPlain: t < 0.5 ? isPlain : other.isPlain,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ChatBlockStyle &&
        backgroundColor == other.backgroundColor &&
        borderColor == other.borderColor &&
        borderRadius == other.borderRadius &&
        padding == other.padding &&
        isPlain == other.isPlain;
  }

  @override
  int get hashCode => Object.hashAll([
    backgroundColor,
    borderColor,
    borderRadius,
    padding,
    isPlain,
  ]);
}

/// How the confirmation's accept and reject buttons are arranged.
enum ConfirmationButtonsLayout {
  /// Side by side, accept first in the reading direction. The default.
  sideBySide,

  /// One above the other, accept on top, natural width at the start side.
  stacked,

  /// Side by side, each button sharing the width equally.
  fullWidth,
}

/// Visual settings for the confirmation's two decision buttons.
///
/// Each button gets a platform [ButtonStyle]. The kit still draws the buttons
/// and owns their text, order and the decision. A style's `backgroundBuilder`
/// and `foregroundBuilder` are not applied, so it cannot replace the label,
/// and its disabled-state values are not read, so a decided button keeps its
/// enabled look dimmed and cannot hide itself.
@immutable
class ConfirmationButtonsStyle {
  /// Creates button settings. Unset fields keep today's buttons and layout.
  const ConfirmationButtonsStyle({this.accept, this.reject, this.layout});

  /// Style of the accept button.
  final ButtonStyle? accept;

  /// Style of the reject button.
  final ButtonStyle? reject;

  /// Arrangement of the two buttons; null means [ConfirmationButtonsLayout.sideBySide].
  final ConfirmationButtonsLayout? layout;

  /// Returns a copy with the given fields replaced.
  ConfirmationButtonsStyle copyWith({
    ButtonStyle? accept,
    ButtonStyle? reject,
    ConfirmationButtonsLayout? layout,
  }) {
    return ConfirmationButtonsStyle(
      accept: accept ?? this.accept,
      reject: reject ?? this.reject,
      layout: layout ?? this.layout,
    );
  }

  /// Interpolates towards [other].
  ///
  /// A button style uses [ButtonStyle.lerp] when both sides set it, otherwise
  /// it switches at the midpoint; [layout] switches at the midpoint.
  ConfirmationButtonsStyle lerpTo(ConfirmationButtonsStyle? other, double t) {
    if (other == null || t == 0) return this;
    if (t == 1) return other;
    return ConfirmationButtonsStyle(
      accept: accept != null && other.accept != null
          ? (ButtonStyle.lerp(accept, other.accept, t) ??
                (t < 0.5 ? accept : other.accept))
          : (t < 0.5 ? accept : other.accept),
      reject: reject != null && other.reject != null
          ? (ButtonStyle.lerp(reject, other.reject, t) ??
                (t < 0.5 ? reject : other.reject))
          : (t < 0.5 ? reject : other.reject),
      layout: t < 0.5 ? layout : other.layout,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ConfirmationButtonsStyle &&
        accept == other.accept &&
        reject == other.reject &&
        layout == other.layout;
  }

  @override
  int get hashCode => Object.hash(accept, reject, layout);
}

/// Visual settings for the assistant chat.
///
/// Every field is optional. [AgentChatTheme.of] fills anything unset from the
/// widget theme, then the [ThemeData] extension, then the ambient
/// [ColorScheme] and [TextTheme].
@immutable
class AgentChatTheme extends ThemeExtension<AgentChatTheme> {
  /// Creates a theme. Unset fields stay unset until [of] resolves them.
  const AgentChatTheme({
    this.userBubbleColor,
    this.userTextColor,
    this.assistantBubbleColor,
    this.assistantTextColor,
    @Deprecated(
      'Use actionBlock.backgroundColor, confirmationBlock.backgroundColor or statusWaitingSurface instead; removed in a later release.',
    )
    this.cardColor,
    @Deprecated(
      'Use confirmationButtons.accept or statusRunningSurface instead; removed in a later release.',
    )
    this.acceptColor,
    @Deprecated(
      'Use confirmationButtons.reject or statusWaitingSurface instead; removed in a later release.',
    )
    this.rejectColor,
    this.thinkingColor,
    this.statusForegroundColor,
    this.errorColor,
    this.budgetColor,
    this.messageStyle,
    this.labelStyle,
    this.captionStyle,
    this.bubbleShape,
    @Deprecated(
      'Use actionBlock.borderColor, actionBlock.borderRadius, confirmationBlock.borderColor or confirmationBlock.borderRadius instead; removed in a later release.',
    )
    this.cardShape,
    this.chipShape,
    this.composerDecoration,
    this.padding,
    this.gap,
    this.statusErrorSurface,
    this.statusErrorOn,
    this.statusBudgetSurface,
    this.statusBudgetOn,
    this.statusAuthSurface,
    this.statusAuthOn,
    this.hairlineColor,
    this.actionToneColors,
    this.avatarBackground,
    this.avatarForeground,
    this.codeBackground,
    this.jumpSurface,
    this.jumpOn,
    this.tailRadius,
    @Deprecated(
      'Use confirmationBlock.borderColor or confirmationBlock.borderRadius instead; removed in a later release.',
    )
    this.confirmationShape,
    this.statusShape,
    this.actionTileShape,
    this.bubblePadding,
    @Deprecated(
      'Use confirmationBlock.padding instead; removed in a later release.',
    )
    this.cardPadding,
    this.chipPadding,
    this.composerPadding,
    this.statusPadding,
    this.tightGap,
    this.maxContentWidth,
    this.bubbleMaxWidth,
    this.confirmationElevation,
    this.statusElevation,
    this.jumpElevation,
    this.shadowColor,
    this.titleStyle,
    this.bodyStyle,
    this.codeStyle,
    this.emptyTitleStyle,
    this.motion,
    this.respectDisableAnimations,
    this.actionBlock,
    this.confirmationBlock,
    this.confirmationButtons,
    this.statusRunningSurface,
    this.statusWaitingSurface,
    this.statusWaitingOn,
    this.statusRowBorderRadius,
  });

  /// Bubble behind the user's message.
  final Color? userBubbleColor;

  /// Text on the user bubble.
  final Color? userTextColor;

  /// Bubble behind the assistant's message.
  final Color? assistantBubbleColor;

  /// Text on the assistant bubble.
  final Color? assistantTextColor;

  /// Surface of action and confirmation cards.
  @Deprecated(
    'Use actionBlock.backgroundColor, confirmationBlock.backgroundColor or statusWaitingSurface instead; removed in a later release.',
  )
  final Color? cardColor;

  /// Color of the accept control.
  @Deprecated(
    'Use confirmationButtons.accept or statusRunningSurface instead; removed in a later release.',
  )
  final Color? acceptColor;

  /// Color of the reject control.
  @Deprecated(
    'Use confirmationButtons.reject or statusWaitingSurface instead; removed in a later release.',
  )
  final Color? rejectColor;

  /// Banner color while the assistant is thinking.
  final Color? thinkingColor;

  /// Foreground for the routine presence row's label and typing dots when it
  /// renders on a full-tone surface (thinking, responding, running action,
  /// and the held action-finished line). Ignored on the awaiting-confirmation
  /// row, which renders on a light tint and keeps [labelStyle]'s color so a
  /// light token value cannot wash it out. Unset fields fall back to
  /// [labelStyle]'s color, then the ambient ColorScheme's onSurface.
  final Color? statusForegroundColor;

  /// Banner color for an error.
  final Color? errorColor;

  /// Banner color when the budget is exhausted.
  final Color? budgetColor;

  /// Style for message text.
  final TextStyle? messageStyle;

  /// Style for titles and control labels.
  final TextStyle? labelStyle;

  /// Style for secondary notes.
  final TextStyle? captionStyle;

  /// Shape of message bubbles.
  final ShapeBorder? bubbleShape;

  /// Shape of cards.
  @Deprecated(
    'Use actionBlock.borderColor, actionBlock.borderRadius, confirmationBlock.borderColor or confirmationBlock.borderRadius instead; removed in a later release.',
  )
  final ShapeBorder? cardShape;

  /// Shape of quick-reply chips.
  final ShapeBorder? chipShape;

  /// Decoration of the message field.
  final InputDecoration? composerDecoration;

  /// Padding inside the chat.
  final EdgeInsetsGeometry? padding;

  /// Space between transcript rows.
  final double? gap;

  /// Surface of the error status strip.
  final Color? statusErrorSurface;

  /// Foreground on [statusErrorSurface].
  final Color? statusErrorOn;

  /// Surface of the budget-exhausted status strip.
  final Color? statusBudgetSurface;

  /// Foreground on [statusBudgetSurface].
  final Color? statusBudgetOn;

  /// Surface of the signed-out status strip.
  final Color? statusAuthSurface;

  /// Foreground on [statusAuthSurface].
  final Color? statusAuthOn;

  /// Color of hairline borders on chips and cards.
  final Color? hairlineColor;

  /// Container/on pairs action tiles rotate through.
  final ActionToneColors? actionToneColors;

  /// Background behind an avatar glyph.
  final Color? avatarBackground;

  /// Foreground of an avatar glyph.
  final Color? avatarForeground;

  /// Background behind code snippets.
  final Color? codeBackground;

  /// Surface of the jump-to-latest pill.
  final Color? jumpSurface;

  /// Foreground on [jumpSurface].
  final Color? jumpOn;

  /// Radius the bubble tail corner drops to.
  final double? tailRadius;

  /// Shape of the confirmation card.
  @Deprecated(
    'Use confirmationBlock.borderColor or confirmationBlock.borderRadius instead; removed in a later release.',
  )
  final ShapeBorder? confirmationShape;

  /// Shape of the status strip.
  final ShapeBorder? statusShape;

  /// Shape of an action tile.
  final ShapeBorder? actionTileShape;

  /// Padding inside a message bubble.
  final EdgeInsetsGeometry? bubblePadding;

  /// Padding inside a card.
  @Deprecated(
    'Use confirmationBlock.padding instead; removed in a later release.',
  )
  final EdgeInsetsGeometry? cardPadding;

  /// Padding inside a quick-reply chip.
  final EdgeInsetsGeometry? chipPadding;

  /// Padding around the composer.
  final EdgeInsetsGeometry? composerPadding;

  /// Padding inside the status strip.
  final EdgeInsetsGeometry? statusPadding;

  /// Space between rows inside one time group.
  final double? tightGap;

  /// Width the transcript clamps to on wide viewports.
  final double? maxContentWidth;

  /// Width a single bubble never exceeds.
  final double? bubbleMaxWidth;

  /// Elevation of the confirmation card.
  final double? confirmationElevation;

  /// Elevation of the status strip.
  final double? statusElevation;

  /// Elevation of the jump-to-latest pill.
  final double? jumpElevation;

  /// Color of elevation shadows on floating surfaces.
  final Color? shadowColor;

  /// Style for card and section titles.
  final TextStyle? titleStyle;

  /// Style for body copy inside cards.
  final TextStyle? bodyStyle;

  /// Style for code snippets.
  final TextStyle? codeStyle;

  /// Style for the empty-state title.
  final TextStyle? emptyTitleStyle;

  /// Motion tokens for animated affordances.
  final AgentChatMotion? motion;

  /// Whether `disableAnimations` gates motion; false lets hosts opt out.
  final bool? respectDisableAnimations;

  /// Style of the block holding live action groups and restored actions.
  final ChatBlockStyle? actionBlock;

  /// Style of the block holding the confirmation card.
  final ChatBlockStyle? confirmationBlock;

  /// Styles and arrangement of the confirmation's accept and reject buttons.
  final ConfirmationButtonsStyle? confirmationButtons;

  /// Background of the running status row and the held finished line.
  final Color? statusRunningSurface;

  /// Background of the waiting status row.
  final Color? statusWaitingSurface;

  /// Text and dot color of the waiting status row.
  final Color? statusWaitingOn;

  /// Corner radius of the thinking, responding, running and waiting rows.
  final BorderRadiusGeometry? statusRowBorderRadius;

  /// Applies [theme] as the widget `theme:` argument read by [of].
  ///
  /// Fields set here win over a [AgentChatTheme] on [ThemeData.extensions].
  static Widget wrap({required AgentChatTheme theme, required Widget child}) {
    return _AgentChatThemeOverride(theme: theme, child: child);
  }

  /// Resolves the chat theme for [context].
  ///
  /// Order: the [wrap] argument, then the [ThemeData] extension, then defaults
  /// derived from the ambient [ColorScheme] and [TextTheme].
  static AgentChatTheme of(BuildContext context) {
    final theme = Theme.of(context);
    final override = context
        .dependOnInheritedWidgetOfExactType<_AgentChatThemeOverride>();
    return _resolve(theme, override?.theme, theme.extension<AgentChatTheme>());
  }

  @override
  AgentChatTheme copyWith({
    Color? userBubbleColor,
    Color? userTextColor,
    Color? assistantBubbleColor,
    Color? assistantTextColor,
    @Deprecated(
      'Use actionBlock.backgroundColor, confirmationBlock.backgroundColor or statusWaitingSurface instead; removed in a later release.',
    )
    Color? cardColor,
    @Deprecated(
      'Use confirmationButtons.accept or statusRunningSurface instead; removed in a later release.',
    )
    Color? acceptColor,
    @Deprecated(
      'Use confirmationButtons.reject or statusWaitingSurface instead; removed in a later release.',
    )
    Color? rejectColor,
    Color? thinkingColor,
    Color? statusForegroundColor,
    Color? errorColor,
    Color? budgetColor,
    TextStyle? messageStyle,
    TextStyle? labelStyle,
    TextStyle? captionStyle,
    ShapeBorder? bubbleShape,
    @Deprecated(
      'Use actionBlock.borderColor, actionBlock.borderRadius, confirmationBlock.borderColor or confirmationBlock.borderRadius instead; removed in a later release.',
    )
    ShapeBorder? cardShape,
    ShapeBorder? chipShape,
    InputDecoration? composerDecoration,
    EdgeInsetsGeometry? padding,
    double? gap,
    Color? statusErrorSurface,
    Color? statusErrorOn,
    Color? statusBudgetSurface,
    Color? statusBudgetOn,
    Color? statusAuthSurface,
    Color? statusAuthOn,
    Color? hairlineColor,
    ActionToneColors? actionToneColors,
    Color? avatarBackground,
    Color? avatarForeground,
    Color? codeBackground,
    Color? jumpSurface,
    Color? jumpOn,
    double? tailRadius,
    @Deprecated(
      'Use confirmationBlock.borderColor or confirmationBlock.borderRadius instead; removed in a later release.',
    )
    ShapeBorder? confirmationShape,
    ShapeBorder? statusShape,
    ShapeBorder? actionTileShape,
    EdgeInsetsGeometry? bubblePadding,
    @Deprecated(
      'Use confirmationBlock.padding instead; removed in a later release.',
    )
    EdgeInsetsGeometry? cardPadding,
    EdgeInsetsGeometry? chipPadding,
    EdgeInsetsGeometry? composerPadding,
    EdgeInsetsGeometry? statusPadding,
    double? tightGap,
    double? maxContentWidth,
    double? bubbleMaxWidth,
    double? confirmationElevation,
    double? statusElevation,
    double? jumpElevation,
    Color? shadowColor,
    TextStyle? titleStyle,
    TextStyle? bodyStyle,
    TextStyle? codeStyle,
    TextStyle? emptyTitleStyle,
    AgentChatMotion? motion,
    bool? respectDisableAnimations,
    ChatBlockStyle? actionBlock,
    ChatBlockStyle? confirmationBlock,
    ConfirmationButtonsStyle? confirmationButtons,
    Color? statusRunningSurface,
    Color? statusWaitingSurface,
    Color? statusWaitingOn,
    BorderRadiusGeometry? statusRowBorderRadius,
  }) {
    return AgentChatTheme(
      userBubbleColor: userBubbleColor ?? this.userBubbleColor,
      userTextColor: userTextColor ?? this.userTextColor,
      assistantBubbleColor: assistantBubbleColor ?? this.assistantBubbleColor,
      assistantTextColor: assistantTextColor ?? this.assistantTextColor,
      cardColor: cardColor ?? this.cardColor,
      acceptColor: acceptColor ?? this.acceptColor,
      rejectColor: rejectColor ?? this.rejectColor,
      thinkingColor: thinkingColor ?? this.thinkingColor,
      statusForegroundColor:
          statusForegroundColor ?? this.statusForegroundColor,
      errorColor: errorColor ?? this.errorColor,
      budgetColor: budgetColor ?? this.budgetColor,
      messageStyle: messageStyle ?? this.messageStyle,
      labelStyle: labelStyle ?? this.labelStyle,
      captionStyle: captionStyle ?? this.captionStyle,
      bubbleShape: bubbleShape ?? this.bubbleShape,
      cardShape: cardShape ?? this.cardShape,
      chipShape: chipShape ?? this.chipShape,
      composerDecoration: composerDecoration ?? this.composerDecoration,
      padding: padding ?? this.padding,
      gap: gap ?? this.gap,
      statusErrorSurface: statusErrorSurface ?? this.statusErrorSurface,
      statusErrorOn: statusErrorOn ?? this.statusErrorOn,
      statusBudgetSurface: statusBudgetSurface ?? this.statusBudgetSurface,
      statusBudgetOn: statusBudgetOn ?? this.statusBudgetOn,
      statusAuthSurface: statusAuthSurface ?? this.statusAuthSurface,
      statusAuthOn: statusAuthOn ?? this.statusAuthOn,
      hairlineColor: hairlineColor ?? this.hairlineColor,
      actionToneColors: actionToneColors ?? this.actionToneColors,
      avatarBackground: avatarBackground ?? this.avatarBackground,
      avatarForeground: avatarForeground ?? this.avatarForeground,
      codeBackground: codeBackground ?? this.codeBackground,
      jumpSurface: jumpSurface ?? this.jumpSurface,
      jumpOn: jumpOn ?? this.jumpOn,
      tailRadius: tailRadius ?? this.tailRadius,
      confirmationShape: confirmationShape ?? this.confirmationShape,
      statusShape: statusShape ?? this.statusShape,
      actionTileShape: actionTileShape ?? this.actionTileShape,
      bubblePadding: bubblePadding ?? this.bubblePadding,
      cardPadding: cardPadding ?? this.cardPadding,
      chipPadding: chipPadding ?? this.chipPadding,
      composerPadding: composerPadding ?? this.composerPadding,
      statusPadding: statusPadding ?? this.statusPadding,
      tightGap: tightGap ?? this.tightGap,
      maxContentWidth: maxContentWidth ?? this.maxContentWidth,
      bubbleMaxWidth: bubbleMaxWidth ?? this.bubbleMaxWidth,
      confirmationElevation:
          confirmationElevation ?? this.confirmationElevation,
      statusElevation: statusElevation ?? this.statusElevation,
      jumpElevation: jumpElevation ?? this.jumpElevation,
      shadowColor: shadowColor ?? this.shadowColor,
      titleStyle: titleStyle ?? this.titleStyle,
      bodyStyle: bodyStyle ?? this.bodyStyle,
      codeStyle: codeStyle ?? this.codeStyle,
      emptyTitleStyle: emptyTitleStyle ?? this.emptyTitleStyle,
      motion: motion ?? this.motion,
      respectDisableAnimations:
          respectDisableAnimations ?? this.respectDisableAnimations,
      actionBlock: actionBlock ?? this.actionBlock,
      confirmationBlock: confirmationBlock ?? this.confirmationBlock,
      confirmationButtons: confirmationButtons ?? this.confirmationButtons,
      statusRunningSurface: statusRunningSurface ?? this.statusRunningSurface,
      statusWaitingSurface: statusWaitingSurface ?? this.statusWaitingSurface,
      statusWaitingOn: statusWaitingOn ?? this.statusWaitingOn,
      statusRowBorderRadius:
          statusRowBorderRadius ?? this.statusRowBorderRadius,
    );
  }

  @override
  AgentChatTheme lerp(covariant AgentChatTheme? other, double t) {
    if (other == null || t == 0) return this;
    if (t == 1) return other;
    return AgentChatTheme(
      userBubbleColor: Color.lerp(userBubbleColor, other.userBubbleColor, t),
      userTextColor: Color.lerp(userTextColor, other.userTextColor, t),
      assistantBubbleColor: Color.lerp(
        assistantBubbleColor,
        other.assistantBubbleColor,
        t,
      ),
      assistantTextColor: Color.lerp(
        assistantTextColor,
        other.assistantTextColor,
        t,
      ),
      cardColor: Color.lerp(cardColor, other.cardColor, t),
      acceptColor: Color.lerp(acceptColor, other.acceptColor, t),
      rejectColor: Color.lerp(rejectColor, other.rejectColor, t),
      thinkingColor: Color.lerp(thinkingColor, other.thinkingColor, t),
      statusForegroundColor: Color.lerp(
        statusForegroundColor,
        other.statusForegroundColor,
        t,
      ),
      errorColor: Color.lerp(errorColor, other.errorColor, t),
      budgetColor: Color.lerp(budgetColor, other.budgetColor, t),
      messageStyle: TextStyle.lerp(messageStyle, other.messageStyle, t),
      labelStyle: TextStyle.lerp(labelStyle, other.labelStyle, t),
      captionStyle: TextStyle.lerp(captionStyle, other.captionStyle, t),
      bubbleShape: ShapeBorder.lerp(bubbleShape, other.bubbleShape, t),
      cardShape: ShapeBorder.lerp(cardShape, other.cardShape, t),
      chipShape: ShapeBorder.lerp(chipShape, other.chipShape, t),
      composerDecoration: t < 0.5
          ? composerDecoration
          : other.composerDecoration,
      padding: EdgeInsetsGeometry.lerp(padding, other.padding, t),
      gap: lerpDouble(gap, other.gap, t),
      statusErrorSurface: Color.lerp(
        statusErrorSurface,
        other.statusErrorSurface,
        t,
      ),
      statusErrorOn: Color.lerp(statusErrorOn, other.statusErrorOn, t),
      statusBudgetSurface: Color.lerp(
        statusBudgetSurface,
        other.statusBudgetSurface,
        t,
      ),
      statusBudgetOn: Color.lerp(statusBudgetOn, other.statusBudgetOn, t),
      statusAuthSurface: Color.lerp(
        statusAuthSurface,
        other.statusAuthSurface,
        t,
      ),
      statusAuthOn: Color.lerp(statusAuthOn, other.statusAuthOn, t),
      hairlineColor: Color.lerp(hairlineColor, other.hairlineColor, t),
      actionToneColors:
          actionToneColors == null || other.actionToneColors == null
          ? (t < 0.5 ? actionToneColors : other.actionToneColors)
          : actionToneColors!.lerpTo(other.actionToneColors, t),
      avatarBackground: Color.lerp(avatarBackground, other.avatarBackground, t),
      avatarForeground: Color.lerp(avatarForeground, other.avatarForeground, t),
      codeBackground: Color.lerp(codeBackground, other.codeBackground, t),
      jumpSurface: Color.lerp(jumpSurface, other.jumpSurface, t),
      jumpOn: Color.lerp(jumpOn, other.jumpOn, t),
      tailRadius: lerpDouble(tailRadius, other.tailRadius, t),
      confirmationShape: ShapeBorder.lerp(
        confirmationShape,
        other.confirmationShape,
        t,
      ),
      statusShape: ShapeBorder.lerp(statusShape, other.statusShape, t),
      actionTileShape: ShapeBorder.lerp(
        actionTileShape,
        other.actionTileShape,
        t,
      ),
      bubblePadding: EdgeInsetsGeometry.lerp(
        bubblePadding,
        other.bubblePadding,
        t,
      ),
      cardPadding: EdgeInsetsGeometry.lerp(cardPadding, other.cardPadding, t),
      chipPadding: EdgeInsetsGeometry.lerp(chipPadding, other.chipPadding, t),
      composerPadding: EdgeInsetsGeometry.lerp(
        composerPadding,
        other.composerPadding,
        t,
      ),
      statusPadding: EdgeInsetsGeometry.lerp(
        statusPadding,
        other.statusPadding,
        t,
      ),
      tightGap: lerpDouble(tightGap, other.tightGap, t),
      maxContentWidth: lerpDouble(maxContentWidth, other.maxContentWidth, t),
      bubbleMaxWidth: lerpDouble(bubbleMaxWidth, other.bubbleMaxWidth, t),
      confirmationElevation: lerpDouble(
        confirmationElevation,
        other.confirmationElevation,
        t,
      ),
      statusElevation: lerpDouble(statusElevation, other.statusElevation, t),
      jumpElevation: lerpDouble(jumpElevation, other.jumpElevation, t),
      shadowColor: Color.lerp(shadowColor, other.shadowColor, t),
      titleStyle: TextStyle.lerp(titleStyle, other.titleStyle, t),
      bodyStyle: TextStyle.lerp(bodyStyle, other.bodyStyle, t),
      codeStyle: TextStyle.lerp(codeStyle, other.codeStyle, t),
      emptyTitleStyle: TextStyle.lerp(
        emptyTitleStyle,
        other.emptyTitleStyle,
        t,
      ),
      motion: motion == null || other.motion == null
          ? (t < 0.5 ? motion : other.motion)
          : motion!.lerpTo(other.motion, t),
      respectDisableAnimations: t < 0.5
          ? respectDisableAnimations
          : other.respectDisableAnimations,
      actionBlock: actionBlock == null || other.actionBlock == null
          ? (t < 0.5 ? actionBlock : other.actionBlock)
          : actionBlock!.lerpTo(other.actionBlock, t),
      confirmationBlock:
          confirmationBlock == null || other.confirmationBlock == null
          ? (t < 0.5 ? confirmationBlock : other.confirmationBlock)
          : confirmationBlock!.lerpTo(other.confirmationBlock, t),
      confirmationButtons:
          confirmationButtons == null || other.confirmationButtons == null
          ? (t < 0.5 ? confirmationButtons : other.confirmationButtons)
          : confirmationButtons!.lerpTo(other.confirmationButtons, t),
      statusRunningSurface: Color.lerp(
        statusRunningSurface,
        other.statusRunningSurface,
        t,
      ),
      statusWaitingSurface: Color.lerp(
        statusWaitingSurface,
        other.statusWaitingSurface,
        t,
      ),
      statusWaitingOn: Color.lerp(statusWaitingOn, other.statusWaitingOn, t),
      statusRowBorderRadius: BorderRadiusGeometry.lerp(
        statusRowBorderRadius,
        other.statusRowBorderRadius,
        t,
      ),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is AgentChatTheme &&
        userBubbleColor == other.userBubbleColor &&
        userTextColor == other.userTextColor &&
        assistantBubbleColor == other.assistantBubbleColor &&
        assistantTextColor == other.assistantTextColor &&
        cardColor == other.cardColor &&
        acceptColor == other.acceptColor &&
        rejectColor == other.rejectColor &&
        thinkingColor == other.thinkingColor &&
        statusForegroundColor == other.statusForegroundColor &&
        errorColor == other.errorColor &&
        budgetColor == other.budgetColor &&
        messageStyle == other.messageStyle &&
        labelStyle == other.labelStyle &&
        captionStyle == other.captionStyle &&
        bubbleShape == other.bubbleShape &&
        cardShape == other.cardShape &&
        chipShape == other.chipShape &&
        composerDecoration == other.composerDecoration &&
        padding == other.padding &&
        gap == other.gap &&
        statusErrorSurface == other.statusErrorSurface &&
        statusErrorOn == other.statusErrorOn &&
        statusBudgetSurface == other.statusBudgetSurface &&
        statusBudgetOn == other.statusBudgetOn &&
        statusAuthSurface == other.statusAuthSurface &&
        statusAuthOn == other.statusAuthOn &&
        hairlineColor == other.hairlineColor &&
        actionToneColors == other.actionToneColors &&
        avatarBackground == other.avatarBackground &&
        avatarForeground == other.avatarForeground &&
        codeBackground == other.codeBackground &&
        jumpSurface == other.jumpSurface &&
        jumpOn == other.jumpOn &&
        tailRadius == other.tailRadius &&
        confirmationShape == other.confirmationShape &&
        statusShape == other.statusShape &&
        actionTileShape == other.actionTileShape &&
        bubblePadding == other.bubblePadding &&
        cardPadding == other.cardPadding &&
        chipPadding == other.chipPadding &&
        composerPadding == other.composerPadding &&
        statusPadding == other.statusPadding &&
        tightGap == other.tightGap &&
        maxContentWidth == other.maxContentWidth &&
        bubbleMaxWidth == other.bubbleMaxWidth &&
        confirmationElevation == other.confirmationElevation &&
        statusElevation == other.statusElevation &&
        jumpElevation == other.jumpElevation &&
        shadowColor == other.shadowColor &&
        titleStyle == other.titleStyle &&
        bodyStyle == other.bodyStyle &&
        codeStyle == other.codeStyle &&
        emptyTitleStyle == other.emptyTitleStyle &&
        motion == other.motion &&
        respectDisableAnimations == other.respectDisableAnimations &&
        actionBlock == other.actionBlock &&
        confirmationBlock == other.confirmationBlock &&
        confirmationButtons == other.confirmationButtons &&
        statusRunningSurface == other.statusRunningSurface &&
        statusWaitingSurface == other.statusWaitingSurface &&
        statusWaitingOn == other.statusWaitingOn &&
        statusRowBorderRadius == other.statusRowBorderRadius;
  }

  @override
  int get hashCode => Object.hashAll([
    userBubbleColor,
    userTextColor,
    assistantBubbleColor,
    assistantTextColor,
    cardColor,
    acceptColor,
    rejectColor,
    thinkingColor,
    statusForegroundColor,
    errorColor,
    budgetColor,
    messageStyle,
    labelStyle,
    captionStyle,
    bubbleShape,
    cardShape,
    chipShape,
    composerDecoration,
    padding,
    gap,
    statusErrorSurface,
    statusErrorOn,
    statusBudgetSurface,
    statusBudgetOn,
    statusAuthSurface,
    statusAuthOn,
    hairlineColor,
    actionToneColors,
    avatarBackground,
    avatarForeground,
    codeBackground,
    jumpSurface,
    jumpOn,
    tailRadius,
    confirmationShape,
    statusShape,
    actionTileShape,
    bubblePadding,
    cardPadding,
    chipPadding,
    composerPadding,
    statusPadding,
    tightGap,
    maxContentWidth,
    bubbleMaxWidth,
    confirmationElevation,
    statusElevation,
    jumpElevation,
    shadowColor,
    titleStyle,
    bodyStyle,
    codeStyle,
    emptyTitleStyle,
    motion,
    respectDisableAnimations,
    actionBlock,
    confirmationBlock,
    confirmationButtons,
    statusRunningSurface,
    statusWaitingSurface,
    statusWaitingOn,
    statusRowBorderRadius,
  ]);
}

class _AgentChatThemeOverride extends InheritedWidget {
  const _AgentChatThemeOverride({required this.theme, required super.child});

  final AgentChatTheme theme;

  @override
  bool updateShouldNotify(_AgentChatThemeOverride oldWidget) {
    return theme != oldWidget.theme;
  }
}

const ShapeBorder _bubbleShape = RoundedRectangleBorder(
  borderRadius: BorderRadiusDirectional.all(Radius.circular(20)),
);
const ShapeBorder _confirmationShape = RoundedRectangleBorder(
  borderRadius: BorderRadius.all(Radius.circular(20)),
);
const ShapeBorder _statusShape = RoundedRectangleBorder(
  borderRadius: BorderRadius.all(Radius.circular(16)),
);
const ShapeBorder _actionTileShape = RoundedRectangleBorder(
  borderRadius: BorderRadius.all(Radius.circular(10)),
);
const EdgeInsetsGeometry _bubblePadding = EdgeInsetsDirectional.symmetric(
  horizontal: 16,
  vertical: 10,
);
const EdgeInsetsGeometry _cardPadding = EdgeInsetsDirectional.symmetric(
  horizontal: 16,
  vertical: 12,
);
const EdgeInsetsGeometry _chipPadding = EdgeInsetsDirectional.symmetric(
  horizontal: 16,
);
const EdgeInsetsGeometry _composerPadding = EdgeInsetsDirectional.symmetric(
  horizontal: 16,
  vertical: 8,
);
const EdgeInsetsGeometry _statusPadding = EdgeInsetsDirectional.symmetric(
  horizontal: 16,
  vertical: 8,
);
const EdgeInsetsGeometry _padding = EdgeInsetsDirectional.symmetric(
  horizontal: 16,
  vertical: 8,
);
const TextStyle _codeStyle = TextStyle(
  fontFamily: 'monospace',
  fontSize: 13,
  height: 20 / 13,
);
const double _gap = 12;
const double _tailRadius = 6;
const double _tightGap = 2;
const double _maxContentWidth = 720;
const double _bubbleMaxWidth = 560;
const double _confirmationElevation = 1;
const double _statusElevation = 1;
const double _jumpElevation = 2;

OutlineInputBorder _composerBorder() {
  return OutlineInputBorder(
    borderRadius: BorderRadius.circular(28),
    borderSide: BorderSide.none,
  );
}

AgentChatTheme _resolve(
  ThemeData theme,
  AgentChatTheme? widgetTheme,
  AgentChatTheme? extensionTheme,
) {
  final scheme = theme.colorScheme;
  final text = theme.textTheme;
  return AgentChatTheme(
    userBubbleColor: _pick(
      widgetTheme?.userBubbleColor,
      extensionTheme?.userBubbleColor,
      scheme.primary,
    ),
    userTextColor: _pick(
      widgetTheme?.userTextColor,
      extensionTheme?.userTextColor,
      scheme.onPrimary,
    ),
    assistantBubbleColor: _pick(
      widgetTheme?.assistantBubbleColor,
      extensionTheme?.assistantBubbleColor,
      scheme.surfaceContainerHigh,
    ),
    assistantTextColor: _pick(
      widgetTheme?.assistantTextColor,
      extensionTheme?.assistantTextColor,
      scheme.onSurface,
    ),
    cardColor: _pick(
      widgetTheme?.cardColor,
      extensionTheme?.cardColor,
      scheme.surfaceContainerLow,
    ),
    acceptColor: _pick(
      widgetTheme?.acceptColor,
      extensionTheme?.acceptColor,
      scheme.primary,
    ),
    rejectColor: _pick(
      widgetTheme?.rejectColor,
      extensionTheme?.rejectColor,
      scheme.onSurface,
    ),
    thinkingColor: _pick(
      widgetTheme?.thinkingColor,
      extensionTheme?.thinkingColor,
      scheme.primary,
    ),
    // Unlike every other color field, the presence-row token has no scheme
    // default here: when unset it must stay null so the row's foreground
    // chain (token ?? labelStyle.color ?? onSurface) keeps labelStyle's
    // color and the unset appearance is byte-identical (spec FR-007).
    statusForegroundColor:
        widgetTheme?.statusForegroundColor ??
        extensionTheme?.statusForegroundColor,
    errorColor: _pick(
      widgetTheme?.errorColor,
      extensionTheme?.errorColor,
      scheme.error,
    ),
    budgetColor: _pick(
      widgetTheme?.budgetColor,
      extensionTheme?.budgetColor,
      scheme.tertiary,
    ),
    messageStyle: _pick(
      widgetTheme?.messageStyle,
      extensionTheme?.messageStyle,
      text.bodyLarge,
    ),
    labelStyle: _pick(
      widgetTheme?.labelStyle,
      extensionTheme?.labelStyle,
      text.labelLarge,
    ),
    captionStyle: _pick(
      widgetTheme?.captionStyle,
      extensionTheme?.captionStyle,
      text.bodySmall,
    ),
    bubbleShape: _pick(
      widgetTheme?.bubbleShape,
      extensionTheme?.bubbleShape,
      _bubbleShape,
    ),
    cardShape: _pick(
      widgetTheme?.cardShape,
      extensionTheme?.cardShape,
      RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    chipShape: _pick(
      widgetTheme?.chipShape,
      extensionTheme?.chipShape,
      StadiumBorder(side: BorderSide(color: scheme.outlineVariant)),
    ),
    composerDecoration: _pick(
      widgetTheme?.composerDecoration,
      extensionTheme?.composerDecoration,
      InputDecoration(
        filled: true,
        fillColor: scheme.surfaceContainerHigh,
        border: _composerBorder(),
        enabledBorder: _composerBorder(),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(28),
          borderSide: BorderSide(color: scheme.primary, width: 2),
        ),
      ),
    ),
    padding: _pick(widgetTheme?.padding, extensionTheme?.padding, _padding),
    gap: _pick(widgetTheme?.gap, extensionTheme?.gap, _gap),
    statusErrorSurface: _pick(
      widgetTheme?.statusErrorSurface,
      extensionTheme?.statusErrorSurface,
      scheme.errorContainer,
    ),
    statusErrorOn: _pick(
      widgetTheme?.statusErrorOn,
      extensionTheme?.statusErrorOn,
      scheme.onErrorContainer,
    ),
    statusBudgetSurface: _pick(
      widgetTheme?.statusBudgetSurface,
      extensionTheme?.statusBudgetSurface,
      scheme.tertiaryContainer,
    ),
    statusBudgetOn: _pick(
      widgetTheme?.statusBudgetOn,
      extensionTheme?.statusBudgetOn,
      scheme.onTertiaryContainer,
    ),
    statusAuthSurface: _pick(
      widgetTheme?.statusAuthSurface,
      extensionTheme?.statusAuthSurface,
      scheme.secondaryContainer,
    ),
    statusAuthOn: _pick(
      widgetTheme?.statusAuthOn,
      extensionTheme?.statusAuthOn,
      scheme.onSecondaryContainer,
    ),
    hairlineColor: _pick(
      widgetTheme?.hairlineColor,
      extensionTheme?.hairlineColor,
      scheme.outlineVariant,
    ),
    actionToneColors: _pick(
      widgetTheme?.actionToneColors,
      extensionTheme?.actionToneColors,
      ActionToneColors(
        primarySurface: scheme.primaryContainer,
        primaryOn: scheme.onPrimaryContainer,
        secondarySurface: scheme.secondaryContainer,
        secondaryOn: scheme.onSecondaryContainer,
        tertiarySurface: scheme.tertiaryContainer,
        tertiaryOn: scheme.onTertiaryContainer,
      ),
    ),
    avatarBackground: _pick(
      widgetTheme?.avatarBackground,
      extensionTheme?.avatarBackground,
      scheme.surfaceContainerHighest,
    ),
    avatarForeground: _pick(
      widgetTheme?.avatarForeground,
      extensionTheme?.avatarForeground,
      scheme.primary,
    ),
    codeBackground: _pick(
      widgetTheme?.codeBackground,
      extensionTheme?.codeBackground,
      scheme.surfaceContainer,
    ),
    jumpSurface: _pick(
      widgetTheme?.jumpSurface,
      extensionTheme?.jumpSurface,
      scheme.surfaceContainerHighest,
    ),
    jumpOn: _pick(
      widgetTheme?.jumpOn,
      extensionTheme?.jumpOn,
      scheme.onSurface,
    ),
    tailRadius: _pick(
      widgetTheme?.tailRadius,
      extensionTheme?.tailRadius,
      _tailRadius,
    ),
    // The confirmation card's radius-20 notch is a default, not an override:
    // a host that re-shapes `cardShape` expects every card — the confirmation
    // card included — to follow, so an unset `confirmationShape` inherits the
    // host's card shape instead of the derived notch.
    confirmationShape: _pick(
      widgetTheme?.confirmationShape,
      extensionTheme?.confirmationShape,
      widgetTheme?.cardShape ?? extensionTheme?.cardShape ?? _confirmationShape,
    ),
    statusShape: _pick(
      widgetTheme?.statusShape,
      extensionTheme?.statusShape,
      _statusShape,
    ),
    actionTileShape: _pick(
      widgetTheme?.actionTileShape,
      extensionTheme?.actionTileShape,
      _actionTileShape,
    ),
    bubblePadding: _pick(
      widgetTheme?.bubblePadding,
      extensionTheme?.bubblePadding,
      _bubblePadding,
    ),
    cardPadding: _pick(
      widgetTheme?.cardPadding,
      extensionTheme?.cardPadding,
      _cardPadding,
    ),
    chipPadding: _pick(
      widgetTheme?.chipPadding,
      extensionTheme?.chipPadding,
      _chipPadding,
    ),
    composerPadding: _pick(
      widgetTheme?.composerPadding,
      extensionTheme?.composerPadding,
      _composerPadding,
    ),
    statusPadding: _pick(
      widgetTheme?.statusPadding,
      extensionTheme?.statusPadding,
      _statusPadding,
    ),
    tightGap: _pick(widgetTheme?.tightGap, extensionTheme?.tightGap, _tightGap),
    maxContentWidth: _pick(
      widgetTheme?.maxContentWidth,
      extensionTheme?.maxContentWidth,
      _maxContentWidth,
    ),
    bubbleMaxWidth: _pick(
      widgetTheme?.bubbleMaxWidth,
      extensionTheme?.bubbleMaxWidth,
      _bubbleMaxWidth,
    ),
    confirmationElevation: _pick(
      widgetTheme?.confirmationElevation,
      extensionTheme?.confirmationElevation,
      _confirmationElevation,
    ),
    statusElevation: _pick(
      widgetTheme?.statusElevation,
      extensionTheme?.statusElevation,
      _statusElevation,
    ),
    jumpElevation: _pick(
      widgetTheme?.jumpElevation,
      extensionTheme?.jumpElevation,
      _jumpElevation,
    ),
    shadowColor: _pick(
      widgetTheme?.shadowColor,
      extensionTheme?.shadowColor,
      scheme.shadow,
    ),
    titleStyle: _pick(
      widgetTheme?.titleStyle,
      extensionTheme?.titleStyle,
      text.titleMedium,
    ),
    bodyStyle: _pick(
      widgetTheme?.bodyStyle,
      extensionTheme?.bodyStyle,
      text.bodyMedium,
    ),
    codeStyle: _pick(
      widgetTheme?.codeStyle,
      extensionTheme?.codeStyle,
      _codeStyle,
    ),
    emptyTitleStyle: _pick(
      widgetTheme?.emptyTitleStyle,
      extensionTheme?.emptyTitleStyle,
      text.headlineSmall,
    ),
    motion: _pick(
      widgetTheme?.motion,
      extensionTheme?.motion,
      const AgentChatMotion(),
    ),
    respectDisableAnimations: _pick(
      widgetTheme?.respectDisableAnimations,
      extensionTheme?.respectDisableAnimations,
      true,
    ),
    actionBlock: widgetTheme?.actionBlock ?? extensionTheme?.actionBlock,
    confirmationBlock:
        widgetTheme?.confirmationBlock ?? extensionTheme?.confirmationBlock,
    confirmationButtons:
        widgetTheme?.confirmationButtons ?? extensionTheme?.confirmationButtons,
    statusRunningSurface:
        widgetTheme?.statusRunningSurface ??
        extensionTheme?.statusRunningSurface,
    statusWaitingSurface:
        widgetTheme?.statusWaitingSurface ??
        extensionTheme?.statusWaitingSurface,
    statusWaitingOn:
        widgetTheme?.statusWaitingOn ?? extensionTheme?.statusWaitingOn,
    statusRowBorderRadius:
        widgetTheme?.statusRowBorderRadius ??
        extensionTheme?.statusRowBorderRadius,
  );
}

/// Values resolved once per build for the blocks, buttons and status row.
///
/// Internal to the view layer: hidden from the package export.
@immutable
class ResolvedChatStyles {
  /// Creates a set of resolved values.
  const ResolvedChatStyles({
    required this.actionBackground,
    required this.actionShape,
    required this.actionLivePadding,
    required this.actionRowPadding,
    required this.actionCardPadding,
    required this.confirmationBackground,
    required this.confirmationFrameShape,
    required this.confirmationPadding,
    required this.accept,
    required this.reject,
    required this.acceptLabelColor,
    required this.rejectLabelColor,
    required this.buttonsLayout,
    required this.statusRunning,
    required this.statusWaiting,
    required this.statusWaitingOn,
    required this.statusRowRadius,
  });

  /// Action block background; null when plain.
  final Color? actionBackground;

  /// Action block shape; null when plain.
  final ShapeBorder? actionShape;

  /// Action block padding for a live action group.
  final EdgeInsetsGeometry actionLivePadding;

  /// Action block padding for a restored row.
  final EdgeInsetsGeometry actionRowPadding;

  /// Action block padding for a restored result card.
  final EdgeInsetsGeometry actionCardPadding;

  /// Confirmation block background; null when plain.
  final Color? confirmationBackground;

  /// Confirmation block shape; null when plain.
  final ShapeBorder? confirmationFrameShape;

  /// Confirmation block padding.
  final EdgeInsetsGeometry confirmationPadding;

  /// Final accept button style.
  final ButtonStyle? accept;

  /// Final reject button style.
  final ButtonStyle? reject;

  /// Explicit accept label color, or null when the style owns it.
  final Color? acceptLabelColor;

  /// Explicit reject label color, or null when the style owns it.
  final Color? rejectLabelColor;

  /// Button arrangement; never null.
  final ConfirmationButtonsLayout buttonsLayout;

  /// Running status row background.
  final Color statusRunning;

  /// Waiting status row background.
  final Color statusWaiting;

  /// Waiting status row text and dot color.
  final Color statusWaitingOn;

  /// Corner radius of the routine status row.
  final BorderRadiusGeometry statusRowRadius;
}

/// Resolves every block, button and status-row value for [context].
///
/// Order for every value: the new setting, then the old setting from
/// [AgentChatTheme.of], then the default. Internal to the view layer.
ResolvedChatStyles resolveChatStyles(BuildContext context) {
  final theme = Theme.of(context);
  final scheme = theme.colorScheme;
  final resolved = AgentChatTheme.of(context);
  final actionBlock = resolved.actionBlock;
  final confirmationBlock = resolved.confirmationBlock;
  final buttons = resolved.confirmationButtons;
  final actionPlain = actionBlock?.isPlain ?? false;
  final confirmationPlain = confirmationBlock?.isPlain ?? false;

  Color? blockBackground(ChatBlockStyle? block, bool plain, Color? fallback) {
    if (plain) return null;
    return block?.backgroundColor ?? fallback;
  }

  ShapeBorder? blockShape({
    required ChatBlockStyle? block,
    required bool plain,
    required ShapeBorder? oldShape,
    required BorderRadiusGeometry defaultRadius,
    required Color? defaultSideColor,
  }) {
    if (plain) return null;
    if (block?.borderColor != null || block?.borderRadius != null) {
      final sideColor = block!.borderColor ?? defaultSideColor;
      return RoundedRectangleBorder(
        borderRadius: block.borderRadius ?? defaultRadius,
        side: sideColor == null
            ? BorderSide.none
            : BorderSide(color: sideColor, width: 1),
      );
    }
    return oldShape;
  }

  final actionPadding = actionBlock?.padding;
  final confirmationBackground = blockBackground(
    confirmationBlock,
    confirmationPlain,
    resolved.cardColor,
  );
  final waitingSurface =
      resolved.statusWaitingSurface ??
      Color.alphaBlend(
        resolved.rejectColor!.withValues(alpha: 0.22),
        resolved.cardColor!,
      );
  final waitingOn =
      resolved.statusWaitingOn ??
      resolved.labelStyle?.color ??
      scheme.onSurface;

  final behindConfirmation = confirmationBackground == null
      ? scheme.surface
      : Color.alphaBlend(confirmationBackground, scheme.surface);
  final acceptColor = resolved.acceptColor!;
  final rejectColor = resolved.rejectColor!;
  final outline = BorderSide(color: scheme.outline);
  final kitAccept = TextButton.styleFrom(
    foregroundColor: scheme.onPrimary,
    backgroundColor: acceptColor,
    minimumSize: const Size(48, 48),
  );
  final kitReject = TextButton.styleFrom(
    foregroundColor: rejectColor,
    side: outline,
    minimumSize: const Size(48, 48),
  );
  final appAccept = buttons?.accept;
  final appReject = buttons?.reject;
  final accept = appAccept == null
      ? TextButton.styleFrom(
          foregroundColor: acceptColor,
          backgroundColor: acceptColor,
          minimumSize: const Size(48, 48),
        )
      : _mergeButtonStyle(
          app: appAccept,
          kit: kitAccept,
          kitTextColor: scheme.onPrimary,
          behind: behindConfirmation,
        );
  final reject = appReject == null
      ? TextButton.styleFrom(
          foregroundColor: rejectColor,
          side: outline,
          minimumSize: const Size(48, 48),
        )
      : _mergeButtonStyle(
          app: appReject,
          kit: kitReject,
          kitTextColor: rejectColor,
          behind: behindConfirmation,
        );

  return ResolvedChatStyles(
    actionBackground: blockBackground(
      actionBlock,
      actionPlain,
      resolved.cardColor,
    ),
    actionShape: blockShape(
      block: actionBlock,
      plain: actionPlain,
      oldShape: resolved.cardShape,
      defaultRadius: const BorderRadius.all(Radius.circular(16)),
      defaultSideColor: scheme.outlineVariant,
    ),
    actionLivePadding:
        actionPadding ?? const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 12),
    actionRowPadding:
        actionPadding ?? const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
    actionCardPadding:
        actionPadding ?? const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 12),
    confirmationBackground: confirmationBackground,
    confirmationFrameShape: blockShape(
      block: confirmationBlock,
      plain: confirmationPlain,
      oldShape: resolved.confirmationShape,
      defaultRadius: const BorderRadius.all(Radius.circular(20)),
      defaultSideColor: null,
    ),
    confirmationPadding: confirmationBlock?.padding ?? resolved.cardPadding!,
    accept: accept,
    reject: reject,
    acceptLabelColor: appAccept == null ? scheme.onPrimary : null,
    rejectLabelColor: null,
    buttonsLayout: buttons?.layout ?? ConfirmationButtonsLayout.sideBySide,
    statusRunning: resolved.statusRunningSurface ?? acceptColor,
    statusWaiting: waitingSurface,
    statusWaitingOn: waitingOn,
    statusRowRadius: resolved.statusRowBorderRadius ?? BorderRadius.zero,
  );
}

Set<WidgetState> _enabledStates(Set<WidgetState> states) {
  if (!states.contains(WidgetState.disabled)) return states;
  return {
    for (final state in states)
      if (state != WidgetState.disabled) state,
  };
}

WidgetStateProperty<T?>? _mergeStateProperty<T>(
  WidgetStateProperty<T?>? app,
  WidgetStateProperty<T?>? kit, {
  bool keepDisabled = false,
}) {
  if (app == null && kit == null) return null;
  return WidgetStateProperty.resolveWith<T?>((states) {
    final active = keepDisabled ? states : _enabledStates(states);
    return app?.resolve(active) ?? kit?.resolve(active);
  });
}

/// Drops an infinite minimum dimension (as in `Size.fromHeight`): the chosen
/// arrangement owns the button's width, and a button that measures its own
/// width cannot be forced to an infinite one.
WidgetStateProperty<Size?>? _finiteMinimum(WidgetStateProperty<Size?>? size) {
  if (size == null) return null;
  return WidgetStateProperty.resolveWith<Size?>((states) {
    final value = size.resolve(states);
    if (value == null) return null;
    return Size(
      value.width.isFinite ? value.width : 48,
      value.height.isFinite ? value.height : 48,
    );
  });
}

double _contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final lighter = math.max(la, lb);
  final darker = math.min(la, lb);
  return (lighter + 0.05) / (darker + 0.05);
}

Color _contrastText(Color background, Color preferred) {
  if (_contrastRatio(preferred, background) >= 4.5) return preferred;
  final black = _contrastRatio(Colors.black, background);
  final white = _contrastRatio(Colors.white, background);
  return black >= white ? Colors.black : Colors.white;
}

ButtonStyle _mergeButtonStyle({
  required ButtonStyle app,
  required ButtonStyle kit,
  required Color kitTextColor,
  required Color behind,
}) {
  WidgetStateProperty<Color?>? backgroundColor;
  if (app.backgroundColor != null || kit.backgroundColor != null) {
    backgroundColor = WidgetStateProperty.resolveWith<Color?>((states) {
      final active = _enabledStates(states);
      return app.backgroundColor?.resolve(active) ??
          kit.backgroundColor?.resolve(active);
    });
  }
  WidgetStateProperty<Color?>? foregroundColor;
  if (app.foregroundColor != null || kit.foregroundColor != null) {
    foregroundColor = WidgetStateProperty.resolveWith<Color?>((states) {
      final active = _enabledStates(states);
      final appForeground = app.foregroundColor?.resolve(active);
      if (appForeground != null) return appForeground;
      final kitForeground =
          kit.foregroundColor?.resolve(active) ?? kitTextColor;
      final appBackground = app.backgroundColor?.resolve(active);
      if (appBackground != null) {
        final effectiveBackground = Color.alphaBlend(appBackground, behind);
        return _contrastText(effectiveBackground, kitForeground);
      }
      return kitForeground;
    });
  }
  return ButtonStyle(
    textStyle: _mergeStateProperty(app.textStyle, kit.textStyle),
    backgroundColor: backgroundColor,
    foregroundColor: foregroundColor,
    overlayColor: _mergeStateProperty(app.overlayColor, kit.overlayColor),
    shadowColor: _mergeStateProperty(app.shadowColor, kit.shadowColor),
    surfaceTintColor: _mergeStateProperty(
      app.surfaceTintColor,
      kit.surfaceTintColor,
    ),
    elevation: _mergeStateProperty(app.elevation, kit.elevation),
    padding: _mergeStateProperty(app.padding, kit.padding),
    minimumSize: _finiteMinimum(
      _mergeStateProperty(app.minimumSize, kit.minimumSize),
    ),
    fixedSize: _mergeStateProperty(app.fixedSize, kit.fixedSize),
    maximumSize: _mergeStateProperty(app.maximumSize, kit.maximumSize),
    iconColor: _mergeStateProperty(app.iconColor, kit.iconColor),
    iconSize: _mergeStateProperty(app.iconSize, kit.iconSize),
    side: _mergeStateProperty(app.side, kit.side),
    shape: _mergeStateProperty(app.shape, kit.shape),
    mouseCursor: _mergeStateProperty<MouseCursor>(
      app.mouseCursor,
      kit.mouseCursor,
      keepDisabled: true,
    ),
    visualDensity: app.visualDensity ?? kit.visualDensity,
    tapTargetSize: app.tapTargetSize ?? kit.tapTargetSize,
    animationDuration: app.animationDuration ?? kit.animationDuration,
    enableFeedback: app.enableFeedback ?? kit.enableFeedback,
    alignment: app.alignment ?? kit.alignment,
    splashFactory: app.splashFactory ?? kit.splashFactory,
  );
}

T _pick<T>(T? widgetValue, T? extensionValue, T fallback) {
  return widgetValue ?? extensionValue ?? fallback;
}
