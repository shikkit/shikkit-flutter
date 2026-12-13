# shikkit_dio

Opt-in Dio transport adapter for [shikkit_core](https://github.com/shikkit/shikkit-flutter/tree/main/packages/shikkit_core). Pure Dart
— no Flutter dependency.

`ShikKitDioClient` is an `http.BaseClient` that runs every request through a
Dio instance **you** supply, for apps whose networking stack is already Dio.
Pass it to `OpenAiCompatibleProvider` and keep your interceptors, base options
and certificate setup:

```dart
import 'package:dio/dio.dart';
import 'package:shikkit_core/shikkit_core.dart';
import 'package:shikkit_dio/shikkit_dio.dart';

final provider = OpenAiCompatibleProvider(
  config,
  client: ShikKitDioClient(myDio), // myDio keeps interceptors, certs, options
);
```

Anything that accepts an `http.Client` accepts this adapter with no other
change.

## What it guarantees

- **Transport only.** The adapter never classifies statuses, retries,
  refreshes auth, or parses bodies — `shikkit_core` keeps owning all of
  that. Requests go out exactly as the `BaseRequest` specifies (your Dio's
  `baseUrl` and base headers do not apply), and responses arrive with status,
  reason phrase, headers and body bytes untouched.
- **Streaming.** Body bytes are forwarded as they arrive — SSE deltas reach
  core incrementally, with no buffering.
- **Abort everywhere.** `http.AbortableRequest.abortTrigger` is honoured while
  connecting, before headers, and mid-body; an abort closes the server-side
  connection and surfaces as `http.RequestAbortedException`.
- **Typed failures.** Every other Dio/socket error — from the send or the body
  stream — becomes `ShikKitDioException` (an `http.ClientException`, so core
  classifies it as a transport failure with no core change) with an
  `ShikKitDioFailureKind`. No `DioException` ever escapes, and neither
  `message` nor `toString()` ever contains request headers or the body.
- **Parity.** A loopback parity suite runs every scenario twice — once with
  `IOClient`, once with `ShikKitDioClient` — asserting identical outcomes.

## The interceptor and 401 caveat

Every status passes `validateStatus`, so **your `onError` interceptors never
see 401/429/5xx through this client** — `onRequest` and `onResponse` run
normally, but error statuses arrive as ordinary responses and are classified
by core, not Dio. If you had auth-refresh logic in a Dio `onError`
interceptor, it will not fire for kit traffic; core's own 401 retry (proxy
mode, `refreshToken`/`tokenProvider`) owns that.

Per [ADR 0001](https://github.com/shikkit/shikkit-flutter/blob/main/docs/decisions/0001-connection-modes.md) (PM decision 3),
the Dio you hand the kit should be a **dedicated Dio**: no interceptors that
write `Authorization` or `Content-Type` or touch bodies. Core builds those
headers itself, and body-mutating interceptors break streamed responses.

## Timeouts: leave your Dio's unset

**Core owns every timeout.** The adapter adds no timeout of its own; a Dio
with default options behaves exactly like `package:http` under core's
request and idle timeouts. If you do set `connectTimeout`, `sendTimeout` or
`receiveTimeout` on your Dio, they are copied verbatim onto each request —
never nulled, never invented — and whichever fires first wins. A Dio timeout
surfaces as `ShikKitDioException(kind: timeout)`, i.e. a transport failure,
not core's request-timeout classification.

## The Dio is yours

`close()` releases only the adapter's own resources — it **never closes your
Dio**, and there is no `closeDio` flag. After `adapter.close()` the Dio stays
usable. Core never closes injected clients either, so in normal wiring nobody
calls `close()` at all.

## Requirements

- Dart `^3.8.0`, pure Dart (works wherever the caller's Dio runs).
- `dio ^5.5.0` (the abort contract cannot be implemented on ≤5.4.0),
  `shikkit_core ^1.4.0`, `http ^1.6.0`.

See [docs/networking-stacks.md](https://github.com/shikkit/shikkit-flutter/blob/main/docs/networking-stacks.md) for when to
use `package:http` vs this package, and the
[CHANGELOG](https://github.com/shikkit/shikkit-flutter/blob/main/packages/shikkit_dio/CHANGELOG.md) for release notes.

## License

Licensed under Apache-2.0. See [LICENSING.md](https://github.com/shikkit/shikkit-flutter/blob/main/LICENSING.md).
