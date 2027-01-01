/// Drop-in chat interface for ShikKit assistants.
library;

export 'src/controller/agent_chat_controller.dart'
    hide
        registerChatBarActions,
        unregisterChatBarActions,
        chatBarActionAvailable,
        chatLastDoneAction,
        chatRefusedAsUnavailable,
        chatWaitingQuickReply,
        chatOffersRefresh,
        chatRefreshPastAction,
        chatRestoreClock,
        chatRestoreNow,
        chatRestoredEntryIds,
        chatSendSignal,
        chatUsageTurnEnded,
        chatUsageDropped,
        chatUsageNewChat,
        chatConversationOf,
        chatUsageAwaitsHistory,
        chatRestoredNoReplyIds,
        chatRestoreMode,
        registerChatPresentations;
export 'src/controller/chat_persistence.dart'
    hide
        chatStoreCallLimit,
        chatRestoreEpoch,
        chatRestoreEpochCurrent,
        chatLoadStoredConversation,
        chatSaveStoredConversation,
        chatTrackLeaveSave,
        chatClearStoredConversation;
export 'src/controller/chat_entry.dart';
export 'src/controller/chat_phase.dart';
export 'src/controller/chat_stop_details.dart';
export 'src/controller/quick_reply.dart';
export 'src/l10n/shikkit_localizations.dart';
export 'src/l10n/shikkit_strings.dart';
export 'src/presentation/action_presentation.dart';
export 'src/theme/agent_chat_theme.dart'
    hide ResolvedChatStyles, resolveChatStyles;
export 'src/view/quick_reply_bar.dart' show UnavailableQuickReply;
export 'src/view/agent_chat_screen.dart';
export 'src/view/agent_chat_view.dart';
export 'src/view/usage_indicator.dart' hide usageIndicatorShows;
