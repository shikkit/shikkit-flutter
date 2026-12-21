# shikkit_ui

Drop-in chat for an `AgentConversation` from `shikkit_core`: streaming replies, a confirmation card, quick replies, theming, and English/Arabic strings.

Build the conversation in the host app first. See `https://github.com/shikkit/shikkit-flutter/blob/main/packages/shikkit_core/README.md` (Quick-start). This package only draws it.

## Install

`shikkit_ui` is a Flutter package. It depends on `shikkit_core`.

```yaml
dependencies:
  shikkit_ui: ^0.7.0
```

## Create the controller

The host owns the controller and disposes it. The view does not.

```dart
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_ui/shikkit_ui.dart';

final controller = AgentChatController(
  conversation: conversation,
  onActionCompleted: (outcome) {},
  onDiagnostic: (error, stackTrace) {},
);
```

`onActionCompleted` runs once after each action whose handler finishes. `onDiagnostic` receives quick-reply argument failures and errors thrown by `onActionCompleted`. Both are optional; details are below.

```dart
@override
void dispose() {
  controller.dispose();
  super.dispose();
}
```

## Place the chat

Embed `AgentChatView`, or push `AgentChatScreen` when you want an app bar. Both take the same parameters. `title` is shown only by the screen.

```dart
AgentChatView(
  controller: controller,
  theme: const AgentChatTheme(gap: 12),
  strings: ShikKitStrings.en,
  emptyState: const Text('Ask about a record.'),
  showStopButton: true,
  actions: {
    'lookup_status': ActionPresentation(
      label: (context) => 'Lookup status',
    ),
  },
  quickReplies: [
    QuickReply(
      id: 'status',
      label: 'Check status',
      actionName: 'lookup_status',
      arguments: const {'id': '42'},
    ),
  ],
)
```

```dart
Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (context) => AgentChatScreen(
      controller: controller,
      title: 'Assistant',
    ),
  ),
);
```

`actions` maps an action name to an `ActionPresentation` (label, argument labels, result card). `quickReplies` is the chip row above the composer. `emptyState` replaces the default empty transcript. `showStopButton: false` keeps the send control; the composer never swaps in Stop.

## Confirmation

An action that requires confirmation (`requiresConfirmation`, or `Risk.critical`) shows a confirmation card. The card uses the kit's strings, a what-will-happen line, and the action arguments. The handler does not run until the user accepts.

The what-will-happen line resolves in this order, first non-blank wins: `ActionPresentation.confirmationText(context)`, then `ConfirmationRequest.confirmationText` (copied from the tool or annotation), then the action `description`. A blank or throwing presentation callback falls through to the next candidate.

```dart
actions: {
  'submit_request': ActionPresentation(
    confirmationText: (context) =>
        Localizations.localeOf(context).languageCode == 'ar'
            ? 'أرسل طلبك الآن.'
            : 'Send your request now.',
  ),
}
```

Reject does not run the handler. Leaving does not run it either: `stop()`, `dispose()`, or the last view detaching marks a pending card not approved and rejects it.

`AgentChatView` calls `resolveConfirmation` from the card. Host code does not.

## Custom result cards

Register a card on `ActionPresentation.resultCard`. It is called only after the action has succeeded or failed, with an `ActionResultView` (`actionName`, `arguments`, `result`, `status`).

```dart
'submit_request': ActionPresentation(
  label: (context) => 'Submit request',
  argumentLabels: {
    'id': (context) => 'Request id',
  },
  resultCard: (context, view) {
    final result = view.result as Map<String, Object?>;
    return Text('${result['id']} (${view.status.name})');
  },
),
```

`ActionResultStatus` is `succeeded` or `failed`. On failure, `result` is null.

If `resultCard` throws while it is being built, that entry falls back to the default status card. A running or declined action, and an action with no `resultCard`, also use that default card. A throw from a descendant during a later build stays inside that card and does not replace the rest of the transcript.

## Quick replies

A chip is a `QuickReply`: `label` (a `String`, or `String Function(BuildContext)`), `actionName`, `arguments`, and optional `isAvailable`. When `isAvailable` returns false the chip is disabled. `icon` is optional.

```dart
QuickReply(
  id: 'status',
  label: (context) => 'Check status',
  actionName: 'lookup_status',
  arguments: const {'id': '42'},
  isAvailable: () => signedIn,
)
```

Tapping a chip runs the action directly. It does not call the provider. Once the name and arguments validate, the conversation records two history messages: an assistant message with that one tool call, and the tool result. A rejected confirmation and a handler failure still record those two messages. Unknown names and invalid arguments record nothing; that failure is reported through `onDiagnostic`, and the transcript shows a generic error.

A quick reply whose action requires confirmation uses the same card as a model-initiated call.

A chip whose action is currently unavailable — its `availableWhen` returns false, throws, or has not answered yet — is hidden. Availability is read when the bar appears and again after each run, so a chip never offers an action the conversation would refuse. Pass `unavailableQuickReplies: UnavailableQuickReply.disable` on `AgentChatView` or `AgentChatScreen` to show such chips disabled instead of hidden. While a tapped chip's condition is being checked, send, retry, and another tap are ignored, and the typed text stays in the field.

```dart
AgentChatScreen(
  controller: controller,
  quickReplies: quickReplies,
  unavailableQuickReplies: UnavailableQuickReply.disable,
)
```

## Theme

`AgentChatTheme` is a `ThemeExtension`. Every field is optional. `AgentChatTheme.of` fills gaps in this order: the widget `theme:` argument, then the `AgentChatTheme` on `ThemeData.extensions`, then defaults taken from the ambient `ColorScheme` and `TextTheme`.

Light and dark themes need no separate chat theme. Defaults follow the ambient scheme, so `ThemeData` and `darkTheme` each produce their own bubbles, cards, and banners. Set only the fields you want to override.

```dart
MaterialApp(
  theme: ThemeData(
    colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
    extensions: const [
      AgentChatTheme(userBubbleColor: Color(0xFF1565C0)),
    ],
  ),
  darkTheme: ThemeData(
    brightness: Brightness.dark,
    colorScheme: ColorScheme.fromSeed(
      seedColor: Colors.indigo,
      brightness: Brightness.dark,
    ),
  ),
)
```

Passing `theme:` on `AgentChatView` or `AgentChatScreen` wins over the extension.

## Localization

Built-in copy is `ShikKitStrings.en` and `ShikKitStrings.ar`. Read it with `ShikKitLocalizations.of(context)`.

Resolution order:

1. The `strings:` argument on the view (an `ShikKitLocalizations` ancestor).
2. An `ShikKitStrings` loaded by `ShikKitLocalizations.delegate` or `ShikKitLocalizations.withOverrides`.
3. The built-in table for the ambient language code (`en`, `ar`).
4. English.

Register the delegate and list the locales you support. `GlobalMaterialLocalizations`, `GlobalWidgetsLocalizations`, and `GlobalCupertinoLocalizations` come from `package:flutter_localizations/flutter_localizations.dart`. Arabic layout follows the ambient `Directionality`; this package does not set it. With those delegates, an `ar` locale is right-to-left, and the chips, bubbles, and cards mirror.

```dart
localizationsDelegates: const [
  ShikKitLocalizations.delegate,
  GlobalMaterialLocalizations.delegate,
  GlobalWidgetsLocalizations.delegate,
  GlobalCupertinoLocalizations.delegate,
],
supportedLocales: const [
  Locale('en'),
  Locale('ar'),
],
```

Add a language with `withOverrides`. A code in the map replaces the built-in strings for that language. A code in neither the map nor the built-in table resolves to English. `copyWith` starts from a complete set. Parameterized strings (`runningAction`, `confirmationTitle`, `semanticsStatusChanged`, the limit and action-done notices, and the other action lines) take the pattern, including `{label}`, `{status}`, or `{time}`, not a sentence that is already filled in.

```dart
localizationsDelegates: [
  ShikKitLocalizations.withOverrides({
    'fr': ShikKitStrings.en.copyWith(
      sendLabel: 'Envoyer',
      stopLabel: 'Arrêter',
      runningAction: 'Exécution de {label}',
    ),
  }),
  GlobalMaterialLocalizations.delegate,
  GlobalWidgetsLocalizations.delegate,
  GlobalCupertinoLocalizations.delegate,
],
```

## Refresh the host after an action

`onActionCompleted` is called once for each action whose handler returns or throws, including a quick reply. The controller does not await the returned future. A synchronous throw, or an error from that future, is passed to `onDiagnostic` and does not break the chat. Declined and invalid runs are not delivered.

```dart
onActionCompleted: (ActionOutcome outcome) {
  if (outcome.status != ActionStatus.succeeded) return;
  if (outcome.actionName == 'lookup_status') refreshStatus();
},
```

## Stop and leaving the chat

`stop()` cancels the in-progress model call and keeps any partial reply. Pending confirmations are rejected first, so those handlers do not run.

Detaching the last `AgentChatView` does the same on the next microtask, unless an action is still running. A running handler is allowed to finish. The follow-up model call is cancelled. A reparent in the same frame that attaches again before that microtask does not cancel.

The composer shows Stop while the phase is thinking, responding, or waiting for confirmation, and only when `showStopButton` is true. After a provider error, `retry()` continues the last turn when `canRetry` is true.

A turn stopped by the usage limit is not retryable — a retry could only hit the same limit — so the banner shows no Retry button. The banner says the limit is reached (`limitReached`) and, when the relay said when it resets, adds the continue time in the device's local time (`limitReachedUntil`): the localized time under Material localizations (honoring the 24-hour setting), `HH:mm` without them, and the date too when the reset is on a later local day. A reset time already in the past counts as unknown.

When an action succeeded in the turn and the follow-up reply then fails for a reason other than the limit, the banner says the action is done and the assistant cannot reply right now (`actionDoneNoReply` with the action's label) instead of showing the generic error. Retry continues from the action's result without running it again, and the action's card stays done. A declined or failed action alone keeps the generic error, and so does a failed quick reply. The new banner texts are announced with the status-change prefix.

The user can send a new message after any error — a failed or refused quick reply, the step limit, a provider error, or a limit notice — and the transcript is not cleared: earlier messages, partial replies, and notices stay. Sending ends the offer to retry, and `retry()` removes only the failed turn's partial reply and error notice. A spent budget and a signed-out user still block sending.

## Material

The widgets read the ambient `Theme`. `AgentChatView` has no `Scaffold`; put it in your own page. `AgentChatScreen` provides the `Scaffold` and an app bar when `title` is set.

## Web

A proxy that buffers server-sent events delivers the reply in one chunk. The transcript still renders whatever deltas arrive, so the user sees the full reply at once. That is a deployment characteristic of the proxy, not a bug in the widget.

## API keys

Do not ship a provider API key inside the app. Direct `apiKey` mode is for development only. The production path is proxy mode. The warning and the `ProviderConfig` rules are in `https://github.com/shikkit/shikkit-flutter/blob/main/packages/shikkit_core/README.md`, under **Quick-start** ("Direct API-key mode is not for production.").

## License

Licensed under Apache-2.0. See [LICENSING.md](https://github.com/shikkit/shikkit-flutter/blob/main/LICENSING.md).
