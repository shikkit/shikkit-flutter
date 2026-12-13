# Networking stacks: package:http vs shikkit_dio

How agent traffic reaches the provider, and when to plug the kit into Dio
instead of the default `package:http` transport.

## 1. When to use package:http vs shikkit_dio

**Default: do nothing.** `shikkit_core` sends through `package:http`
(`IOClient` when no client is injected). That path is pure Dart, has no
third-party transport dependency, and is what every CI leg and the parity
suite treat as the reference behaviour. If your app has no opinion about the
HTTP stack, stay here.

**Use `shikkit_dio` when your app's networking stack is Dio.** If you
already run a Dio with certificate pinning, a custom `HttpClientAdapter`,
proxy configuration, or observability you want the kit's traffic to share,
the adapter lets the kit ride that Dio instead of opening a parallel
`package:http` stack. It is opt-in: `shikkit_dio` is a separate package,
core never depends on Dio, and an app that doesn't import it is unaffected.

Either way the kit's behaviour is identical: a loopback parity suite
(`packages/shikkit_dio/test/parity/`) runs every scenario — streams, error
frames, 401 retry, 429 limits, 5xx, timeouts, cancels, connection drops,
request fidelity — through both `IOClient` and `ShikKitDioClient` and
asserts identical core-level outcomes.

## 2. Wiring example

```dart
import 'package:dio/dio.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_dio/shikkit_dio.dart';

final myDio = Dio(BaseOptions(/* your base options */))
  ..interceptors.add(/* your interceptors */);

final provider = OpenAiCompatibleProvider(
  config,
  client: ShikKitDioClient(myDio),
);
```

Anything already accepting an `http.Client` (today:
`OpenAiCompatibleProvider`'s `client` parameter) accepts the adapter with no
other change. Requests go out exactly as the kit's `BaseRequest` specifies —
the Dio's `baseUrl` and base headers do **not** apply to kit traffic — and
responses arrive untouched (status, reason phrase, headers, body bytes).

## 3. The interceptor and 401 caveat

The adapter sends with `validateStatus: (_) => true`, so **`onError`
interceptors never see 401/429/5xx through this client**: error statuses are
ordinary responses, classified by core, not Dio. `onRequest` and `onResponse`
interceptors run normally.

Consequences:

- **Auth refresh does not belong in a Dio `onError` interceptor.** A 401 on
  kit traffic won't reach it. Core owns the 401 retry (proxy mode: one retry
  via `refreshToken`, or `tokenProvider` when no refresh callback is set).
- **Keep the Dio dedicated** (see ADR 0001, PM decision 3): no interceptors
  that write `Authorization` or `Content-Type` — core builds those headers
  itself, and a base-header `Authorization` that wins would break core's
  token handling. No interceptors that touch bodies: body mutation breaks
  streamed responses (`ResponseType.stream`), the same failure mode that
  kept `ErrorInterceptor` off the relay Dio in the example host app.

## 4. Timeout guidance for the caller's Dio

**Leave your Dio's `connectTimeout`, `sendTimeout` and `receiveTimeout`
unset.** Core owns every timeout: the request timeout (default 60 s) and the
idle timeout between chunks, both of which also cancel the underlying
transport request. A Dio with default options behaves exactly like
`package:http` under those timeouts.

If you do set Dio timeouts, know the rules: they are copied **verbatim** onto
each request — never nulled, never invented — and whichever fires first wins
(the adapter adds no timeout of its own). A Dio timeout surfaces as
`ShikKitDioException(kind: timeout)`, which core classifies as a transport
failure — *not* as core's own request-timeout classification. The adapter
never mutates your Dio's `BaseOptions`.

## 5. Who owns and closes the Dio

**You do.** The adapter takes the Dio as-is, never mutates it, and
`close()` releases only the adapter's own resources — it never closes your
Dio, and there is no `closeDio` flag. After `adapter.close()` the Dio stays
usable for your own traffic. Core never closes injected clients either (the
provider has no `close()`), so in normal wiring nobody calls `close()` at
all; the Dio dies with your app's own lifecycle.

## 6. Relation to ADR 0001

[ADR 0001](decisions/0001-connection-modes.md) fixed the relay's connection
modes and, in its PM decisions 1 and 3, the shape this adapter landed in:

- **PM decision 1 — core owns timeouts.** The adapter sets no stream or
  receive timeouts (section 4 above is its consequence). Core's request and
  idle timeouts fire the abort trigger so the transport request is really
  cancelled; the adapter's abort plumbing (internal per-request
  `CancelToken`, honouring `AbortableRequest.abortTrigger` in every phase)
  is what receives that cancel.
- **PM decision 3 — transport-only scope, dedicated Dio.** The adapter is
  streaming, abort, and error mapping, nothing else: no
  `raiseThroughInterceptors`, no auth, no retries, no body parsing. The
  dedicated-Dio rule (no `Authorization`/`Content-Type`-writing or
  body-touching interceptors) is section 3's caveat and drops the
  `AuthInterceptor` pattern the example host app used on its relay Dio —
  core's failure surface and token provider own session-expiry handling.
- **Mode-agnostic.** ADR 0001 keeps auth in core (`ProviderConfig.proxy` /
  `tokenProvider` / `refreshToken`), so the adapter works unchanged against
  hosted and self-hosted relays and in direct mode: only the base URL and
  token source differ, never the transport.

The adapter is the M1-6 milestone the ADR unpaused after the core fixes
(M1-7 = Spec 012); the hand-written adapter in the example host app — which
ignored `abortTrigger` and closed the injected Dio — is its intended
replacement (M2-1).
