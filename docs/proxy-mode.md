# Proxy mode

How to choose between a provider key in the app and a backend that holds the key, and what each choice can actually enforce.

A per-user daily cap is enforceable only in proxy mode. In direct mode the same numbers are limits the app applies to itself.

## Choosing a mode

Use `ProviderConfig.direct` while you are developing. The app sends the provider key on each request. That key ships inside the app.

Use `ProviderConfig.proxy` for a shipped app. The app sends the signed-in user's token. Your backend holds the provider key, checks the token, and decides whether the call is allowed. The reference client is `OpenAiCompatibleProvider`. The reference server is the Dart process in `reference_backend/`.

`ProviderConfig.proxy` requires `tokenProvider`. `baseUrl` must be HTTPS, unless the host is local (`localhost`, `127.0.0.1`, `::1`, `10.0.2.2`) or you set `allowInsecureHttp: true`.

## Side by side

| | Direct (`ProviderConfig.direct`) | Proxy (`ProviderConfig.proxy`) |
|---|---|---|
| Where the key lives | In the app binary, as `apiKey` | On the server, in `PROVIDER_API_KEY`. The app never has it. |
| What an attacker can do | Extract the key and call the provider as you, with your quota and your bill | Call your backend as a user whose token they have. They spend that user's allowance, not an unbounded provider account. |
| Setup effort | A provider key and a base URL | Deploy the reference backend (or any server that speaks the wire contract), issue user tokens, and point the app at that base URL |
| Intended use | Development and demos | Production |

## What each mode can enforce

`AgentLimits.maxSteps`, `AgentLimits.maxResponseTokens`, and `ConversationBudgetGuard` run inside the app in both modes. They still stop a normal conversation. They are not a substitute for a backend limit.

| Limit | Direct | Proxy |
|---|---|---|
| `AgentLimits.maxSteps` | Advisory. A modified client, or anyone who extracted the key, calls the provider without this cap. | Still applied in the app, on top of the backend limits. |
| `AgentLimits.maxResponseTokens` | Advisory. It is the reply limit the app asks for (`max_tokens`, 4096 when unset). A caller with the key can ask for more. | Still applied in the app. With the kit's own provider it is sent as `max_tokens` only when the developer set it; when unset the request carries no `max_tokens` and the relay's ceiling applies. The backend also clamps the reply limit to its own ceiling. |
| `ConversationBudgetGuard` | Advisory. It stops this process. It does not stop another client that has the key. | Still applied in the app. The backend's per-user window is the limit that survives a reinstall. |
| Per-user limit across sessions and devices | Not available. The key is the account. | Enforced. The allowance is keyed on the verified user id, so a second device shares the same window. |
| Kill switch | Not available. | Enforced. `KILL_SWITCH` or `KILL_SWITCH_FILE` refuses new chat requests before any provider call. |
| Model | The app's `model` is what the provider sees. | The reference backend ignores the client's `model` and uses `MODEL`. |
| `max_tokens` clamp | Whatever the app sends. | The backend clamps the reply limit to `MAX_OUTPUT_TOKENS`, and uses that ceiling when the request sends no `max_tokens`. |
| Concurrency | Not available. | Enforced. Over `MAX_CONCURRENT_PER_USER`, the backend returns `too_many_requests`, which the app treats as unavailable. |

## Reference backend

Operational detail lives in [reference_backend/README.md](../reference_backend/README.md). This section is the short path: settings, a local run, a container, which verifier to pick, and the memory-store caveat.

The process holds the provider key, checks the caller's token, clamps each chat request, and counts tokens per user for the window you set. It does not manage users, billing, or more than one provider. You run it.

### Environment

<!-- contract: config@1.12.0 | canonical: agent-kit-workspace/contracts/config/configuration.md -->
| Variable | Required | Default | Meaning |
|----------|----------|---------|---------|
| `PROVIDER_API_KEY` | yes | | Provider key. Held server-side only. |
| `UPSTREAM_BASE_URL` | no | the provider's standard base | OpenAI-compatible upstream. |
| `MODEL` | yes | | Model used for every request (client `model` is ignored). |
| `AUTH_MODE` | yes | | `jwks`, `hs256`, or `custom`. `static` allowed only when `ENVIRONMENT != production`. |
| `JWKS_URL`, `JWT_ISSUER`, `JWT_AUDIENCE` | with `jwks` | | Verification inputs. Issuer and audience are checked. |
| `JWT_SUBJECT_CLAIMS` | no | `sub` | Comma-separated claim names the user id is read from; the first non-empty text value wins (for example `nameid,unique_name`). Applies to every JWT mode (`jwks` and `hs256`). |
| `JWT_HS256_SECRET` | with `hs256` | | Shared secret. At least 32 bytes; a shorter value is refused at start-up. |
| `LIMIT_TOKENS` | yes | | Tokens per user per window. |
| `LIMIT_WINDOW_HOURS` | no | `24` | Window length; windows align to UTC. |
| `MAX_OUTPUT_TOKENS` | no | `4096` | Server-side ceiling on the reply limit, and the limit used when a request sends none. |
| `REASONING_EFFORT` | no | not sent | How much the model thinks, sent to the provider as `reasoning_effort` with every request. One of `none`, `minimal`, `low`, `medium`, `high`, `xhigh`, `max`; any other value stops the start-up. A client's own value is ignored. |
| `OUTPUT_LIMIT_FIELD` | no | `max_tokens` | The name under which the clamped reply limit is sent to the provider: `max_tokens` or `max_completion_tokens`; any other value stops the start-up. |
| `MAX_INPUT_TOKENS` | no | `16000` | Estimated input ceiling (chars ÷ 4); over it returns `413`. |
| `MAX_REQUEST_BYTES` | no | `262144` | Body size cap. |
| `MAX_CONCURRENT_PER_USER` | no | `2` | In-flight requests per user. |
| `TURN_GRACE_CALLS` | no | `4` | Follow-up requests accepted past the limit after an accepted user message; `0` turns it off. Set it to at least the largest `AgentLimits.maxSteps` of your apps minus one. |
| `TURN_GRACE_SECONDS` | no | `120` | How long after that message they are accepted. |
| `UPSTREAM_TIMEOUT_SECONDS` | no | `45` | Shorter than the app's timeout so the backend reports first. |
| `STREAM_IDLE_TIMEOUT_SECONDS` | no | `30` | Gap between upstream frames before aborting. |
| `USAGE_STORE` | no | `memory` | `memory` or `file`. |
| `USAGE_STORE_PATH` | with `file` | | Persistent file location. |
| `KILL_SWITCH` | no | `off` | `on` refuses every request. |
| `KILL_SWITCH_FILE` | no | | When this path exists, every request is refused. |
| `ACTIONS_OFF` | no | empty | Comma-separated action names switched off for every user. Trimmed, empty entries skipped, each 1 to 64 letters, digits or `_`. Read at start-up; change it by restarting. |
| `LOG_MESSAGES` | no | `off` | `on` or `off`. `on` writes what the user wrote and the reply to the log, only for apps that allowed it. |
| `LOG_ACTION_CONTENT` | no | `off` | `on` or `off`. `on` writes the arguments and results of actions, only when the app put them in its reports. |
| `ENVIRONMENT` | no | `production` | `development` enables `static` auth and verbose startup notes. |
| `BASE_PATH` | no | empty | Path prefix a gateway or reverse proxy keeps, for example `/prefix/v1`. Chat is served at `{BASE_PATH}/chat/completions`. `/healthz` is served at the root and under the prefix. |
| `CORS_ALLOWED_ORIGINS` | no | empty | Comma-separated browser origins allowed to call the relay, for example `https://app.example`. Empty means no browser origin is allowed. There is no wildcard. |
| `PORT` | no | `8080` | Listen port. |
| `ALLOWLIST` | no | empty | Comma-separated verified user ids allowed to use the assistant (pilot gating). Empty or unset admits every verified user. A user who is not on the list is refused with `503 assistant_disabled`. Read at start-up; change it by restarting. |

`REASONING_EFFORT` and `OUTPUT_LIMIT_FIELD` belong to the relay only. Direct mode has neither setting, so a model that needs one needs the relay; see [Models that think before they answer](../reference_backend/README.md#models-that-think-before-they-answer).

A provider may end the lines of its stream with LF or CRLF, also mixed; a lone CR is not supported.

For a turn-grace request the relay asks the usage store to admit with a token limit of 2^53 - 1, which a custom store treats as an ordinary limit while it still enforces concurrency.

`ACTIONS_OFF` is a soft control: the app's own server stays the boundary for an action that must not run. The relay serves it at `GET {BASE_PATH}/allowances` as `{"actions_off": [...], "usage": {...}}` with `Cache-Control: no-store`, and reads it at start-up, so a change needs a restart. A kit with relay switching on reads the list when it needs it and keeps it for 5 minutes, so a switch takes effect at the first action needed after the list is 5 minutes old, or at the next action for a chat that has no list yet.

The `usage` field in that answer is how much of the signed-in user's own limit is used: `used_percent` (a whole number from 0 to 100, rounded down, where 100 means the next user message would be refused) and `resets_at` (the UTC ISO 8601 end of the current window, the same time a refusal carries). The unit and the amounts are never sent. `actions_off` is always present, empty when nothing is switched off. `usage` is left out when the store cannot read it. The read uses none of the limit, adds nothing to the user's count and is answered for a user past the limit.

Missing or invalid required settings make the process exit non-zero. The message names the setting and never prints a secret. `LOG_MESSAGES` and `LOG_ACTION_CONTENT` accept only `on` or `off`; any other value stops start-up. `UPSTREAM_BASE_URL` defaults to `https://api.openai.com/v1`.

### Run locally

From a bootstrapped workspace:

```sh
cd reference_backend
export PROVIDER_API_KEY='sk-example-do-not-use'
export MODEL='your-model'
export AUTH_MODE='hs256'
# at least 32 bytes
export JWT_HS256_SECRET='your-shared-secret'
export LIMIT_TOKENS='100000'
dart run bin/server.dart
```

The process listens on `0.0.0.0:$PORT` (default `8080`). `GET /healthz` returns `200` and does not require a token.

### Container

The image compiles `bin/server.dart`, runs as uid `10001`, and publishes port `8080`. It contains no provider key. Pass configuration when you start it.

```sh
docker build -t shikkit-reference-backend reference_backend
docker run --rm -p 8080:8080 \
  -e PROVIDER_API_KEY='sk-example-do-not-use' \
  -e MODEL='your-model' \
  -e AUTH_MODE='jwks' \
  -e JWKS_URL='https://your-issuer.example/.well-known/jwks.json' \
  -e JWT_ISSUER='https://your-issuer.example' \
  -e JWT_AUDIENCE='your-api' \
  -e LIMIT_TOKENS='100000' \
  shikkit-reference-backend
```

Do not write the provider key into the image. A file usage store needs a directory the process can write, owned by uid `10001`, plus `USAGE_STORE=file` and `USAGE_STORE_PATH`.

### Choosing a verifier

- **`jwks`** — production callers with RS256 or ES256 tokens. Set `JWKS_URL`, `JWT_ISSUER`, and `JWT_AUDIENCE`. Set `JWT_SUBJECT_CLAIMS` to read the user id from a claim other than `sub`; it applies to this mode too.
- **`hs256`** — a shared secret, at least 32 bytes, in `JWT_HS256_SECRET`. Issuer and audience are checked when you set them. Set `JWT_SUBJECT_CLAIMS` to read the user id from a claim other than `sub`; it applies to this mode too.
- **`static`** — local development only. The process refuses to start when `ENVIRONMENT` is `production`. The `bin/server.dart` binary accepts no caller in this mode until you embed `startServer` with a `StaticTokenVerifier`. See the reference backend README.
- **`custom`** — your own `TokenVerifier`, passed to `startServer`. The binary does not load one.

### Usage store

`USAGE_STORE=memory` is the default. Counts live in the process. They reset on restart, and they are per instance: two instances do not share a cap, and a host that scales to zero starts over after it sleeps. After a restart each user starts at zero again, and the `usage` in `/allowances` reads 0% used. `USAGE_STORE=file` keeps one machine's counts across restarts. It is still one machine's view. Several instances, or a scale-to-zero host, need a shared store you implement and pass to `startServer`.

Windows are fixed blocks of `LIMIT_WINDOW_HOURS` hours counted from the Unix epoch in UTC, and the count starts again at each boundary: 24 hours renews at 00:00 UTC, 168 hours renews on Thursday at 00:00 UTC, and 720 hours is 30 days, not a calendar month.

### Behind a gateway

Set `BASE_PATH` when a gateway forwards only a subtree to the backend, for example `/prefix/v1`. Chat is served at `/prefix/v1/chat/completions`, activity reports at `/prefix/v1/events`, the list of switched-off actions at `/prefix/v1/allowances`, and the health check at both `/healthz` and `/prefix/v1/healthz`. Forward `/events` on the same terms as `/chat/completions`: an app with activity reports on posts to it with the same user token. With no prefix, the paths are unchanged. A versioned base URL such as `https://relay.example/v1` is just a prefix the operator chose: the client appends `/chat/completions` to its configured `baseUrl` and knows nothing about version segments. A gateway that sets its own list of allowed request headers must allow `X-ShikKit-Conversation-Id` and `X-ShikKit-Record-Messages` on the chat path beside `Authorization` and `Content-Type`.

### Browser apps

`CORS_ALLOWED_ORIGINS` names the exact browser origins allowed to call the backend. A preflight from an allowed origin is answered `204` with that origin reflected exactly — never `*`, which with a user token would let any website call the backend for a signed-in user — and with `Access-Control-Allow-Headers` allowing the valid header names the browser asked for, so a browser app can send extra request headers. At most 50 names are considered; when none is left the answer is `Authorization, Content-Type`. The method allowed is the one of the path: `GET` for switched-off actions, `POST` for the others, and the answer carries `Vary: Origin, Access-Control-Request-Headers`. Real responses from an allowed origin expose `X-ShikKit-Request-Id` and `Retry-After` to browser code. The preflight of `/events` is answered the same way. A gateway or CDN in front of the backend that answers preflights with its own fixed list of allowed headers must allow `X-ShikKit-Conversation-Id` and `X-ShikKit-Record-Messages` on the chat path, besides `Authorization` and `Content-Type`: an app with activity reports on sends the first header with every chat request, and an app that allows recording message text sends the second beside it, and the browser blocks the request when either is not allowed. Every other origin gets no `access-control-*` header, and nothing is configured by default.

A wildcard in the host of an entry, such as `https://*.example.com`, stops the backend at start-up. Write an IPv6 origin with its address in brackets, as a browser sends it, for example `http://[::1]:3000`.

### Request ids and logs

Every response carries `X-ShikKit-Request-Id` (24 random hex characters), and the process writes one JSON line per request to stdout with the same `requestId`. The line records `time` (arrival, UTC), `userId`, `request` (`message`, `continuation`, `summary`, or `other` off the chat path), `model`, `promptTokens`, `cachedTokens`, `completionTokens`, `estimated`, `status`, `outcome`, `reason`, `ending`, `actions`, `firstMs` and `latencyMs`; `grace: true` appears only on a request accepted on a turn-grace allowance and `conversationId` only on a chat request whose `X-ShikKit-Conversation-Id` header is well formed. It never holds the token, the provider key, the excluded headers, or message, reply, argument, result or provider error text. With `LOG_MESSAGES=on` and the app's permission, a separate `"record":"messages"` line holds what the user wrote and the reply, joined to the request line by `requestId`. A report that was taken adds one `"record":"activity"` line per event (see [Activity reports](#activity-reports)); with `LOG_ACTION_CONTENT=on`, an `action` line also holds `arguments`, `result` and `content_cut` when the app put them in its report. The fields and values are in the appendix under [The record of a request](#the-record-of-a-request) and [Recorded content](#recorded-content-optional-capability).

### Activity reports

An action runs on the device, so the backend never sees how it ended. An app turns reports on with `AgentConversation(activityReports: ActivityReports())` (see the `shikkit_core` README); nothing changes for an app that does not. The kit then posts what it saw to `{base}/events`, with the same user token as a chat request, after a run ends. The wire shape is in the appendix, under Activity reports.

- **The endpoint.** The reference backend serves `POST {BASE_PATH}/events` as it serves chat: same checks on path prefix, trailing slash, preflight, method and request id. A report is taken from a verified user who is on the allow list, when its body is a well-formed report of at most 64 KB. It answers `202` with an empty body.
- **No cost and no weight.** A report is never admitted and never forwarded: the usage store, the concurrency cap, the kill switch and the provider are not asked. A limit on how many reports a user may send belongs on a gateway in front of the backend, never on the chat path, and never as a use of the user's allowance.
- **The log.** One `"record":"activity"` line per event taken, with the `userId` of the token and only the fields that passed their check. Unknown types and fields, and fields with a value that breaks a rule, are dropped and the rest of the event is kept. With `LOG_ACTION_CONTENT=on`, an `action` event keeps `arguments`, `result` (each a string of at most 8000 characters) and `content_cut: true` when the app sent them; without it they never reach the log, whatever the app sent.
- **Joining the lines.** `conversation_id` on an event equals the `conversationId` on the request lines of that chat, so the actions of a chat line up with its model calls and their tokens; `request_ids` on a `turn` event equals the `requestId` of those request lines. An action is known by `turn_id` and `tool_call_id` together. Count an event once by its `id`: the kit sends the same event again, with the same id, when a report was lost.
- **It is the device's word.** A report can be lost or invented. Use it to count and to look for problems, never for a limit, a bill or a decision the user sees.

### Requests without a token

A chat request with no usable bearer token is refused `401 unauthenticated` in every auth mode, before any provider call, with no usage recorded. A relay without users may run token-less only as an explicit, documented mode outside the contract; it is never presented as protection.

## Migration

Remove the provider key from the app. Point `baseUrl` at the backend. `tokenProvider` returns the signed-in user's token on each request. `refreshToken` returns a new token after a `401`; the provider retries that request once. Omit `refreshToken` and the retry calls `tokenProvider` again. A second `401` is final and the turn stops as `TurnStopReason.unauthenticated`.

The two blocks are the statements executed by `packages/shikkit_core/test/docs_snippet_test.dart`. `client` is an `http.Client` (a `MockClient` in that test). An app omits `client` and `warningSink`: the provider opens its own client, and a direct-mode provider prints its warning once. The commented lines are the imports those statements need.

### Before: direct mode

```dart migration-before
// import 'package:shikkit_core/shikkit_core.dart';
// import 'package:http/http.dart' as http;

Future<ModelResponse> runDirect(http.Client client) {
  final config = ProviderConfig.direct(
    baseUrl: Uri.parse('https://api.openai.com/v1'),
    model: 'demo-model',
    apiKey: 'sk-example-do-not-use',
  );
  final provider = OpenAiCompatibleProvider(
    config,
    client: client,
    warningSink: (_) {},
  );
  return provider.complete(const ModelRequest(maxTokens: 32));
}
```

### After: proxy mode

```dart migration-after
// import 'package:shikkit_core/shikkit_core.dart';
// import 'package:http/http.dart' as http;

Future<String> readSessionToken() async => 'user-session-token';

Future<String> refreshSessionToken() async => 'refreshed-session-token';

Future<ModelResponse> runProxy(http.Client client) {
  final config = ProviderConfig.proxy(
    baseUrl: Uri.parse('https://proxy.example/v1'),
    model: 'demo-model',
    tokenProvider: readSessionToken,
    refreshToken: refreshSessionToken,
  );
  final provider = OpenAiCompatibleProvider(
    config,
    client: client,
    warningSink: (_) {},
  );
  return provider.complete(const ModelRequest(maxTokens: 32));
}
```

`model` is still required on the client. The reference backend ignores it and uses `MODEL`.

Compatibility note: `ProviderConfig(...)` without an API key now applies the same HTTPS rule as `ProviderConfig.proxy` — an `http` address on a non-local host is refused. Switch the address to `https`, or pass `allowInsecureHttp: true` if the network is trusted; local addresses (`localhost`, `127.0.0.1`, `::1`, `10.0.2.2`) and direct mode are unaffected. A common case: an app that points `ProviderConfig(...)` at a plain `http` address on a LAN IP such as `http://192.168.1.20:8080` during development is rejected at construction after this upgrade. Use `https`, or pass `allowInsecureHttp: true` for a network you trust. A proxy configuration with no token provider describes an open relay: still accepted, used at the operator's own risk, and outside the relay contract.

## Handling failures

`AgentConversation.send` returns a `TurnResult`. Read `stopReason` first. When the stop came from the provider, `failure` is set and `failure.kind` is the classified cause. `userMessage` is the sentence to show. `failure.detail` is for logs.

A direct-mode `401` or `403` is a bad provider key. It is `TurnStopReason.providerError` with `failure.kind` of `ProviderFailureKind.unavailable`, not a request to sign in.

| What you see | Meaning | What the host does |
|---|---|---|
| `TurnStopReason.limitReached` | `failure.kind` is `ProviderFailureKind.limitReached`. This user is at or over the backend window. `failure.resetAt` is the UTC end of that window when the backend sent one. | Show `userMessage`. Do not retry until `resetAt`. Do not treat this as a transport error. |
| `TurnStopReason.unauthenticated` | The backend rejected the token after the one refresh, `tokenProvider` or `refreshToken` failed, or (on a stream) the user is signed out. `send` throws `AgentUnauthenticatedException` when `isAuthenticated` is false, instead of returning this reason. | Send the user to sign in. A new token is required. Retrying with the same token will fail again. |
| `TurnStopReason.providerError` with `failure.kind` of `ProviderFailureKind.unavailable` | The backend or the provider cannot complete the call: kill switch, concurrency cap, upstream failure, a body the backend refused, or a status the app does not recognize. `failure` can be null when the failure had no HTTP classification; the stop reason is still `providerError`. | Show `userMessage`. Retry later. This is not a usage limit. A `429` that is not `usage_limit_reached` lands here. |
| `TurnStopReason.providerError` with `failure.kind` of `ProviderFailureKind.unavailable` and `failure.emptyReply` set | The model returned no text and no action. `failure.emptyReply` is `cut` (ended by the reply limit), `filtered` (blocked by the provider), or `other`. | Show `userMessage`. A developer who often sees `cut` can raise `MAX_OUTPUT_TOKENS` at the relay or lower the model's thinking with `REASONING_EFFORT`. |

## Security checklist

- Serve the proxy over HTTPS. A proxy configuration, built with `ProviderConfig.proxy` or the plain `ProviderConfig(...)` constructor without an API key, rejects a non-local `http` URL unless `allowInsecureHttp` is true. Either one always refuses a scheme other than `http` or `https`. Leave that flag off outside a lab you trust.
- Never log user tokens, the provider key, or `Authorization` headers. Error text from the backend is for developers; do not show `failure.detail` in the UI.
- If a provider key leaks, rotate it at the provider and update `PROVIDER_API_KEY`. In proxy mode the app does not contain that key. A leaked user token is revoked by your auth system.
- Keep the kill switch reachable without a code change. `KILL_SWITCH=on` takes effect on the next start. `KILL_SWITCH_FILE` takes effect when the file appears, including on a mounted path in a container. In-flight calls are not cut off. While it is on, activity reports on `/events` and the health check `/healthz` are still answered.

## Appendix: wire contract
<!-- contract: wire.relay@1.13.0 | canonical: agent-kit-workspace/contracts/wire/relay-wire.md -->

The text below is [contracts/proxy-wire.md](contracts/proxy-wire.md), copied in full without its stamp line. A backend on any stack that follows it works with `OpenAiCompatibleProvider`. The Dart reference backend is one implementation.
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
