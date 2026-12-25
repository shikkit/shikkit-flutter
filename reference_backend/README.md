# Reference backend

This is an example proxy you deploy and own. It holds the provider key on the server, checks the caller's token, clamps each chat request, and enforces a per-user token limit for the window you set.

It is not a hosted service. It does not manage users, billing, dashboards, organizations, or more than one provider. You run the process, you keep the key, and you choose how callers are verified.

Settings and extension points are specified in [backend-config.md](../docs/contracts/backend-config.md). The settings table from that contract:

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

## Run locally

From a bootstrapped workspace (`dart pub get` at the repo root):

```sh
cd reference_backend
export PROVIDER_API_KEY='your-provider-key'
export MODEL='your-model'
export AUTH_MODE='hs256'
# at least 32 bytes
export JWT_HS256_SECRET='your-shared-secret'
export LIMIT_TOKENS='100000'
dart run bin/server.dart
```

The process listens on `0.0.0.0:$PORT` (default `8080`). `GET /healthz` returns `200` and does not require a token.

Stop the process with `SIGINT` or `SIGTERM`. Stop signals that arrive close together — an interrupt followed at once by a terminate — stop it once; the process exits with a normal status and prints nothing about an error.

## Build and run the container

The image compiles `bin/server.dart` to a native executable, runs as uid `10001`, and publishes port `8080`. It contains no provider key and no default secret. Pass configuration when you start the container.

```sh
docker build -t shikkit-reference-backend reference_backend
docker run --rm -p 8080:8080 \
  -e PROVIDER_API_KEY \
  -e MODEL='your-model' \
  -e AUTH_MODE='jwks' \
  -e JWKS_URL='https://your-issuer.example/.well-known/jwks.json' \
  -e JWT_ISSUER='https://your-issuer.example' \
  -e JWT_AUDIENCE='your-api' \
  -e LIMIT_TOKENS='100000' \
  shikkit-reference-backend
```

`PROVIDER_API_KEY` in that example is taken from the host environment. Do not write it into the image.

A file usage store needs a path the process can write. Mount a directory owned by uid `10001` and set `USAGE_STORE=file` and `USAGE_STORE_PATH`.

## Behind a gateway

Set `BASE_PATH` when a gateway or reverse proxy forwards only a subtree to the relay, for example `/prefix/v1`. Chat is then served at `/prefix/v1/chat/completions` and the health check at both `/healthz` (kept at the root for container and orchestrator probes that hit the process directly) and `/prefix/v1/healthz`. With no prefix set, the paths are unchanged. A versioned base URL such as `https://relay.example/v1` is simply a prefix the operator chose; the client does not know about version segments and appends `/chat/completions` to whatever `baseUrl` it is configured with. The scheme of `baseUrl` is a client rule: a proxy configuration, built with `ProviderConfig.proxy` or `ProviderConfig(...)` without an API key, accepts `http` or `https` only and refuses any other scheme at construction.

## Browser apps

`CORS_ALLOWED_ORIGINS` names the exact browser origins allowed to call the relay. A preflight (`OPTIONS` on the chat path) from an allowed origin is answered `204` with `Access-Control-Allow-Origin` set to that origin exactly, `Access-Control-Allow-Methods: POST`, `Access-Control-Allow-Headers`, and `Access-Control-Max-Age: 600` — never a wildcard, because a wildcard with a user token would let any website call the relay for a signed-in user. `Access-Control-Allow-Headers` allows the header names the browser asked for in `Access-Control-Request-Headers`, so a browser app can send extra request headers. Only the first 50 entries of that list are considered, and an entry is allowed only when it is a valid header-name token of at most 100 characters; everything else is dropped and never echoed. When no header is left, the answer is `Authorization, Content-Type`. The preflight answer carries `Vary: Origin, Access-Control-Request-Headers`, because it depends on both. Real requests from an allowed origin carry `Access-Control-Expose-Headers: X-ShikKit-Request-Id, Retry-After`, so browser code can read the request id and the reset time. Every other origin, and every preflight when nothing is configured, gets no `access-control-*` header at all. There is no `Access-Control-Allow-Credentials` and no `*`.

A wildcard in the host of an entry, such as `https://*.example.com`, stops the relay at start-up: the process exits with a message that names `CORS_ALLOWED_ORIGINS`. Write an IPv6 origin with its address in brackets, as a browser sends it, for example `http://[::1]:3000`.

## Request ids and logs

Every response, success or failure, carries `X-ShikKit-Request-Id`: 24 lower-case hex characters chosen at random per request. The process writes one JSON line per request to stdout with the same `requestId`. The line contains the `RequestOutcome` fields only — `requestId`, `userId`, `status`, `kind`, `promptTokens`, `completionTokens`, `estimated`, `latencyMs` — plus `grace: true` only on a request that was accepted on a turn-grace allowance (the key is absent on every other request) — and never the token, the provider key, or message text. Correlate any complaint with the log by that id. Embedders that call `startServer` pass their own `logger`.

## Requests without a token

A chat request with no usable bearer token (missing, empty, a non-bearer scheme, or a blank token) is refused `401 unauthenticated` in every auth mode, before any provider call and with no usage recorded. A relay without users may accept an open, token-less configuration only as an explicit choice its operator documents; that mode is outside this backend's contract and is never presented as protection.

## Refusals before the body is read

This describes the reference relay, not a rule of the wire contract. When the relay can refuse a chat request without the body — a declared size over `MAX_REQUEST_BYTES`, an active kill switch, a missing or invalid token, a user outside the allow-list, or a body that went over the limit while it was being read — it answers first, then takes in and drops at most `MAX_REQUEST_BYTES` of the rest of that body, then closes the connection. That connection is not reused. For `404`, `405`, `GET /healthz` and a preflight that carries a body, `dart:io` reads the whole body first. This is an accepted limitation.

## Provider failures

An error the provider sends inside a reply is never passed on. The relay drops it, sends nothing more from the provider, and ends the reply with its own `upstream_unavailable` error frame and no `data: [DONE]`. The provider's message and code reach neither the app nor the request log, and the provider connection is closed at once. Text the app already received stays visible.

A reply that started (the app has `200`) and cannot finish — no usage data and no end marker yet when the provider closes, drops, stays silent past `STREAM_IDLE_TIMEOUT_SECONDS`, or fails — ends the same way: one `upstream_unavailable` error frame and no `[DONE]`, unless the app cancelled the request. A reply that sent its usage data before that ends with `data: [DONE]` and no error.

A reply in which the provider sent no data records no usage and frees the user's slot, so the same user can send again at once. A reply that sent text is counted as an estimate.

A non-streamed answer that carries an error is `503 upstream_unavailable`, with none of the provider's text.

## Choosing a verifier

- **`jwks`** — production callers with RS256 or ES256 tokens. Set `JWKS_URL`, `JWT_ISSUER`, and `JWT_AUDIENCE`. Set `JWT_SUBJECT_CLAIMS` to read the user id from a claim other than `sub`; it applies to this mode too. Keys are cached; an unknown `kid` causes one refetch. A key-set fetch is abandoned after 10 seconds (fixed): the caller gets `503 auth_unavailable`, the next request tries again, and keys fetched earlier are unaffected. A key the relay cannot use — an Ed25519 key, an entry without a usable `kty`, an entry that is not an object — is skipped when the set is read, so one such key never locks out the rest; a token naming a skipped key is `401 unauthenticated`.
- **`hs256`** — a shared secret, at least 32 bytes, in `JWT_HS256_SECRET`. `JWT_ISSUER` and `JWT_AUDIENCE` are checked when you set them. Set `JWT_SUBJECT_CLAIMS` to read the user id from a claim other than `sub`; it applies to this mode too. A token whose header names a `kid` is accepted when it is signed with the configured secret: the id is not matched against anything, and key material still comes only from `JWT_HS256_SECRET`.
- **`static`** — local development only. The process refuses to start when `ENVIRONMENT` is `production`. `bin/server.dart` builds `StaticTokenVerifier` with an empty token map, so this mode accepts no caller from the binary. Embed `startServer` and pass `StaticTokenVerifier(tokens: {'dev-token': 'user-1'}, environment: 'development')` when you need a fixed token.
- **`custom`** — your own `TokenVerifier`, passed to `startServer`. The binary does not load one; with `AUTH_MODE=custom` it fails closed (`auth_unavailable`) until you embed a verifier.

Both signed-token modes (`jwks` and `hs256`) read claims the same way. A token whose `nbf` is more than 60 seconds ahead of the relay's clock is refused `401 unauthenticated` — the tolerance covers clock skew, and `exp` gets none. A claim present with the wrong type — `nbf` or `iat` that is not a number, a wrongly typed `exp`, or a wrongly typed `iss` or `aud` where that check is configured — is the caller's `401`, never a relay error. A user-id claim that is not text is still skipped in favour of the next configured claim.

## Limit overshoot

A request is admitted while the user's recorded usage is below `LIMIT_TOKENS` and fewer than `MAX_CONCURRENT_PER_USER` requests are in flight. Tokens are counted when the call finishes, so calls already admitted can complete past the cap. The next admission is then refused.

A turn is not cut by that refusal. When a request whose last message has role `user` is admitted under the limit, the same user's next requests whose last message is a tool result (`role` `tool`) are admitted even once the user is over the limit: up to `TURN_GRACE_CALLS` of them within `TURN_GRACE_SECONDS` of that admission. A follow-up exactly at the end of that time is still accepted, and a follow-up never extends the time. Each new user message that is admitted — under the limit, or after the window has rolled over — starts a new allowance of `TURN_GRACE_CALLS` calls and `TURN_GRACE_SECONDS`; a user message that is refused changes nothing. A follow-up accepted this way still has to pass the kill switch, the token check, the allow-list, the size limits, the concurrency limit and the `max_tokens` check, and its usage is recorded as usual. With `TURN_GRACE_CALLS=0` every request is checked against the limit, as before.

The documented maximum overshoot is `(MAX_CONCURRENT_PER_USER + TURN_GRACE_CALLS) × (MAX_INPUT_TOKENS + MAX_OUTPUT_TOKENS)`.

The allowance is kept in memory. It is lost when the process restarts, and with several instances it is not exact: each instance counts its own follow-ups, so a user can be admitted up to `TURN_GRACE_CALLS` times per instance.

## Kill switch

Either method refuses new chat requests. In-flight calls are not cut off.

- Set `KILL_SWITCH=on` and redeploy or restart the process. The flag is read at startup. Set it to `off` (or unset it) and redeploy to serve again.
- Set `KILL_SWITCH_FILE` to a path the process can see. Creating that file (for example `touch /var/run/assistant-off`) refuses requests on the next check. Deleting the file allows requests again, with no restart. In a container, mount the parent directory into the container and touch the file on that mount.

## Usage store

`USAGE_STORE=memory` (the default) keeps counts in the process. Those limits reset on restart, and each instance has its own counts. Two instances do not share a cap, and a host that scales to zero starts over at zero after it sleeps.

A single long-lived machine can use `USAGE_STORE=file` so one process keeps counts across restarts. That file is still one machine's view.

When the relay starts on an existing usage file, every user's in-flight count is cleared, because a count left by an earlier run belongs to a process that no longer exists. Token usage in the file is kept and still limits the user. A file the relay cannot trust still stops it at start.

When the usage file cannot be written (disk full, wrong permissions, a vanished directory), a request that was being admitted is answered `503 upstream_unavailable` and no concurrency slot stays reserved, so the user's next request is judged on its own once writing works again. A write failure while a request finishes — recording its usage or freeing its slot — does not change the answer the caller already received and does not stop the relay: the counts live in memory and are written by the next successful write.

Scale-to-zero or multi-instance hosts need a shared store: implement `UsageStore` and pass `usageStoreContractTests` (exported from `package:shikkit_reference_backend/testing.dart`) so admission, windows, and concurrency match this backend. Pass the store to `startServer`. The relay passes `limitTokens: 9007199254740991` for a follow-up on a turn-grace allowance: treat it as an ordinary limit (the user is then not refused for usage) and still enforce `maxConcurrent`.
