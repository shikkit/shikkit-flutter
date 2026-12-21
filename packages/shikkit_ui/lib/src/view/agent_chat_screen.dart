import 'package:flutter/material.dart';

import '../controller/agent_chat_controller.dart';
import '../controller/quick_reply.dart';
import '../l10n/shikkit_strings.dart';
import '../presentation/action_presentation.dart';
import '../theme/agent_chat_theme.dart';
import 'agent_chat_view.dart';
import 'quick_reply_bar.dart';

/// Full-screen chat with an app bar.
class AgentChatScreen extends StatelessWidget {
  /// Creates a screen that hosts [controller].
  const AgentChatScreen({
    super.key,
    required this.controller,
    this.actions = const {},
    this.quickReplies = const [],
    this.theme,
    this.strings,
    this.title,
    this.emptyState,
    this.showStopButton = true,
    this.unavailableQuickReplies = UnavailableQuickReply.hide,
  });

  /// Transcript and run controller. The host disposes it.
  final AgentChatController controller;

  /// Per-action labels and result cards.
  final Map<String, ActionPresentation> actions;

  /// Preset actions shown above the composer.
  final List<QuickReply> quickReplies;

  /// Overrides the ambient [AgentChatTheme].
  final AgentChatTheme? theme;

  /// Overrides string lookup for this subtree.
  final ShikKitStrings? strings;

  /// App bar title. Omitted when null.
  final String? title;

  /// Shown while the transcript is empty.
  final Widget? emptyState;

  /// When false, the composer never replaces send with stop.
  final bool showStopButton;

  /// How chips of unavailable actions are shown.
  ///
  /// Such chips are hidden by default; [UnavailableQuickReply.disable] shows
  /// them disabled instead. Passed through to the embedded [AgentChatView].
  final UnavailableQuickReply unavailableQuickReplies;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: title == null ? null : Text(title!)),
      body: AgentChatView(
        controller: controller,
        actions: actions,
        quickReplies: quickReplies,
        theme: theme,
        strings: strings,
        title: title,
        emptyState: emptyState,
        showStopButton: showStopButton,
        unavailableQuickReplies: unavailableQuickReplies,
      ),
    );
  }
}
