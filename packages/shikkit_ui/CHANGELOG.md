## 0.14.0

- Added (CR-0054): `UsageIndicator` with `UsageIndicator.hidden` (the default), `UsageIndicator.always` and `UsageIndicator.nearLimit({int percentLeft = 25})`, plus `usageIndicator` on `AgentChatView` and `AgentChatScreen`. When shown, a small ring inside the writing field shows the share of the usage limit left. The number is read when the chat is shown, after each turn and after a new chat. Tapping, hovering or focusing the ring shows the share left and when it renews. With the default `hidden`, no ring appears and no usage request is sent.
- Added (CR-0054): four new required `ShikKitStrings` parameters — `usageLeftIn`, `usageLeftUntil`, `durationHoursMinutes` and `durationMinutes` (54 keys in all), also in `copyWith`, `==` and `hashCode`, in English and Arabic. Breaking for hosts that call the `ShikKitStrings` constructor directly. Migration: build on `ShikKitStrings.en`/`.ar` with `copyWith`, or pass translations.
- For own relays (CR-0054): `usage` in the `/allowances` answer is optional. Without it there is no indicator.
- Requires `shikkit_core: ^1.19.0`.

## 0.13.0

- **Breaking** (CR-0049): `cardColor`, `cardShape`, `cardPadding`, `confirmationShape`, `acceptColor` and `rejectColor` are removed from `AgentChatTheme` with no aliases, so writing or reading one (on the view or the app theme) is a build error naming it.

  | Removed | Use |
  |---|---|
  | `cardColor` | `actionBlock.backgroundColor`, `confirmationBlock.backgroundColor` or `statusWaitingSurface` |
  | `cardShape` | `actionBlock` or `confirmationBlock` `borderColor` and `borderRadius` |
  | `cardPadding` | `confirmationBlock.padding` |
  | `confirmationShape` | `confirmationBlock` `borderColor` and `borderRadius` |
  | `acceptColor` | `confirmationButtons.accept` or `statusRunningSurface` |
  | `rejectColor` | `confirmationButtons.reject` or `statusWaitingSurface` |

  A shape that is not a rounded rectangle, and a border thicker than 1 dp, have no replacement. A card shape no longer reshapes the confirmation: set `confirmationBlock` too. An app that read one of these values takes the default from the ambient `ColorScheme`: card color `surfaceContainerLow`, accept `primary`, reject `onSurface`. The default shapes are radius 16 with an `outlineVariant` border (actions) and radius 20 with no border (confirmation), and the default confirmation padding is 16 / 12. Nothing changes for an app that sets none of them.

## 0.12.0

- Added (CR-0048): two new banner messages, `replyUnfinished` ("The assistant couldn't finish its reply. Please try again." / "لم يتمكن المساعد من إكمال الرد. حاول مرة أخرى.") and `replyFiltered` ("The assistant can't answer this message. Try asking in a different way." / "لا يستطيع المساعد الرد على هذه الرسالة. حاول صياغتها بطريقة أخرى."), in English and Arabic and replaceable like the kit's other texts. An empty reply shows `replyUnfinished` when it was cut by the length limit or ended another way, and `replyFiltered` when the provider blocked it, with Retry; it no longer shows the general error text, even in an app that replaced only `errorGeneric`. A finished action keeps its action-done message. Two new required `ShikKitStrings` parameters, `replyUnfinished` and `replyFiltered` (50 keys in all), also in `copyWith`, `==` and `hashCode`. Breaking for hosts that call the `ShikKitStrings` constructor directly. Migration: build on `ShikKitStrings.en`/`.ar` with `copyWith`, or pass translations.
- Changed (CR-0048): the six theme settings deprecated in 0.11.0 still work in 0.12.0 and will be removed in a later release.
- Requires `shikkit_core: ^1.18.0`.

## 0.11.0

- Added (CR-0045): `actionBlock` and `confirmationBlock` (`ChatBlockStyle`) style the action block (live action group, restored past-action row and restored result card) and the confirmation card with a background, a 1 dp border, a corner radius and padding, or no container at all with `ChatBlockStyle.plain`. Content is not clipped to rounded corners.
- Added (CR-0045): `confirmationButtons` (`ConfirmationButtonsStyle`) styles the accept and reject buttons (`ButtonStyle`) and arranges them side by side (default), stacked or full width. `backgroundBuilder`, `foregroundBuilder` and disabled-state values are not applied; each button keeps a 48×48 touch target, and a style that sets a background without a foreground gets a label color reaching 4.5:1 contrast.
- Added (CR-0045): `statusRunningSurface`, `statusWaitingSurface`, `statusWaitingOn` and `statusRowBorderRadius` style the routine status row (thinking, responding, running action and waiting for confirmation).
- Deprecated (CR-0045): `cardColor` (use `actionBlock.backgroundColor`, `confirmationBlock.backgroundColor` or `statusWaitingSurface`), `cardShape` (use `actionBlock` or `confirmationBlock` `borderColor` and `borderRadius`), `cardPadding` (use `confirmationBlock.padding`), `confirmationShape` (use `confirmationBlock` `borderColor` and `borderRadius`), `acceptColor` (use `confirmationButtons.accept` or `statusRunningSurface`) and `rejectColor` (use `confirmationButtons.reject` or `statusWaitingSurface`). All six are removed in 0.12.0. Shapes that are not rounded rectangles and borders thicker than 1 dp are not replaceable with the new settings.
- Changed (CR-0045): on compact-density or shrink-wrapped platforms the confirmation button row is 48 dp high instead of 40, matching the 48×48 touch target; the drawn buttons do not change.

## 0.10.0

- Added (CR-0041): assistant replies are drawn as formatted text — bold, italics, headings, numbered and bulleted lists, inline code and code blocks — in English and Arabic. Everything else stays as written: links show their label and address, and images, tables, HTML tags and web addresses are plain text that cannot be tapped or loaded. Formatting is on for every app and applies to assistant replies only; user messages, cards and notices keep their text as written. Copying or hearing a reply gives the words without the marks.
- Changed (CR-0041): a sent message or an accepted quick reply scrolls the list to the newest message and follows the reply. Scrolling up during a reply still holds.
- Changed (CR-0041): bubble times use the device's local time and 12- or 24-hour setting.
- Added (CR-0041): a stopped or broken-off reply with text is saved and restored with its "Stopped" or "Reply incomplete" mark and no Retry button. A restored user message followed by no reply or action shows "No reply arrived" (`noReply`) under it. A chat saved with such a reply is cleared by an older app version that does not know the saved key.
- Added (CR-0041): when a call fails before any answer arrives — no network, server down, or no answer in time — the error banner shows the connection message (`connectionFailed`) with Retry. Other failures keep the general error text. Limit reached, an unavailable action and a finished action keep precedence, and a host that replaces the general error text still gets the connection message.
- Added (CR-0041): two new required `ShikKitStrings` parameters, `connectionFailed` and `noReply` (48 keys in all), also in `copyWith`, `==` and `hashCode`. Breaking for hosts that call the `ShikKitStrings` constructor directly. Migration: build on `ShikKitStrings.en`/`.ar` with `copyWith`, or pass translations.
- Requires `shikkit_core: ^1.15.0`.

## 0.9.0
- Added (CR-0038): a new banner message in English and Arabic, `actionUnavailable` ("This service isn't available right now." / "هذه الخدمة غير متاحة الآن."), replaceable like the kit's other texts. Breaking for hosts that call the `ShikKitStrings` constructor directly: the field is a required constructor parameter. Migration: build on `ShikKitStrings.en`/`.ar` with `copyWith`, or pass translations.
- Changed (CR-0038): a quick reply refused because its action is unavailable — by the relay's switched-off list or by the app's own `availableWhen` — shows `actionUnavailable` in the banner instead of the general error, with no Retry button. This also applies with relay switching off. The message is cleared by the next accepted message or tap and by a new chat.
- Added (CR-0038): with `AgentConversation(relaySwitchesActions: true)` (requires `shikkit_core: ^1.14.0`), a quick reply whose action is switched off at the relay goes away when the list arrives (or shows disabled under `UnavailableQuickReply.disable`), while the others stay. Chips appear at once and never wait for the relay. A tapped quick reply waiting for its check shows an 18 dp progress ring in the primary colour in place of its icon (a static three-quarter ring under reduced motion) with the screen-reader label `runningAction(label)`, and no chip is tappable while it waits.
- Changed (CR-0038): `forgetConversation()` drops the relay's list of switched-off actions without starting a read, so a new chat at sign-out does not read the list of the user who is leaving, and `startNewChat()` drops it and reads a fresh list when the bar is shown.

## 0.8.0
- Added (CR-0037): the activity reports of `shikkit_core` 1.13.0, which this version requires. With reports on, the saved record holds the conversation's id and a resumed chat keeps it; a new chat, and a chat only shown again, get a new one. With reports off the record holds no id, as before.
- Added (CR-0037): `ActionResultView.toolCallId`, the id of the card's own action call. Optional and null by default. Pass it to `AgentConversation.reportOutcome` to tie an outcome the app reports to that action.
- Changed (CR-0037): `startNewChat()` and `forgetConversation()` end the activity reports of the chat before, also without a store and after `dispose()`. What waits is dropped, and nothing of that chat is reported from then on, not from an action still running; that action ends as before. An app calls `forgetConversation()` (or `startNewChat()`) before the next user signs in. `dispose()` alone does not end the reports.
- An app version from before this change that reads a chat saved with reports on clears that chat. Nothing changes with reports off.
## 0.7.2

- Fixed (CR-0031): on Flutter 3.32.0 to 3.32.5, a card with a layout builder no longer reports an error when its data changes while it is scrolled off screen. Nothing to change in the app.

## 0.7.1

- Fixed (CR-0027): the chat keeps answering after Stop. A message sent while an earlier run is still ending appears at once and runs after that run has ended, including a run a closed screen left on the same conversation, such as an action still running. At most one run waits, and Stop on the waiting message keeps it in the chat and runs nothing.
- Fixed (CR-0027): what a stopped run reports later lands on nothing newer. Its text, confirmation request, or error is dropped, a confirmation it asks for is refused, only an action that had already started still fills its own card, and `phase` and `lastStop` follow the newest run.
- Fixed (CR-0027): typed text leaves the input field only when its message appears in the chat. It stays in the field when the send is not accepted: the user is signed out, the sign-in check fails, or another send or a quick reply came first. While a sign-in check runs, `canSend` and `canRetry` are false, and of a message and a quick reply that overlap the first one runs.
- Fixed (CR-0027): a sign-in check that fails inside `send()`, `runQuickReply()`, or at the controller's creation goes to `onDiagnostic`. The call ends normally and the chat stays usable.
- Fixed (CR-0027): with restore on, a visit that ends during a running action saves the action once the run has ended, and the next visit waits for that save, at most 10 s, before it reads the record, so the action is back once. `forgetConversation()` and `startNewChat()` do not wait for it.
- Fixed (CR-0027): with restore on, a record the store does not answer for, or cannot read, is left as it is. The error goes to `onDiagnostic`, that visit saves nothing over it, and `startNewChat()` turns saving back on. A damaged record is cleared and replaced, as before.
- Fixed (CR-0027): text typed in a card's own field stays there while the chat is open, through new messages, a confirmation card, another action, and scrolling the card off screen and back.
- Requires `shikkit_core: ^1.10.1` (a cancelled streamed run ends without waiting for the provider).

## 0.7.0

- Added (CR-0023): three new banner messages, in English and Arabic, replaceable like the kit's other texts — `limitReached` ("You've reached your usage limit. Try again later."), `limitReachedUntil(String time)`, and `actionDoneNoReply(String label)`. Breaking for hosts that call the `ShikKitStrings` constructor directly: the three fields are required constructor parameters. Migration: build on `ShikKitStrings.en`/`.ar` with `copyWith`, or pass translations.
- Changed (CR-0023): a turn stopped by the usage limit offers no Retry button — `canRetry` is false while `canSend` stays true — and the banner explains the limit. With a future reset time it adds the continue time in the device's local time (localized under Material localizations, honoring the 24-hour setting, `HH:mm` without them, plus the date on a later local day); no reset time or a past one counts as unknown.
- Added (CR-0023): when an action succeeded in a turn and the follow-up model request fails for a reason other than the limit, the banner says the action is done and the assistant cannot reply right now (`actionDoneNoReply` with the action's label) instead of the generic error, and Retry continues from the action's result without running it again; the action's card stays done. A declined or failed action alone, and a failed quick reply, keep the generic error. The banner text is cleared by a new send, a retry, or a failed quick reply.
- The new texts are announced with the existing status-change semantics prefix inside the live region; styling, tokens, and every other banner text are unchanged.
- Added (CR-0025): conversation restore. The `persistence` parameter on `AgentChatController` takes a `ChatPersistence` (store, key, mode, retention) and works at `ConversationRestore.off` (the default: the store sees no calls), `show` (the earlier transcript returns under an "Earlier conversation" divider and the assistant starts fresh) or `resume` (the assistant also continues from the saved history). `startNewChat()` and the new New chat app-bar button (shown at `show`/`resume` only, disabled while an action runs) clear the stored chat and cancel a running turn without touching the usage totals or the budget guard; `forgetConversation()` is the sign-out call — it clears the store in every mode, works after dispose, and stops that controller saving until its next `startNewChat()`. Saves run after each turn ends and never delay the chat.
- Added (CR-0025): restored past actions show as a compact row — action name, time and status — and, for registered `Risk.read` actions only (CR-0028), a Refresh button that runs the same action with the same arguments and asks for confirmation again where required; `ResultCodec` on `ActionPresentation` stores a finished result as JSON and restores the full `resultCard` on the next visit (codecs work only through `AgentChatView`; a controller used without a view stores no result). Four new texts, in English and Arabic and replaceable like the kit's others: `newChatLabel`, `earlierConversation`, `pastActionRow(label, time)`, `refreshLabel`. Breaking for hosts that call the `ShikKitStrings` constructor directly: the four fields are required constructor parameters. Migration: build on `ShikKitStrings.en`/`.ar` with `copyWith`.
- Changed (CR-0028): the Refresh button appears only on a registered action whose `risk` is `Risk.read`; `write`, `critical` and unregistered rows show name, time and status only, and `chatRefreshPastAction` runs nothing for them. An action that changes data must declare `Risk.write` or `Risk.critical` (`risk` defaults to `Risk.read`), or it will be offered Refresh.
- Requires `shikkit_core: ^1.10.0` (default history policy, 413 retry, streamed relay request ids, bounded error bodies, conversation store and history export/import).

## 0.6.1

- Fixed (CR-0026): sending works after an error. A send from the error phase — after a failed or refused quick reply, the step limit, or a provider error — starts a new turn: the message is delivered and answered, the offer to retry ends, and earlier messages, partial replies, and notices stay in the transcript. A spent budget and a signed-out user still block sending.
- Fixed (CR-0026): `retry()` removes only the failed turn's partial reply and error notice; entries from earlier turns stay in the transcript.

## 0.6.0

- Changed (CR-0022): quick-reply chips of actions that are currently unavailable are now hidden by default. Availability is read when the bar appears and again after each run; a condition that has not answered yet, or one that fails, counts as unavailable, so a hidden action is never briefly offered. Requires `shikkit_core: ^1.9.0`, which refuses UI-started runs of unavailable actions.
- Added (CR-0022): the `unavailableQuickReplies` parameter on `AgentChatView` and `AgentChatScreen`. `UnavailableQuickReply.disable` shows such chips disabled instead of hidden. A chip whose `QuickReply.isAvailable` returns false is still disabled on its own, and a chip naming an unregistered action, or an action with no availability condition, behaves as before.
- Changed (CR-0022): while a tapped chip's availability condition is being checked, `AgentChatController.canSend` and `canRetry` are false and `runQuickReply` is ignored, so a slow condition cannot open a second run, throw from the conversation, or lose the typed text.

## 0.5.1

- Added (CR-0019): the confirmation card renders record arguments (maps) and lists of records as one line per field — a label line, numbered items, and indented field lines that mirror in RTL — instead of raw map or list text. Nested records indent further, long field values collapse and expand per line, absent fields are not shown, and a null shows empty. Scalar and scalar-list arguments, empty lists, and a host `confirmationDetail` behave as before. No new public API.

## 0.5.0

- Renamed from agent_kit_ui before the first publish (CR-0012).
- Adds the Apache-2.0 licence file, the pubspec metadata (repository, homepage, issue tracker) and `example/main.dart` ahead of the first publish (CR-0009).
- Added: `ChatStopDetails` and `AgentChatController.lastStop` — the typed, immutable record of why the last turn stopped (reason plus classified provider failure, with a derived `resetAt`). Null until the first turn ends or a sign-in check reports signed out; cleared when a send, retry, or quick reply can start a turn (a retry clears it at start, covered by the retry's phase notification). A relay rejection carries the failure while a local sign-out does not, so the two are distinguishable. A failed quick reply (unknown action, invalid arguments, or a handler failure) reports `providerError`, never `completed`; a quick reply cancelled with `stop()` reports `cancelled` with no failure. A quick reply whose sign-in check fails inside the core now ends in the `signedOut` phase (with `lastStop` reporting `unauthenticated`), instead of the generic error phase. No widget reads `lastStop` and no other phase transition changes.

## 0.4.0

- Lowers the SDK floors to Dart 3.8.0 and Flutter 3.32.0 (was Dart 3.11.0 / Flutter 3.41.0). On the floor, the screen-reader announcement path uses `SemanticsService.announce` with the same message and assertiveness (`sendAnnouncement` needs Flutter 3.38); behavior is unchanged and the ignore is dropped when the floor reaches 3.38.
- Adds the optional `statusForegroundColor` token: foreground for the routine presence row's label and typing dots on the full-tone states (thinking, responding, running action, held action-finished). The awaiting-confirmation row and the confirmation/action card labels are unaffected, and an unset token reproduces the previous appearance exactly.
- **Visual breaking change (API-compatible).** `AgentChatTheme` defaults now render the ShikKit design system (UI Redesign v1). Hosts relying on the old derived defaults will see visual changes with zero code changes; every explicitly set field is untouched. Re-pointed defaults: user bubble `primary`/`onPrimary`; assistant bubble `surfaceContainerHigh`; cards `surfaceContainerLow` at radius 16 with an `outlineVariant` hairline; `rejectColor` `onSurface`; `thinkingColor` `primary`; directional radius-20 bubbles (tail rule derived per role); stadium chips with an `outlineVariant` hairline; filled radius-28 composer, borderless at rest with a 2 dp `primary` focus border; chat padding `16×8`; transcript gap 12.
- Adds optional v1 tokens — status/action/avatar/jump color pairs, `tailRadius`, confirmation/status/action shapes, bubble/card/chip/composer/status padding, `tightGap`, `maxContentWidth` 720, `bubbleMaxWidth` 560, floating-surface elevations + `shadowColor`, `titleStyle`/`bodyStyle`/`codeStyle`/`emptyTitleStyle`, and `AgentChatMotion` (fast/base/emphasis durations + enter/exit/standard curves) with `respectDisableAnimations`. Constructing `AgentChatTheme()` with no arguments yields the complete new design system. No API removals, no dependency changes, no new strings.

## 0.2.0

- `ActionPresentation.confirmationText`: per-language user text for the confirmation card. The card line resolves presentation text, then `ConfirmationRequest.confirmationText`, then the description; blank and throwing callbacks fall through.
- The card line detects its text direction, so Arabic user text reads right-to-left even in a left-to-right app.

## 0.1.0

- Drop-in `AgentChatView` and `AgentChatScreen` with streaming replies and visible `ChatPhase` states.
- Confirmation card gate: a required action waits until the user accepts.
- `QuickReply` chips that run an action with no provider call.
- Custom result cards via `ActionPresentation`, and `AgentChatTheme`.
- Built-in English and Arabic strings, including right-to-left layout.
- `onActionCompleted` host refresh callback.
- Stop, retry, and lifecycle handling when the last view leaves.
