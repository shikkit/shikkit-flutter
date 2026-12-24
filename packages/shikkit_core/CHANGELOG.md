## 1.11.0

- Added (CR-0030): `currentState` on `AgentConversation`, one optional function that returns what is true in the app now. The conversation reads it once at the start of each reply that asks the model, after the sign-in check, and every request of that reply holds the value once, just before the latest user message, as the result of an entry named `app_state`. The value is never stored: it is not in the history or a saved chat, does not count as a turn, and is not shown in the chat. It is held to the action-result ceiling. A function that throws or does not answer within five seconds gives the model `{"status":"error","code":"app_state_unavailable"}` and the reply goes on; a null result adds nothing. With `currentState` set, the name `app_state` is reserved for actions. A conversation without it sends the same requests as before.

## 1.10.1

- Fixed (CR-0027): cancelling a streamed run ends it at once, without waiting for the provider to close the request. Before, a provider whose cancel never completed — the request was aborted, or the access token was still pending — kept the run open, so every later message went unanswered. A failure while closing is not reported and does not reach the app as an unhandled error. An action whose handler has started still finishes. A provider without streaming still cannot be cancelled: the next run starts when it returns.

## 1.10.0

- Changed (CR-0023): a conversation with no history setting — including `CostControls()` without `history` — now applies a standard history policy that keeps earlier conversation at or under 6000 estimated tokens: results older than 2 turns cleared, older turns shortened to 200 characters, and the oldest unprotected turns dropped whole when shortening is not enough. The bound also applies when `continueTurn` follows UI-started actions. Nothing disappears from what the user sees. Existing apps that give no history setting send smaller requests after this upgrade; that is the intended default. Migration for apps that want the previous behavior: pass `costControls: CostControls(history: HistoryPolicy.unlimited)`.
- Added (CR-0023): `HistoryPolicy.unlimited`, the explicit "send everything" choice; requests are then identical to those before this change, apart from the result ceiling.
- Changed (CR-0023): the 8000-character result ceiling now applies with and without cost controls, on both the assistant-started and the UI-started path. `ResultView.maxChars` still wins when set, and `ActionOutcome.result` still carries the full value.
- Added (CR-0023): a request refused as too large (HTTP 413) is retried exactly once with a tighter, request-only view of the same history (half the token bound in use, floor 500), without running any action again and without changing the stored history. A second refusal ends the turn with the provider error as before. The refusal is reported once as `HistoryLimitUnmet`.
- Changed (CR-0023): streamed model calls keep the relay's `X-ShikKit-Request-Id` on the rebuilt response, so every `ModelCallInfo` of a streamed turn carries it as non-streamed calls already did.
- Fixed (CR-0023): an error reply whose body never finishes — including the first 401 and the retried 401 — is cancelled after the request timeout instead of hanging until the user stops the turn. A user Stop during the stall still ends the turn as cancelled, and a transport error while reading an error body stays a classified failure.
- Added (CR-0025): `ConversationStore` (load, save and clear, each by key) and `StoredConversation` (schema version, saved-at and last-activity times, transcript rows, model history), exported from `shikkit_core.dart`. `StoredConversation.fromJson` validates the whole record — schema version, ISO 8601 UTC dates, row kinds and fields, and the history rules — and throws `FormatException` on a missing or unknown key, a wrong type, or any broken rule, so a record from any store is checked before it is used; the constructor does not validate.
- Added (CR-0025): `FileConversationStore(directory)` in the separate `file_conversation_store.dart` library, which needs `dart:io` and so cannot be used on the web. It writes one JSON file per key, named by the SHA-256 hex of the UTF-8 key, through a temporary file renamed into place; a file that is not valid UTF-8, JSON, or a record is deleted and loads as null, and calls on one instance run in order.
- Added (CR-0025): `AgentConversation.exportHistory()` — an unmodifiable copy of the model history with the shaped tool results, without partial assistant text kept after a cancel — and `AgentConversation.importHistory(messages, from:)`, which replaces the history (an empty list clears it), drops calls without a result and assistant messages left with neither text nor calls, and throws `FormatException` on a `system` role, a tool message without `toolCallId`, a tool message that answers no unanswered call of the closest earlier assistant message or answers one already answered, or tool calls on a non-assistant message, leaving the history unchanged. `importHistory` throws `StateError` during a streamed run. After a non-empty import every request carries the fixed line `Earlier messages in this conversation are from <YYYY-MM-DD>. Results in them may be out of date; run the action again for current data.` (the UTC date of `from`) between the host prompt and the built-in preamble; the history policy is applied at once, and usage totals and the budget guard are not reset.

- Changed (CR-0028): every UI-started run (`runActionStream`, a quick-reply chip) now carries its own idempotency key — the tool-call id plus a random 32-hex-character suffix — no longer equal to `toolCallId`, so a repeated tap or a rerun of a restored action is never treated as a retry of an earlier run. Assistant-requested calls are unchanged (their key stays the call id), and every tool-call id, history entry and event keeps its `quickreply-N` id.

## 1.9.1

- Fixed (CR-0026): an approved action is checked against `availableWhen` again before it runs. For an action that asks for confirmation, the condition is evaluated a second time after the approval and before the handler runs; a false result or a throw ends the call exactly as a refusal — the handler does not run, the outcome is `invalidArguments` with the error `The action is currently unavailable.`, a model-requested call receives that text as its tool result, a UI-started run adds nothing to the history, and a throw also emits `AvailabilityFailed`. Cancelling while the second check is pending declines the call as any cancellation does, and a rejected card, an action without a condition, and an action without a confirmation behave as before.

## 1.9.0

- Added (CR-0022): `AgentConversation.isActionAvailable(name)`, which answers whether an action may run now. False for an unregistered name, and when its `availableWhen` returns false or throws (a throw emits `AvailabilityFailed`).
- Changed (CR-0022): a UI-started run (`runActionStream`, what a quick-reply chip starts) of an action whose `availableWhen` withholds it is refused before validation and confirmation, exactly as an assistant-requested call: the outcome is `invalidArguments` with the error `The action is currently unavailable.`, the handler does not run, nothing is added to history, and no confirmation is requested. Actions with no condition, or whose condition returns true, behave as before.
- Changed (CR-0022): the encoded output of `CostControls.errorSerializer` is now cut at the action's result ceiling (`ResultView.maxChars`, else `CostControls.defaultResultMaxChars`) and ends with the same `…[truncated N characters]` notice as a successful result, on both the assistant-started and the UI-started path. The short default failure payload is never cut, and `ActionOutcome.error` still carries the full error for the host.

## 1.8.0

- Added (CR-0019): structured action parameters. `ParamSpec.object` declares a record and `ParamSpec.list` with item type `object` and `properties` declares a list of records; `ParamSpec.string`, and the unnamed `ParamSpec` constructor for a list of text, take `format: 'date'` or `'date-time'`. Records nest at most three levels deep (a list of records counts as one level); deeper throws an `ArgumentError` naming the parameter. Arguments are validated recursively before the handler runs: a non-object value, a missing required property, a null on a non-nullable field, a wrong field type, an unknown property, and a malformed date or date-time each end the call with status `invalidArguments` and a fixed English message, so an invalid call never reaches the handler or a confirmation prompt. Schemas and validation messages for previously supported declarations are unchanged.

## 1.7.0

- Renamed from agent_kit_core before the first publish (CR-0012).
- Added (CR-0008): the `actionNames` parameter on `InjectionScreen.looksLikeInstruction` and `InjectionScreen.screen`. The host passes the names of its own registered actions, and untrusted text containing one of them as a whole token (case-insensitive, not preceded or followed by a letter, digit or underscore) is flagged. Each name is trimmed, lower-cased, and matched literally, so metacharacters in a name are safe. An empty or blank-only list behaves as if no names were given. The screen does not read a tool registry: the names are per call, so an action registered later is flagged with no kit change. Pick distinctive action names — a name that is an ordinary word flags any text containing it.
- Removed (CR-0008): the seven built-in action names the screen used to carry, which belonged to one kind of app. Migration: an app that relied on the built-in names must pass its registered action names through `actionNames`; with no names the screen keeps the generic patterns only.
- Unchanged (CR-0008): `place the order`, `total:` and the Arabic `أكد الطلب` remain generic patterns with neutral descriptions, so everything they flagged before is still flagged with no names given.
- Adds the Apache-2.0 licence file and the pubspec metadata (repository, homepage, issue tracker) ahead of the first publish (CR-0009).

## 1.6.0

- Added (CR-0002): `AgentConversation.observedEvents` — an opt-in, broadcast, synchronous `Stream<AgentEvent>` carrying every event of every run on the conversation (`send`, `sendStream`, `continueTurn`, `runActionStream`), whether or not anyone listens to the run's own stream, with exactly one `ActionFinished` per ended action in all four statuses (`succeeded`, `failed`, `declined`, `invalidArguments`). Observers cannot change the conversation: the `ConfirmationRequested` they receive carries an inert decision copy, and a throwing or slow listener leaves the `TurnResult`, the event order, and the number of model calls unchanged. Events are not buffered without a listener. `actionOutcomes` is unchanged: it still reports `succeeded` and `failed` only, at the same moments as before.

## 1.5.0

- Added (CR-0004): `ModelResponse.relayRequestId` and `ModelCallInfo.relayRequestId` — the relay's `X-ShikKit-Request-Id` for each model call, read case-insensitively from the response headers of both non-streaming and streaming calls, null when the relay sent none or the value was not a usable id. Purely additive: the client sends nothing new, no existing argument changes, and custom providers that never set the field keep working.
- Changed, breaking for some apps (CR-0004): `ProviderConfig(...)` without an API key now refuses an `http` address on a non-local host, exactly like `ProviderConfig.proxy`. Migration: switch the address to `https`, or pass `allowInsecureHttp: true` if the network is trusted. Local addresses (`localhost`, `127.0.0.1`, `::1`, `10.0.2.2`) are unaffected, and direct mode (`apiKey` set) is unaffected. A common case: an app that points `ProviderConfig(...)` at a plain `http` address on a LAN IP such as `http://192.168.1.20:8080` during development is rejected at construction after this upgrade. Use `https`, or pass `allowInsecureHttp: true` for a network you trust.
- Changed, breaking for some apps (CR-0006): a proxy configuration whose base URL scheme is not `http` or `https` is now refused at construction, including for local addresses and with `allowInsecureHttp: true`. Migration: use `http` or `https`. No public name is added.
- Docs (CR-0004): a proxy configuration with no token provider is an open relay — still accepted, used at the operator's own risk, and outside the relay contract.

## 1.4.0

- Added: mid-stream error-frame classification. A decoded SSE payload that is a JSON object with a non-null `error` member now fails the turn with the failure `classifyErrorFrame` names — `usage_limit_reached` maps to `limitReached` with the reset time from `reset_at` or, when absent, from the response's `Retry-After` header measured from when the headers arrived; every other code (including `unauthenticated`) and every malformed frame stays `unavailable` with `statusCode` null and the frame excerpt truncated to 200 characters. `classifyErrorFrame`'s signature is unchanged.
- Changed: request and idle timeouts now cancel the underlying transport request through a provider-internal abort trigger (the caller's abort is raced, never completed), so a stalled request stops holding its connection open; the surfaced failure is unchanged (`Provider request timed out.`, `unavailable`).
- Changed: the non-stream path (`complete`) sends through an abortable request under the same single timeout budget; its signature and constructor are unchanged.
- Changed: quick-reply action streams (`runActionStream`) now end with a `TurnFinished` event carrying the run's outcome as a `TurnResult`: `cancelled` when the cancellation token fired, `unauthenticated` for a signed-out user, `providerError` when the action failed (unknown name, invalid arguments, or a handler failure), and `completed` otherwise — the same stop reason an equivalent send would report. Existing listeners see one trailing event they can ignore.
- Changed: an abort the caller caused now always ends the stream as a cancel with no error. This was already true while the request was opening; it now also holds when the abort fires while a 401 body is being drained for the token-refresh retry or while a non-2xx error body is being read, which previously surfaced an abort-induced transport error. A core timeout still surfaces `Provider request timed out.` and transport errors with no abort cause keep their classification. Completing the internal abort trigger after a cleanly finished response has no effect on `IOClient` connection reuse.

## 1.3.0

- `UntrustedText` sanitizes untrusted text. `InjectionScreen` screens text for prompt injection.
- `OpaqueRefRegistry<T>` issues opaque, monotonic, non-recycling references. `register` is additive (keys absent from a later page stay valid). `sync` reconciles the set: absent keys are invalidated and are never reused.
- `TwoPhaseCommitStore<TSnapshot, TDraft>` prepares, peeks, and submits a draft. It refuses a stale draft until re-prepare, allows one in-flight submit per draft, keeps one idempotency token across retries of that draft, and records an unknown outcome when execution is not definitive.
- `CommitLedger`, with `MemoryCommitLedger` and a durable file ledger (JSONL, atomic writes) on IO platforms. Web gets a throwing stub through a conditional export. `canonicalFingerprintHash` is the lowercase SHA-256 hex of a canonical fingerprint.
- Fail-closed result shaping: a throwing result mapper or a view mismatch now yields the constant `{"status":"error","code":"result_shaping_failed"}` payload. Raw host data never reaches the model.
- Tool handler exceptions produce `{"error":"tool_execution_failed"}` to the model by default. Optional `CostControls.errorSerializer` lets hosts customize that payload. `ActionOutcome.error` still carries the full error for the host.
- Lowers the Dart SDK floor to 3.8.0 (was 3.11.0), so hosts on Flutter 3.32 can install the package.

## 1.2.0

- `AgentTool.confirmationText`: optional user-facing sentence for the confirmation card. `ConfirmationRequest.confirmationText` carries it to confirmation handlers and `ConfirmationRequested` listeners. It is never sent to the model: tool definitions and request bodies are byte-identical with and without it.

## 1.1.0

- Streaming provider and SSE parsing for OpenAI-compatible endpoints.
- Event stream entry points (`sendStream`, `continueTurn`), cancellation, and a confirmation handle.
- `isSignedIn` reports the conversation's authentication callback.
- New `TurnStopReason.cancelled` value. Exhaustive `switch`es over `TurnStopReason` in host code must add a case.
- `ProviderConfig.direct` and `ProviderConfig.proxy`, plus `ProviderMode`, so a direct API key and a backend bearer token are separate construction paths.
- `ProviderFailure` and the `classifyHttpFailure` / `classifyErrorFrame` classifiers for HTTP statuses and SSE error frames.
- `TurnResult.failure` carries the classified provider failure when a turn stops because the provider failed.
- New `TurnStopReason.limitReached` value. Exhaustive `switch`es over `TurnStopReason` in host code must add a case.
- Stronger direct-key warning in release builds: the banner says the key can be extracted from the shipped app.
- Proxy mode refuses a non-HTTPS `baseUrl` unless the host is loopback, the Android emulator host, or `allowInsecureHttp` is set.

## 1.0.0

- Initial version.
