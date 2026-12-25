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
| `AgentLimits.maxResponseTokens` | Advisory. It is the `max_tokens` the app asks for. A caller with the key can ask for more. | Still applied in the app. The backend also clamps `max_tokens` to its own ceiling. |
| `ConversationBudgetGuard` | Advisory. It stops this process. It does not stop another client that has the key. | Still applied in the app. The backend's per-user window is the limit that survives a reinstall. |
| Per-user limit across sessions and devices | Not available. The key is the account. | Enforced. The allowance is keyed on the verified user id, so a second device shares the same window. |
| Kill switch | Not available. | Enforced. `KILL_SWITCH` or `KILL_SWITCH_FILE` refuses new chat requests before any provider call. |
| Model | The app's `model` is what the provider sees. | The reference backend ignores the client's `model` and uses `MODEL`. |
| `max_tokens` clamp | Whatever the app sends. | The backend clamps the value to `MAX_OUTPUT_TOKENS`. |
| Concurrency | Not available. | Enforced. Over `MAX_CONCURRENT_PER_USER`, the backend returns `too_many_requests`, which the app treats as unavailable. |

## Reference backend

Operational detail lives in [reference_backend/README.md](../reference_backend/README.md). This section is the short path: settings, a local run, a container, which verifier to pick, and the memory-store caveat.

The process holds the provider key, checks the caller's token, clamps each chat request, and counts tokens per user for the window you set. It does not manage users, billing, or more than one provider. You run it.

### Environment

<!-- contract: config@1.5.1 | canonical: agent-kit-workspace/contracts/config/configuration.md -->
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
| `MAX_OUTPUT_TOKENS` | no | `1024` | Server-side ceiling on `max_tokens`. |
| `MAX_INPUT_TOKENS` | no | `16000` | Estimated input ceiling (chars ÷ 4); over it returns `413`. |
| `MAX_REQUEST_BYTES` | no | `262144` | Body size cap. |
| `MAX_CONCURRENT_PER_USER` | no | `2` | In-flight requests per user. |
| `TURN_GRACE_CALLS` | no | `4` | Follow-up requests accepted past the limit after an accepted user message; `0` turns it off. |
| `TURN_GRACE_SECONDS` | no | `120` | How long after that message they are accepted. |
| `UPSTREAM_TIMEOUT_SECONDS` | no | `45` | Shorter than the app's timeout so the backend reports first. |
| `STREAM_IDLE_TIMEOUT_SECONDS` | no | `30` | Gap between upstream frames before aborting. |
| `USAGE_STORE` | no | `memory` | `memory` or `file`. |
| `USAGE_STORE_PATH` | with `file` | | Persistent file location. |
| `KILL_SWITCH` | no | `off` | `on` refuses every request. |
| `KILL_SWITCH_FILE` | no | | When this path exists, every request is refused. |
| `ENVIRONMENT` | no | `production` | `development` enables `static` auth and verbose startup notes. |
| `BASE_PATH` | no | empty | Path prefix a gateway or reverse proxy keeps, for example `/prefix/v1`. Chat is served at `{BASE_PATH}/chat/completions`. `/healthz` is served at the root and under the prefix. |
| `CORS_ALLOWED_ORIGINS` | no | empty | Comma-separated browser origins allowed to call the relay, for example `https://app.example`. Empty means no browser origin is allowed. There is no wildcard. |
| `PORT` | no | `8080` | Listen port. |
| `ALLOWLIST` | no | empty | Comma-separated verified user ids allowed to use the assistant (pilot gating). Empty or unset admits every verified user. A user who is not on the list is refused with `503 assistant_disabled`. Read at start-up; change it by restarting. |

For a turn-grace request the relay asks the usage store to admit with a token limit of 2^53 - 1, which a custom store treats as an ordinary limit while it still enforces concurrency.

Missing or invalid required settings make the process exit non-zero. The message names the setting and never prints a secret. `UPSTREAM_BASE_URL` defaults to `https://api.openai.com/v1`.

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

`USAGE_STORE=memory` is the default. Counts live in the process. They reset on restart, and they are per instance: two instances do not share a cap, and a host that scales to zero starts over after it sleeps. `USAGE_STORE=file` keeps one machine's counts across restarts. It is still one machine's view. Several instances, or a scale-to-zero host, need a shared store you implement and pass to `startServer`.

### Behind a gateway

Set `BASE_PATH` when a gateway forwards only a subtree to the backend, for example `/prefix/v1`. Chat is served at `/prefix/v1/chat/completions` and the health check at both `/healthz` and `/prefix/v1/healthz`. With no prefix, the paths are unchanged. A versioned base URL such as `https://relay.example/v1` is just a prefix the operator chose: the client appends `/chat/completions` to its configured `baseUrl` and knows nothing about version segments.

### Browser apps

`CORS_ALLOWED_ORIGINS` names the exact browser origins allowed to call the backend. A preflight from an allowed origin is answered `204` with that origin reflected exactly — never `*`, which with a user token would let any website call the backend for a signed-in user — and with `Access-Control-Allow-Headers` allowing the valid header names the browser asked for, so a browser app can send extra request headers. At most 50 names are considered; when none is left the answer is `Authorization, Content-Type`. The method stays `POST`, and the answer carries `Vary: Origin, Access-Control-Request-Headers`. Real responses from an allowed origin expose `X-ShikKit-Request-Id` and `Retry-After` to browser code. Every other origin gets no `access-control-*` header, and nothing is configured by default.

A wildcard in the host of an entry, such as `https://*.example.com`, stops the backend at start-up. Write an IPv6 origin with its address in brackets, as a browser sends it, for example `http://[::1]:3000`.

### Request ids and logs

Every response carries `X-ShikKit-Request-Id` (24 random hex characters), and the process writes one JSON line per request to stdout with the same `requestId`. The line holds the `RequestOutcome` fields only — `requestId`, `userId`, `status`, `kind`, `promptTokens`, `completionTokens`, `estimated`, `latencyMs` — plus `grace: true` only on a request accepted on a turn-grace allowance, and never the token, the provider key, or message text.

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

## Security checklist

- Serve the proxy over HTTPS. A proxy configuration, built with `ProviderConfig.proxy` or the plain `ProviderConfig(...)` constructor without an API key, rejects a non-local `http` URL unless `allowInsecureHttp` is true. Either one always refuses a scheme other than `http` or `https`. Leave that flag off outside a lab you trust.
- Never log user tokens, the provider key, or `Authorization` headers. Error text from the backend is for developers; do not show `failure.detail` in the UI.
- If a provider key leaks, rotate it at the provider and update `PROVIDER_API_KEY`. In proxy mode the app does not contain that key. A leaked user token is revoked by your auth system.
- Keep the kill switch reachable without a code change. `KILL_SWITCH=on` takes effect on the next start. `KILL_SWITCH_FILE` takes effect when the file appears, including on a mounted path in a container. In-flight calls are not cut off.

## Appendix: wire contract
<!-- contract: wire.relay@1.6.0 | canonical: agent-kit-workspace/contracts/wire/relay-wire.md -->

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
| `max_tokens` | A request. The backend MUST clamp it to its own ceiling. |

The backend MUST NOT forward the user's `Authorization` header to the provider.

A relay without users may run without a token only as an explicit, documented mode outside this contract, never presented as protection. Within this contract `Authorization` is required.

## Success response

- Non-streaming: the provider's chat-completions JSON with `choices` and `usage` (`prompt_tokens`, `completion_tokens`), unchanged in shape.
- Streaming: SSE frames as the provider sends them. The backend MUST ensure the final usage chunk is present (`stream_options.include_usage`) and MUST end a complete stream with `data: [DONE]`.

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
5. Error bodies MUST NOT contain the provider key, upstream error text, internal addresses, stack traces, or the caller's token. The rule also holds for an error inside a stream (see Mid-stream failure): a relay never forwards an error the provider sends in the stream.
6. When a relay's own usage store (the place that keeps per-user usage and the count of requests in flight) cannot be written, the relay stays up and answers as follows. At admission: the user is not admitted, no concurrency slot stays reserved, and the answer is `503 upstream_unavailable` with the standard error body and no exception text (rule 5). No new code is added. No provider call is made, so the next request from the same user is judged on its own once writing works again. While a request finishes (recording usage, freeing the slot): the answer already decided stays as it was (the `200`, or the `503` of a failed provider call), the slot is freed, and usage that could not be written still counts toward the user's limit while the process runs. Across a restart: the count of requests in flight belongs to one process life. A relay that keeps usage in a store that outlives the process (for example a file) starts every user at zero requests in flight, because no request admitted by the earlier process can still finish. The token usage of the current window is restored and still enforced.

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

A relay answers a preflight from an allowed origin by allowing the request headers the browser lists in `Access-Control-Request-Headers`, so the extra headers a client may send work in browser apps. It does not use a fixed list. The method allowed stays `POST`. The origin allow-list and the user token remain the protection; a header name is allowed only when it is a valid header-name token. A relay uses at most the first 50 entries of that list and drops any entry longer than 100 characters, as it drops an invalid one; it never answers with an error for this.

## Limits behavior the backend MUST provide

| Rule | Detail |
|------|--------|
| Per user, not per device | The allowance is keyed on the verified user id. |
| Window and reset | Fixed windows; `reset_at` is the end of the current window. |
| Overshoot | One in-flight request may finish past the limit, plus the turn-grace requests of a turn already admitted (see Turn grace); the next user message is refused. The maximum overshoot MUST be documented by the implementation. |
| Turn grace | When a request whose last message has role `user` is admitted under the per-user limit, the same user's following requests whose last message is a tool result are admitted even if the per-user limit is reached, up to 4 of them within 120 seconds of that admission. A new admitted user message starts a new allowance. Grace never passes authentication, the kill switch, the size limits, the concurrency limit or a tenant-level limit (`tenant_limit_reached`). A relay documents its values; 0 calls turns grace off. Every accepted request whose last message is a tool result uses one place, also while the user is still under the limit, and also a background request of that shape (the kit's history summary). |
| Aborted streams | Usage MUST still be counted (estimate if the provider's usage never arrived). |
| Kill switch | While active, every request is refused with `assistant_disabled`. A relay that admits only listed users answers a user outside the list with the same code. |

## Client transport security

A client MUST refuse a proxy address that is not `https`, except a local address or an explicit opt-in with a clear name. The token is the user's credential and travels on every request. The base URL of a proxy configuration MUST use the scheme `http` or `https`; any other scheme is refused, for a local address and with the explicit opt-in too.

## Compatibility guarantees

- Additive changes only within the major version: new optional error codes, new optional response headers.
- Clients MUST ignore unknown fields.
- Backends MUST NOT require headers beyond `Authorization` and `Content-Type`; app-supplied `ProviderConfig.headers` are extras.
