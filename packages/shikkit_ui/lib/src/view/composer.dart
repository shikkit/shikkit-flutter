import 'dart:async';

import 'package:flutter/material.dart';

import '../controller/agent_chat_controller.dart';
import '../controller/chat_entry.dart';
import '../controller/chat_phase.dart';
import '../l10n/shikkit_localizations.dart';
import '../theme/agent_chat_theme.dart';
import 'message_bubble.dart';

/// Diameter of the send/stop disc — the visible part of the action slot.
const double _actionDiscSize = 40;

/// The action slot: disc plus inset, a fixed 48 dp target that never shifts
/// when the control it holds swaps.
const double _actionSlotSize = 48;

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
  });

  /// Send, stop, and phase source.
  final AgentChatController controller;

  /// When false, the stop control stays hidden.
  final bool showStopButton;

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
    _text.addListener(_onText);
  }

  @override
  void didUpdateWidget(Composer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.controller, widget.controller)) return;
    _sent = null;
    if (!oldWidget.controller.isDisposed) {
      oldWidget.controller.removeListener(_onController);
    }
    widget.controller.addListener(_onController);
  }

  @override
  void dispose() {
    if (!widget.controller.isDisposed) {
      widget.controller.removeListener(_onController);
    }
    _text.removeListener(_onText);
    _text.dispose();
    super.dispose();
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

    return Padding(
      padding: theme.composerPadding!,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: TextField(
              controller: _text,
              minLines: 1,
              maxLines: 4,
              decoration: theme.composerDecoration?.copyWith(
                hintText: strings.inputHint,
              ),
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
