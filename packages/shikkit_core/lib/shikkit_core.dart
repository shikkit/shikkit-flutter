/// Provider-agnostic tool runtime for in-app assistants.
library;

export 'src/tools/agent_tool.dart';
export 'src/tools/arg_validator.dart';
export 'src/tools/param_schema.dart';
export 'src/tools/tool_registry.dart';
export 'src/provider/agent_provider.dart';
export 'src/provider/messages.dart';
export 'src/provider/openai_compatible_provider.dart'
    hide
        ActivityReportAnswer,
        ActivityReportAnswered,
        ActivityReportNoAnswer,
        ActivityReportNoToken,
        ActivityReportWithdrawn,
        AllowanceListAnswer,
        AllowanceListAnswered,
        AllowanceListNoAnswer,
        AllowanceListNoToken,
        AllowanceListTooLarge,
        RequestExchange,
        attachRequestExchange,
        getAllowances,
        markMaxTokensUnset,
        postActivityReport,
        providerTakesActivityReports,
        providerTakesAllowances,
        relayRequestIdOf;
export 'src/provider/provider_config.dart';
export 'src/provider/provider_failure.dart'
    show
        EmptyReplyReason,
        ProviderFailure,
        ProviderFailureKind,
        classifyHttpFailure,
        classifyErrorFrame;
export 'src/activity/activity_reports.dart';
export 'src/allowances/relay_usage.dart';
export 'src/budget/budget_guard.dart';
export 'src/budget/pricing.dart';
export 'src/budget/usage.dart';
export 'src/cost/cost_controls.dart';
export 'src/cost/cost_savings.dart';
export 'src/cost/history_policy.dart' hide standardHistoryPolicy;
export 'src/cost/prefix_tracker.dart';
export 'src/events/agent_event.dart';
export 'src/events/confirmation_decision.dart';
export 'src/events/turn_cancellation.dart';
export 'src/loop/agent_conversation.dart'
    hide
        actionAllowedByRelay,
        actionAvailabilityNeedsCheck,
        actionHasOwnCondition,
        actionIsReadOnly,
        actionOwnConditionAllows,
        endConversationActivityReports,
        isActionUnavailableOutcome,
        readDueRelayList,
        relayListChanges,
        relaySwitchesAreRead,
        whenConversationRunSettled;
export 'src/persistence/conversation_store.dart';
export 'src/persistence/stored_conversation.dart'
    hide validateStoredHistory, isStoredConversationId;
export 'src/loop/agent_limits.dart' hide maxResponseTokensIsSet;
export 'src/loop/confirmation.dart';
export 'src/loop/turn_result.dart';
export 'src/safety/untrusted_text.dart';
export 'src/safety/injection_screen.dart';
export 'src/safety/opaque_ref_registry.dart';
export 'src/commit/commit_ledger.dart';
export 'src/commit/fingerprint.dart';
export 'src/commit/file_commit_ledger_stub.dart'
    if (dart.library.io) 'src/commit/file_commit_ledger_io.dart';
export 'src/commit/two_phase_commit_store.dart';
