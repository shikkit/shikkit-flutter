# shikkit_ui

Drop-in chat for an `AgentConversation` from `shikkit_core`: streaming replies, a confirmation card, quick replies, theming, and English/Arabic strings.

Build the conversation in the host app first. See `https://github.com/shikkit/shikkit-flutter/blob/main/packages/shikkit_core/README.md` (Quick-start). This package only draws it.

## Install

`shikkit_ui` is a Flutter package. It depends on `shikkit_core`.

```yaml
dependencies:
  shikkit_ui: ^0.14.0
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

`onActionCompleted` runs once after each action whose handler finishes. `onDiagnostic` receives quick-reply argument failures, errors thrown by `onActionCompleted`, and a failed sign-in check. Both are optional; details are below.

```dart
@override
void dispose() {
  controller.dispose();
  super.dispose();
}
```

Each signed-in user needs their own `AgentConversation`, and one conversation is never shared between users: it holds the model history and the usage totals of the user it was created for.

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

## Usage indicator

The chat can show how much of the user's usage limit is left next to the send control. It reads the share from your relay's `/allowances` answer, so it needs proxy mode and a relay that sends `usage`. There are three choices:

- `UsageIndicator.hidden` (the default): no ring and no request. An app that sets nothing is unchanged.
- `UsageIndicator.always`: a small ring inside the writing field shows the share left. The number is read when the chat is shown, after each turn and after a new chat. Tap, hover or focus it to see the share left and when it renews.
- `UsageIndicator.nearLimit()`: the same ring, only when the share left is 25% or lower. Pass `percentLeft:` to change the threshold, for example `UsageIndicator.nearLimit(percentLeft: 10)`.

```dart
AgentChatView(
  controller: controller,
  usageIndicator: UsageIndicator.nearLimit(),
)
```

The ring never delays a message, an action or a reply. When the relay has no usable answer, or the renewal time has passed, no ring is shown. A relay that does not send `usage` simply shows no indicator. Calling `forgetConversation()` at sign-out removes the ring and does not bring it back.

## Formatted replies

Assistant replies are drawn as formatted text: bold (`**` or `__`), italics (`*` or `_`), headings (`#` to `######`), numbered and bulleted lists, inline code and fenced code blocks. Formatting is always on and applies to assistant replies only.

Everything else is text as written, with nothing to tap and nothing loaded: links show their label and address, and images, tables, HTML tags and web addresses stay literal. Marks in user messages, result cards, confirmation cards and notices also stay literal. A reply that is one plain paragraph keeps the plain selectable text path. While a reply is still arriving, an unfinished mark is not shown; a finished, stopped or broken-off reply shows an open mark as written.

Copying a selection and the screen reader's "reply complete" announcement give the words without the marks, one block per line, with list numbers kept and bullet signs left out.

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

### Confirmation block and buttons

`AgentChatTheme.confirmationBlock` (`ChatBlockStyle`) styles the confirmation card's frame: `backgroundColor`, `borderColor`, `borderRadius` and `padding`, or no container at all with `ChatBlockStyle.plain`. The border is always 1 dp wide; a transparent `borderColor` removes it. Padding defaults to (16, 12); plain keeps its padding so content stays where it was, and removes the background, border and shadow. Content is not clipped to the rounded corners.

`AgentChatTheme.confirmationButtons` (`ConfirmationButtonsStyle`) takes a `ButtonStyle` for `accept`, one for `reject`, and a `ConfirmationButtonsLayout`:

| Layout | Result |
| --- | --- |
| `sideBySide` (default) | Both buttons on one line, accept first in the reading direction; stacks when they do not fit. |
| `stacked` | One above the other, accept on top, each at its natural width on the start side. |
| `fullWidth` | Both share the available width equally; falls back to stacked when a label does not fit its share. |

The kit still draws the buttons and owns their labels, order and the decision. A style's `backgroundBuilder` and `foregroundBuilder` are not applied, so a style cannot redraw the label. Its disabled-state values are not read: after a decision both buttons keep their enabled look dimmed to 55% opacity, ignore taps and read as disabled to screen readers. When a style sets a background without a foreground for a state, the label color keeps the kit color if it reaches 4.5:1 against the background, otherwise black or white (whichever is higher). Each button keeps an accessible and layout touch target of at least 48×48 whatever its style, including compact density and `shrinkWrap`, and taps in the margin around the drawn button count. On compact-density or shrink-wrapped platforms the button row is 48 dp high instead of 40; the drawn buttons do not change.

## Custom result cards

Register a card on `ActionPresentation.resultCard`. It is called only after the action has succeeded or failed, with an `ActionResultView` (`actionName`, `arguments`, `result`, `status`, `toolCallId`). `toolCallId` is the id of the card's own action call; it is null on a card built without one and does not match an action of this chat on a restored past-action row. Pass it to `AgentConversation.reportOutcome` to tie an outcome the app reports to that action.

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

The app owns the controls inside a card. The kit only draws what `resultCard` returns: it does not run, disable, or refresh those controls, and it does not report a tap on them to the assistant by itself. Give the conversation `currentState` (see the `shikkit_core` README) so the assistant knows what is true now. An action reads the app's current state when it runs, so the app updates that state itself when a control changes something.

Text typed in a card's own field stays there while the chat is open: through new messages, a confirmation card, another action, and scrolling the card off screen and back. It is not saved with the chat, so it is gone once the chat is closed, and a new chat clears it with the transcript.

If `resultCard` throws while it is being built, that entry falls back to the default status card. A running or declined action, and an action with no `resultCard`, also use that default card. A throw from a descendant during a later build stays inside that card and does not replace the rest of the transcript.

## Keep the chat between visits

Pass `persistence` on the controller to store one conversation per signed-in user and restore it on the next visit. With activity reports on (`AgentConversation(activityReports: ...)`, see the `shikkit_core` README), the saved record also holds the conversation's id and a resumed chat keeps it; a record saved while reports are off holds none, and a record from before the id existed is restored as before. The default is off: with no `persistence`, or at `ConversationRestore.off`, the store receives no calls at all and the chat behaves exactly as before.

| Level | Setup | What a returning user sees |
| --- | --- | --- |
| `off` | omit `persistence` | nothing stored, nothing restored |
| `show` | `mode: ConversationRestore.show` | the earlier transcript under an "Earlier conversation" divider; the assistant starts fresh and knows nothing of it |
| `resume` | `mode: ConversationRestore.resume` | the earlier transcript, and the assistant continues from it, with what it remembers of the chat's start |

A long chat is summarized: once its history is at 75% of the limit, the conversation replaces the oldest turns by a summary written by one extra model call, so the assistant still knows what was said at the start (see **Summary of earlier conversation** in the `shikkit_core` README). That summary is part of the saved chat and is saved and restored with it. At `resume` the assistant gets it back. At `show` the earlier transcript is only shown: the assistant is told nothing of it, not of its summary, so use `resume` if the assistant should remember the start of a long chat.

The ready-made store writes one plain JSON file per key. On a device, get the folder from `path_provider` (`getApplicationSupportDirectory()`); add that package to the host app, the kit does not depend on it.

```dart
import 'package:path_provider/path_provider.dart';
import 'package:shikkit_core/file_conversation_store.dart';

final dir = await getApplicationSupportDirectory();
final controller = AgentChatController(
  conversation: conversation,
  persistence: ChatPersistence(
    store: FileConversationStore('${dir.path}/conversations'),
    key: userId,
    mode: ConversationRestore.show,
    retention: const Duration(days: 7), // the default
  ),
);
```

`key` is the user this chat belongs to — typically the signed-in user's id. Records for different keys never mix, and a record whose last activity is older than `retention` is discarded on load.

Saving happens after each turn ends, in the background; it never delays the chat. A visit that ends while a run is still active — the user leaves during an action, for example — saves once that run has ended, so the action is in the saved chat once.

Only the first message or quick reply of a visit can wait for the stored record: at most 10 s for the last save of a chat just left, then at most 10 s for the read, and as long as a run is still active on the same conversation. A message sent during that wait appears at once and runs afterwards. `forgetConversation()` and `startNewChat()` never wait for the save of the chat just left. After the 10 s, the visit opens on whatever is stored at that moment.

When the store does not answer at opening, or the read fails in any other way, the error goes to `onDiagnostic`, the stored record is left as it is, and that visit saves nothing over it: messages are answered, but nothing of the visit is stored until `startNewChat()` turns saving back on. A damaged record is different: it is cleared, and the visit is saved.

### Sign out with `forgetConversation()`

Call `controller.forgetConversation()` in your sign-out code. It clears the stored record and stops that controller saving; the chat on screen stays as it is, and later turns on that controller save nothing until `startNewChat()`. It works after `dispose()` and in every mode, including `off` when a store was given.

With activity reports on, `forgetConversation()` also ends the reports of that chat: what still waits is dropped, and nothing of that chat is reported from then on, not from an action that ends later. It also drops the relay's list of switched-off actions without starting a read, so a new chat at sign-out does not read the list of the user who is leaving. Call it, or `startNewChat()`, before the next user signs in, so that nothing of one user's chat is reported under the next user's token. It works without a store and after `dispose()` too. Closing the chat screen alone does not end the reports.

Do not call `store.clear(key)` directly instead: an open chat saves again after its next turn and the record comes back. `forgetConversation()` is also what stops the saves. With no chat on screen, a controller at `off` can make the call.

### New chat

At `show` or `resume`, `AgentChatScreen` shows a New chat button in the app bar. `startNewChat()` — the same call the button makes — clears the stored record and then saves an empty one, cancels a running turn, and leaves the usage totals and the budget guard alone, so a new chat cannot reset a spend limit. The new chat holds no summary of the chat before, not even one that was still being written. It ends the activity reports of the chat before, and the new chat reports under a new conversation id.

### What is and is not saved

Saved: the transcript the user sees — user messages, complete assistant replies, stopped and incomplete assistant replies that have text, and past action rows (action name, label, arguments, status, time) — plus the model history with the shaped (cost-bounded) tool results, so `resume` continues from what the model last saw. The summary of earlier conversation, when the chat has one, is the first two messages of that history.

A stopped or incomplete reply that was saved returns with its "Stopped" or "Reply incomplete" mark and no Retry button. A restored user message followed by neither an assistant reply nor an action shows "No reply arrived" (`noReply`) under it. A chat holding a stopped or incomplete reply is cleared by an older app version that does not know the saved key.

Never saved: pending confirmations, notices, streaming, stopped or incomplete replies with no text, running actions, and results of actions without a codec. A summary that is still being written, or is written and not yet used, is not saved either; the messages it stands for still are, so nothing is lost.

### Result codecs

Without a codec, a past action is restored as a compact row. `risk` defaults to `Risk.read`, and only a registered read action carries a Refresh button: Refresh runs the same action with the same arguments and asks for confirmation again where the action requires it. An action that changes data must declare `Risk.write` or `Risk.critical`, or it will be offered Refresh; `write`, `critical` and unregistered rows show the action name, time and status only. To restore the full result card instead, give the action a `ResultCodec`:

```dart
'lookup_status': ActionPresentation(
  label: (context) => 'Lookup status',
  resultCodec: ResultCodec(
    toJson: (result) => (result as Map<String, Object?>?)?['status'],
    fromJson: (json) => {'status': json},
  ),
  resultCard: (context, view) => Text('Status: ${(view.result as Map)['status']}'),
),
```

`toJson` reduces the finished result to a JSON value when the chat is saved; `fromJson` rebuilds it on restore, and the host `resultCard` draws it under an "Earlier conversation" caption, without a Refresh button. A throw, or a value `jsonEncode` refuses, leaves the result out and is reported once through `onDiagnostic`; the row is shown instead. Codecs reach the controller only through `AgentChatView`'s `actions`, so a controller used without a view stores no result. A later visit without the codec writes the stored value back unchanged, so nothing is lost.

### Encryption, servers, and the web

The kit stores plain JSON and encrypts nothing. To encrypt, or to keep chats on your own server, implement `ConversationStore` (`load`, `save`, `clear`, each by key) and pass your store to `ChatPersistence`; the record's shape and rules are in the `shikkit_core` README, under **Conversation store**. `FileConversationStore` needs `dart:io`, so the web needs its own store.

Saving a full result through a codec stores user data in plain text. What to store, where, and how it is deleted is the host's duty; `forgetConversation()` is the deletion call.

### Cost

`off` and `show` add no tokens. `resume` sends the restored history — bounded by the conversation's history policy — plus a fixed dated line of about 40 tokens on every request. With `HistoryPolicy.unlimited` there is no bound. A long chat makes an occasional extra model call to write its summary, which makes the whole chat cheaper; to turn that off, set the conversation's history policy to `OlderTurns.shorten` or `OlderTurns.drop`, as the `shikkit_core` README describes.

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

With `relaySwitchesActions` on the conversation (see the `shikkit_core` README), the relay's list of switched-off actions hides a listed chip too, or shows it disabled under `UnavailableQuickReply.disable`. Chips never wait for the relay: they appear as soon as the app's own condition allows, and one goes away when the list arrives. The list is read when the bar appears, after a run, and after a new chat or restore, at most once per 5 minutes; a new chat, a restored chat and `forgetConversation()` drop it. A switch takes effect at the first action needed after the list is 5 minutes old, or at the next action for a chat that has no list yet. The app's own server stays the boundary for an action that must not run.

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

### Blocks, buttons and the status row

`actionBlock` (`ChatBlockStyle`) styles everything belonging to an action: the live action group, a restored past-action row, and a restored result card with its caption. `confirmationBlock` (`ChatBlockStyle`) styles the confirmation card and never changes when only the action block is set. Both take `backgroundColor`, `borderColor`, `borderRadius`, `padding`, or no container at all with `ChatBlockStyle.plain`. The border is always 1 dp wide; a transparent `borderColor` removes it. Plain wins over a background, border or radius set on the same block, keeps the padding, and removes the confirmation's shadow. Content is never clipped to the rounded corners.

Each unset option falls back on its own, to radius 16 and an `outlineVariant` border for actions, radius 20 and no border for the confirmation; one block never follows the other. Default paddings (`EdgeInsetsDirectional`, start, top, end, bottom):

| Frame | Padding |
| --- | --- |
| Action block, live action group | 16, 8, 16, 12 |
| Action block, restored row | 16, 8, 16, 8 |
| Action block, restored result card with caption | 16, 8, 16, 12 |
| Confirmation block | 16, 12 |

`confirmationButtons` (`ConfirmationButtonsStyle`) styles the accept and reject buttons and arranges them: see **Confirmation block and buttons** under Confirmation.

The routine status row (thinking, responding, running action and waiting for confirmation) has its own settings:

- `statusRunningSurface` — background of the running row and the held "action finished" line; default `primary`.
- `statusWaitingSurface` — background of the waiting row; default `onSurface` at 22% over `surfaceContainerLow`.
- `statusWaitingOn` — text and dot color of the waiting row; default `labelStyle`'s color, then `onSurface`.
- `statusRowBorderRadius` — one corner radius for thinking, responding, running and waiting, on one or two lines; default square. It never changes the error, budget or sign-in strips.

### Moving from the old settings

The six settings in the table below were removed in 0.13.0, with no aliases: writing or reading one (on the view or the app theme) is a build error naming it.

| Old setting | Replacement |
| --- | --- |
| `cardColor` | `actionBlock.backgroundColor`, `confirmationBlock.backgroundColor` or `statusWaitingSurface` |
| `cardShape` | `actionBlock` or `confirmationBlock` `borderColor` and `borderRadius` |
| `cardPadding` | `confirmationBlock.padding` |
| `confirmationShape` | `confirmationBlock` `borderColor` and `borderRadius` |
| `acceptColor` | `confirmationButtons.accept` or `statusRunningSurface` |
| `rejectColor` | `confirmationButtons.reject` or `statusWaitingSurface` |

Shapes that are not rounded rectangles, and borders thicker than 1 dp, have no replacement.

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

Add a language with `withOverrides`. A code in the map replaces the built-in strings for that language. A code in neither the map nor the built-in table resolves to English. `copyWith` starts from a complete set. Parameterized strings (`runningAction`, `confirmationTitle`, `semanticsStatusChanged`, the limit and action-done notices, the usage notices and the other action lines) take the pattern, including `{label}`, `{status}`, `{time}`, `{percent}`, `{hours}` or `{minutes}`, not a sentence that is already filled in.

`connectionFailed`, `noReply`, `replyUnfinished`, `replyFiltered`, `usageLeftIn`, `usageLeftUntil`, `durationHoursMinutes` and `durationMinutes` are required fields of `ShikKitStrings` (also in `copyWith`). Hosts that call the `ShikKitStrings` constructor directly must pass all eight (54 keys in all); build on `ShikKitStrings.en` or `ShikKitStrings.ar` with `copyWith`, or pass your own translations, to migrate.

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

Stop can land at any moment of a run, and the chat keeps working after it:

- A message sent while an earlier run is still ending appears in the chat at once and runs after that run has ended. This includes a run a closed screen left on the same conversation, such as an action that is still running. At most one run waits, and Stop on the waiting message keeps it in the chat and runs nothing. A provider without streaming cannot be cancelled, so after Stop the next message waits until that provider returns.
- The text leaves the input field only when its message appears in the chat. It stays in the field whenever the send is not accepted: the user is signed out, the sign-in check fails, or another send or a quick reply came first.
- A sign-in check that fails inside `send()`, `runQuickReply()`, or the check made when the controller is created goes to `onDiagnostic`. The call ends normally and the chat stays usable.
- What a stopped run reports later lands nowhere: its text, confirmation request, or error is dropped, a confirmation it asks for is refused, and only an action that had already started still fills its own card. `phase` and `lastStop` follow the newest run.

The composer shows Stop while the phase is thinking, responding, or waiting for confirmation, and only when `showStopButton` is true. After a provider error, `retry()` continues the last turn when `canRetry` is true.

A turn stopped by the usage limit is not retryable — a retry could only hit the same limit — so the banner shows no Retry button. The banner says the limit is reached (`limitReached`) and, when the relay said when it resets, adds the continue time in the device's local time (`limitReachedUntil`): the localized time under Material localizations (honoring the 24-hour setting), `HH:mm` without them, and the date too when the reset is on a later local day. A reset time already in the past counts as unknown.

When an action succeeded in the turn and the follow-up reply then fails for a reason other than the limit, the banner says the action is done and the assistant cannot reply right now (`actionDoneNoReply` with the action's label) instead of showing the generic error. Retry continues from the action's result without running it again, and the action's card stays done. A declined or failed action alone keeps the generic error, and so does a failed quick reply. The new banner texts are announced with the status-change prefix.

When an empty reply ended the turn, the banner shows `replyUnfinished` ("The assistant couldn't finish its reply. Please try again.") for a reply cut by the length limit or ended another way, and `replyFiltered` ("The assistant can't answer this message. Try asking in a different way.") when the provider blocked it, both with Retry. A host that replaced only `errorGeneric` still gets these two messages; replace `replyUnfinished` and `replyFiltered` to change them. When a provider call fails before any answer arrives — no network, the server is down, or no answer arrives in time — the banner shows `connectionFailed` ("Couldn't reach the assistant. Check your internet connection and try again.") with Retry. Once any answer has begun, an HTTP error, an unreadable answer or a reply that broke off keeps the general error (`errorGeneric`). Limit reached, an unavailable action and a finished action keep precedence, and `connectionFailed` has its own text, so a host that replaces `errorGeneric` still shows the connection message unless it replaces `connectionFailed` too. `connectionFailed`, `replyUnfinished` and `replyFiltered` are required fields of `ShikKitStrings` (also in `copyWith`), replaceable like the kit's other texts.

A quick reply refused because its action is unavailable — by the relay's list or by the app's own `availableWhen` — shows `actionUnavailable` ("This service isn't available right now.", or "هذه الخدمة غير متاحة الآن." in Arabic) in place of the general error, with no Retry button. This also applies with `relaySwitchesActions` off. `actionUnavailable` is a required field of `ShikKitStrings` (also in `copyWith`), replaceable like the kit's other texts; the banner message is cleared by the next accepted message or tap and by a new chat. While a tapped quick reply waits for its check (at most 3 seconds), its chip shows an 18 dp progress ring in the primary colour in place of its icon (a static three-quarter ring under reduced motion) with the screen-reader label `runningAction(label)`, and no chip is tappable.

The user can send a new message after any error — a failed or refused quick reply, the step limit, a provider error, or a limit notice — and the transcript is not cleared: earlier messages, partial replies, and notices stay. Sending ends the offer to retry, and `retry()` removes only the failed turn's partial reply and error notice. A spent budget and a signed-out user still block sending.

## Material

The widgets read the ambient `Theme`. `AgentChatView` has no `Scaffold`; put it in your own page. `AgentChatScreen` provides the `Scaffold` and an app bar when `title` is set.

## Web

A proxy that buffers server-sent events delivers the reply in one chunk. The transcript still renders whatever deltas arrive, so the user sees the full reply at once. That is a deployment characteristic of the proxy, not a bug in the widget.

## API keys

Do not ship a provider API key inside the app. Direct `apiKey` mode is for development only. The production path is proxy mode. The warning and the `ProviderConfig` rules are in `https://github.com/shikkit/shikkit-flutter/blob/main/packages/shikkit_core/README.md`, under **Quick-start** ("Direct API-key mode is not for production.").

## License

Licensed under Apache-2.0. See [LICENSING.md](https://github.com/shikkit/shikkit-flutter/blob/main/LICENSING.md).
