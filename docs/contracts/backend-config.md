<!-- contract: config@1.12.0 | canonical: agent-kit-workspace/contracts/config/configuration.md -->
# Contract: Reference backend configuration and extension points

Defines what an operator configures and what a developer can replace. Names are the public surface of `reference_backend`.

## Configuration (environment)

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
| `MAX_OUTPUT_TOKENS` | no | `4096` | Server-side ceiling on `max_tokens`, and the limit used when a request sends none. |
| `REASONING_EFFORT` | no | not sent | How much the model thinks, sent to the provider as `reasoning_effort` with every request. One of `none`, `minimal`, `low`, `medium`, `high`, `xhigh`, `max`; any other value stops the start-up. A client's own value is ignored. |
| `OUTPUT_LIMIT_FIELD` | no | `max_tokens` | The name under which the clamped reply limit is sent to the provider: `max_tokens` or `max_completion_tokens`; any other value stops the start-up. |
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
| `ACTIONS_OFF` | no | empty | Comma-separated action names switched off for every user. Trimmed, empty entries skipped, each 1 to 64 letters, digits or `_`. Read at start-up; change it by restarting. |
| `LOG_MESSAGES` | no | `off` | `on` or `off`. `on` writes what the user wrote and the reply to the log, only for apps that allowed it. |
| `LOG_ACTION_CONTENT` | no | `off` | `on` or `off`. `on` writes the arguments and results of actions, only when the app put them in its reports. |
| `ENVIRONMENT` | no | `production` | `development` enables `static` auth and verbose startup notes. |
| `BASE_PATH` | no | empty | Path prefix a gateway or reverse proxy keeps, for example `/prefix/v1`. Chat is served at `{BASE_PATH}/chat/completions`. `/healthz` is served at the root and under the prefix. |
| `CORS_ALLOWED_ORIGINS` | no | empty | Comma-separated browser origins allowed to call the relay, for example `https://app.example`. Empty means no browser origin is allowed. There is no wildcard. |
| `PORT` | no | `8080` | Listen port. |
| `ALLOWLIST` | no | empty | Comma-separated verified user ids allowed to use the assistant (pilot gating). Empty or unset admits every verified user. A user who is not on the list is refused with `503 assistant_disabled`. Read at start-up; change it by restarting. |

`ACTIONS_OFF` is served at `GET {BASE_PATH}/allowances` as `{"actions_off": [...]}` with `Cache-Control: no-store` (`wire.relay` §13). A change needs a restart. It is a soft control: the app's own server stays the boundary for an action that must not run. A kit reads the list when it needs it and keeps it for 5 minutes, so a switch takes effect at the first action needed after the list is 5 minutes old, or at the next action for a chat that has no list yet.

### Startup validation

The process exits non-zero with a message naming the missing or invalid setting when: `PROVIDER_API_KEY`, `MODEL`, `AUTH_MODE`, or its inputs are missing; any limit is not a positive integer, except `TURN_GRACE_CALLS`, which must be a non-negative integer (`TURN_GRACE_SECONDS` is a positive integer); `AUTH_MODE=static` with `ENVIRONMENT=production`; `USAGE_STORE=file` without a path; `BASE_PATH` or `CORS_ALLOWED_ORIGINS` is invalid (including `*`); an entry of `ACTIONS_OFF` is not 1 to 64 letters, digits or `_` (the message echoes at most 100 characters of the entry); `LOG_MESSAGES` or `LOG_ACTION_CONTENT` has a value other than `on` or `off`; `REASONING_EFFORT` or `OUTPUT_LIMIT_FIELD` has a value outside its list, an empty one included. The message never prints a secret value. It prints a clear notice when `USAGE_STORE=memory` that limits reset on restart and are per instance.

## Extension interfaces (Dart)

```dart
final class VerifiedUser { const VerifiedUser(this.id, {this.claims = const {}}); final String id; final Map<String, Object?> claims; }

abstract interface class TokenVerifier {
  /// Null: not authenticated. Throw: the verifier itself failed.
  Future<VerifiedUser?> verify(String bearerToken);
}

sealed class Admission {}
final class Admitted extends Admission {}
final class RefusedLimit extends Admission { RefusedLimit(this.resetAt); final DateTime resetAt; }
final class RefusedConcurrent extends Admission {}

abstract interface class UsageStore {
  Future<Admission> admit(String userId, DateTime now, {required int limitTokens, required Duration window, required int maxConcurrent});
  Future<void> record(String userId, int tokens, DateTime now, {required Duration window});
  Future<void> release(String userId);
}

abstract interface class KillSwitch { bool isActive(); }
```

`startServer(BackendConfig config, {TokenVerifier? verifier, UsageStore? store, KillSwitch? killSwitch, Allowlist? allowlist, void Function(String line)? logger, UpstreamClient? upstream, InternetAddress? address})` is the embedding and test entry point; `bin/server.dart` builds the defaults from the environment.

## Behavior rules

1. **Pipeline order**: size check, kill switch, authenticate, allow-list, read and parse the body (`400` before any slot is taken), admit, clamp/validate, forward, relay, record. A follow-up (last message role `tool`) within the turn grace of an admitted user message skips only the limit check. Each step may end the request with the error in `proxy-wire.md`; nothing after `admit` runs without a matching `record` or `release`.
2. **Key secrecy**: the key lives only in the upstream client. It is never in a response, a log line, an error, or the startup banner. The user's `Authorization` is never forwarded.
3. **Clamping**: `model` is replaced; the reply limit is `min(client max_tokens ?? MAX_OUTPUT_TOKENS, MAX_OUTPUT_TOKENS)` and goes under the name in `OUTPUT_LIMIT_FIELD` only (`max_tokens` by default); `reasoning_effort` is added only when `REASONING_EFFORT` is set; only allow-listed chat-completion fields are forwarded; streaming requests get `stream_options.include_usage = true`.
4. **Usage**: tokens recorded are `prompt_tokens + completion_tokens` from the upstream response. If an abort or upstream failure leaves no usage, record the estimate when any output was relayed: the prompt estimate is the request characters ÷ 4, and the completion estimate is the UTF-8 bytes of the model's text and of the names and arguments of the actions it asked for, divided by 4 and rounded up; record zero and `release` when the provider was never reached. "Relayed output" means the provider's data; a stream that carried only comments or keep-alive lines has none, and a failure before any of it records nothing and releases. A provider call ended by a time limit is cancelled.
5. **Limits**: `admit` allows when `used < limit` and `inFlight < maxConcurrent`. Turn grace: after a request whose last message has role `user` is admitted under the limit, up to `TURN_GRACE_CALLS` follow-up requests (last message role `tool`) of the same user within `TURN_GRACE_SECONDS` are admitted with the limit check skipped; a new admitted user message starts a new allowance; `TURN_GRACE_CALLS=0` turns it off. For a turn-grace request the relay asks the usage store to admit with a token limit of 2^53 - 1, which a custom store treats as an ordinary limit while it still enforces concurrency. Documented maximum overshoot: `(MAX_CONCURRENT_PER_USER + TURN_GRACE_CALLS) × (MAX_INPUT_TOKENS + MAX_OUTPUT_TOKENS)`.
6. **Streaming**: relayed frame by frame without buffering the whole reply; client disconnect aborts the upstream request and records usage per rule 4; a stream that ends after `200` without `[DONE]` and without usage, not cancelled by the caller, ends with one `upstream_unavailable` frame and no `[DONE]`; so does a provider error, which is not forwarded. A stream closed, dropped or silent after its usage chunk ends with `[DONE]`.
7. **Logging**: one line per request (the request record) written to stdout by the executable, with the same request id as the `X-ShikKit-Request-Id` response header. It carries `requestId`, `time` (arrival, UTC), `userId`, `request` (`message`, `continuation`, `summary`, or `other` off the chat path), `model` (only when the provider is called), `status`, `outcome` (`completed`, `stopped`, `refused` or `failed`), `reason` (the answer's error code for `refused`; one of the nine failure reasons for `failed`), `promptTokens`, `cachedTokens` (only beside reported counts), `completionTokens`, `estimated`, `ending`, `actions` (`id`, with `name` only when the request offered that action), `firstMs`, `latencyMs`, `grace: true` only on a request accepted on a turn-grace allowance, and `conversationId` only on a chat request whose `X-ShikKit-Conversation-Id` header is well formed. A field that does not apply or is not known is left out or null. The request record holds no message, reply, argument, result or provider error text, no token, no provider key and no excluded headers; its fields and values follow `wire.relay@1.11.0` (public copy: `docs/contracts/proxy-wire.md`, The record of a request). With `LOG_MESSAGES=on` and the app's permission (`X-ShikKit-Record-Messages: true`), a separate `record: "messages"` line is written after the request line with the last user message text and the reply text (see `proxy-wire.md`, Recorded content). A report on `POST {BASE_PATH}/events` that was taken (`202`) adds one line per event taken, with `record: "activity"`, the `userId` of the token, and only the event's fields that passed the checks of `proxy-wire.md` (Activity reports); with `LOG_ACTION_CONTENT=on`, an `action` event also keeps `arguments`, `result` and `content_cut` when they passed those checks. A report is never admitted, never counted and never forwarded; the kill switch, the usage limit and the concurrency cap do not refuse it.
8. **Health**: `GET /healthz` is served at the root and under `BASE_PATH`. It returns `200` with no body details and no authentication, and never reveals configuration.
9. **Non-goals**: user management, billing, dashboards, per-organization limits, multiple providers, content moderation.

## Store contract tests

`reference_backend` exports a reusable test suite (`usageStoreContractTests(factory)`) that any custom `UsageStore` can run: per-user isolation, window rollover, atomic `admit` under concurrent calls, `record`/`release` pairing, `resetAt` equals window end, and that `admit` with `limitTokens: 9007199254740991` (the value the relay passes for a follow-up on a turn-grace allowance) admits a user past their usage and still enforces `maxConcurrent`.
