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
    this.cardColor,
    this.acceptColor,
    this.rejectColor,
    this.thinkingColor,
    this.statusForegroundColor,
    this.errorColor,
    this.budgetColor,
    this.messageStyle,
    this.labelStyle,
    this.captionStyle,
    this.bubbleShape,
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
    this.confirmationShape,
    this.statusShape,
    this.actionTileShape,
    this.bubblePadding,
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
  final Color? cardColor;

  /// Color of the accept control.
  final Color? acceptColor;

  /// Color of the reject control.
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
  final ShapeBorder? confirmationShape;

  /// Shape of the status strip.
  final ShapeBorder? statusShape;

  /// Shape of an action tile.
  final ShapeBorder? actionTileShape;

  /// Padding inside a message bubble.
  final EdgeInsetsGeometry? bubblePadding;

  /// Padding inside a card.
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
    Color? cardColor,
    Color? acceptColor,
    Color? rejectColor,
    Color? thinkingColor,
    Color? statusForegroundColor,
    Color? errorColor,
    Color? budgetColor,
    TextStyle? messageStyle,
    TextStyle? labelStyle,
    TextStyle? captionStyle,
    ShapeBorder? bubbleShape,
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
    ShapeBorder? confirmationShape,
    ShapeBorder? statusShape,
    ShapeBorder? actionTileShape,
    EdgeInsetsGeometry? bubblePadding,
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
        respectDisableAnimations == other.respectDisableAnimations;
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
  );
}

T _pick<T>(T? widgetValue, T? extensionValue, T fallback) {
  return widgetValue ?? extensionValue ?? fallback;
}
