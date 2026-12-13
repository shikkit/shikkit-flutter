# ADR 0001: Relay connection modes (hosted and self-hosted)

- **Status:** Accepted (2026-10-30, decided by Ahmed). Superseded in part: the sections named below were changed by later decisions. See the notes at those sections. Drafted 2026-10-30 and revised after the Spec Writer review.
- **Scope:** `shikkit_core`, `shikkit_ui`, `reference_backend`, core-fix milestone M1-7 (Spec 012), the planned `shikkit_dio` (M1-6, Spec 013), and the example host app (M2-1)
- **Sources read:**
  - Kit: `master` @ `f08418d`.
  - Example host app: read from a branch outside this repository, with `git show` (never checked out).
  - Paths are repo-relative. `K:` means the kit repo.

## Context

Chat traffic goes app → relay → LLM. Until now the relay was meant to run on the customer's backend; the example host app runs it on its own backend behind its own auth. The SaaS plan adds a **hosted** relay operated by Ahmed, with its own base URL, dashboard and quotas.

Ahmed requires both the kit and the example host app to switch between **hosted** and **self-hosted** relays. Self-hosted means the customer's backend or the open-source `reference_backend`.

The Dio adapter (M1-6, `shikkit_dio`, now Spec 013) was paused until this ADR was decided. Its slimmed scope is transport only: streaming, abort, error mapping, and never closing the caller's Dio. `raiseThroughInterceptors` is dropped.

## Facts from code (cited)

**Core client configuration**
- F1. `ProviderMode { direct, proxy }` is defined at `K:packages/shikkit_core/lib/src/provider/provider_config.dart:2-8`.
  - `ProviderConfig` has the fields `baseUrl`, `model`, `apiKey`, `tokenProvider`, `refreshToken`, `allowInsecureHttp` and `headers` (`:17-25`, fields `:87-109`).
  - The mode is derived: `apiKey != null` means direct (`:115-116`).
  - The plain constructor allows proxy mode with no token at all (`:14-16`).
- F2. `ProviderConfig.proxy` requires a `tokenProvider` (`:72-74`).
  - It also requires an HTTPS base URL, unless the host is local or `allowInsecureHttp` is set (`:119-137`).
- F3. Requests go to `{baseUrl}/chat/completions`, and the base URL may carry a path prefix (`openai_compatible_provider.dart:392-398`).
  - Headers are built in this order: `config.headers`, then `Content-Type`, then `Authorization: Bearer <token>` (`:297-307`).
- F4. **401 retry.** `_retryUnauthorized` returns true for a 401 in proxy mode only (`:238-240`).
  - The retry call sites are `:97-99` (non-stream) and `:125-128` (stream).
  - The retry token comes from `refreshToken`, or from `tokenProvider` if no refresh callback is set (`:316-318`). It retries once.
  - An empty token, or an exception from the token provider, becomes `unauthenticated` (`:330-345`).
- F5. **Abort and timeouts.**
  - `_openStream` builds an `http.AbortableRequest` with `abortTrigger: abort` (`:275-295`).
  - The request timeout is applied at `:289`; the default is 60 s (`:72`).
  - The idle timeout between chunks is applied at `:548`.
  - **Neither timeout fires the abort trigger.** A timeout only stops the wait; it does not cancel the transport request.
  - The provider has no `close()`, so it never closes an injected client (`:68-77`).
- F6. **HTTP error mapping.** `classifyHttpFailure` is at `provider_failure.dart:52-90`.
  - A direct-mode 401 or 403 maps to `unavailable`.
  - A 401 maps to `unauthenticated`.
  - A 429 whose `error.code == usage_limit_reached` maps to `limitReached`. The reset time comes from `error.reset_at`, or from `Retry-After` when that is absent (`:74-83`, `:126-139`).
  - Everything else maps to `unavailable`.
- F7. **Gap: error frames inside a stream are not classified.**
  - `classifyErrorFrame` (`provider_failure.dart:96-111`) is exported but only used in `test/proxy_failure_test.dart:171+`.
  - The stream loop reads only `choices` and `usage` (`openai_compatible_provider.dart:141-195`). An `{"error":…}` frame is ignored.
  - The stream then ends without `[DONE]` and maps to `unavailable` (`:209-213`).
  - This contradicts `K:docs/proxy-mode.md:263`. The rule was recorded by completed task T049 of the proxy-mode feature, and by the chat-widget feature's event notes, and the code does not follow it.
  - **Caveats:**
    - (a) `reference_backend` only ever sends `upstream_unavailable` mid-stream (`upstream_client.dart:248-256`, `:365-367`). It sends `usage_limit_reached` only before the stream starts (`wire/errors.dart:24-35`). So today the bug changes nothing for that backend; it matters for other contract-conformant relays and for a future hosted relay.
    - (b) If a chunk carrying `finish_reason` arrives before the error frame, the turn counts as a success, because `finishReason != null` passes the check at `:209`.
    - (c) Even with a correct classification, the UI treats `limitReached` the same as `providerError` (`K:packages/shikkit_ui/lib/src/controller/agent_chat_controller.dart:473-475`).

**Wire contract**
- F8. The contract is `K:docs/proxy-mode.md:197-283`.
  - Endpoint: `POST {base}/chat/completions`, with a path prefix allowed (`:203`).
  - Request: OpenAI chat-completions body, and `model` may be ignored (`:214`).
  - `Authorization` is marked **Required** (`:211`), although F1 allows no token.
  - Streaming: OpenAI-format SSE that ends with `[DONE]` and includes usage (`:222`).
  - Errors: the envelope is `{"error":{code,type,message,reset_at}}`, with a status table at `:228-245`. Mid-stream, an error frame is sent with no `[DONE]` (`:254-263`). A 401 must cost nothing (`:267`).
  - Headers: backends **must not *require*** headers beyond `Authorization` and `Content-Type`. App-supplied `ProviderConfig.headers` are explicitly extras (`:283`), so *optional* extra headers are allowed.
- F9. `reference_backend` implements the contract in `handler.dart`.
  - The pipeline runs size check, kill switch, auth, allowlist, admission, clamp, then upstream (`:17-18`, `:62-206`).
  - It requires the request path to be **exactly** `/chat/completions` (`:49`). A path-prefixed base URL therefore needs a rewrite or a router in front.
  - There is **no CORS handling**: `OPTIONS` returns 405 (`:55-59`). Flutter web cannot call it cross-origin.
  - Clamp forwards only these fields: the server's own `model`, `messages`, `max_tokens`, `tools`, `tool_choice`, `stream` and `temperature` (`wire/clamp.dart:86-101`).

**reference_backend: auth, tenancy, quotas, logging, storage**
- F10. **Auth.**
  - `TokenVerifier` maps a bearer token to `VerifiedUser(id)`, and "[id] is the only limit key" (`auth/token_verifier.dart:1-21`).
  - `AUTH_MODE` takes the values `jwks`, `hs256`, `custom` or `static`. `static` is refused in production (`config.dart:43-66`).
  - The `JwtVerifier.jwks` factory (`auth/jwt_verifier.dart:46-53`) takes no `subjectClaims`. It calls `_userFromClaims` without them (`:165`), so the default `['sub']` (`:99`) applies.
  - `JWT_SUBJECT_CLAIMS` is parsed (`config.dart:102`, `:153-155`) but **ignored for `jwks`** (`bin/server.dart:61-66`). The HS256 factory does accept custom claims (`jwt_verifier.dart:20-40`). *(Fixed by spec 015, change record CR-0001: `jwks` now honours the subject-claims list.)*
- F11. **Single tenant.** There is one `BackendConfig` per process, with one provider key, one model and one auth mode (`config.dart:2-27`).
- F12. **Quotas and storage.**
  - Limits are `LIMIT_TOKENS` per user per `LIMIT_WINDOW_HOURS` (UTC-aligned), plus per-user concurrency, output, input and body caps (`config.dart:104-114`, `:170-177`).
  - The usage store is `memory` or `file` (`config.dart:69-80`). It is selected in `bin/server.dart:20-22`.
  - `FileUsageStore` writes a JSON ledger (`limits/file_usage_store.dart:7-8`, `:108`). Running several instances needs a custom `UsageStore` (`README.md:97`).
  - The kill switch reads `KILL_SWITCH` and `KILL_SWITCH_FILE` (`limits/kill_switch.dart:13-19`). An `ALLOWLIST` setting exists as well (`config.dart:157-159`).
- F13. **Logging.** Each request produces one JSON line with id, `userId`, status, kind, token counts and latency, and **no bodies** (`handler.dart:297-316`).
  - `bin/server.dart:23-30` passes no `logger`.
  - Only usage counters are persisted.

**Example host app**
- F14. The app's provider factory builds `ProviderConfig.proxy(baseUrl: appConfig.relayBaseUrl, model: 'example-assistant', tokenProvider: _sessionToken)` with **no `refreshToken`**.
  - `_sessionToken` re-reads the same cached session key.
  - The kit's 401 retry therefore resends the same token, which makes it pointless here.
  - Meanwhile `AuthInterceptor` has already shown the session-expired sheet on the first 401 (F17).
  - **The example has no refresh source, so a 401 from a self-hosted relay is final.**
- F15. The relay base URL is set per environment, with placeholder hosts.
  - `--dart-define=AI_RELAY_BASE_URL` overrides it in **debug builds only**.
  - The value lands in the app's relay base URL setting.
  - There is no mode flag today.
- F16. **A hand-written Dio→`http` adapter in the example host app.**
  - **401 handling.** It lets a 401 raise so `AuthInterceptor.onError` runs, then rebuilds the response for the kit.
  - **Abort.** It aborts only when the consumer cancels its subscription. It **ignores `AbortableRequest.abortTrigger`**; the file never reads it.
  - **Instances.** Exactly one adapter is in use, at the app's provider factory. The DI singleton registered for it is never resolved.
  - **`close()`.** It closes the injected relay Dio. This bug is **latent**: nothing calls the adapter's `close()`. The session bloc's `close()` only disposes the controller, and core never closes clients (F5).
- F17. **`AuthInterceptor`** is attached to the relay Dio. In the app it does the following:
  - **Authorization.** It overwrites `Authorization` with the cached session token, but only when that token is non-empty. It also prints the token.
  - **Other headers.** It overwrites `Content-Type` and adds `Accept-Language` and a device `User-Agent`.
  - **401.** On a 401 it shows the session-expired sheet, which offers logout.
  - **Consequence.** In hosted mode, a relay-specific token is replaced by the app's session token whenever one is cached.
  - `ErrorInterceptor` was deliberately left off this Dio, because it breaks streamed bodies.
- F18. A local dev server in the example host app embeds `startServer` through a path dependency.
  - Its JWT verifier does **not** check signatures. It reads the `nameid` or `unique_name` claim and refuses expired tokens.
  - It runs only with `ENVIRONMENT=development` and on loopback.
  - It passes `logger: stdout.writeln`, so it **logs buyer ids** (as `userId`, F13) to the console.
- F19. **What reaches the relay and the LLM.**
  - The system prompt, the buyer's free-text messages, and tool results projected by whitelists.
  - Search item whitelist: `ref`, `name`, `refrigerated`.
  - Search result whitelist: `status`, `results`, `count`, `truncated`.
  - Base rule: a shared tool-result whitelist helper in the app.
  - The app's own spec keeps prices, discounts, bonus tiers and totals away from the model.
  - The relay sees a buyer id, not names or contacts.
  - Free text can still contain health or personal information.
- F20. **Drift between the example host app's relay contract and the kit.**
  - **413/400 codes.** The app's relay contract says `payload_too_large` and `bad_request`. The kit uses `request_too_large` (`K:reference_backend/lib/src/wire/errors.dart:73`) and `invalid_request` (`:83`), matching `K:docs/proxy-mode.md:243-244`.
  - **Limits.** The app's relay contract requires `LIMIT_MODE=messages|usd`, a Cairo-day window and hot reload. `reference_backend` has none of these.
  - **AuthInterceptor.** The app's relay contract requires `AuthInterceptor` on the relay Dio.
  - **Kit dependency.** The app depends on kit packages by absolute local path, so it builds against whatever is in the kit's working tree.

## Decision drivers
1. The kit stays mode-agnostic: switching mode is configuration, not a different code path.
2. No relay or provider secret ships in the app.
3. A relay 401 must never log a user out. Core's token provider owns refresh.
4. Health-adjacent data gets minimal exposure.
5. Few new public names; each one needs PM approval.
6. Hosted and self-hosted relays pass one conformance suite.

## Options and recommendation per question

### Q1. One wire contract for both modes?
- **Options:**
  - (a) One contract, where only the base URL and the bearer token differ.
  - (b) A hosted dialect that **requires** extra headers, such as an app key.
- **Recommend (a).** Option (b) would break `proxy-mode.md:283`.
  - The tenant must be resolvable from the token (Q2-A) and/or the URL path, for example `…/v1/apps/<appId>` (proposal). That needs no kit change.
  - *Optional* headers stay allowed, for example a client version for analytics, but the relay must not depend on them.
- **Gaps (proposals):**
  - Classify mid-stream error frames in core (F7; see PM decision 2).
  - Version the contract (`/v1`) and share one conformance suite.
  - Reconcile F20.
  - Path-prefix routing for `reference_backend` (F9).
  - CORS, if web is in scope (F9).
  - Clarify the "Authorization required" rule in `:211` against F1.

### Q2. Hosted auth (decided: Decision 1, both A and B at launch)
The tenant credential never ships in the app. The tenant is identified by a public app id in the path plus the verified token. Each tenant chooses A or B in its configuration.
- **A. The customer backend mints a short-lived relay token.** It is signed with a per-tenant key and carries `sub` (pseudonymous), `tid`, `aud` and an `exp` of 5-15 minutes.
  - *Pros:*
    - Works with opaque or non-standard tokens. The example host app's token format is still an open spike (S2) and appears to use `nameid` (F18).
    - The relay never holds the customer's IdP token.
    - User ids can be pseudonymous.
    - Expiry acts as revocation.
    - HS256 verification already exists (F10).
  - *Cons:*
    - The customer has to build a mint endpoint.
    - Each token lifetime costs one extra round trip.
- **B. The relay verifies the customer's IdP JWT through JWKS.** Issuer and audience are **mandatory per tenant**.
  - *Pros:*
    - No customer backend work for OIDC customers.
    - The JWKS verifier already exists.
  - *Cons:*
    - It reads `sub` only today (F10).
    - The relay holds full-power user tokens.
    - Per-tenant JWKS configuration is new.
    - It fails for opaque tokens.
- **C. Anonymous access plus a device key.** Rejected for production:
  - Quotas can be farmed.
  - It breaks "per user, not per device" (`proxy-mode.md:273`).
  - Abuse lands on Ahmed's bill.
  - C remains possible only as a future sandbox tier.
- **Decided:** A and B both ship at launch, as per-tenant configuration. The required work is listed under Decision 1.

### Q3. Self-hosted auth
- The customer's session token goes through `tokenProvider`, and `refreshToken` is used where the customer has one (F4).
- `reference_backend` ships `jwks` (`sub` only), `hs256` (configurable claims), `custom` (embed `startServer`) and `static` (dev only) (F10).
- **Recommend:** no change to the auth model.
- **Proposals:**
  - A documented "mint endpoint" recipe, so self-hosted and hosted A share one pattern.
  - Honour `JWT_SUBJECT_CLAIMS` for `jwks`. *(Fixed by spec 015, change record CR-0001: `jwks` now honours the subject-claims list.)*
- **Example host app note:** without a refresh source, a self-hosted 401 is final (F14).

### Q4. Mode-selection API
- **Kit:** **no new public API**. Both modes use `ProviderConfig.proxy(baseUrl:, tokenProvider:, refreshToken:)`. Ship docs and a sample.
  - Rejected sugar: `enum RelayMode`, `ProviderConfig.hosted({required String appId, …})`. Either would hard-code Ahmed's host in the open-source core. Adding either later needs PM approval.
- **Example host app (decided: Decision 3).** Mode and URL come from `--dart-define` in **all** builds, including release:
  - `AI_RELAY_MODE=hosted|self_hosted` and `AI_RELAY_BASE_URL=<url>`.
  - This replaces today's debug-only URL override and per-environment URL table (F15).
  - The app **fails closed at startup** if either value is missing or invalid. There is no silent default.
  - Release builds check `AI_RELAY_BASE_URL` against an allowlist of relay hosts.
  - The token source depends on the mode:
    - Hosted A: the app's mint endpoint.
    - Hosted B: an IdP token, if the app's IdP ever offers one.
    - Self-hosted: the session token.
  - `AssistantProviderFactory.create()` branches on the mode.
  - The relay Dio drops `AuthInterceptor` in **both** modes (F17). The session-expired flow is driven from the kit's failure surface instead (Spec 012).
  - App-side names such as `RelayTokenSource` are proposals for the M2-1 spec.

### Q5. Hosted ownership
Superseded in part by a private decision. What this section says about retention, privacy and ownership of the hosted service no longer applies. The hosted service is a separate product and is not specified in this public repository. The public rules the kit relies on are the wire contract and the token contract in `docs/proxy-mode.md`.

### Q6. `reference_backend` plus multi-tenancy, or a separate service? (decided: Decision 2)
Superseded in part by a private decision. `reference_backend` stays a single-tenant open-source relay (that part is unchanged). How any hosted service is built is not decided or described in this repository.

### Q7. Consequences for milestones
- **M1-7 = Spec 012 (core fix), approved, comes first:**
  - Timeouts fire the abort trigger.
  - Mid-stream error frames are classified.
  - The UI gets a typed failure surface (PM decisions 1-2).
  - It runs before M1-6 and M2-1.
- **M1-6 = Spec 013 (slim Dio adapter):** unpaused, and it follows Spec 012.
  - The scope is fixed in PM decisions 1 and 3.
  - It is mode-agnostic because auth lives in core (F4).
  - The example host app is its first consumer and replaces its hand-written Dio adapter.
- **M2-1 (switchable integration in the example host app):**
  - Build the Decision 3 switch: a release-capable dart-define, fail-closed startup and a host allowlist.
  - Drop `AuthInterceptor` from the relay Dio.
  - Dependencies:
    - Spec 012, and Spec 013 if it uses the Dio adapter.
    - A mint endpoint in the example host app for hosted A.
    - Edits to the example host app's relay contract.
    - A refresh source.
    - Pinned kit dependencies.
    - CI flavour configuration (PM decision 4).

## PM decisions (2026-10-30)
1. **Core owns timeouts.**
   - `shikkit_dio` sets no stream or receive timeouts.
   - Core gets an internal fix: the request timeout (`openai_compatible_provider.dart:289`, default 60 s at `:72`) and the idle timeout (`:548`) will **fire the abort trigger**, so the transport request is actually cancelled (F5).
   - No new public API.
2. **Failure surface.**
   - Fix core's classification of mid-stream error frames (F7, including caveat b).
   - Give the UI a typed failure surface: `AgentChatController` exposes the last turn's stop reason, including `unauthenticated` and `limitReached` with `resetAt`.
   - This lets apps tell a relay 401 from a signed-out user, and `limitReached` from `providerError` (F7 caveat c).
   - Exact public names will be decided in Spec 012, with PM approval.
   - Items 1 and 2 form the core-fix milestone **M1-7 = Spec 012**. Ahmed approved it on 2026-10-30, and it comes before M1-6 (Spec 013) and M2-1.
3. **The M1-6 spec (Spec 013) must cover:**
   - `abortTrigger` cancels the `CancelToken` in every phase, including before headers arrive.
   - Error mapping covers both `send()` failures and errors on the body stream.
   - `validateStatus: (_) => true`.
   - The docs define a **dedicated Dio**: no interceptors that write `Authorization` or `Content-Type` or touch bodies. `ErrorInterceptor` breaks streams.
4. **M2-1 dependencies also include:**
   - Edit the example host app's relay contract, which currently requires `AuthInterceptor`.
   - Add a refresh source, or accept that a self-hosted 401 is final (F14).
   - Replace the absolute-path kit dependencies, which follow the kit's working tree, with pinned refs.
   - CI sets `AI_RELAY_MODE` and `AI_RELAY_BASE_URL` explicitly per flavour and environment (Decision 3).


## Recommended decision (summary, as accepted)
1. One versioned wire contract. Modes differ only in `baseUrl` and the token source; optional headers stay optional.
2. Hosted auth ships A (customer-minted short-lived relay token) **and** B (customer IdP JWT via JWKS, with mandatory issuer and audience) at launch, as per-tenant configuration. C is not offered in production.
3. Self-hosted auth is unchanged: the session token goes through `tokenProvider` and `refreshToken`.
4. No new kit public API for modes. The example host app takes `AI_RELAY_MODE` and `AI_RELAY_BASE_URL` from `--dart-define` in all builds and fails closed. Its relay Dio has no `AuthInterceptor`.
5. `reference_backend` stays a single-tenant open-source relay. Any hosted service is a separate product and is not described here.
6. M1-7 = Spec 012 (core fix: timeouts fire abort, error frames, typed failure surface) comes first, then M1-6 = Spec 013 (slim Dio adapter, PM decision 3), then M2-1.

## Consequences
- **Positive:**
  - The kit stays mode-agnostic.
  - A relay can never trigger app logout.
  - Tenants without a mint endpoint can onboard with B.
  - Under A, the hosted relay never sees customer IdP tokens.
  - One conformance suite covers both relays.
  - Timed-out requests are actually cancelled.
- **Negative (from Decision 1, auth A and B):**
  - Claim mapping is required: `jwks` must honour the subject-claims list. It ignores `JWT_SUBJECT_CLAIMS` today (F10). *(Fixed by spec 015, change record CR-0001: `jwks` now honours the subject-claims list.)*
  - In mode B the relay receives customer IdP tokens. So `Authorization` must never be logged, and audience binding is required.
  - The conformance and test matrix doubles.
  - The dashboard must configure both modes.
  - The MVP takes more effort than A alone.
- **Negative (from Decision 3, release dart-define):**
  - The mode is fixed per build. Switching needs a new release, not a runtime switch.
  - Dart-define values can be read from the binary. They carry URLs and the mode only, never secrets; tokens come from the mint endpoint or the IdP.
  - CI must set both values explicitly per flavour and environment.
  - The app fails closed at startup on a missing or invalid value.
  - Release builds allowlist the relay hosts.
- **Negative (other):**
  - Hosted A customers must build a mint endpoint.
  - Ahmed takes on processor duties for health-adjacent text.
  - Spec 012 delays M1-6 and M2-1.
  - The example host app must rebuild its session-expired flow on top of the kit's failure surface.
- **Follow-ups:**
  - Reconcile F20.
  - Add `subjectClaims` to `jwks`, now required for B. *(Fixed by spec 015, change record CR-0001: `jwks` now honours the subject-claims list.)*
  - Add CORS and path-prefix routing (F9) if needed.
  - Stop `AuthInterceptor` printing tokens and `dev_server` logging ids (F17, F18).

## Decisions (Ahmed, 2026-10-30)
1. **Hosted end-user auth:** both A (customer-backend-minted short-lived relay token) and B (relay verifies the customer's IdP JWT via JWKS, with mandatory issuer and audience per tenant) at launch, as per-tenant configuration.
2. **Hosted relay codebase:** `reference_backend` stays a single-tenant open-source relay. Any hosted service is a separate product and is not described here.
3. **Example host app mode switch:** `AI_RELAY_MODE` and `AI_RELAY_BASE_URL` come from `--dart-define` in release builds too. The app fails closed on a missing or invalid value, release builds allowlist relay hosts, and dart-defines never carry secrets.
4. **Milestones:** the core fix is approved as M1-7 = Spec 012, before M1-6. The slim Dio adapter (M1-6) becomes Spec 013.

Still open, outside this ADR's decisions:
- Where the message/USD limits live (`reference_backend`, the hosted service, or nowhere).
