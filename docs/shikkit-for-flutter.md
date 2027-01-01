# ShikKit for Flutter

**Status:** Overview and architecture of the ShikKit for Flutter packages
**Audience:** Flutter developers and architects evaluating the kit

---

## 1. Summary

A family of Flutter and Dart packages that lets any app add an **AI chat assistant for its users** in a few lines of integration. The assistant can chat with the user and call the app's own functions as tools — in a commerce app, for example, it can **search products, add items to the cart, and submit orders**.

The key idea is an **annotation-based approach**: the host app developer annotates its existing Dart functions, and the package converts them into **actions (tools) the LLM agent can call**. The developer supplies their own LLM provider API key (or a proxy URL). **Cost control is a first-class design goal**, not an afterthought.

---

## 2. Goals and Non-Goals

### Goals
- Drop-in integration into any Flutter app, regardless of backend, state management, or data models.
- Turn top-level Dart functions into agent actions using annotations. Parameters use a [fixed set of supported types](../packages/shikkit_generator/README.md#supported-parameter-types).
- Work with LLM services that offer an OpenAI-compatible endpoint; the developer owns the key and the provider choice.
- Keep LLM spend predictable and capped (budgets, limits, usage tracking).
- Keep risky actions (such as placing an order) safe behind explicit user confirmation.

### Non-Goals (v1)
- Voice interface.
- Hosting an LLM backend as a service (we ship only a reference proxy).
- Multi-agent orchestration or long-term memory.
- Replacing the host app's UI or its own flows.

---

## 3. Example: a commerce assistant

The kit is domain-neutral; commerce is one worked example. `examples/b2c_commerce_starter` is the B2C reference template for it (prompts, contracts, and product/cart/order cards to copy into a host app). A typical conversation there:

1. A signed-in user opens the chat widget in the shop app.
2. The user writes: *"Find a waterproof jacket under $80 in blue, size M."*
3. The agent calls `searchProducts`, and the chat shows product cards.
4. The user says: *"Add the second one."* The agent calls `addToCart`.
5. The user says: *"Order it."* The agent prepares `submitOrder`, and the app shows a **native confirmation card** (items, total, address, payment). Only the user's tap on **Confirm** executes it.

---

## 4. Core Concept: Annotation → Action

Flutter has no runtime reflection (`dart:mirrors` is unavailable), and Dart macros were discontinued. The practical route is **code generation** with `source_gen` and `build_runner`.

The generator reads annotated functions and emits:
- A **JSON Schema tool definition** (name, description, typed parameters).
- A **dispatcher** mapping the LLM's tool call (name + JSON args) to the real Dart function.

```dart
@AgentAction(description: 'Search products by keyword', risk: Risk.read)
Future<List<Product>> searchProducts(
  @Param('Search keywords') String query,
  @Param('Max price in USD, optional') double? maxPrice,
) => repo.search(query, maxPrice);

@AgentAction(description: 'Add a product to the cart', risk: Risk.write)
Future<Cart> addToCart(String productId, int quantity) => ...;

@AgentAction(
  description: 'Place the order',
  risk: Risk.critical,
  requiresConfirmation: true,
)
Future<Order> submitOrder(String addressId, String paymentMethodId) => ...;
```

**Notes**
- The generator scans top-level functions; annotated non-top-level functions are rejected with a clear build error.
- Supported parameter types: primitives, enums, lists, `DateTime` (`date`/`date-time` formats via `@Param(format: ParamFormat.date)`), and records — a class annotated `@ActionObject()` used directly or as `List<Record>`. Records nest at most three levels deep (a list of records counts as one level); lists of lists are not supported. Enums and record classes must be public: the generated file is a separate library, so a private one fails with a clear build error. Unsupported types fail with a clear build error.
- A **no-codegen fallback** (manual `AgentTool(...)` registration) is provided for developers who avoid `build_runner`.

A record parameter, generated path:

```dart
@ActionObject()
class OrderLine {
  const OrderLine({
    @Param('Product id') required this.productId,
    @Param('Quantity') required this.quantity,
  });
  final String productId;
  final int quantity;
}

@AgentAction(
  description: 'Place the order',
  risk: Risk.critical,
  requiresConfirmation: true,
)
Future<Order> submitOrder(
  @Param('The order lines') List<OrderLine> lines,
  @Param(format: ParamFormat.date) DateTime expiry,
) => ...;
```

The same action by hand, on the no-codegen path:

```dart
AgentTool(
  name: 'submitOrder',
  description: 'Place the order',
  risk: Risk.critical,
  requiresConfirmation: true,
  params: [
    ParamSpec.list(
      'lines',
      'The order lines',
      'object',
      properties: [
        ParamSpec.string('productId', 'Product id'),
        ParamSpec.integer('quantity', 'Quantity'),
      ],
    ),
    ParamSpec.string('expiry', 'Last valid day', format: 'date'),
  ],
  handler: (args, ctx) => ...,
);
```

Both produce the same tool definition; on the generated path the handler receives typed values (`List<OrderLine>`, `DateTime`), on the manual path plain maps and lists. Every field of a record is validated before the handler runs, and the confirmation card shows one line per field. Field descriptions are sent with every request — keep them short.

---

## 5. Architecture

### Package split (federated)

| Package | Purpose | Dependency type |
|---|---|---|
| `shikkit_annotations` | `@AgentAction`, `@Param`, `Risk`, etc. Pure Dart, tiny. | runtime |
| `shikkit_generator` | `source_gen` builder | `dev_dependency` |
| `shikkit_core` | Agent loop, provider interface with one OpenAI-compatible adapter, budget guard, confirmation flow, and safety/commit primitives (untrusted-text sanitization, injection screening, opaque reference registry, two-phase commit store, commit ledger). Headless. | runtime |
| `shikkit_ui` | Optional chat widget, themable, card builder registry | runtime (optional) |
| `shikkit_dio` | Opt-in Dio transport adapter (`ShikKitDioClient`) for apps whose networking stack is already Dio. Pure Dart. | runtime (optional) |
| `examples/b2c_commerce_starter` | B2C reference template: prompts, contracts, and product/cart/order cards to copy into a host app. Not a dependency. | non-published workspace example (`publish_to: none`) |

### Distribution form: packages (not a plugin, not an add-to-app module)

In Flutter, these terms mean different things, so to avoid confusion:

| Term | Meaning in Flutter | Our choice |
|---|---|---|
| **Package** | Pure Dart code, or Dart code using Flutter widgets, published on pub.dev and added via `pubspec.yaml` | **Yes, this is what we build** |
| **Plugin** | A package with native platform code (Kotlin/Swift/etc.) behind a Dart API | No. Nothing here needs native code |
| **Module** | A Flutter project embedded in an existing native Android/iOS app (add-to-app) | Not in v1 |

**Rationale:**
- Everything is Dart: annotations, code generator, agent loop, HTTP/SSE provider calls, and the chat widget. A plugin would add platform setup and maintenance cost for no benefit.
- Pure Dart keeps support for Android, iOS, web, and desktop with no extra effort.
- The packages live in one monorepo (e.g. managed with Melos) and are published separately, so developers add only what they need. `annotations`, `generator`, `core` and `dio` are pure Dart; `ui` is a Flutter package because it contains widgets.

**Possible future step:** an add-to-app Flutter module could expose the chat assistant to native (Kotlin/Swift) apps. This would be a separate packaging layer on top of the packages, not the primary form.

### Repository layout

The kit lives in its **own repository** (a monorepo using Dart pub workspaces, with Melos on top). It contains the packages, docs, Spec Kit files, and non-published workspace examples. `examples/b2c_commerce_starter` is the B2C reference template, not a published package.

```
shikkit-flutter/                # kit repo
├── .specify/                   # Spec Kit (spec-driven workflow)
├── docs/
├── examples/
│   └── b2c_commerce_starter/   # B2C reference template (publish_to: none)
├── packages/
│   ├── shikkit_annotations/
│   ├── shikkit_generator/
│   ├── shikkit_core/
│   ├── shikkit_ui/
│   └── shikkit_dio/
├── reference_backend/          # Dart example proxy you deploy and own
└── pubspec.yaml                # workspace root + Melos config

my_app/                         # an existing host app, in its original repo
```

The first integration target is a real host app that stays in its original repo. It consumes the kit like any third-party developer would (see section 13 for how it is linked).

### Two layers

1. **Generic kit layer (domain-agnostic):** annotations, generator, loop, provider adapter, budget guard, confirmation, and safety/commit primitives. Nothing here mentions products or carts, so non-commerce apps can use it too.
2. **Domain presets (host-owned):** tuned system prompts, contracts, and ready-made chat cards belong to the host app. `examples/b2c_commerce_starter` is the B2C reference template, copied into the app rather than depended on.

### Agent loop (simplified)

```
user message
   → build request (system prompt + tool schemas + trimmed history)
   → LLM call
   → if tool call: validate args → (confirm if required) → run action → shrink result → loop
   → else: stream final answer
   (stop on max iterations / budget exceeded)
```

---

## 6. Integration Surface (making it work in any app)

| Host app variation | How the kit absorbs it |
|---|---|
| Backend (REST, GraphQL, Firebase, Shopify, WooCommerce, custom) | Annotated functions wrap whatever the app already calls. No backend changes required. |
| Data models | The app keeps its own models. `resultMapper` or `resultView` on an action chooses what is sent back to the model. |
| State management (Bloc, Riverpod, Provider, GetX) | Core is headless and exposes plain `Stream`s; the optional `shikkit_ui` controller is a `ChangeNotifier`. No state-management adapter is shipped. |
| Auth | Host provides an `isAuthenticated` check and, in proxy mode, a token provider. Actions use the app's existing authenticated services. |
| Navigation and theming | Chat widget inherits `Theme`; each action can supply its own result card (`ActionPresentation.resultCard`), registered by action name. |
| Cart behavior (local vs server) | Host decides what `addToCart` means. A hook refreshes app UI after agent actions. |
| Languages / RTL | All package strings localizable; RTL tested early. |
| LLM provider and key | Injected by the developer: direct key or proxy URL. |

### Provider support
The kit ships one provider adapter, `OpenAiCompatibleProvider`: plain HTTP + SSE streaming for endpoints that speak the OpenAI chat-completions format. OpenRouter, Groq, DeepSeek and Ollama offer such endpoints; the kit is not tested against each of them, so check streaming and tool calls with the one you choose.

There is no adapter for the native Anthropic or Gemini APIs. For another format, implement `AgentProvider` (or `StreamingAgentProvider` for streamed replies) in your app, or use proxy mode with a backend that translates the format. The internal message and tool format is provider-neutral, so the agent loop does not change.

---

## 7. API Key Handling

Shipping an API key inside a mobile app is risky: keys can be extracted, and a leaked key means someone else spends the developer's money.

| Mode | Description | Use |
|---|---|---|
| **Direct mode** | Key stored in the app | Development and demos only; loud documentation warning |
| **Proxy mode** (recommended) | App calls the developer's backend with the user's auth token; the backend holds the key and enforces per-user quotas | Production |

The kit ships a Dart reference backend in `reference_backend/`. Choosing a mode, deploying it, and moving an app off a direct key are covered in [Proxy mode](proxy-mode.md).

Which backend stack should the reference proxy cover first? **Dart.** The wire contract in that page is stack-neutral, so a compatible backend can be built on another stack.

---

## 8. Cost Control (critical requirement)

Cost is tokens × number of LLM round trips. A request like *"find a cheap blue jacket and order it"* can need 3–5 calls. Levers, roughly ordered by impact:

1. **Cheap models.** Small/flash-tier models handle tool-calling over a few well-described tools. The app sets the model name in `ProviderConfig`; the kit does not switch models by itself.
2. **Prompt caching.** Order the prompt as: system prompt → tool definitions → history, so provider prefix caching applies.
3. **Few, lean tools.** Tool schemas are billed on every call. Keep descriptions short; optionally expose only state-relevant tools (e.g. no `submitOrder` with an empty cart).
4. **Shrink tool results.** Return the top 5 products with 4–5 fields, not full catalog JSON. A `resultMapper` on the annotation controls this. This is often the largest hidden cost.
5. **History management.** A limit on how much earlier conversation is sent: over the limit, old tool results are cleared first (under the limit they stay intact), and once a completed reply leaves the history at 75% of the limit, the oldest turns are replaced by a summary written by one extra model call. Until a summary is ready, older turns are shortened or left out. One extra call per summary, and every request after it carries less.
6. **Hard limits.** Max iterations per turn (the last call asks for an answer with `tool_choice: none` instead of another action), `max_tokens` cap (4096 by default in direct mode; in proxy mode the app sends it only when the developer set `AgentLimits.maxResponseTokens`, otherwise the relay's ceiling applies), per-session and per-user daily budgets, kill switch.
7. **Skip the LLM when possible.** Quick-reply chips and UI buttons can call actions directly.
8. **Usage tracking.** Read token usage from each response, estimate cost using a configurable price table, and expose an `onUsage` callback plus a `BudgetGuard`.

### Conversation cost controls

The runtime knobs live on `AgentConversation.costControls` (`CostControls` / `HistoryPolicy`), on each action's `ResultView`, and on `AgentTool.availableWhen` attached with `copyWith` after generation (availability reads live app state, so it is not an annotation). With no history setting — including `CostControls()` without `history` — a standard policy applies by default: earlier conversation capped at 6000 estimated tokens (`maxTokens: 6000`, `olderTurns: OlderTurns.summarize`, `shortenToChars: 200`, `keepRecentTurns: 1`). Results are not cleared by age while the history is under the limit (set `staleResultAfterTurns: 2` in a policy of your own to clear after two turns as before); over the limit the oldest results are cleared first and read `[Earlier result omitted to save cost.]` followed by `Outcome: succeeded.`, `Outcome: failed.`, `Outcome: declined by the user.` or `Outcome: not run.` when the outcome is known, so the assistant can still tell how an earlier action ended. A completed reply that leaves the history at 75% of the limit (4500 estimated tokens) starts one model call in the background with the conversation's own provider; its summary replaces the oldest turns, down to about 35% of the limit, from the next message on, and never the last two turns. No reply waits for it and the user sees nothing. The call offers no tools, allows 1024 output tokens, is checked and recorded by the `BudgetGuard`, and its usage is added to the next message's report. In a trial of 130 messages it came to 1 to 4 extra calls, 1.6% to 5.6% of the chat's cost, and the whole chat was 11% to 16% cheaper (estimates without prompt-cache discounts). When it fails, the chat goes on with the shorten and drop rules, `onDiagnostic` gets one `ShapingFailed` for `earlier_conversation`, and the next try is ten turns later. To turn it off, pass a policy with `olderTurns: OlderTurns.shorten` (with the values above: no extra call, and older turns are shortened but none is left out) or `OlderTurns.drop` (older turns are left out whole). A policy an app sets itself is applied as written and makes no summary call unless it sets `olderTurns: OlderTurns.summarize`. `earlier_conversation` is a reserved action name: do not register an action with it. The summary belongs to one chat, is saved and restored with it, and is not memory across chats. An app that shows an old transcript without continuing from it (restore level `show`) gives the assistant no knowledge of it. An app that wants the previous send-everything behavior passes `costControls: CostControls(history: HistoryPolicy.unlimited)`. A handler that returns is treated as succeeded and one that throws as failed; an action that reports a refusal by returning a value needs `outcomeOf` (see **Action outcomes** below), or the model is told it succeeded. The `defaultResultMaxChars: 8000` ceiling applies with and without cost controls, so a single result stays under about two thousand estimated tokens. A request refused as too large (HTTP 413) is retried exactly once with a tighter, request-only view (half the bound in use, floor 500); no action runs again, the stored history is unchanged, and a second refusal ends the turn with the provider error. Add `Pricing.cachedInputPerMillionTokens` when the provider bills cached prompt tokens at a lower rate. `UsageReport.savings` attributes estimated tokens to result shaping, stale-result clearing, history text, and withheld tool definitions; `TurnResult.calls` records, per model call, `offeredActions`, `withheldActions`, `cachedInputTokens`, `prefixReusedTokens`, and that call's `savings`.

**Turn behaviour and reply limit.** A reply with no action call and no text (or only white space) ends the turn as `providerError` with Retry, leaves the history unchanged and counts in usage; Retry asks again without running a finished action a second time. On the last allowed call (`AgentLimits.maxSteps`), the same tools stay in the request with `tool_choice: none` (`ModelRequest.actionsAllowed: false`), so the model answers instead of asking for another action; an action asked for there is not run and the turn ends `maxSteps`, while non-blank text stays on screen and in history. With `maxSteps: 1` the only call may run an action. `AgentLimits.maxResponseTokens` defaults to 4096. Direct mode sends it as `max_tokens` on every chat request (4096 when unset). Proxy mode with `OpenAiCompatibleProvider` sends `max_tokens` only when the app set `maxResponseTokens` (even to 4096); otherwise the request omits it and the relay's `MAX_OUTPUT_TOKENS` ceiling (4096 by default) applies. The background summary request always asks for 1024. When no limit is set, `ConversationBudgetGuard` projects 4096 output tokens.

Every savings token figure is an estimate (characters ÷ 4). `CostSavings.estimatedUsd` is null unless a `ConversationBudgetGuard` supplies `Pricing`; without that guard, `estimatedCostUsd` stays 0.

**Cache trade-off.** Provider prefix caches match an identical leading request (system text, then tool definitions, then history). Toggling `availableWhen` changes the tool block. Trimming or compacting history rewrites or drops earlier messages. Either change alters the request prefix and therefore breaks provider cache reuse on the next call. Compaction runs once at the start of a turn, so calls inside that turn still share a prefix. `prefixReusedTokens` on `TurnResult.calls` shows how much of the previous request's leading prefix survived.

### Current app state

Give `AgentConversation` a `currentState` function to send what is true in the app now, not only the last action result. It runs once at the start of each reply that asks the model (a new message or Retry) after the sign-in check: not for a signed-out user, for an action started by touch that asks no model, or for a reply that was already stopped. The JSON-encodable value is held once per request of that reply, just before the latest user message, as the result of an entry named `app_state`; `app_state` is not offered to the model, and a call to it is answered as an unknown action. The value is never saved in the history or in a saved chat, never shown in the chat and never reported as an action that ran. Keep it small — only what the answer needs — because it leaves the device in every request and counts toward the limit; it is cut at the action-result ceiling (8000 characters, or `CostControls.defaultResultMaxChars`) with `…[truncated N characters]`. A throw, a value that cannot be written as JSON or no answer within five seconds sends `{"status":"error","code":"app_state_unavailable"}` and the reply goes on; the failure is reported once as `ShapingFailed` for `app_state`. Registering an action named `app_state` while `currentState` is set throws `ArgumentError`.

### Action outcomes

A handler that returns counts as succeeded and one that throws as failed. An action that reports a refusal by returning a value sets `outcomeOf` on `AgentTool` (or through `AgentTool.copyWith(outcomeOf: ...)` after generation) to say how it ended: `ReturnedOutcome.succeeded`, `ReturnedOutcome.failed` or `ReturnedOutcome.unknown`. `outcomeOf` runs once per returned result, with the raw value before any result mapping, for actions the model asked for and for actions started from the interface. It does not run when the handler threw, when the user declined or when the action did not run; a throw inside it means unknown and the chat goes on. It changes only what the model is told later about that result — the cleared result's `Outcome:` line and the summary's action list — never the returned result, the outcome event or the result card. In a restored chat an uncleared result counts as unknown when its action has an outcome function, and so does one of an action no longer registered.

---

## 9. Safety and Correctness

- **Confirmation gate:** actions marked `requiresConfirmation` render a native confirmation card. The model can never bypass it. The model alone never finalizes payment.
- **Authorization:** actions run through the app's existing authenticated services, so the agent can do no more than the user could. Arguments are still validated server-side.
- **Prompt injection:** product descriptions and reviews are untrusted text. Tool results are treated as data, and sensitive actions stay behind confirmation.
- **Idempotency:** retries or duplicate tool calls must not create duplicate orders; use idempotency keys on `submitOrder`.
- **Privacy:** send the provider only what is needed (no full profile or payment data).

---

## 10. Risks and Mitigations

| Risk | Mitigation |
|---|---|
| Key leakage / cost abuse | Proxy mode, per-user quotas |
| Latency from multi-step tool loops | Streaming, small models, several tool calls handled in one step (they run one after another) |
| Hallucinated arguments (wrong IDs) | Strict schemas, enums, validation, clear error messages fed back to the model |
| Codegen edge cases (generics, nested types) | Limit supported types in v1, clear build errors |
| Provider API differences | Normalized internal format behind the `AgentProvider` interface; one adapter is shipped (OpenAI-compatible) |
| `build_runner` setup friction | Short quick-start, no-codegen fallback |
| Support burden from many app architectures | Small, stable public API |
| Rich results in chat (cards, not just text) | Typed results mapped to UI via the builder registry by action name, decided early to avoid breaking changes |
| Dependency drift (`analyzer`, `source_gen`, Flutter versions) | Pin supported ranges; test on the minimum supported Flutter version and the latest stable |
| Backend needed for production | Ship a Dart reference proxy (`reference_backend/`); its wire contract is public, so other stacks can implement it |

---

## 11. Competitive Landscape

Partial overlap exists with Firebase AI Logic, `langchain_dart`, and Flutter's own GenUI efforts.

**Differentiators:**
- Annotation-to-action flow for existing app functions.
- Built-in cost controls (budget guard, usage tracking, lean tool results).
- A commerce example with ready-made cards and a safe order flow.

---

## 12. MVP Scope

1. Annotations + generator (top-level functions)
2. One OpenAI-compatible provider adapter
3. Agent loop with iteration cap, usage tracking, `BudgetGuard`
4. Confirmation flow for critical actions
5. Basic chat widget
6. Reference proxy

**After MVP:** adapters for other provider formats, cost dashboard / debug overlay, state-management adapters.

---

## 13. Validation Plan

### Primary validation: a real host app (external repo)

An existing app is integrated **from its original repo**, not copied into the kit repo. This is a more honest test of the "easy for any app to adopt" goal, because the app consumes the kit exactly as a third-party developer would.

**New B2C app.** Copy `lib/` from `examples/b2c_commerce_starter` into the app and depend on `shikkit_core` and `shikkit_ui`. The starter is a copy-paste template, not a package dependency; its README is the copy-into-your-app flow. Existing hosts still link the published packages with `pubspec_overrides.yaml` or git dependencies, as below.

**Local development linking.** The app is outside the kit's workspace, so it cannot use workspace linking. Since the kit's packages depend on each other, the app overrides **all** the ones it uses with local paths, using a `pubspec_overrides.yaml` placed next to the app's `pubspec.yaml`:

```yaml
dependency_overrides:
  shikkit_annotations:
    path: ../shikkit-flutter/packages/shikkit_annotations
  shikkit_core:
    path: ../shikkit-flutter/packages/shikkit_core
  shikkit_ui:
    path: ../shikkit-flutter/packages/shikkit_ui
  shikkit_generator:
    path: ../shikkit-flutter/packages/shikkit_generator
  shikkit_dio: # only if the app uses it
    path: ../shikkit-flutter/packages/shikkit_dio
```

The app's `pubspec.yaml` lists the packages as normal dependencies (`any` constraint while developing), plus `shikkit_generator` and `build_runner` as dev dependencies. Run `flutter pub get` and `dart run build_runner build` in the app.

**Working agreements**
- Add `pubspec_overrides.yaml` to the app's `.gitignore`, so machine-specific paths never enter the app's history.
- Do the integration on a dedicated branch in the app repo (e.g. `feat/ai-agent`) so the original app is easy to roll back.
- Edit the kit and the app side by side (multi-root workspace). Re-run `build_runner` in the app after changing annotations or the generator.
- Spec Kit stays in the kit repo only; there is no need to run `specify init` in the app repo.

**Sharing before pub.dev.** Path overrides need an identical folder layout on every machine. To share the app across machines, switch it to **git dependencies** (`git: url + path: packages/<name>`) for each package. After publishing, normal version constraints replace all overrides.

### Secondary validation: other app types

After the first app works, validate the generic claim against deliberately different setups:
- A Firebase-backed shop
- A REST or Shopify-backed shop
- A variant using a different state manager (Bloc vs Riverpod)

If the team wants automated checks, a minimal example app **inside the kit repo, used only by CI**, can cover these. The real app remains the manual validation target.

### Known trade-off

Melos and CI in the kit repo do not build or test the external app, so integration regressions are only caught when the app is built manually or via a separate CI job.

**Success criterion:** integration into each app takes **under one hour**, and a typical purchase conversation stays within the target cost per conversation.

---

## 14. Chat widget (`shikkit_ui`)

`shikkit_ui` is the optional Flutter layer on `AgentConversation`. The host builds the conversation (see `packages/shikkit_core`), then hands it to `AgentChatController`. `AgentChatView` embeds the transcript; `AgentChatScreen` is the same view inside a `Scaffold`. The public types are exported from `package:shikkit_ui/shikkit_ui.dart`. A short integration path is in `packages/shikkit_ui/README.md`.

### Streaming replies

`AgentChatController.send` listens to `AgentConversation.sendStream`. Before any reply text arrives, `ChatPhase` is `thinking` and the status banner shows the thinking line. Each text delta appends to the current `AssistantMessageEntry`. That entry notifies its own bubble; the controller notifies listeners when the phase changes or when a row is added or removed. Once text is arriving, the phase is `responding`.

An approved action moves the phase to `runningAction`. A confirmation waiting for a decision moves it to `awaitingConfirmation`. The banner text for those phases comes from `ShikKitStrings` (`thinking`, `responding`, `runningAction`, `waitingForConfirmation`). A provider error sets `ChatPhase.error` and offers `retry()` when `canRetry` is true. A reply with no action call and no text, or only white space, ends the turn as a provider error with Retry instead of showing an empty bubble. A length-limited reply is marked truncated on the assistant entry.

A turn stopped by the usage limit also sets the error phase but offers no retry, because a retry could only hit the same limit. The banner says the limit is reached (`limitReached`), and when the relay said when it resets it adds the continue time in the device's local time (`limitReachedUntil`) — the localized time under Material localizations honoring the 24-hour setting, `HH:mm` without them, and the date too when the reset is on a later local day; a reset time already in the past counts as unknown. When an action succeeded in the turn and the follow-up reply then fails for another reason, the banner says the action is done and the assistant cannot reply right now (`actionDoneNoReply` with the action's label) instead of the generic error; retry continues from the action's result without running it again and the action's card stays done. A declined or failed action alone, and a failed quick reply, keep the generic error. When an empty reply ended the turn, the banner shows `replyUnfinished` ("The assistant couldn't finish its reply. Please try again.") for a reply cut by the length limit or ended another way, and `replyFiltered` ("The assistant can't answer this message. Try asking in a different way.") when the provider blocked it, both with Retry. They come after `connectionFailed` and before `errorGeneric` in the banner order, and a host that replaces `errorGeneric` alone still gets them; replace `replyUnfinished` and `replyFiltered` to change them. When a provider call fails before any answer arrives — no network, the server is down, or no answer arrives in time — the banner shows `connectionFailed` ("Couldn't reach the assistant. Check your internet connection and try again.") with Retry. Once any answer has begun, an HTTP error, an unreadable answer or a broken-off reply keeps the generic error (`errorGeneric`). Limit reached, an unavailable action and a finished action keep precedence, and `connectionFailed` has its own text, so a host that replaces `errorGeneric` still shows the connection message unless it replaces `connectionFailed` too. The user can send a new message after any error or limit notice: the transcript keeps earlier messages, partial replies, and notices, and sending ends any retry offer.

Deltas are painted as they arrive. A proxy that buffers server-sent events hands the widget the whole reply at once; the transcript still follows the same path.

### Formatted replies

Assistant replies are drawn as formatted text: bold (`**` or `__`), italics (`*` or `_`), headings (`#` to `######`), numbered and bulleted lists, inline code and fenced code blocks. Formatting is always on and applies to assistant replies only. Everything else stays as written, with nothing to tap and nothing loaded: links show their label and address, and images, tables, HTML tags and web addresses are plain text. Marks in user messages, result cards, confirmation cards and notices also stay literal. A reply that is one plain paragraph keeps the plain selectable text path. While a reply is still arriving an unfinished mark is not shown; a finished, stopped or broken-off reply shows an open mark as written. Copying a selection and the "reply complete" screen-reader announcement give the words without the marks, one block per line, with list numbers kept and bullet signs left out.

### Confirmation gate

When the runtime asks for confirmation, the transcript shows a confirmation card. The card is built from `ShikKitStrings` and from `ConfirmationRequest` (the what-will-happen line, the arguments, and the decision controls). It does not render model text or the handler result.

Nothing runs until the user accepts. `AgentChatView` wires the buttons to `AgentChatController.resolveConfirmation`. Accept approves the pending `ConfirmationEntry` and lets the handler run. Reject sets the entry rejected and does not run the handler. `stop()`, disposing the controller, or the last view leaving marks a still-pending card `ConfirmationStatus.notApproved` and rejects the decision, so the handler does not run. Hosts that use the drop-in view do not call `resolveConfirmation` themselves.

A quick reply whose action requires confirmation waits on this same card.

#### Two audiences for the action text

The tool `description` is written for the model: it carries rules such as idempotency flags and status tokens that the model needs and the buyer does not. The confirmation card's what-will-happen line is written for the buyer: one plain sentence. These are two different strings, and the kit keeps them separate.

```dart
@AgentAction(
  description: 'Place the prepared order. The shopper must confirm. '
      'Payment is chosen from saved methods only.',
  risk: Risk.critical,
  requiresConfirmation: true,
  confirmationText: 'Place your order using your saved delivery and payment details.',
)
Future<Order> submitOrder(@Param('Draft id') String draftId) async => ...;
```

Before this split, the card printed the description, so a buyer saw instruction-style content like *"Unless acknowledge_changes=true, a fresh check runs first. Never claim the order was submitted unless status=submitted."* With `confirmationText` set, the buyer sees only the plain sentence, and the model still receives the full description: the buyer text is never added to tool definitions, prompts, or request bodies.

The card line resolves in this order, and the first non-blank candidate wins:

1. `ActionPresentation.confirmationText(context)` — per-language text supplied at render time, so a host localizes with its own mechanism.
2. `AgentAction.confirmationText` (annotation path) or `AgentTool.confirmationText` (manual path) — the default carried with the action.
3. `ConfirmationRequest.description` — the model-facing text, which is what hosts that set nothing have always seen.

A headless host (no widgets) reads the default from `ConfirmationRequest.confirmationText`, which `AgentConversation` copies from the tool at every confirmation site. A blank or throwing presentation callback falls through to the next candidate, so a missing translation can never blank the card.

**Accuracy is the host's responsibility.** The buyer sentence must describe exactly what the action does. The kit does not check it against the handler, so a `confirmationText` that understates the action would mislead the buyer.

### Saved and restored chats

With `persistence` set on `AgentChatController`, the chat is saved and restored as described in `packages/shikkit_ui/README.md`. A stopped or incomplete reply that has text is saved with its mark, and returns with "Stopped" or "Reply incomplete" and no Retry button. A restored user message followed by neither an assistant reply nor an action shows "No reply arrived" (`noReply`) under it. A chat holding a stopped or incomplete reply is cleared by an older app version that does not know the saved key. Bubble times use the device's local time and 12- or 24-hour setting.

### Quick replies

Pass `List<QuickReply>` as `quickReplies` on `AgentChatView` or `AgentChatScreen`. Each chip has a `label` (`String` or `String Function(BuildContext)`), an `actionName`, `arguments`, and an optional `isAvailable` callback. A chip whose callback returns false is disabled. Chips are also disabled while a turn or action is in progress.

A chip whose action is currently unavailable — its `availableWhen` returns false or throws, or the relay's switched-off list names it — is hidden by default, so a chip is never offered for an action the conversation would refuse. Availability is read when the bar appears and again after each run; chips never wait for the relay's list. Pass `unavailableQuickReplies: UnavailableQuickReply.disable` on `AgentChatView` or `AgentChatScreen` to show such chips disabled instead. While a tapped chip's condition is being checked (the wait for the relay's switched-off list is limited to 3 seconds; the app's own `availableWhen` has no time limit), no chip is tappable and the typed text stays in the field; the chip shows a progress ring in the primary colour, or a static three-quarter ring under reduced motion, with the screen-reader label `runningAction(label)`. A quick reply refused because its action is unavailable shows `actionUnavailable` in the banner with no Retry button.

A tap calls `AgentChatController.runQuickReply`, which listens to `AgentConversation.runActionStream`. That path never calls the provider. Once the action name and arguments validate, the conversation appends two history messages: an assistant message carrying that one tool call, and the tool result. A rejected confirmation and a handler failure still append those two messages. Unknown action names and invalid arguments append nothing. The same confirmation card applies when the action requires it.

The cost of a quick reply is the handler plus that small history record on the next model turn, not an extra provider round trip. A failed quick reply, or one refused for an unknown action or invalid arguments, shows the generic error; one refused because its action is unavailable shows `actionUnavailable` with no Retry; both clear an action-done notice from an earlier turn. A rejected confirmation is not an error, and a tap while signed out goes to the signed-out state instead. A quick reply recorded in the history counts as a turn of its own, so under the default history policy it counts toward the size limit like any other turn's.

### Usage indicator

The chat can show how much of the user's usage limit is left beside the send control. It reads the share from the relay's `/allowances` answer, so it needs proxy mode and a relay that sends `usage`. Pass `usageIndicator` on `AgentChatView` or `AgentChatScreen`:

```dart
AgentChatView(
  controller: controller,
  usageIndicator: UsageIndicator.nearLimit(),
)
```

There are three choices:

- `UsageIndicator.hidden` (the default): no ring and no request. An app that sets nothing is unchanged.
- `UsageIndicator.always`: a small ring inside the writing field shows the share of the limit left. The number is read when the chat is shown, after each turn and after a new chat. Tap, hover or focus it to see the share left and when it renews.
- `UsageIndicator.nearLimit({int percentLeft = 25})`: the same ring, shown only when the share left is at or below `percentLeft` percent (25 by default). The value must be from 0 to 100.

The ring never delays a message, an action or a reply. When the relay has no usable answer, or the renewal time has passed, no ring is shown. A relay that does not send `usage` shows no indicator. Calling `forgetConversation()` at sign-out removes the ring and does not bring it back.

### Arabic and right-to-left layout

Built-in copy is `ShikKitStrings.en` and `ShikKitStrings.ar`. `ShikKitLocalizations.of` resolves strings in this order: the view's `strings:` argument, then a delegate registered with `ShikKitLocalizations.delegate` or `ShikKitLocalizations.withOverrides`, then the built-in table for the ambient language code, then English.

`withOverrides` takes a map of language code to `ShikKitStrings`. A code in the map replaces the built-in strings for that language. A code missing from both the map and the built-in table (`en`, `ar`) resolves to English. `ShikKitStrings.copyWith` is the practical way to start from English or Arabic and replace the lines you translate. Parameterized members take the pattern (`{label}` or `{status}`), not a sentence that is already filled in.

`connectionFailed`, `noReply`, `replyUnfinished`, `replyFiltered`, `usageLeftIn`, `usageLeftUntil`, `durationHoursMinutes` and `durationMinutes` are required fields of `ShikKitStrings` (also in `copyWith`), like the kit's other strings. Hosts that call the `ShikKitStrings` constructor directly must pass them (54 keys in all); build on `ShikKitStrings.en` or `ShikKitStrings.ar` with `copyWith`, or pass your own translations, to migrate.

The widgets follow the ambient `Directionality`. They do not set it. An `ar` locale, with Flutter's localization delegates registered, lays the chat out right-to-left: the quick-reply row starts on the end side, and alignment uses directional insets. Message text and confirmation argument values take their direction from the first strong character, so Arabic text still reads right-to-left when the surrounding locale is left-to-right.
