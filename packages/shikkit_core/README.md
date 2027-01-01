# shikkit_core

Provider-agnostic tool runtime for in-app assistants. Register actions by constructing `AgentTool` and `ParamSpec` directly. The generator emits those same constructor calls.

## Quick-start

Add `shikkit_annotations` and `shikkit_core` to the host app. For the codegen path, also add `shikkit_generator` and `build_runner` as dev dependencies:

```yaml
dependencies:
  shikkit_annotations: ^1.0.0
  shikkit_core: ^1.18.0

dev_dependencies:
  shikkit_generator: ^1.0.0
  build_runner: ^2.15.0
```

Annotate one `Risk.read` function and one `Risk.critical` function with `requiresConfirmation: true` (see `shikkit_annotations`), then generate the registry list:

```bash
dart run build_runner build
```

That writes `<file>.shikkit.dart`, which exports `<file>AgentTools`. Register those tools with `registry.addAll(<file>AgentTools)`, or register the same actions by hand as in the sample below.

> **Direct API-key mode is not for production.** `ProviderConfig.direct` puts the provider key in the app. Use it for development. Production uses `ProviderConfig.proxy`: the app sends the user's token and the backend holds the key. See [Proxy mode](https://github.com/shikkit/shikkit-flutter/blob/main/docs/proxy-mode.md). A turn can stop with `TurnStopReason.limitReached`, `TurnStopReason.unauthenticated`, or `TurnStopReason.providerError` when `failure.kind` is `ProviderFailureKind.unavailable`.

Development:

```dart
final provider = OpenAiCompatibleProvider(
  ProviderConfig.direct(
    baseUrl: Uri.parse('https://api.openai.com/v1'),
    model: 'demo-model',
    apiKey: 'sk-example-do-not-use',
  ),
);
```

```dart
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';

Future<Map<String, Object?>> getItemStatus(String id) async => {'id': id};

Future<Map<String, Object?>> submitRequest(String id, ActionContext ctx) async {
  return {'id': id, 'idempotencyKey': ctx.idempotencyKey};
}

Future<String> readSessionToken() async => 'session-token';

Future<String> refreshSessionToken() async => 'refreshed-session-token';

bool signedIn() => true;

Future<bool> confirm(String actionName, Map<String, Object?> arguments) async {
  return actionName == 'submitRequest';
}

Future<void> main() async {
  final registry = AgentToolRegistry()
    ..add(
      AgentTool(
        name: 'getItemStatus',
        description: 'Look up the status of an item',
        params: [ParamSpec.string('id', 'Item id', required: true)],
        risk: Risk.read,
        handler: (args, ctx) => getItemStatus(args['id'] as String),
      ),
    )
    ..add(
      AgentTool(
        name: 'submitRequest',
        description: 'Submit a request',
        params: [ParamSpec.string('id', 'Request id', required: true)],
        risk: Risk.critical,
        requiresConfirmation: true,
        handler: (args, ctx) => submitRequest(args['id'] as String, ctx),
      ),
    );

  // Production. tokenProvider supplies the user token. refreshToken runs
  // once after a 401. See docs/proxy-mode.md.
  final provider = OpenAiCompatibleProvider(
    ProviderConfig.proxy(
      baseUrl: Uri.parse('https://proxy.example/v1'),
      model: 'demo-model',
      tokenProvider: readSessionToken,
      refreshToken: refreshSessionToken,
    ),
  );

  final conversation = AgentConversation(
    provider: provider,
    tools: registry,
    isAuthenticated: signedIn,
    onConfirm: (request) => confirm(request.actionName, request.arguments),
    onUsage: (turn, total) {},
    limits: const AgentLimits(maxSteps: 5),
    budget: ConversationBudgetGuard(
      0.50,
      const Pricing(inputPerMillionTokens: 1, outputPerMillionTokens: 2),
    ),
  );

  await conversation.send('What is the status of item abc?');
}
```

`getItemStatus`, `submitRequest`, `readSessionToken`, `refreshSessionToken`, `signedIn`, and `confirm` stand in for host code. `onConfirm` returns `Future<bool>`. Omit `refreshToken` and the one retry calls `tokenProvider` again.

Create one `AgentConversation` per signed-in user and never share it between users: it holds that user's model history, usage totals, and budget.

## Manual registration

Manual registration is the path for apps that cannot add `shikkit_generator` — for example, when another code generator in the app cannot share its `source_gen` version. It produces the same tool definitions as the generator.

```dart
import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:shikkit_core/shikkit_core.dart';

final registry = AgentToolRegistry()
  ..add(
    AgentTool(
      name: 'getItemStatus',
      description: 'Look up the status of an item',
      params: [ParamSpec.string('id', 'Item id', required: true)],
      risk: Risk.read,
      handler: (args, ctx) => getItemStatus(args['id'] as String),
    ),
  )
  ..add(
    AgentTool(
      name: 'submitRequest',
      description: 'Submit a request',
      params: [ParamSpec.string('id', 'Request id', required: true)],
      risk: Risk.critical,
      requiresConfirmation: true,
      handler: (args, ctx) => submitRequest(args['id'] as String, ctx),
    ),
  );
```

`risk: Risk.critical` always asks for confirmation, including when `requiresConfirmation` is false. `risk` defaults to `Risk.read`, and only a registered read action is offered Refresh on a restored past-action row in the chat UI: an action that changes data must declare `Risk.write` or `Risk.critical`, or it will be offered Refresh.

Pick distinctive action names (`submit_expense_report`, not `send`): `InjectionScreen.looksLikeInstruction`'s `actionNames` flags any untrusted text containing a registered name, so a name that is an ordinary word flags text that merely contains it.

### User-facing confirmation text

`AgentTool.confirmationText` is an optional sentence shown to the user on the confirmation card instead of the model-facing `description`. It is never sent to the model, and it must accurately describe what the action does.

```dart
AgentTool(
  name: 'submitRequest',
  description: 'Submit a request',
  confirmationText: 'Send your request now.',
  params: [ParamSpec.string('id', 'Request id', required: true)],
  risk: Risk.critical,
  handler: (args, ctx) => submitRequest(args['id'] as String, ctx),
);
```

A headless host reads it from the request the conversation hands to `onConfirm`: `ConfirmationRequest.confirmationText` is a copy of the tool's value (null when none was set), while `ConfirmationRequest.description` stays model-facing.

### Records and dates

`ParamSpec.object` declares one record and `ParamSpec.list` with item type `'object'` and `properties` declares a list of records; each field is itself a `ParamSpec`. Text parameters can require a `format` of `'date'` (`YYYY-MM-DD`) or `'date-time'` (RFC 3339). A list of texts takes `format` on the unnamed constructor.

```dart
final registry = AgentToolRegistry()
  ..add(
    AgentTool(
      name: 'create_order',
      description: 'Create an order',
      params: [
        ParamSpec.list(
          'lines',
          'The order lines',
          'object',
          properties: [
            ParamSpec.string('productId', 'Product id'),
            ParamSpec.integer('quantity', 'Units to order'),
          ],
        ),
        ParamSpec.string('expiry', 'Last valid day', format: 'date'),
      ],
      risk: Risk.critical,
      requiresConfirmation: true,
      handler: (args, ctx) => createOrder(args, ctx),
    ),
  );
```

Every field is checked at every level before the call runs: a value that is not an object, a missing required property, a null on a non-nullable field, a wrong field type, an unknown property, and a malformed date or date-time each end the call with the exact problem in the `invalidArguments` message, so an invalid call never reaches the handler. The handler receives the validated values as plain maps and lists:

```dart
Future<Map<String, Object?>> createOrder(
  Map<String, Object?> args,
  ActionContext ctx,
) async {
  final lines = (args['lines']! as List).cast<Map>();
  final firstProductId = lines.first['productId'] as String;
  final expiry = DateTime.parse(args['expiry']! as String);
  // ... submit through the host's services.
  return {'created': true};
}
```

Records nest at most three levels deep; a list of records counts as one level, and declaring more throws an `ArgumentError` that names the parameter. Keep field descriptions short: each one becomes a schema property that is sent with every request, so long field text is paid for on every call.

## Supported parameter types

| Dart type | `ParamSpec` | Schema `type` |
| --- | --- | --- |
| `String` | `ParamSpec.string` | `string` |
| `int` | `ParamSpec.integer` | `integer` |
| `double`, `num` | `ParamSpec.number` | `number` |
| `bool` | `ParamSpec.boolean` | `boolean` |
| enum | `ParamSpec.enumeration` | `enum` (`enumValues` are the value names) |
| `List<T>` of the types above | `ParamSpec.list` | `list` (`itemType` is the item schema type) |
| record | `ParamSpec.object` with `properties:` | `object` (`properties`, `required`, `additionalProperties: false`) |
| list of records | `ParamSpec.list(..., 'object', properties:)` | `array` of `object` |
| `String` date or date-time | `ParamSpec.string(..., format: 'date' \| 'date-time')` | `string` with `format` |
| list of dates | `ParamSpec(..., type: 'list', itemType: 'string', format: ...)` | `array` of `string` with `format` |

Optional positional and named parameters use `required: false`. Nullable types use `nullable: true`. `ActionContext` is passed by the loop and is not a schema parameter.

Records nest at most three levels deep (a list of records counts as one level); declaring deeper throws an `ArgumentError` at construction. Keep field descriptions short — they are sent with every request.

## Cost controls

Pass `costControls` on `AgentConversation`. With no history setting — including `CostControls()` without `history` — the conversation applies a standard policy that keeps earlier conversation at or under 6000 estimated tokens and, in a long chat, replaces the oldest turns by a summary written by one extra model call; pass `HistoryPolicy.unlimited` to send everything. A `ResultView` on one action still applies when `costControls` is null, and the 8000-character result ceiling applies with and without cost controls.

### ResultView

`ResultView` chooses which parts of an action result are written into history. The handler's return value is unchanged; the host still sees the full object. An invalid-arguments message is sent as-is. A handler error goes through `CostControls.errorSerializer` when the host sets one, and that encoded payload is cut at the same ceiling with the same notice as a successful result; the short default failure payload is never cut.

Declare it on `@AgentAction(resultView:)` or on `AgentTool(resultView:)`. Every argument is optional. An empty view changes nothing.

| Field | Meaning |
| --- | --- |
| `fields` | Top-level keys kept on each map, or on each item of a list. Non-empty when given. |
| `maxItems` | How many list items to keep (`>= 1`). A truncated list is sent as `{"items": [...], "omittedItems": N}`. |
| `itemsKey` | List-valued key inside a map result. Other top-level keys stay; the list is shortened and `omittedItems` is added. |
| `maxChars` | Per-action character ceiling (`>= 1`). Overrides `CostControls.defaultResultMaxChars`. Text past the ceiling is cut and ends with `…[truncated N characters]`. |

Shaping order is `resultMapper`, then the view, then the ceiling. A view that does not match the result (none of `fields` on the first map item, or `itemsKey` missing or not a list) keeps the full result bounded by the ceiling and reports `ViewMismatch` through `CostControls.onDiagnostic`.

```dart
@AgentAction(
  description: 'Search records',
  resultView: ResultView(
    fields: ['id', 'label'],
    maxItems: 5,
    itemsKey: 'entries',
    maxChars: 2000,
  ),
)
Future<Map<String, Object?>> searchRecords(@Param('Query') String query) =>
    store.search(query);
```

### CostControls and HistoryPolicy

```dart
final conversation = AgentConversation(
  // ... provider, tools, isAuthenticated ...
  costControls: CostControls(
    defaultResultMaxChars: 8000,
    onDiagnostic: (diagnostic) {},
    history: const HistoryPolicy(
      maxTokens: 4000,
      staleResultAfterTurns: 2,
      keepRecentTurns: 1,
      olderTurns: OlderTurns.summarize,
      shortenToChars: 200,
    ),
  ),
);
```

A conversation with no `history` setting uses a standard policy: `maxTokens: 6000`, `olderTurns: OlderTurns.summarize`, `shortenToChars: 200`, `keepRecentTurns: 1`. Results are not cleared by age: they stay intact while the history is under the limit. Over the limit, the oldest results are cleared first, then older turns are summarized (see the next section); until a summary is ready they are shortened, and the oldest unprotected turns are dropped whole when shortening alone cannot reach the bound. Nothing disappears from what the user sees; only the request is smaller. To clear results after two turns as the earlier standard policy did, set `staleResultAfterTurns: 2` in a `HistoryPolicy` of your own. Pass `history: HistoryPolicy.unlimited` to send the full conversation every time, which matches the behavior before the default existed apart from the result ceiling.

A `history` setting of your own is applied as written and makes no summary call unless it sets `olderTurns: OlderTurns.summarize`. `OlderTurns.drop` removes whole unprotected turns after stale results are cleared, `OlderTurns.shorten` keeps a short user and assistant pair and never drops a turn, and `OlderTurns.summarize` summarizes, shortening and then dropping while no summary is ready. A policy that summarizes and sets no `maxTokens` has a limit of 6000 estimated tokens. `maxTurns` keeps its meaning under every value: turns past the count are removed whole, and they are not summarized.

### Summary of earlier conversation

With `olderTurns: OlderTurns.summarize`, a long chat is summarized instead of only cut, so the assistant still knows what was said at its start.

- **When.** After a reply that completed, when the history is at 75% of its limit (4500 estimated tokens for the standard policy) or more, the conversation makes one model call in the background with its own provider. The call folds whole turns from the oldest until the rest is at about 35% of the limit, and never the last two turns (more when `keepRecentTurns` is higher than two). No reply waits for it, one is written at a time, and it is used from the next message the user sends. A reply that failed or was stopped starts none.
- **What the model receives.** The folded turns leave the history. In their place, first in every request, is the result of a call named `earlier_conversation`: a fixed note, the summary text (at most 2400 characters) and an action list. The kit writes the list itself: one line for each folded action that changes data (`risk` `write` or `critical`), with its name, arguments and outcome, the last 40 lines. A later summary takes the earlier one in, so there is never more than one.
- **Cost.** One extra call per summary, with no tools and at most 1024 output tokens. In a trial of 130 messages it came to 1 to 4 extra calls, 1.6% to 5.6% of what the chat spent, and the whole chat was 11% to 16% cheaper because each request carried less. These are estimates without prompt-cache discounts; each new summary also changes the start of the history, so the provider's cache of it is rebuilt once. The spending guard (`BudgetGuard`) is asked before the call and told its usage, which is added to the usage reported for the next message. The call is never streamed and adds no step, event or call record.
- **What the user sees.** Nothing: no row, text, progress sign or setting.
- **When it fails.** A provider error, a refusal by the spending guard or an empty reply costs the user nothing. The chat goes on with the shorten and drop rules, `onDiagnostic` receives one `ShapingFailed` whose `toolName` is `earlier_conversation`, and the next try is ten turns later. Over the limit with no summary ready, older turns are shortened and then dropped, as before.
- **One chat.** The summary belongs to one chat and is not memory across chats. It is saved and restored with the chat, as the first two messages of `exportHistory()`. A new chat (an empty `importHistory`) or any other import discards the summary of the chat before, including one still being written.
- **Reserved name.** Do not register an action named `earlier_conversation`: that name carries the summary.

To turn it off, set the history policy to shorten or to drop, or send everything:

```dart
costControls: const CostControls(
  // The standard policy as it was before summaries: no extra call, and old
  // turns are only cut.
  history: HistoryPolicy(
    maxTokens: 6000,
    staleResultAfterTurns: 2,
    olderTurns: OlderTurns.shorten,
    shortenToChars: 200,
    keepRecentTurns: 1,
  ),
),
```

A test with a fake provider that scripts a fixed queue of replies can see one more `complete` call in a long chat. The request is recognized by its `system` text, which starts with `You keep the memory of a chat assistant.`; answer it with its own reply or an error.

### Outcome of an action result

How an action ended is kept with its result, so the assistant can still tell whether an earlier action succeeded, failed, was declined by the user or did not run. A result that is cleared reads `[Earlier result omitted to save cost.]` followed, when the outcome is known, by one space and `Outcome: succeeded.`, `Outcome: failed.`, `Outcome: declined by the user.` or `Outcome: not run.` The same outcome is in the action list of a summary. An outcome that cannot be known states none in a cleared result and reads `unknown` in the action list.

A handler that throws failed, and a handler that returns succeeded. An action that reports a refusal by returning a value needs an outcome function, or the model is told it succeeded:

```dart
AgentTool(
  name: 'submit_order',
  description: 'Submit the cart as an order',
  params: const [],
  risk: Risk.critical,
  outcomeOf: (result) => switch (result) {
    Order() => ReturnedOutcome.succeeded,
    Notice(code: 'unknown_outcome') => ReturnedOutcome.unknown,
    Notice() => ReturnedOutcome.failed,
    _ => ReturnedOutcome.unknown,
  },
  handler: (args, ctx) => store.submit(args),
);
```

`outcomeOf` runs once per returned result, with the raw value before any result mapping, for actions the model asked for and for actions started from the interface. It does not run when the handler threw, when the user declined or when the action did not run. A throw inside it means unknown and the chat goes on. It changes only what the model is told later about this result: the result the model first receives, the outcome stream, the events and the result cards stay as they are. It is not an annotation field: give a generated action one with `AgentTool.copyWith(outcomeOf: ...)`, as for `availableWhen`. The same call sets `reportDetails` (see [Activity reports](#activity-reports)).

In a restored chat the outcome is recovered only when it can be told for certain: from the fixed declined, failed and not-run texts and from a cleared result. An uncleared result of an action that has an outcome function counts as unknown, and so does one of an action that is not registered at the time of the restore.

When the relay refuses a request as too large (HTTP 413), the conversation retries exactly once with a tighter, request-only view of the same history — half the token bound in use (floor 500), results kept for one turn — without running any action again and without changing the stored history. A second refusal ends the turn with the provider error. The refusal is reported once as `HistoryLimitUnmet` through `onDiagnostic`.

Starting values:

- `defaultResultMaxChars: 8000` — about two thousand estimated tokens for one result, large enough for a structured payload and the constructor default.
- `maxTokens: 4000` — history-only ceiling (characters ÷ 4), about 16 KB of replayed turns, so a long chat stops growing with every turn.
- `staleResultAfterTurns` — unset in the standard policy, so results stay until the size limit is reached. Set it (for example to `2`) to replace tool results older than that many completed turns first, which is where most of the prompt growth sits.
- `keepRecentTurns: 1` — the latest completed turn stays verbatim; the turn in progress is always left alone.
- `olderTurns` — what happens to unprotected turns after stale results are cleared. `OlderTurns.drop` removes them whole, which removes more than a shortened recap; `OlderTurns.shorten` keeps a short user and assistant pair; `OlderTurns.summarize` replaces them by a summary, and shortens and then drops them while no summary is ready.
- `shortenToChars: 200` — used when `olderTurns` is `OlderTurns.shorten` or `OlderTurns.summarize`; two hundred characters is a one-line reminder of that turn (minimum 20).
- Leave `maxTurns` unset at first — the token ceiling is enough until you want a hard turn window regardless of size.

`HistoryPolicy` with none of `maxTurns`, `maxTokens`, or `staleResultAfterTurns` set changes nothing, except that `olderTurns: OlderTurns.summarize` on its own keeps a limit of 6000 estimated tokens. Compaction runs once at the start of `send`, after the new user message and before the first model call, so every call inside that turn shares one history prefix. Stale tool results become `[Earlier result omitted to save cost.]`, with the outcome of the action after it when known, before any user or assistant text is dropped or shortened. The current turn and the last `keepRecentTurns` completed turns are never modified.

`onDiagnostic` receives `ShapingFailed`, `ViewMismatch`, `AvailabilityFailed`, `HistoryLimitUnmet`, and `FixedPartsExceedLimit`. A throw from the callback is ignored.

### availableWhen

Availability is not an annotation field. It reads live host state, so attach it after generation with `AgentTool.copyWith`. `copyWith` replaces `resultMapper`, `resultView`, `availableWhen`, `outcomeOf` or `reportDetails` and keeps the name, description, parameters, handler, risk, and confirmation flag. A null `availableWhen` means the tool is always offered. A false result, or a throw, leaves the tool out of the request; if the model names it anyway, the tool message is `The action is currently unavailable.` and the handler does not run. A throw also emits `AvailabilityFailed`. A UI-started run of a withheld action is refused the same way, before validation and confirmation. For an action that asks for confirmation, the condition is evaluated again after the approval and before the handler runs: a false result or a throw ends the call as unavailable exactly as a refusal — the handler does not run, the outcome is `invalidArguments` with the error `The action is currently unavailable.`, a model-requested call receives that text as its tool result, a UI-started run adds nothing to the history, and a throw also emits `AvailabilityFailed`. Cancelling while the second check is pending declines the call as any cancellation does; a rejected card, an action without a condition, and an action without a confirmation behave as before. `conversation.isActionAvailable(name)` answers whether an action may run right now — false for an unregistered name, a false condition, or a throw — which is what a chat screen reads before offering a chip.

```dart
registry.addAll([
  for (final tool in fileAgentTools)
    tool.name == 'submitRequest'
        ? tool.copyWith(availableWhen: () => readyToSubmit())
        : tool,
]);
```

### Cached-input pricing

`Pricing.cachedInputPerMillionTokens` is the USD price of one million prompt tokens served from the provider cache. When it is null, those tokens are priced at `inputPerMillionTokens`. `UsageReport.cachedInputTokens` is the cached portion of the prompt; it stays null when the provider does not report a cached count.

```dart
budget: ConversationBudgetGuard(
  0.50,
  const Pricing(
    inputPerMillionTokens: 2.5,
    outputPerMillionTokens: 10,
    cachedInputPerMillionTokens: 0.25,
  ),
),
```

### Reading savings and per-call records

`onUsage` still runs once per `send`. `UsageReport.savings` is a `CostSavings` value and does not change `inputTokens`, `outputTokens`, or `estimatedCostUsd`.

| Field | What it counts |
| --- | --- |
| `shapingTokens` | Tokens avoided by a smaller action result. |
| `staleResultTokens` | Tokens avoided by clearing stale tool results. |
| `historyTextTokens` | Tokens avoided by dropping or shortening older turns. |
| `withheldActionTokens` | Tokens avoided by leaving tool definitions out of the request. |
| `withheldActionCalls` | Tool definitions withheld across the calls in this span (a count). |
| `estimatedUsd` | Input-price estimate of `totalTokens`. |
| `totalTokens` | Sum of the four token fields. |

`TurnResult.calls` holds one `ModelCallInfo` per model call that returned in the turn:

| Field | Meaning |
| --- | --- |
| `step` | Zero-based index of the call within the turn. |
| `offeredActions` | Tools sent on this call. |
| `withheldActions` | Registered tools left out of this call. |
| `inputTokens` | Prompt tokens for this call. |
| `cachedInputTokens` | Prompt tokens the provider served from cache, or null. |
| `prefixReusedTokens` | Estimated tokens shared with the previous request's leading prefix. |
| `savings` | `CostSavings` for this call. |

All savings token figures are estimates (characters ÷ 4), including `prefixReusedTokens`. `CostSavings.estimatedUsd` is null unless a `ConversationBudgetGuard` supplies `Pricing`. Without that guard, `UsageReport.estimatedCostUsd` stays `0`.

## Turn behaviour and limits

`AgentLimits` caps each turn: `maxSteps` model calls at most (5 by default), and `maxResponseTokens` as the completion cap.

- **Empty reply.** A reply with no action call and no text, or only white space, is a failure: the turn ends with `TurnStopReason.providerError`, `failure.kind` `ProviderFailureKind.unavailable`, and `failure.emptyReply` saying why. `EmptyReplyReason.cut` means the reply ended by the length limit, `EmptyReplyReason.filtered` means the provider blocked it, and `EmptyReplyReason.other` is any other end or none given. The message is `The assistant can't answer this message. Try asking in a different way.` for `filtered`, and `The assistant couldn't finish its reply. Please try again.` for `cut` and `other`; the chat UI shows it with Retry. Every other failure has `failure.emptyReply` null and the same message as before. A developer who often sees `cut` can raise `MAX_OUTPUT_TOKENS` at the relay or lower the model's thinking with `REASONING_EFFORT`. The history is unchanged, the call is counted in usage, and `failure.relayRequestId` carries the relay's request id when there is one. White space alone produces no text events. Calling `continueTurn` after a finished action asks the model again without running the action a second time. A reply cut at the output limit keeps its text and ends with `[Response truncated: the model hit its output token limit.]`.
- **Last step.** When `maxSteps` is more than 1, the last allowed call still offers the same tools but with `tool_choice: none` (`ModelRequest.actionsAllowed: false`), so the model answers instead of asking for another action. An action asked for in that call is not run, needs no confirmation, emits no action events, and the turn ends with `TurnStopReason.maxSteps`. Text in that reply stays in the chat and history. With `maxSteps: 1` the only call may ask for an action.
- **Reply limit.** `AgentLimits.maxResponseTokens` defaults to 4096. In direct mode `max_tokens` is sent with every chat request, the limit or 4096 when none was set. In proxy mode with `OpenAiCompatibleProvider`, `max_tokens` is sent only when the developer set `maxResponseTokens` (even to 4096); otherwise it is left out and the relay's ceiling (`MAX_OUTPUT_TOKENS`, 4096 by default) applies. The background summary request always asks for 1024. When no limit is set, `ConversationBudgetGuard` projects the reply at 4096 tokens; set `maxResponseTokens` to project a different figure.

## The app's current state

A card can hold the app's own buttons, and the app changes its own state on other screens. Without help, the assistant answers from an earlier action result and says, for example, that an order is still waiting after the user sent it. Give the conversation one function that returns what is true now:

```dart
final conversation = AgentConversation(
  provider: provider,
  tools: registry,
  isAuthenticated: () => session.isOpen,
  systemPrompt: prompt,
  // What is true in the app now. It is sent with every request of a reply.
  currentState: () => {
    'cart': [
      for (final line in cart.lines)
        {'name': line.name, 'quantity': line.quantity},
    ],
    // An outcome the assistant should know about, not each tap.
    'pending_order': 'cancelled by the user',
  },
);
```

- **When it runs.** The conversation calls the function once at the start of each reply that asks the model, after the sign-in check: a new message or Retry. It does not call it for a signed-out user, for an action started by touch that asks no model, or for a reply that was already stopped. Because it runs before the first model call, read local data where possible; a network read delays the reply.
- **Where the value goes.** Every request of that reply holds the value once, just before the latest user message, as the result of an entry named `app_state`. It is not part of the user's words or of the system prompt. `app_state` is not offered to the model, and a call to it is answered as an unknown action. The value of a reply stays as it was read; if an action of that reply changes the state, the action's own result carries the newer data, and the next reply reads again.
- **What to send.** Only what the answer needs: codes, names, quantities and outcomes. Leave out prices, credit and personal data unless the answer needs them, because the value leaves the device in every request. The kit does not filter its fields. The model learns the state, not each tap, so put an outcome such as `cancelled by the user` in the value when the assistant should know it.
- **Size and cost.** The value is held to the ceiling of an action result: 8000 characters by default, or `CostControls.defaultResultMaxChars` when it is set. A longer value is cut and ends with `…[truncated N characters]`. It adds no model call. It counts toward the budget estimate like any other part of the request, so keep it small. Within a reply it stays in the same place, so a provider's prompt cache keeps working from call to call. Between replies it sits just before the latest message, so reuse of the previous reply's cached prompt ends where the earlier value was.
- **A slow or failing function.** If the function throws, returns a value that cannot be written as JSON, or does not answer within five seconds, the model receives `{"status":"error","code":"app_state_unavailable"}` with no detail of the error, and the reply goes on. The failure reaches `CostControls.onDiagnostic` as `ShapingFailed` for `app_state`. Each reply tries again. The user can stop the reply while it waits.
- **Nothing is saved.** The value is never part of the history or of a saved chat, never counts as a turn, and is never shown in the chat or reported as an action that ran.
- **Actions still check.** The value tells the assistant what is true now; it does not replace an action. An action still reads the app's state and applies its own checks when it runs.
- **The name `app_state` is reserved.** With `currentState` set, the conversation throws `ArgumentError` when an action with that name is registered. Without `currentState`, nothing changes.

If the system prompt says the assistant cannot know what the user pressed, change it: with `currentState` the assistant is told what is true at the start of each reply.

## Watching every action

`AgentConversation.observedEvents` is an opt-in broadcast stream of every `AgentEvent` of every run on the conversation — `send`, `sendStream`, `continueTurn`, and `runActionStream` — whether or not anyone listens to the run's own stream. Every ended action produces exactly one `ActionFinished` in one of four statuses: `succeeded`, `failed`, `declined`, and `invalidArguments`.

Attach an observer with `listen` before the run starts and remove it with `await sub.cancel()`. Nothing is buffered: with no listener the events are dropped, and an observer attached mid-run sees only later events.

```dart readme-count
Future<Map<String, int>> countDeclinedAndInvalidActions(
  AgentConversation conversation,
  Future<void> Function() run,
) async {
  var declined = 0, invalid = 0;
  final sub = conversation.observedEvents.listen((event) {
    if (event is! ActionFinished) return;
    switch (event.outcome.status) {
      case ActionStatus.declined:
        declined++;
      case ActionStatus.invalidArguments:
        invalid++;
      case ActionStatus.succeeded:
      case ActionStatus.failed:
        break;
    }
  });
  await run();
  await sub.cancel();
  return {'declined': declined, 'invalid': invalid};
}
```

Pass any entry point as `run`. A turn that requests one action the host declines and one call with invalid arguments counts one of each:

```dart
final counts = await countDeclinedAndInvalidActions(
  conversation,
  () => conversation.send('Go'),
);
// counts == {'declined': 1, 'invalid': 1}
```

Observers cannot change the conversation. The `ConfirmationRequested` an observer receives carries an inert copy of the decision: calling `approve()` on it does nothing, and the live decision stays on the run's own stream. A faulty observer cannot affect the conversation either: a listener that throws or never returns leaves the `TurnResult`, the event order, and the number of model calls unchanged, and every other listener still receives every event. Listener errors and slowness stay in the listener's own zone.

`actionOutcomes` is unchanged: it still reports `succeeded` and `failed` only, at the same moments as before. Declined and invalid actions appear on `observedEvents`.

## Activity reports

An action runs on the device, so a relay never sees how it ended. With activity reports on, the kit tells the relay: one event per ended action, one per ended run, and the outcomes the app reports itself. Reports are off by default.

```dart
final conversation = AgentConversation(
  provider: provider,
  tools: registry,
  isAuthenticated: signedIn,
  activityReports: const ActivityReports(
    // Off by default. On, a report also holds the arguments and the result
    // of an action, exactly as the model has them. The relay logs that content
    // only when its own LOG_ACTION_CONTENT setting is on.
    includeContent: false,
    // Off by default. On, the relay may record the text of the user's messages
    // and of the replies, when its own LOG_MESSAGES setting is on too.
    recordMessages: false,
    appVersion: '2.4.0',
    language: 'ar',
  ),
);
```

- **Two settings.** `ActivityReports()` sends the basic facts only. `includeContent: true` adds the arguments and the result of an action, as the model has them: what a result mapper or a `ResultView` hid from the model is not in the report either. Each is cut at 8000 characters and the event then says `content_cut: true`; an event that would be too large to send even alone goes without content. The relay logs that content only when its own `LOG_ACTION_CONTENT=on` is set. `recordMessages: true` lets the relay record the text of the user's messages and of the replies; it is independent of `includeContent`, it does nothing while reports are off, a report itself never holds message text, and the relay needs its own `LOG_MESSAGES=on` too. Both kinds are personal data: tell the users, limit who reads the log, and delete it in time. Anything a user types is logged as written.
- **Where they go.** `POST {base}/events`, through the chat's own address, sign-in and HTTP client, with at most 50 events and 64 KB per report. A report is never model input, approves nothing, adds no model call and never delays a chat: it leaves after a run ends, and nothing waits for it.
- **Needs the kit's provider.** Reports need `OpenAiCompatibleProvider` in proxy mode. With `ProviderConfig.direct`, with a provider the app wrote itself, or with a provider that wraps the kit's provider, nothing is reported, and that is not an error.
- **Reports can be lost.** At most 200 events wait. When the relay does not answer, answers too slowly (10 seconds) or cannot be reached, the same events go with the next run, with the same ids, and the oldest are dropped when more than 200 wait. When the relay answers `404` it does not take reports, and the kit sends no more in that conversation. Count an event `id` once.
- **One chat after another.** A new chat, a restored history and the call the chat UI makes at sign-out end the reports of the chat before, because the user may have changed. What waits is dropped, and nothing of a run that began earlier is reported, also when it ends later. The action itself runs to its end as before; only its report is lost. Reports start again with the next new chat or restored history.

### The conversation id

With reports on, every conversation has a random id, read with `conversation.conversationId`. It is on every report and, as the `X-ShikKit-Conversation-Id` request header, on every chat request, so a relay can add up the cost of one chat. A new conversation gets a new id. Every `importHistory` replaces it: `importHistory(messages, conversationId: id)` restores the id a saved chat was given, and an import without one makes a new id. `StoredConversation.conversationId` holds it in a saved chat; it is null and left out of `toJson()` while reports are off, so such a record is byte for byte what it was. `ProviderFailure.relayRequestId` is the relay's `X-ShikKit-Request-Id` of a failed model call, for the same join.

### What a report holds

Every report is `{"client": {...}, "events": [...]}`. The `client` block says where the events come from: `kit` (`flutter/<kit version>`), and `app_version`, `platform` (`android`, `ios`, `web`, `macos`, `windows` or `linux`) and `language` when they are known. An `appVersion` or `language` that is not 1 to 64 printable ASCII characters is not sent.

Every event has these fields:

| Field | Meaning |
| --- | --- |
| `id` | Random, 32 hex characters. Kept when a report is sent again, so count an event once. |
| `type` | `action`, `turn` or `outcome`. |
| `conversation_id` | The conversation id. |
| `age_ms` | How many milliseconds before the report was built the event happened, so a wrong device clock does no harm. |

An `action` event, when an action ended:

| Field | Meaning |
| --- | --- |
| `turn_id` | The run the action belongs to. |
| `tool_call_id` | The call. It can repeat in one chat, so an action is known by `turn_id` and `tool_call_id` together. |
| `action` | Its name. Left out when the model named an action the app does not have, and `result` is left out with it. |
| `origin` | `assistant` or `quick_reply`. |
| `status` | `succeeded`, `failed`, `declined` or `invalid_arguments`. |
| `returned` | `succeeded`, `failed` or `unknown`: what the outcome function said of the returned result. Only when a result was returned; `unknown` when that function threw. |
| `stopped` | `true` when a stop by the user kept the action from running, with a confirmation open or not, so it is not taken for a refusal. Only then. |
| `run_ms` | How long the handler ran. Only when it started. |
| `confirm_ms` | How long the user took to answer a confirmation. Only when the user answered. |
| `reason` | With `invalid_arguments` only: `unknown_action`, `unavailable` or `bad_arguments`. |
| `details` | The values the app picked with `reportDetails`. |
| `arguments`, `result`, `content_cut` | Only with `includeContent: true`. |

An action that only shows a card counts as succeeded when its card appears; the kit does not know whether the user looked at it.

A `turn` event, when a run ended:

| Field | Meaning |
| --- | --- |
| `turn_id` | The run. |
| `stop_reason` | `completed`, `max_steps`, `budget_exceeded`, `provider_error`, `unauthenticated`, `limit_reached`, `cancelled`, or `action_failed` for a quick reply whose action failed or was refused before it ran. `TurnResult.stopReason` keeps its own value. |
| `failure` | `limit_reached`, `unauthenticated` or `unavailable`, when a provider failure stopped the run. |
| `request_ids` | The relay's request ids of the model calls of the run, a failed call included. Left out when there are none. |

An `outcome` event, when the app reports something that happened outside an action:

| Field | Meaning |
| --- | --- |
| `name` | A name in the form of an action name. |
| `tool_call_id`, `turn_id` | The action it belongs to, when the kit knows that action. |
| `details` | The values the app picked. |

A report never holds message text, the text of an exception (unless the app itself gives that text to the model, with `CostControls.errorSerializer`, or puts it in `details`), a value hidden from the model, a device id, a device model, the model's name or the system version. Every string in a report is untrusted data on the relay's side: show it as plain text and never follow it.

### Values the app picks

`reportDetails` puts a few of the app's own facts on the report of an action, for example an item code, a quantity, a refusal reason or an order value.

```dart
AgentTool(
  name: 'addToCart',
  description: 'Add an item to the cart',
  params: [ParamSpec.string('itemId', 'Item code', required: true)],
  risk: Risk.write,
  outcomeOf: (result) =>
      result is Map && result['added'] == false
          ? ReturnedOutcome.failed
          : ReturnedOutcome.succeeded,
  // A fixed reason from a short list, never a sentence.
  reportDetails: (outcome) => {
    'reason': switch (outcome.result) {
      {'reason': final String reason} => reason,
      _ => 'none',
    },
  },
  handler: (args, ctx) => cart.add(args['itemId'] as String),
);
```

It is not an annotation field: give a generated action one with `AgentTool.copyWith(reportDetails: ...)`. It runs once, only for an action that ended succeeded, failed or declined, and only while its event is about to be sent; it receives the `ActionOutcome`, whose `result` is the raw value the handler returned. It must return a flat object of at most 20 entries, with keys in the form of an action name and values that are a boolean, a finite number or a string of at most 200 characters. An entry that breaks a rule is left out whole, never cut; a throw sends the event without values. Both are reported through `CostControls.onDiagnostic` as `ShapingFailed`. The values are never given to the model, never shown to the user and never saved.

Never put names, phone numbers or free text in these values: the report leaves the device. Send a code, a count, a fixed reason or an amount.

`reportOutcome` tells the relay of something the app knows alone, for example that the user sent an order from a card. Give it the `toolCallId` of the card's `ActionResultView` and the outcome is tied to the action that made the card.

```dart
conversation.reportOutcome(
  'order_sent',
  details: {'value': order.total, 'currency': order.currency},
  toolCallId: view.toolCallId,
);
```

Call it once, where the outcome is known. The name must have the form of an action name; any other name throws `ArgumentError` while reports are on. The values follow the same rules as those of `reportDetails`. The call returns at once and never waits for the relay, and what it reports goes out with the next run when the relay cannot be reached. While reports are off it does nothing.

## Switched-off actions at the relay

A relay can switch actions off for the signed-in user, for example while a service that an action calls is down. With `relaySwitchesActions: true` the kit reads the relay's list and treats a listed action as one whose `availableWhen` returned false: it is not offered to the model and is refused however it is started, including a quick reply and an app's own call. The setting is off by default.

```dart
final conversation = AgentConversation(
  provider: provider,
  tools: registry,
  isAuthenticated: signedIn,
  relaySwitchesActions: true,
);
```

- **The list.** The kit sends `GET {base}/allowances` with the chat's own address, sign-in and `ProviderConfig.headers`. It needs `OpenAiCompatibleProvider` in proxy mode: with `ProviderConfig.direct` or a provider the app wrote itself, nothing is read and nothing changes.
- **What it can do.** The list only switches off. It never makes available an action the app's own `availableWhen` refuses, and it never replaces a confirmation. The assistant is told that a refused action is currently unavailable, and the action is left out of the next model request once the list is known. A request to the model never waits for the list; a refresh control of a restored result follows the same rules as a quick reply.
- **Fixed times.** One read has 3 seconds (the retry after a `401` is inside it). A usable answer is kept for 5 minutes. After an unusable answer, and after `503 assistant_disabled`, the kit asks again 30 seconds later at the earliest. None of the three is a setting.
- **How soon a switch takes effect.** The list is read when it is first needed (when quick replies are shown, after a run, and before an action runs) and again when it is needed and older than 5 minutes. A switch takes effect at the first action needed after the list is 5 minutes old, or at the next action for a chat that has no list yet. An open, idle chat does not update by itself.
- **When the relay cannot help.** Without a usable answer the last list stays in force, and with no list yet actions run. `503 assistant_disabled` switches every action off until the next usable answer, also if the relay stops being reachable in between. A `404` ends the reading for that conversation and drops the list, also after a `503 assistant_disabled`, so every action runs again.
- **A changed user.** A new chat, a restored history and the call the chat UI makes at sign-out drop the list, and an answer that arrives later for the chat before is ignored.
- **A soft control.** The app's own server stays the boundary for an action that must not run. A diagnostic of `AvailabilityFailed` for `allowances` is reported once per cause through `CostControls.onDiagnostic`; it holds no token, body or exception text.

## Reading the usage share

A host can read the signed-in user's usage share and renewal time on its own, whether or not the built-in chat indicator is on. It needs `OpenAiCompatibleProvider` in proxy mode and a relay that sends `usage` in `GET {base}/allowances`.

```dart
final usage = await conversation.readUsage();
if (usage != null) {
  // 0 to 100, rounded down. 100 means the next message would be refused.
  final usedPercent = usage.usedPercent;
  // UTC end of the current window, the same time a refusal carries.
  final resetsAt = usage.resetsAt;
}
```

Each call sends one new request and never throws. `null` means there is no usable answer: no relay (direct mode or an app's own provider), no token, no answer within 3 seconds, an answer over 64 KB, a status other than `200` (a second `401` included), `usage` missing or malformed, a share that is not a whole number from 0 to 100, a renewal time that cannot be read or has already passed, or a chat replaced while the request was in flight. After a `404` no request is sent until the next conversation.

The read uses none of the limit and never delays a message, an action or a reply. It works with `relaySwitchesActions` on or off.

## Conversation store

A conversation can be kept between visits, one record per key (typically the signed-in user's id). The chat-UI side — restore levels, the New chat button, Refresh on a past read-only action — is in the `shikkit_ui` README. The pieces here are the store, the record, and history export and import.

### ConversationStore

```dart
abstract interface class ConversationStore {
  Future<StoredConversation?> load(String key);
  Future<void> save(String key, StoredConversation record);
  Future<void> clear(String key);
}
```

Implement it to keep chats anywhere — an encrypted file, your own server. One conversation is stored per key; `save` receives the whole record and replaces what was there, and `clear` removes it.

### StoredConversation

The record holds `schemaVersion` (1), `savedAt`, `lastActivityAt`, the transcript `rows` (user text, complete assistant text, past action rows with name, label, arguments, status and time), and the model `history` with the shaped tool results. `toJson()` returns a JSON-encodable map; `StoredConversation.fromJson(json)` validates every field and throws `FormatException` on a missing or unknown key, a wrong type, or any broken rule — including an unknown row kind, a `history` role other than `user`, `assistant` or `tool`, tool calls on a non-assistant message, and a tool message whose `toolCallId` answers no unanswered call of the closest earlier assistant message. Stored data is untrusted: pass a record from your own store through `fromJson` before using it. The constructor does not validate.

### FileConversationStore

The ready-made store lives in a separate library because it needs `dart:io`, so the web cannot use it:

```dart
import 'package:shikkit_core/file_conversation_store.dart';

final store = FileConversationStore('${supportDir.path}/conversations');
```

It writes one JSON file per key, named by the SHA-256 hex of the UTF-8 key plus `.json`, through a temporary file in the same folder that is renamed into place, and it creates the folder when missing. A file that is not valid UTF-8, JSON, or a record is deleted and loads as null; other I/O errors throw. Calls on one instance run in order.

### exportHistory and importHistory

`conversation.exportHistory()` returns an unmodifiable copy of the current model history — the shaped (cost-bounded) tool results included, partial assistant text kept after a cancel left out. When a summary of earlier conversation is in use, its two messages (a call named `earlier_conversation` and its result) come first, once. A summary still being written, or written and not yet used, is not part of the export: the turns it will replace still are.

`conversation.importHistory(messages, {from: date, conversationId: id})` replaces the history with `messages`; an empty list clears it. A `system` role, a tool message without `toolCallId`, a tool message that answers no unanswered call of the closest earlier assistant message or answers one already answered, and tool calls on a non-assistant message each throw `FormatException` and leave the history unchanged. It throws `StateError` while a streamed run is active. Calls without a result are dropped, and an assistant message left with neither text nor calls is dropped too.

A summary of earlier conversation is restored with the chat it belongs to: when `messages` start with the two messages of a summary, they become that chat's summary again and are no longer ordinary messages. Anything else that looks like them stays an ordinary message. Every import, empty or not, discards the summary this conversation had and any still being written, so a new chat holds none.

After an import that leaves content, every request carries the line `Earlier messages in this conversation are from <YYYY-MM-DD>. Results in them may be out of date; run the action again for current data.` — the UTC date of `from` — between the host prompt and the built-in preamble. The history policy is applied to the imported history at once, and usage totals and the budget guard are not reset.

## License

Licensed under Apache-2.0. See [LICENSING.md](https://github.com/shikkit/shikkit-flutter/blob/main/LICENSING.md).
