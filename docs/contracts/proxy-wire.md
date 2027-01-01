<!-- contract: wire.relay@1.13.0 | canonical: agent-kit-workspace/contracts/wire/relay-wire.md -->
# Contract: Proxy wire protocol

What any backend must do to work with proxy mode. The reference backend implements it; `OpenAiCompatibleProvider` is the reference client. Language- and stack-neutral.

The reference backend does not implement the optional interaction counting or the `tenant_limit_reached` code of contract version 1.3.0; a relay that does must also follow the canonical contract.

## Endpoint

`POST {base}/chat/completions`, where `{base}` is the `baseUrl` the app is configured with. A relay serves this endpoint under any path prefix it advertises (trailing slash optional). The contract version lives inside the base URL the developer configures, for example `https://relay.example/v1`: the client does not know about `/v1` and appends `/chat/completions` to whatever `baseUrl` it is given.

The request and success response are OpenAI chat-completions JSON, unchanged from what the app sends to a provider in direct mode. Streaming (`"stream": true`) returns `text/event-stream` in the OpenAI frame format.

## Request

| Part | Rule |
|------|------|
| `Authorization` | `Bearer <user token>`. Required. Supplied by the app's `tokenProvider` at request time. |
| `Content-Type` | `application/json` |
| Body | Chat-completions body. Fields the backend honors: `messages`, `tools`, `tool_choice`, `max_tokens`, `stream`, `temperature`. Others may be ignored or dropped. |
| `model` | The app sends one; the backend MAY ignore it and use its own. Clients MUST NOT assume it is honored. |
| `max_tokens` | A request only, and optional. The relay MUST clamp it to its own ceiling, and use that ceiling when it is absent. |

The backend MUST NOT forward the user's `Authorization` header to the provider.

A kit whose activity reports are on (see Activity reports) sends `X-ShikKit-Conversation-Id` with every chat request, the background summary included: the id of the conversation, so a relay can add up the cost of one conversation. It is an optional extra. A relay that records it keeps only a value of 1 to 64 letters, digits, `-` or `_`, ignores any other, and does not forward it to the provider.

A kit whose message setting is on sends `X-ShikKit-Record-Messages: true` with every chat request to a relay that carries a conversation id. It is permission to record the text of the message and of the reply, and says nothing about action content. Any other value, or no header, is no permission. It is an optional extra and a relay does not forward it to the provider.

A relay without users may run without a token only as an explicit, documented mode outside this contract, never presented as protection. Within this contract `Authorization` is required.

## Success response

- Non-streaming: the provider's chat-completions JSON with `choices` and `usage` (`prompt_tokens`, `completion_tokens`), unchanged in shape.
- Streaming: SSE frames as the provider sends them. A provider may end the lines of its stream with LF or CRLF. The backend reads both. The backend MUST ensure the final usage chunk is present (`stream_options.include_usage`) and MUST end a complete stream with `data: [DONE]`.

The app computes `onUsage` from `usage`, so the backend MUST relay it faithfully.

## Response headers

A relay MAY return `X-ShikKit-Request-Id` on every response, success or failure. A client that sees it records it per model call. Optional for both sides. A relay that returns the header MUST record the same id in its own request log.

## Failure responses

All failures are JSON bodies in OpenAI error shape:

```json
{ "error": { "code": "usage_limit_reached", "type": "usage_limit", "message": "Daily limit reached.", "reset_at": "2026-10-18T00:00:00Z" } }
```

`message` is for developers and logs; the app never shows it to the user.

| Condition | Status | `error.code` | Extra | App maps to |
|-----------|--------|--------------|-------|-------------|
| Missing, malformed, expired, or invalid token | `401` | `unauthenticated` | | `unauthenticated` |
| User at or over their limit | `429` | `usage_limit_reached` | `Retry-After` seconds; `error.reset_at` ISO 8601 UTC | `limitReached` |
| Too many simultaneous requests from this user | `429` | `too_many_requests` | `Retry-After` seconds (short) | `unavailable` |
| Operator kill switch active | `503` | `assistant_disabled` | | `unavailable` |
| Provider failed, rate-limited the backend, or timed out | `503` | `upstream_unavailable` | | `unavailable` |
| Body too large | `413` | `request_too_large` | | `unavailable` |
| Malformed body | `400` | `invalid_request` | | `unavailable` |
| Token verifier itself failed | `503` | `auth_unavailable` | | `unavailable` |

Rules:
1. A refusal (`401`, `429`, `503` for kill switch, `413`, `400`) MUST happen before any provider call. A relay MUST also refuse an oversized request (`413`) and an unauthenticated one (`401`) before it buffers the request body, so a caller with no token cannot make it read an unbounded body. It decides on `Content-Length` and on a hard cap while reading.
2. Upstream `429` MUST be returned as `503 upstream_unavailable`, never as `usage_limit_reached`.
3. A `429` without `error.code == "usage_limit_reached"` is treated by the app as `unavailable`.
4. Any status or body the app does not recognize is `unavailable`. Unknown never maps to `limitReached`.
5. Error bodies MUST NOT contain the provider key, upstream error text, internal addresses, stack traces, or the caller's token. The rule also holds for an error inside a stream (see Mid-stream failure): a relay never forwards an error the provider sends in the stream. When a provider's answer that is not streamed carries an error, even with status `200`, the relay answers `503 upstream_unavailable` instead of forwarding it.
6. `reset_at` is ISO 8601 UTC. `Retry-After` is in whole seconds. A client reads `reset_at` first and falls back to `Retry-After`.
7. In direct mode (no relay; the client calls a provider with an API key), `401` and `403` map to `unavailable`, never `unauthenticated`.
8. When a relay's own usage store (the place that keeps per-user usage and the count of requests in flight) cannot be written, the relay stays up and answers as follows. At admission: the user is not admitted, no concurrency slot stays reserved, and the answer is `503 upstream_unavailable` with the standard error body and no exception text (rule 5). No new code is added. No provider call is made, so the next request from the same user is judged on its own once writing works again. While a request finishes (recording usage, freeing the slot): the answer already decided stays as it was (the `200`, or the `503` of a failed provider call), the slot is freed, and usage that could not be written still counts toward the user's limit while the process runs. Across a restart: the count of requests in flight belongs to one process life. A relay that keeps usage in a store that outlives the process (for example a file) starts every user at zero requests in flight, because no request admitted by the earlier process can still finish. The token usage of the current window is restored and still enforced.

## Mid-stream failure

If the stream has already started and the backend can no longer continue:

```text
data: {"error":{"code":"usage_limit_reached"|"upstream_unavailable","message":"..."}}

```

then the backend closes the connection without `data: [DONE]`. The app treats an error frame as the failure it names, and a stream that ends with neither `[DONE]` nor a finish reason as `unavailable`. Partial text already delivered stays visible and is marked incomplete by the chat.

A stream has started once the relay has answered `200`, even when no frame has been sent. When the provider sends an error inside the stream, the relay does not forward it and forwards nothing after it: it sends its own frame with `upstream_unavailable`. A provider's error is never sent as `usage_limit_reached` (Failure responses, rule 2).

A relay does not end a request admitted under turn grace mid-stream because of the per-user limit.

## Auth retry

On `401` the app obtains a fresh token and retries the request once. The backend therefore MUST make a `401` response cost nothing (no provider call, no usage recorded). A second `401` is final.

## Browser clients (CORS)

A relay MUST answer the preflight (`OPTIONS`) for the origins its operator configures. There is no `*` default, because a wildcard with a user token would let any website call the relay for a signed-in user. Responses to an allowed origin MUST expose `X-ShikKit-Request-Id` and `Retry-After` to browser code, otherwise a browser app cannot read the request id or the reset time.

A relay answers a preflight from an allowed origin by allowing the request headers the browser lists in `Access-Control-Request-Headers`, so the extra headers a client may send work in browser apps. It does not use a fixed list. The method allowed is the one of the path: `GET` for switched-off actions, `POST` for the others. The origin allow-list and the user token remain the protection; a header name is allowed only when it is a valid header-name token. A relay uses at most the first 50 entries of that list and drops any entry longer than 100 characters, as it drops an invalid one; it never answers with an error for this.

## Limits behavior the backend MUST provide

| Rule | Detail |
|------|--------|
| Per user, not per device | The allowance is keyed on the verified user id. |
| Window and reset | Fixed windows; `reset_at` is the end of the current window. |
| Overshoot | One in-flight request may finish past the limit, plus the turn-grace requests of a turn already admitted (see Turn grace); the next user message is refused. The maximum overshoot MUST be documented by the implementation. |
| Turn grace | When a request whose last message has role `user` is admitted under the per-user limit, the same user's following requests whose last message is a tool result are admitted even if the per-user limit is reached, up to 4 of them within 120 seconds of that admission. A new admitted user message starts a new allowance. Grace never passes authentication, the kill switch, the size limits, the concurrency limit or a tenant-level limit (`tenant_limit_reached`). A relay documents its values; 0 calls turns grace off. Every accepted request whose last message is a tool result uses one place, also while the user is still under the limit, and also a background request of that shape (the kit's history summary). |
| Aborted streams | Usage is still counted. When the provider's usage never arrived, the completion tokens are estimated from what the model wrote: the UTF-8 bytes of its text (the reply, a refusal, and reasoning when the provider sends it) and of the names and arguments of the actions it asked for, divided by 4 and rounded up. The JSON and the stream format around them are never counted. |
| A provider call the relay gives up on | When a time limit of the relay ends a provider call, the relay cancels that call and frees the user's slot. This holds before the first byte, during a reply, and while the relay reads an error answer. |
| Kill switch | While active, every request is refused with `assistant_disabled`. A relay that admits only listed users answers a user outside the list with the same code. |

## Client transport security

A client MUST refuse a proxy address that is not `https`, except a local address or an explicit opt-in with a clear name. The token is the user's credential and travels on every request. The base URL of a proxy configuration MUST use the scheme `http` or `https`; any other scheme is refused, for a local address and with the explicit opt-in too.

## Activity reports (optional capability)

An action runs on the device, so a relay never sees how it ended. A kit can report it. Both sides are optional.

1. The kit sends `POST {base}/events` with `Content-Type: application/json` and the same `Authorization` as a chat request. A relay that offers reports answers `202` with no body when it took them. The rules above on path prefixes and on browser origins (CORS) hold for this path too.
2. A relay that does not offer reports answers `404`. The kit then sends no more reports in that conversation, and the chat is not affected.
3. The body is `{"client": {...}, "events": [...]}` with 1 to 50 events and at most 64 KB. `client` is optional and says where the events come from: `kit` (name and version, for example `flutter/1.13.0`), `app_version`, `platform` (`android`, `ios`, `web`, `macos`, `windows` or `linux`) and `language` (a language tag), each 1 to 64 printable ASCII characters (0x20 to 0x7E). It holds no device id, device model or system version. A larger body is refused with `413`, and a body of another shape with `400`. A relay ignores event types and fields it does not know, and a field whose value breaks a rule below, and still takes the rest.
4. Every event has `id` (random), `type`, `conversation_id` (`conversation.events`; the form of the header above) and `age_ms`: how many milliseconds before the sending it happened, so a wrong device clock does no harm. A relay that stores events counts an `id` once. An event of a run also has `turn_id`. A `tool_call_id` can repeat in one conversation, so an action is known by its `turn_id` and `tool_call_id` together. An id is 1 to 200 printable ASCII characters (0x20 to 0x7E). A kit sends only ids without a space, and a relay accepts both; an event without a valid `id`, `type`, `conversation_id` or `age_ms` is ignored.
5. The types are:
   - `action`, when an action ended: `tool_call_id`, `action` (its name), `origin` (`assistant` or `quick_reply`), `status` (`succeeded`, `failed`, `declined` or `invalid_arguments`), and when they apply `returned` (`succeeded`, `failed` or `unknown`: the outcome the action declared for the result it returned), `stopped` (`true` when a stop by the user kept the action from running, with a confirmation open or not, so it is not taken for a refusal), `run_ms`, `confirm_ms` (how long the user took to answer), and for `invalid_arguments` a `reason` (`unknown_action`, `unavailable` or `bad_arguments`). It may have `details` and content (rule 6).
   - `turn`, when a run ended: `stop_reason` (in snake case, for example `max_steps`; a quick reply whose action failed, or was refused before it ran, ends with `action_failed`, because no model was called and `provider_error` would show an outage that did not happen; one that was declined, stopped or signed out keeps its own reason), and when they apply `failure` (`limit_reached`, `unauthenticated` or `unavailable`) and `request_ids` (the relay's request ids of the model calls of the run, a failed one included).
   - `outcome`, when the app says that something happened outside an action, for example that the user sent the order from a card: `name`, and the `tool_call_id` and `turn_id` of the action it belongs to, when the kit knows that action. It may have `details`.
6. What a report holds has three layers:
   - *Always:* the fields above. None of them holds text of the user or of the model.
   - *`details`, chosen by the app:* a flat object of at most 20 values the app picked for the event, for example an item code, a quantity, a refusal reason or an order value. A key has the form of an action name. A value is a boolean, a finite number or a string of at most 200 characters. An entry that breaks this is left out, never cut.
   - *Content, only when the app turned it on:* `arguments` and `result` of an action, each as JSON text and as the model has them, never the full result the app keeps. Each is cut at 8000 characters, and then the event has `content_cut: true`. An event that alone would pass 64 KB is sent without content.

   A report never holds message text, which the relay already gets in the chat request, nor the text of an exception, unless the app itself gives that text to the model or puts it in the details. Action content is kept with the activity event of the action, under the same names. A relay keeps `arguments` and `result` only where it may keep action content, and otherwise drops them before it stores or logs anything. `details` counts as metadata. Every string in a report is untrusted data: it is shown as plain text and never followed.

   An action name and an outcome name have the form of an action name (`tools.definition` §1). A call the model made to an action the app does not have is reported without its name, and without its `result`, because that text quotes the name.
7. The user is the one in the token. A relay takes no user from the body.
8. A report is the word of the device, which can lose it or invent it. A relay MUST NOT use it for limits, billing or interaction counting.
9. A report uses none of the user's allowance and no concurrency slot, and the per-user limit and the kill switch do not refuse it. The token rules (Auth retry) hold. A relay MAY limit how many reports it takes, and answers `429` above it.

## Switched-off actions (optional capability)

A relay can tell a kit which actions are switched off for the signed-in user. Both sides are optional.

1. The kit sends `GET {base}/allowances` with the same `Authorization` as a chat request and the app's `ProviderConfig.headers`. No body. The rules above on path prefixes and on browser origins (CORS) hold for this path too.
2. A relay that offers it answers `200` with `{"actions_off": ["name", ...]}` and `Cache-Control: no-store`. The list holds the names of all actions this user cannot run now, for whatever reason, and is empty when there are none. A kit ignores names it does not know and fields it does not know. An answer over 64 KB counts as no answer.
3. A relay that does not offer it answers `404`. The kit then ends the reading for that conversation and drops the list, also after a `503 assistant_disabled`: that relay switches nothing off, so every action runs again.
4. While the kill switch is active, or for a user the relay does not admit, the answer is `503` with `error.code` `assistant_disabled`, as for a chat request. It means that every action is off.
5. The request uses none of the user's allowance and no concurrency slot, and the per-user limit does not refuse it. The token rules (Auth retry) hold. A relay MAY limit how often it is called, and answers `429` above it.
6. It is a soft control. The app's own server stays the boundary for an action that must not run.
7. The answer may also hold `usage`, how much of the signed-in user's own limit is used: `{"used_percent": 0..100, "resets_at": "<ISO 8601 UTC>"}`.
   - `used_percent` is a whole number, rounded down. 100 means that the next user message would be refused.
   - `resets_at` is the end of the current window, the same time a refusal carries.
   - The unit and the amounts are never sent, so a client does not depend on them or on the length of a window.
   - A user without a limit gets no `usage`, and so does everyone at a relay that does not offer it or cannot read it now. A tenant-level limit is never told here.
   - A read sent after the end of an answer includes the usage of that answer.
   - A relay that offers `usage` and switches no action off sends an empty `actions_off`.
   - The read uses none of the user's allowance and no concurrency slot, and the per-user limit does not refuse it; it is answered for a user past the limit.

## The record of a request

A relay that records its requests writes one record for every chat request, answered or refused. A field that does not apply or is not known is left out or null; it is never guessed.

| Field | Meaning |
|---|---|
| `requestId` | The same id as the `X-ShikKit-Request-Id` response header |
| `time` | When the request arrived, in UTC (ISO 8601) |
| `userId` | The user of the token |
| `conversationId` | The `X-ShikKit-Conversation-Id` the kit sent, when valid |
| `request` | `message`, `continuation` or `summary`, or `other` for a request that is not a chat request |
| `model` | The model the relay asked the provider for |
| `promptTokens`, `cachedTokens`, `completionTokens` | As the provider counted them. `cachedTokens` is the part of `promptTokens` read from its cache |
| `estimated` | `true` when the relay had to estimate the tokens |
| `status` | The HTTP status of the answer |
| `outcome`, `reason` | How it ended and why |
| `ending` | How the reply ended: `complete`, `cut` (token limit), `actions` (the model asked for actions) or `filtered` (the provider blocked it) |
| `actions` | The actions the model asked for: `id` (the tool-call id) and `name` |
| `latencyMs`, `firstMs` | From the arrival to the end of the answer, and to the first text or action of the reply |

`request` comes from the last message. A user message is `message`. A tool result is `continuation`, or `summary` when it belongs to the reserved call `earlier_conversation`. It says what the request was for and changes no limit or count.

`outcome` is one of:

- `completed`: the reply was sent to its end, whatever `ending` says.
- `stopped`: the client closed the connection before the end. The user pressed stop, the app was closed or the connection was lost; the relay cannot tell which (activity reports can). It is not a failure. Tokens used until then count. A relay may not notice the close while the provider sends nothing: during a reply that is not streamed, or a silent stream. The record then says how the relay's own work ended, for example `completed`, or `failed` with `provider_timeout`.
- `refused`: the relay did not call the provider because of a rule. `reason` is the error code of the answer.
- `failed`: something broke. `reason` is one of these nine:

| `reason` | Meaning |
|---|---|
| `provider_key` | The provider refused the key |
| `provider_quota` | The account with the provider has no credit left |
| `provider_busy` | The provider refused because of too many requests |
| `provider_rejected` | The provider refused the request itself, for example an unknown model |
| `provider_down` | The provider could not be reached or answered with an error of its own |
| `provider_timeout` | The provider did not answer in time, or went silent in a reply |
| `reply_broken` | The reply broke off, carried an error, or could not be read |
| `auth_unavailable` | The token could not be checked |
| `relay_error` | The relay itself failed, for example its usage store |

The reasons are for the operator. The app still gets `upstream_unavailable`, and the user a general message. To tell `provider_quota` from `provider_busy` a relay may read the provider's error code; it never records the provider's text.

A `name` is recorded only when the request offered that action in `tools`. Any other name is text the model made up, so the entry has its `id` only.

The record holds no content: no text of a message, a reply, an argument, a result or a provider error, and none of the headers the safety rules exclude. Content, when recorded, is a separate record (see Recorded content).

A relay that also records requests that are not chat requests marks them with `request: other`, so they are not counted as chats. Their outcome follows the status alone: `completed` below 400, and `refused` from 400 up, whatever the cause, with the `code` of the answer as `reason` when it has one. So a token check that is down is `refused` with `auth_unavailable` there, and `failed` on a chat request.

## Recorded content (optional capability)

Recording content is an optional capability. There are two kinds, and each needs the relay's and the app's own permission: message text (the app's header; a relay setting, off by default) and action content, meaning arguments and results (the app puts them in its report; a relay setting, off by default). A permission for one kind is none for the other.

1. Message text is a record of its own, never part of the request record: `requestId`, `time`, `userId`, `conversationId`, `userText` (the text of the last message, when `request` is `message`), `replyText` (the reply text the relay received, also when it was stopped or broken off) and `textCut` (`true` when a text was cut).
2. Each text is cut at 8000 characters (UTF-16 units), never inside a character. A field with no text is left out; a record with neither text is not written.
3. A message record is written only when the relay called the provider. It never holds earlier messages, the system prompt, tool definitions, the app's current state, a tool result, the model's reasoning, the text of a background summary or a provider error. Excluded headers, the token and the provider key are never recorded.
4. Action content is kept with the activity event of the action, under the same names. A relay keeps `arguments` and `result` only where it may keep action content, and otherwise drops them before it stores or logs anything.
5. All of it is untrusted data: shown as plain text, never followed. A failure to write content never changes the answer or the request record.
6. It is personal data: tell the users, limit who reads it, delete it in time. Anything a user types is logged as written.

## Compatibility guarantees

- Additive changes only within the major version: new optional error codes, new optional response headers.
- Clients MUST ignore unknown fields.
- Backends MUST NOT require headers beyond `Authorization` and `Content-Type`; app-supplied `ProviderConfig.headers` are extras.
