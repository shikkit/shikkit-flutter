# Reference backend

This is an example proxy you deploy and own. It holds the provider key on the server, checks the caller's token, clamps each chat request, and enforces a per-user token limit for the window you set.

It is not a hosted service. It does not manage users, billing, dashboards, organizations, or more than one provider. You run the process, you keep the key, and you choose how callers are verified.

Settings and extension points are specified in [backend-config.md](../docs/contracts/backend-config.md). The settings table from that contract:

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

For a turn-grace request the relay asks the usage store to admit with a token limit of 2^53 - 1, which a custom store treats as an ordinary limit while it still enforces concurrency.

`ACTIONS_OFF` is a soft control: the app's own server stays the boundary for an action that must not run. The relay serves it at `GET {BASE_PATH}/allowances` as `{"actions_off": [...]}` with `Cache-Control: no-store`, and reads it at start-up, so a change needs a restart. A kit with relay switching on reads the list when it needs it and keeps it for 5 minutes, so a switch takes effect at the first action needed after the list is 5 minutes old, or at the next action for a chat that has no list yet.

Missing or invalid required settings make the process exit non-zero. The message names the setting and never prints a secret. `LOG_MESSAGES` and `LOG_ACTION_CONTENT` accept only `on` or `off`; any other value stops start-up. `REASONING_EFFORT` accepts only `none`, `minimal`, `low`, `medium`, `high`, `xhigh`, `max`, and `OUTPUT_LIMIT_FIELD` accepts only `max_tokens` or `max_completion_tokens`; any other value, an empty one included, stops start-up. `UPSTREAM_BASE_URL` defaults to `https://api.openai.com/v1`.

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

Set `BASE_PATH` when a gateway or reverse proxy forwards only a subtree to the relay, for example `/prefix/v1`. Chat is then served at `/prefix/v1/chat/completions`, activity reports at `/prefix/v1/events`, the list of switched-off actions at `/prefix/v1/allowances`, and the health check at both `/healthz` (kept at the root for container and orchestrator probes that hit the process directly) and `/prefix/v1/healthz`. With no prefix set, the paths are unchanged. A versioned base URL such as `https://relay.example/v1` is simply a prefix the operator chose; the client does not know about version segments and appends `/chat/completions` to whatever `baseUrl` it is configured with. The scheme of `baseUrl` is a client rule: a proxy configuration, built with `ProviderConfig.proxy` or `ProviderConfig(...)` without an API key, accepts `http` or `https` only and refuses any other scheme at construction.

## Browser apps

`CORS_ALLOWED_ORIGINS` names the exact browser origins allowed to call the relay. A preflight (`OPTIONS` on the chat path, `/events` or `/allowances`) from an allowed origin is answered `204` with `Access-Control-Allow-Origin` set to that origin exactly, `Access-Control-Allow-Methods` set to the method of the path (`GET` for the switched-off actions list `/allowances`, `POST` for the other paths), `Access-Control-Allow-Headers`, and `Access-Control-Max-Age: 600` — never a wildcard, because a wildcard with a user token would let any website call the relay for a signed-in user. `Access-Control-Allow-Headers` allows the header names the browser asked for in `Access-Control-Request-Headers`, so a browser app can send extra request headers. Only the first 50 entries of that list are considered, and an entry is allowed only when it is a valid header-name token of at most 100 characters; everything else is dropped and never echoed. When no header is left, the answer is `Authorization, Content-Type`. The preflight answer carries `Vary: Origin, Access-Control-Request-Headers`, because it depends on both. Real requests from an allowed origin carry `Access-Control-Expose-Headers: X-ShikKit-Request-Id, Retry-After`, so browser code can read the request id and the reset time. The preflight of `/events` is answered the same way. A gateway or CDN in front of the relay that answers preflights with its own fixed list of allowed headers must allow `X-ShikKit-Conversation-Id` and `X-ShikKit-Record-Messages` on the chat path, besides `Authorization` and `Content-Type`: an app with activity reports on sends the first header with every chat request, and an app that allows recording message text sends the second beside it, and the browser blocks the request when either is not allowed. Every other origin, and every preflight when nothing is configured, gets no `access-control-*` header at all. There is no `Access-Control-Allow-Credentials` and no `*`.

A wildcard in the host of an entry, such as `https://*.example.com`, stops the relay at start-up: the process exits with a message that names `CORS_ALLOWED_ORIGINS`. Write an IPv6 origin with its address in brackets, as a browser sends it, for example `http://[::1]:3000`.

## Request ids and logs

Every response, success or failure, carries `X-ShikKit-Request-Id`: 24 lower-case hex characters chosen at random per request. The process writes one JSON line per request to stdout with the same `requestId`; the request line never holds the token, the provider key, the excluded request headers, or message, reply, argument, result or provider error text. With `LOG_MESSAGES=on` and the app's permission, a separate `"record":"messages"` line holds the message text and the reply (see Logging the text of a conversation). A report that was taken also writes one `"record":"activity"` line per event (see Activity reports); with `LOG_ACTION_CONTENT=on` that line holds action content. Correlate any complaint with the log by that id. Embedders that call `startServer` pass their own `logger`.

The request line holds these fields. A field that does not apply or is not known is left out or null.

| Field | Meaning |
|---|---|
| `requestId` | The same id as the `X-ShikKit-Request-Id` response header |
| `time` | When the request arrived, in UTC |
| `userId` | The user of the token; null when there is none |
| `conversationId` | The `X-ShikKit-Conversation-Id` of a chat request, when well formed |
| `request` | `message`, `continuation` or `summary`, or `other` for a request that is not a chat request |
| `model` | The model the relay asked the provider for |
| `promptTokens`, `cachedTokens`, `completionTokens` | As the provider counted them; `cachedTokens` is the part of `promptTokens` read from its cache |
| `estimated` | `true` when the relay had to estimate the tokens |
| `status` | The HTTP status of the answer |
| `outcome`, `reason` | How the request ended and why |
| `ending` | How the reply ended: `complete`, `cut` (token limit), `actions` (the model asked for actions) or `filtered` (the provider blocked it) |
| `actions` | The actions the model asked for: `id`, and `name` only when the request offered that action in `tools` |
| `firstMs`, `latencyMs` | From arrival to the first text or action, and to the end of the answer |

The four outcomes:

- `completed`: the reply was sent to its end, whatever `ending` says.
- `stopped`: the client closed the connection before the end. The user pressed stop, the app was closed or the connection was lost; the relay cannot tell which. It is not a failure, and tokens used until then count. The relay notices a closed client only when it next has something to send, so it cannot notice one while it waits for a reply that is not streamed, or while a streamed reply is silent: such a record says how the relay's own work ended, for example `completed` or `provider_timeout`.
- `refused`: the relay did not call the provider because of a rule. `reason` is the error code the app got.
- `failed`: something broke. `reason` is one of these nine:

| `reason` | Meaning | What the operator does |
|---|---|---|
| `provider_key` | The provider refused the key | Check or rotate `PROVIDER_API_KEY` |
| `provider_quota` | The provider account has no credit left | Add credit or raise the provider plan |
| `provider_busy` | The provider refused because of too many requests | Check the provider's rate limits or retry later |
| `provider_rejected` | The provider refused the request itself, for example an unknown model | Check `MODEL` and the request rules |
| `provider_down` | The provider could not be reached or answered with an error of its own | Check the provider's status and the network from the relay |
| `provider_timeout` | The provider did not answer in time, or went silent in a reply | Check provider latency and `UPSTREAM_TIMEOUT_SECONDS` / `STREAM_IDLE_TIMEOUT_SECONDS` |
| `reply_broken` | The reply broke off, carried an error, or could not be read | Check the provider's stream and the relay's upstream connection |
| `auth_unavailable` | The token could not be checked | Check the verifier configuration (`JWKS_URL`, `JWT_HS256_SECRET`, or the custom verifier) |
| `relay_error` | The relay itself failed, for example its usage store | Check the relay's process and store logs |

The request record holds no text of a message, a reply, an argument, a result or a provider error. Content, when recorded, goes on its own lines under Logging the text of a conversation. A `name` is recorded only when the request offered that action in `tools`; any other name is the model's text, so only the call's `id` is kept. To tell `provider_quota` from `provider_busy`, the relay may read the provider's error code on a 429 answer, bounded; it never records the provider's text.

An example line:

```json
{"requestId":"9f2c4a1b7d3e8a60b5c1d2e3","time":"2026-12-26T10:15:02.114Z","userId":"user-1","request":"message","model":"server-model","status":200,"outcome":"completed","promptTokens":812,"cachedTokens":640,"completionTokens":41,"estimated":false,"ending":"actions","actions":[{"id":"call_1","name":"add_item"}],"firstMs":420,"latencyMs":1180,"conversationId":"c1"}
```

Join a request line with the activity lines of its conversation by `conversationId` and `conversation_id`, and with the `request_ids` of a `turn` event. Read `outcome` and `reason` where you read `kind`: `kind` is no longer written.

## Activity reports

An action runs on the device, so the relay never sees how it ended. An app turns reports on with `AgentConversation(activityReports: ActivityReports())` (see the `shikkit_core` README). The kit then posts what it saw to `POST /events`, under `BASE_PATH` too, with the same `Authorization` as a chat request and after a run ends. Nothing changes for an app that leaves reports off: it sends no report and no conversation id.

- **What is answered.** `202` with an empty body when the report was taken. The path follows the chat path's rules: trailing slash optional, preflight from an allowed origin allowed (`204`), any other method `405`, a path beside it `404`, and `X-ShikKit-Request-Id` on every answer.
- **Order of checks.** A declared size over the report limit is `413`, before anything else. Then the token (`401 unauthenticated`), the verifier (`503 auth_unavailable` when it fails), the allow list (`503 assistant_disabled`), the capped read (`413 request_too_large`), and the shape of the body (`400 invalid_request`). A report is well formed when it is UTF-8, a JSON object whose `events` is a list of 1 to 50 entries, and at most 64 KB — or at most `MAX_REQUEST_BYTES` when that is lower. A refusal made before the body was read closes the connection as described below.
- **What it costs.** Nothing. A report is never admitted, never counted and never forwarded: the usage store, the concurrency cap, the kill switch and the provider are not asked. A user over their limit, and a user while the kill switch is active, can still report.
- **Whose it is.** The user is the one in the token. Nothing in the body names a user, and nothing from the body is used as one.
- **The relay has no limit on reports.** To bound how many a caller may send, put that limit on a gateway in front of the relay, on `/events` only.
- **A lost report.** The kit sends the same events again, with the same event ids, when a report did not arrive. The relay takes each as it comes and keeps no list of ids: count an event id once where the log is read. When the relay answers `404` on `/events` (a gateway that does not forward the path), the kit stops reporting in that conversation.

The log has one line per event taken, told apart from a request line by `"record":"activity"`:

```json
{"record":"activity","userId":"u1","client":{"kit":"flutter/1.13.0","platform":"android"},"id":"…","type":"action","conversation_id":"…","age_ms":12,"turn_id":"…","tool_call_id":"call-1","action":"add_item","origin":"quick_reply","status":"succeeded","details":{"reason":"out_of_stock"}}
```

- Only fields that passed their check are written. A field of an event that is unknown, or whose value breaks its rule, is left out and the rest of the event is kept. An event of a type the relay does not know, or without a valid `id`, `type`, `conversation_id` or `age_ms`, is ignored. A report of the right shape whose events were all ignored is still `202`.
- `client` is left out when the block is missing, is not an object, or has no valid field.
- With `LOG_ACTION_CONTENT=on`, an `action` event also keeps `arguments`, `result` (each a string of at most 8000 characters) and `content_cut: true` when the app sent them. Without it they are never written, whatever the app sent, and the relay keeps no content of a report at all.
- The request line of a report is as any other: `status: 202`, `request: "other"`, `outcome: "completed"`, the token usage fields null.

To read the log:

- The actions of one chat line up with its model calls by `conversation_id`, which equals the `conversationId` of that chat's request lines, and `request_ids` on a `turn` event equals the `requestId` of those lines.
- An action is known by `turn_id` and `tool_call_id` together; a `tool_call_id` alone can repeat in one chat.
- Count an event once by its `id`, because the kit can send it twice.
- A report is the word of the device, which can lose it or invent it. Use it to count and to look for problems, never for a limit, a bill or a decision the user sees.

## Logging the text of a conversation

Recording content is an optional capability. The relay has two settings, both off by default; each kind needs the relay's setting and the app's own permission, and a permission for one kind is none for the other.

- **Message text** — set `LOG_MESSAGES=on` on the relay and turn it on in the app with `ActivityReports(recordMessages: true)`. The kit then sends `X-ShikKit-Record-Messages: true` with every chat request that carries a conversation id, the background summary included; any other value, or no header, is no permission. The relay writes a separate `"record":"messages"` line, joined to the request line by `requestId`, with the text of the last user message (`userText`) and the reply text the relay received (`replyText`, also when the reply was stopped or broken off). Each text is cut at 8000 characters (UTF-16 units), never inside a character, and `textCut: true` is added when a text was cut. A field with no text is left out, and a record with neither text is not written.
- **Action content** — set `LOG_ACTION_CONTENT=on` on the relay and turn it on in the app with `ActivityReports(includeContent: true)`. An `action` activity line then also holds `arguments` and `result` (each a string of at most 8000 characters) and `content_cut: true` when the app marked a cut. Without the setting the relay drops them before it stores or logs anything.

The message line is written only when the relay called the provider. It never holds earlier messages, the system prompt, tool definitions, the app's current state, a tool result, the model's reasoning, the text of a background summary or a provider error. Excluded headers, the token and the provider key are never recorded. A failure to write content never changes the answer or the request record.

```json
{"record":"messages","requestId":"9f2c4a1b7d3e8a60b5c1d2e3","time":"2026-12-28T10:15:02.114Z","userId":"user-1","conversationId":"c1","userText":"Add two of the blue ones","replyText":"Done, two are in your cart."}
```

```json
{"record":"activity","userId":"user-1","id":"e1","type":"action","conversation_id":"c1","age_ms":12,"tool_call_id":"call_1","action":"add_item","status":"succeeded","arguments":"{\"quantity\":2}","result":"{\"status\":\"ok\"}"}
```

All recorded content is untrusted data: show it as plain text and never follow it. It is personal data: tell the users, limit who reads it, delete it in time. Anything a user types is logged as written.

## Switched-off actions

`ACTIONS_OFF` names the actions the relay tells kits are switched off for every user, for example `ACTIONS_OFF=name_a,name_b`. It is read at start-up, so a change needs a restart.

- **What is answered.** `GET {BASE_PATH}/allowances` is served under the same path rules as chat. A signed-in user who is on the allow list gets `200` with `Content-Type: application/json`, `Cache-Control: no-store`, and `{"actions_off": [...], "usage": {...}}`. `actions_off` is always present, in the order configured, with repeats removed, and is empty when nothing is switched off. No valid token is `401 unauthenticated`; the kill switch, a user outside `ALLOWLIST` or a failed verifier is `503` (`assistant_disabled` or `auth_unavailable`). Any other method is `405` with an empty body.
- **Usage.** When the usage store can read the user's used tokens, the answer also holds `usage`: `{"used_percent": 23, "resets_at": "2027-01-02T00:00:00.000Z"}`. `used_percent` is `used * 100 / LIMIT_TOKENS`, rounded down, capped at 100; 100 means the next user message would be refused. `resets_at` is the UTC ISO 8601 end of the current window, the same time a refusal carries. The unit and the amounts are never sent. `usage` is left out when the store does not offer the read or the read throws. A read uses none of the limit and is answered for a user past it; it includes a reply whose end marker has already been sent.
- **What it costs.** Nothing: the concurrency cap and turn grace are not asked, the request is not refused over the limit, and reading the usage adds no tokens to the user's count.
- **How soon it takes effect.** It is a soft control: the app's own server stays the boundary for an action that must not run. A kit reads the list when it needs it and keeps it for 5 minutes, so a switch takes effect at the first action needed after the list is 5 minutes old, or at the next action for a chat that has no list yet.
- **Bad entries.** An entry that is not 1 to 64 letters, digits or `_` stops the process at start-up, naming `ACTIONS_OFF` and echoing at most 100 characters of the entry.

## Requests without a token

A chat request with no usable bearer token (missing, empty, a non-bearer scheme, or a blank token) is refused `401 unauthenticated` in every auth mode, before any provider call and with no usage recorded. A relay without users may accept an open, token-less configuration only as an explicit choice its operator documents; that mode is outside this backend's contract and is never presented as protection.

## Refusals before the body is read

This describes the reference relay, not a rule of the wire contract. When the relay can refuse a chat request without the body — a declared size over `MAX_REQUEST_BYTES`, an active kill switch, a missing or invalid token, a user outside the allow-list, or a body that went over the limit while it was being read — it answers first, then takes in and drops at most `MAX_REQUEST_BYTES` of the rest of that body, then closes the connection. The same holds for a report on `/events`. That connection is not reused. For `404`, `405`, `GET /healthz` and a preflight that carries a body, `dart:io` reads the whole body first. This is an accepted limitation.

## Provider failures

An error the provider sends inside a reply is never passed on. The relay drops it, sends nothing more from the provider, and ends the reply with its own `upstream_unavailable` error frame and no `data: [DONE]`. The provider's message and code reach neither the app nor the request log, and the provider connection is closed at once. Text the app already received stays visible.

A reply that started (the app has `200`) and cannot finish — no usage data and no end marker yet when the provider closes, drops, stays silent past `STREAM_IDLE_TIMEOUT_SECONDS`, or fails — ends the same way: one `upstream_unavailable` error frame and no `[DONE]`, unless the app cancelled the request. A reply that sent its usage data before that ends with `data: [DONE]` and no error.

A reply in which the provider sent no data records no usage and frees the user's slot, so the same user can send again at once. A reply that sent text is counted as an estimate: the completion estimate is the UTF-8 bytes of the model's text and of the names and arguments of the actions it asked for, divided by 4 and rounded up, and the prompt estimate stays the request characters ÷ 4. A provider call ended by a time limit is cancelled.

A non-streamed answer that carries an error is `503 upstream_unavailable`, with none of the provider's text.

The provider may end the lines of its stream with LF or CRLF, also mixed; a lone CR is not supported.

## Models that think before they answer

Some models think before they answer. Thinking counts towards the reply limit set by `MAX_OUTPUT_TOKENS` and the user's `LIMIT_TOKENS`, so a high effort can cut a reply. Less thinking can lower quality, so try it with your own actions.

Two optional settings control this:

- `REASONING_EFFORT` sets how much the model thinks. The allowed values are `none`, `minimal`, `low`, `medium`, `high`, `xhigh` and `max`. The relay sends the value to the provider as `reasoning_effort` with every request. When it is not set, no effort is sent.
- `OUTPUT_LIMIT_FIELD` chooses the name under which the relay sends the clamped reply limit: `max_tokens` (the default) or `max_completion_tokens`. When it is not set, the limit is still sent as `max_tokens`.

With neither setting set, the provider's requests are unchanged.

OpenAI documents actions on `gpt-6-luna` in Chat Completions only with `none` (see https://developers.openai.com/api/docs/models/gpt-6-luna), and `max_completion_tokens` as the replacement for the deprecated `max_tokens`, which some reasoning models reject. For that model at OpenAI, set `REASONING_EFFORT=none` and `OUTPUT_LIMIT_FIELD=max_completion_tokens`. A gateway in front of the model can have other rules.

The relay chooses neither setting from the model's name and does not check that the model accepts the effort. A value the model does not accept makes every message fail: the app shows its general error and the relay's log has the reason `provider_rejected`.

## Choosing a verifier

- **`jwks`** — production callers with RS256 or ES256 tokens. Set `JWKS_URL`, `JWT_ISSUER`, and `JWT_AUDIENCE`. Set `JWT_SUBJECT_CLAIMS` to read the user id from a claim other than `sub`; it applies to this mode too. Keys are cached; an unknown `kid` causes one refetch. A key-set fetch is abandoned after 10 seconds (fixed): the caller gets `503 auth_unavailable`, the next request tries again, and keys fetched earlier are unaffected. A key the relay cannot use — an Ed25519 key, an entry without a usable `kty`, an entry that is not an object — is skipped when the set is read, so one such key never locks out the rest; a token naming a skipped key is `401 unauthenticated`.
- **`hs256`** — a shared secret, at least 32 bytes, in `JWT_HS256_SECRET`. `JWT_ISSUER` and `JWT_AUDIENCE` are checked when you set them. Set `JWT_SUBJECT_CLAIMS` to read the user id from a claim other than `sub`; it applies to this mode too. A token whose header names a `kid` is accepted when it is signed with the configured secret: the id is not matched against anything, and key material still comes only from `JWT_HS256_SECRET`.
- **`static`** — local development only. The process refuses to start when `ENVIRONMENT` is `production`. `bin/server.dart` builds `StaticTokenVerifier` with an empty token map, so this mode accepts no caller from the binary. Embed `startServer` and pass `StaticTokenVerifier(tokens: {'dev-token': 'user-1'}, environment: 'development')` when you need a fixed token.
- **`custom`** — your own `TokenVerifier`, passed to `startServer`. The binary does not load one; with `AUTH_MODE=custom` it fails closed (`auth_unavailable`) until you embed a verifier.

Both signed-token modes (`jwks` and `hs256`) read claims the same way. A token whose `nbf` is more than 60 seconds ahead of the relay's clock is refused `401 unauthenticated` — the tolerance covers clock skew, and `exp` gets none. A claim present with the wrong type — `nbf` or `iat` that is not a number, a wrongly typed `exp`, or a wrongly typed `iss` or `aud` where that check is configured — is the caller's `401`, never a relay error. A user-id claim that is not text is still skipped in favour of the next configured claim.

## Limit overshoot

A request is admitted while the user's recorded usage is below `LIMIT_TOKENS` and fewer than `MAX_CONCURRENT_PER_USER` requests are in flight. Tokens are counted when the call finishes, so calls already admitted can complete past the cap. The next admission is then refused.

A turn is not cut by that refusal. When a request whose last message has role `user` is admitted under the limit, the same user's next requests whose last message is a tool result (`role` `tool`) are admitted even once the user is over the limit: up to `TURN_GRACE_CALLS` of them within `TURN_GRACE_SECONDS` of that admission. A follow-up exactly at the end of that time is still accepted, and a follow-up never extends the time. Each new user message that is admitted — under the limit, or after the window has rolled over — starts a new allowance of `TURN_GRACE_CALLS` calls and `TURN_GRACE_SECONDS`; a user message that is refused changes nothing. A follow-up accepted this way still has to pass the kill switch, the token check, the allow-list, the size limits, the concurrency limit and the `max_tokens` check, and its usage is recorded as usual. With `TURN_GRACE_CALLS=0` every request is checked against the limit, as before.

Set `TURN_GRACE_CALLS` to at least the largest `AgentLimits.maxSteps` of your apps minus one: the first call of a turn carries the user's message and each later call follows an action result. The defaults (4 and 5) agree. With a lower value, a turn in which the user passes the limit can stop after its actions ran and before the reply. A higher value raises the maximum overshoot.

The documented maximum overshoot is `(MAX_CONCURRENT_PER_USER + TURN_GRACE_CALLS) × (MAX_INPUT_TOKENS + MAX_OUTPUT_TOKENS)`, so it grows with `MAX_OUTPUT_TOKENS`. With the defaults it is 120,576 tokens per user.

The allowance is kept in memory. It is lost when the process restarts, and with several instances it is not exact: each instance counts its own follow-ups, so a user can be admitted up to `TURN_GRACE_CALLS` times per instance.

## Kill switch

Either method refuses new chat requests. In-flight calls are not cut off. Activity reports on `/events` are still taken while it is active, and the health check `/healthz` is still answered.

- Set `KILL_SWITCH=on` and redeploy or restart the process. The flag is read at startup. Set it to `off` (or unset it) and redeploy to serve again.
- Set `KILL_SWITCH_FILE` to a path the process can see. Creating that file (for example `touch /var/run/assistant-off`) refuses requests on the next check. Deleting the file allows requests again, with no restart. In a container, mount the parent directory into the container and touch the file on that mount.

## Usage store

`USAGE_STORE=memory` (the default) keeps counts in the process. Those limits reset on restart, and each instance has its own counts. Two instances do not share a cap, and a host that scales to zero starts over at zero after it sleeps. After a restart each user starts at zero again, and the `usage` in `/allowances` reads 0% used.

Windows are fixed blocks of `LIMIT_WINDOW_HOURS` hours counted from the Unix epoch in UTC, and the count starts again at each boundary: 24 hours renews at 00:00 UTC, 168 hours renews on Thursday at 00:00 UTC, and 720 hours is 30 days, not a calendar month.

A single long-lived machine can use `USAGE_STORE=file` so one process keeps counts across restarts. That file is still one machine's view.

When the relay starts on an existing usage file, every user's in-flight count is cleared, because a count left by an earlier run belongs to a process that no longer exists. Token usage in the file is kept and still limits the user. A file the relay cannot trust still stops it at start.

When the usage file cannot be written (disk full, wrong permissions, a vanished directory), a request that was being admitted is answered `503 upstream_unavailable` and no concurrency slot stays reserved, so the user's next request is judged on its own once writing works again. A write failure while a request finishes — recording its usage or freeing its slot — does not change the answer the caller already received and does not stop the relay: the counts live in memory and are written by the next successful write.

Scale-to-zero or multi-instance hosts need a shared store: implement `UsageStore` and pass `usageStoreContractTests` (exported from `package:shikkit_reference_backend/testing.dart`) so admission, windows, and concurrency match this backend. Pass the store to `startServer`. The relay passes `limitTokens: 9007199254740991` for a follow-up on a turn-grace allowance: treat it as an ordinary limit (the user is then not refused for usage) and still enforce `maxConcurrent`.
