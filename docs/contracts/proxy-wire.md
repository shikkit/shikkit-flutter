<!-- contract: wire.relay@1.6.0 | canonical: agent-kit-workspace/contracts/wire/relay-wire.md -->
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
