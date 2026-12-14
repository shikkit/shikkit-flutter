import 'package:flutter/material.dart';

import '../controller/chat_entry.dart';
import '../l10n/shikkit_localizations.dart';
import '../l10n/shikkit_strings.dart';
import '../presentation/action_presentation.dart';
import '../presentation/result_card_registry.dart';
import '../text/bidi.dart';
import '../theme/agent_chat_theme.dart';
import 'message_bubble.dart';

/// Values longer than this collapse behind a show-more control.
const int _collapseAfter = 80;

/// Joins the segments of one record field path into an expansion key.
///
/// NUL cannot occur in a parameter name, so a field path can never collide
/// with a top-level argument key or with another field's path.
const String _recordPathSep = '\u0000';

/// Detail widget built once per [ConfirmationEntry].
///
/// A null [widget] means the builder was absent, returned null, or threw, so
/// the card shows the standard arguments block.
final Expando<_BuiltDetail> _builtDetails = Expando<_BuiltDetail>();

class _BuiltDetail {
  const _BuiltDetail(this.widget);

  final Widget? widget;
}

/// Native confirmation card. Copy comes from the kit and from
/// [ConfirmationEntry.request], plus the host's presentation text, never from
/// model or result text.
class ConfirmationCard extends StatefulWidget {
  /// Creates a card for [entry].
  const ConfirmationCard({
    super.key,
    required this.entry,
    required this.onAccept,
    required this.onReject,
    this.actions = const {},
  });

  /// Confirmation to display.
  final ConfirmationEntry entry;

  /// Title and argument labels. A custom result card is never used here.
  final Map<String, ActionPresentation> actions;

  /// Called when the user accepts while the card is pending.
  final VoidCallback onAccept;

  /// Called when the user rejects while the card is pending.
  final VoidCallback onReject;

  @override
  State<ConfirmationCard> createState() => _ConfirmationCardState();
}

class _ConfirmationCardState extends State<ConfirmationCard> {
  var _decided = false;
  final Set<String> _expanded = {};

  @override
  void initState() {
    super.initState();
    widget.entry.addListener(_onEntry);
  }

  @override
  void didUpdateWidget(ConfirmationCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.entry, widget.entry)) return;
    oldWidget.entry.removeListener(_onEntry);
    widget.entry.addListener(_onEntry);
  }

  @override
  void dispose() {
    widget.entry.removeListener(_onEntry);
    super.dispose();
  }

  void _onEntry() {
    if (!mounted) return;
    setState(() {});
  }

  bool get _pending =>
      !_decided && widget.entry.status == ConfirmationStatus.pending;

  void _accept() {
    if (!_pending) return;
    setState(() => _decided = true);
    widget.onAccept();
  }

  void _reject() {
    if (!_pending) return;
    setState(() => _decided = true);
    widget.onReject();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AgentChatTheme.of(context);
    final strings = ShikKitLocalizations.of(context);
    final request = widget.entry.request;
    final label = actionDisplayLabel(
      context,
      request.actionName,
      widget.actions,
    );
    final status = _statusLine(strings);
    final gap = theme.gap ?? 0;
    final line = confirmationLine(context, request, widget.actions);

    return Padding(
      padding: EdgeInsetsDirectional.only(bottom: gap),
      child: DecoratedBox(
        // The only elevated card: the pending confirmation floats at
        // confirmationElevation; once resolved it settles back to flat.
        decoration: ShapeDecoration(
          color: theme.cardColor,
          shape: theme.confirmationShape!,
          shadows: _pending ? _elevationShadows(theme) : null,
        ),
        child: Padding(
          padding: theme.cardPadding!,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(strings.confirmationTitle(label), style: theme.labelStyle),
              SizedBox(height: gap),
              Text(strings.confirmationBody, style: theme.captionStyle),
              SizedBox(height: gap),
              Text(
                line,
                style: theme.messageStyle,
                textAlign: TextAlign.start,
                textDirection: detectTextDirection(
                  line,
                  Directionality.of(context),
                ),
              ),
              SizedBox(height: gap),
              ..._argumentsOrDetail(strings, gap),
              if (status != null) ...[
                SizedBox(height: gap),
                // The resolved chip rises in over the emphasis duration —
                // at rest on the first frame under reduced motion.
                EnterMotion(
                  rise: 4,
                  duration: theme.motion!.emphasis,
                  child: _statusChip(context, status),
                ),
              ],
              SizedBox(height: gap),
              // Resolved controls dim in place — the decision stays visible
              // and on screen, never auto-resolved away. The dim is not
              // animated: it must be observable on the very first frame
              // after the decision, which the resolution contract pins.
              Opacity(
                opacity: _pending ? 1 : 0.55,
                child: Row(
                  children: [
                    _decisionButton(
                      label: strings.acceptLabel,
                      color: theme.acceptColor,
                      labelColor: Theme.of(context).colorScheme.onPrimary,
                      fill: theme.acceptColor,
                      enabled: _pending,
                      onPressed: _accept,
                    ),
                    SizedBox(width: gap),
                    _decisionButton(
                      label: strings.rejectLabel,
                      color: theme.rejectColor,
                      side: BorderSide(
                        color: Theme.of(context).colorScheme.outline,
                      ),
                      enabled: _pending,
                      onPressed: _reject,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Level-[AgentChatTheme.confirmationElevation] shadow pair, from the
  /// theme's shadow color.
  List<BoxShadow> _elevationShadows(AgentChatTheme theme) {
    final elevation = theme.confirmationElevation ?? 1;
    final color = theme.shadowColor ?? Colors.black;
    return [
      BoxShadow(
        color: color.withValues(alpha: 0.2),
        offset: Offset(0, elevation),
        blurRadius: 2 * elevation,
      ),
      BoxShadow(
        color: color.withValues(alpha: 0.05),
        offset: Offset(0, elevation),
        blurRadius: 3 * elevation,
        spreadRadius: elevation,
      ),
    ];
  }

  /// The post-resolution status chip: glyph + word in a tonal capsule,
  /// announced as a live region so the outcome reaches assistive tech.
  Widget _statusChip(BuildContext context, String status) {
    final theme = AgentChatTheme.of(context);
    final scheme = Theme.of(context).colorScheme;
    final failed = widget.entry.action?.status == ActionEntryStatus.failed;
    final (background, foreground, side, icon) = switch (widget.entry.status) {
      ConfirmationStatus.pending => (
        scheme.primaryContainer,
        scheme.onPrimaryContainer,
        BorderSide.none,
        Icons.schedule_rounded,
      ),
      ConfirmationStatus.approved when failed => (
        scheme.errorContainer,
        scheme.onErrorContainer,
        BorderSide.none,
        Icons.error_outline_rounded,
      ),
      ConfirmationStatus.approved => (
        scheme.primary,
        scheme.onPrimary,
        BorderSide.none,
        Icons.check_rounded,
      ),
      ConfirmationStatus.rejected => (
        scheme.surfaceContainerHighest,
        scheme.onSurfaceVariant,
        BorderSide.none,
        Icons.close_rounded,
      ),
      ConfirmationStatus.notApproved => (
        Colors.transparent,
        scheme.onSurfaceVariant,
        BorderSide(color: scheme.outline),
        Icons.schedule_rounded,
      ),
    };
    return Semantics(
      liveRegion: true,
      child: Container(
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
            side: side,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExcludeSemantics(child: Icon(icon, size: 16, color: foreground)),
            const SizedBox(width: 6),
            Text(
              status,
              style: theme.captionStyle!.copyWith(color: foreground),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _argumentsOrDetail(ShikKitStrings strings, double gap) {
    final request = widget.entry.request;
    final detail = _detailFor(context);
    if (detail != null) return [detail];
    final theme = AgentChatTheme.of(context);
    return [
      Text(strings.argumentsHeading, style: theme.labelStyle),
      for (final argument in request.arguments.entries)
        _argument(strings, argument.key, argument.value, gap),
    ];
  }

  /// Calls [ActionPresentation.confirmationDetail] once for this entry.
  ///
  /// Later builds, including after the card is resolved and after the
  /// presentation map changes, reuse that widget. A throw or a null return
  /// keeps the standard arguments block.
  Widget? _detailFor(BuildContext context) {
    final cached = _builtDetails[widget.entry];
    if (cached != null) return cached.widget;
    final request = widget.entry.request;
    final builder = widget.actions[request.actionName]?.confirmationDetail;
    Widget? detail;
    if (builder != null) {
      try {
        detail = builder(
          context,
          ConfirmationDetailContext(
            actionName: request.actionName,
            arguments: request.arguments,
          ),
        );
      } catch (_) {
        detail = null;
      }
    }
    _builtDetails[widget.entry] = _BuiltDetail(detail);
    return detail;
  }

  Widget _argument(
    ShikKitStrings strings,
    String key,
    Object? raw,
    double gap,
  ) {
    if (raw is Map || _holdsRecords(raw)) {
      return _structuredArgument(key, raw, gap);
    }
    final theme = AgentChatTheme.of(context);
    final value = raw == null ? '' : '$raw';
    final long = value.length > _collapseAfter;
    final expanded = _expanded.contains(key);
    return Padding(
      padding: EdgeInsetsDirectional.only(top: gap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${argumentDisplayLabel(context, widget.entry.request.actionName, key, widget.actions)}: $value',
            style: theme.messageStyle,
            textAlign: TextAlign.start,
            textDirection: detectTextDirection(
              value,
              Directionality.of(context),
            ),
            maxLines: long && !expanded ? 2 : null,
            overflow: long && !expanded ? TextOverflow.ellipsis : null,
          ),
          if (long)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: () {
                  setState(() {
                    if (expanded) {
                      _expanded.remove(key);
                    } else {
                      _expanded.add(key);
                    }
                  });
                },
                child: Text(expanded ? strings.showLess : strings.showMore),
              ),
            ),
        ],
      ),
    );
  }

  /// Whether [value] is a list that contains a record.
  bool _holdsRecords(Object? value) {
    return value is List && value.any((item) => item is Map);
  }

  /// One record or list-of-records argument: a label line, then one line per
  /// field, one theme gap of start indentation per nesting depth. Numbered
  /// lines mark the items of a record list. Records never render as raw data.
  Widget _structuredArgument(String key, Object? raw, double gap) {
    return Padding(
      padding: EdgeInsetsDirectional.only(top: gap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _structuredLine(
            '${argumentDisplayLabel(context, widget.entry.request.actionName, key, widget.actions)}:',
            depth: 0,
            gap: gap,
          ),
          ..._structuredChildren(key, raw, 1, gap),
        ],
      ),
    );
  }

  /// Lines below a record or record-list label: the map's fields at [depth],
  /// or one numbered line per list item with the item's lines one depth
  /// deeper. Absent fields produce no line; a null value shows empty.
  List<Widget> _structuredChildren(
    String path,
    Object? value,
    int depth,
    double gap,
  ) {
    if (value is Map) {
      return [
        // Host-built maps need not be typed by String keys.
        for (final field in value.entries)
          if (field.value is Map || _holdsRecords(field.value))
            ..._nestedRecord(path, '${field.key}', field.value, depth, gap)
          else
            _fieldLine(path, '${field.key}', field.value, depth, gap),
      ];
    }
    if (value is List) {
      return [
        for (var i = 0; i < value.length; i++) ...[
          _structuredLine('${i + 1}.', depth: depth, gap: gap),
          ..._structuredChildren(
            _childPath(path, '$i'),
            value[i],
            depth + 1,
            gap,
          ),
        ],
      ];
    }
    // A lone value under a numbered line; validation rules these out, but a
    // null item still shows empty rather than nothing.
    return [
      _structuredLine(value == null ? '' : '$value', depth: depth, gap: gap),
    ];
  }

  /// A field holding a nested record (or record list): its own label line at
  /// [depth], then its children one depth deeper.
  List<Widget> _nestedRecord(
    String path,
    String name,
    Object? value,
    int depth,
    double gap,
  ) {
    return [
      _structuredLine('$name:', depth: depth, gap: gap),
      ..._structuredChildren(_childPath(path, name), value, depth + 1, gap),
    ];
  }

  /// One label or numbered line, indented [depth] theme gaps from the start
  /// side, aligned to the layout's start side.
  Widget _structuredLine(
    String text, {
    required int depth,
    required double gap,
  }) {
    final theme = AgentChatTheme.of(context);
    final direction = detectTextDirection(text, Directionality.of(context));
    return Padding(
      padding: EdgeInsetsDirectional.only(start: depth * gap),
      child: Text(
        text,
        style: theme.messageStyle,
        textAlign: _recordLineAlign(direction),
        textDirection: direction,
      ),
    );
  }

  /// One `name: value` field line, collapsing past [_collapseAfter] like a
  /// scalar argument. The expansion key is the field's full path, so two
  /// items with the same field expand independently.
  Widget _fieldLine(
    String path,
    String name,
    Object? value,
    int depth,
    double gap,
  ) {
    final theme = AgentChatTheme.of(context);
    final strings = ShikKitLocalizations.of(context);
    final valueText = value == null ? '' : '$value';
    final text = '$name: $valueText';
    final fieldPath = _childPath(path, name);
    final long = valueText.length > _collapseAfter;
    final expanded = _expanded.contains(fieldPath);
    final direction = detectTextDirection(
      valueText,
      Directionality.of(context),
    );
    return Padding(
      padding: EdgeInsetsDirectional.only(start: depth * gap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            text,
            style: theme.messageStyle,
            textAlign: _recordLineAlign(direction),
            textDirection: direction,
            maxLines: long && !expanded ? 2 : null,
            overflow: long && !expanded ? TextOverflow.ellipsis : null,
          ),
          if (long)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: () {
                  setState(() {
                    if (expanded) {
                      _expanded.remove(fieldPath);
                    } else {
                      _expanded.add(fieldPath);
                    }
                  });
                },
                child: Text(expanded ? strings.showLess : strings.showMore),
              ),
            ),
        ],
      ),
    );
  }

  /// Alignment of every line inside a record or record list: the layout's
  /// start side, right in an RTL layout and left otherwise.
  ///
  /// [TextAlign.start] resolves against the line's own [TextDirection], which
  /// comes from the line's value — so a left-to-right value in an RTL layout
  /// would drift to the far side, away from the indentation, and the nesting
  /// would stop being visible. Such a line aligns with [TextAlign.end]
  /// instead, which against its own direction lands on the layout's start
  /// side.
  TextAlign _recordLineAlign(TextDirection lineDirection) {
    return lineDirection == Directionality.of(context)
        ? TextAlign.start
        : TextAlign.end;
  }

  String _childPath(String parent, String child) =>
      '$parent$_recordPathSep$child';

  /// One decision control. [color] is the button's foreground token; the
  /// rendered ink can differ — the filled Approve labels itself with the
  /// scheme's on-color so the primary fill stays legible.
  Widget _decisionButton({
    required String label,
    required Color? color,
    Color? labelColor,
    Color? fill,
    BorderSide? side,
    required bool enabled,
    required VoidCallback onPressed,
  }) {
    return TextButton(
      style: TextButton.styleFrom(
        foregroundColor: color,
        backgroundColor: fill,
        side: side,
        minimumSize: const Size(48, 48),
      ),
      onPressed: enabled ? onPressed : null,
      child: labelColor == null
          ? Text(label)
          : Text(label, style: TextStyle(color: labelColor)),
    );
  }

  String? _statusLine(ShikKitStrings strings) {
    final failed = widget.entry.action?.status == ActionEntryStatus.failed;
    return switch (widget.entry.status) {
      ConfirmationStatus.pending => null,
      ConfirmationStatus.approved when failed => strings.statusFailed,
      ConfirmationStatus.approved => strings.statusApproved,
      ConfirmationStatus.rejected => strings.statusRejected,
      ConfirmationStatus.notApproved => strings.statusNotApproved,
    };
  }
}
