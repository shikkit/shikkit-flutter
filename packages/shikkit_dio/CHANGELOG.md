## 0.1.0

- Renamed from agent_kit_dio before the first publish (CR-0012).
- Adds the Apache-2.0 licence file and the pubspec metadata (repository, homepage, issue tracker) ahead of the first publish (CR-0009).
- Initial version. Opt-in Dio transport adapter for `shikkit_core`
  (`dio ^5.5.0`, `shikkit_core ^1.4.0`, `http ^1.6.0`; pure Dart).
- `ShikKitDioClient`: an `http.BaseClient` that runs every request through a
  caller-supplied Dio via `dio.fetch` with `ResponseType.stream` and
  `validateStatus: (_) => true`. Requests go out exactly as the `BaseRequest`
  specifies (the Dio's `baseUrl` and base headers do not apply); status,
  reason phrase, headers and body bytes pass through untouched; SSE deltas
  are forwarded as they arrive with no buffering. `close()` never closes the
  caller's Dio and there is no `closeDio` flag.
- Abort support: `http.AbortableRequest.abortTrigger` is honoured while
  connecting, before headers, and mid-body through an internal per-request
  `CancelToken`; an abort surfaces as `http.RequestAbortedException` and
  closes the server-side connection. A cancelled body subscription cancels
  the underlying request. Non-abortable `BaseRequest`s work unchanged.
- `ShikKitDioException` (extends `http.ClientException`, so core classifies
  it as a transport failure with no core change) with an
  `ShikKitDioFailureKind` (`connection`, `badCertificate`, `timeout`,
  `cancelledByDio`, `unknown`; no `badResponse` — every HTTP status passes
  through as a response). Every non-abort Dio/socket error from the send or
  the body stream is mapped to it; no `DioException` escapes, and neither
  `message` nor `toString()` contains request headers or the body. The
  original stack trace is preserved on rethrow.
- Platform-resolved error classification: the classifier is selected via
  `if (dart.library.io)`, so the package compiles on web (dart2js) as well as
  VM/desktop/mobile. On IO platforms raw `dart:io` errors (`SocketException`,
  `TlsException`, `HandshakeException`, `HttpException`) are classified by
  type; on web — where those types never occur — classification relies on
  `DioException.type` alone. The package runs wherever the caller's Dio runs.
- Sanitized `cause` and redacted URI (follow-up PM decisions, 2026-11-01):
  `ShikKitDioException.cause` is never the raw `DioException`, its
  `RequestOptions`, or a `Response` — it is an exported, immutable
  `ShikKitDioCause` holding only the `DioExceptionType`, the HTTP status
  code if any, and the underlying non-Dio error's runtimeType and message
  (with the raw request URI scrubbed out of that message). The exception's
  `uri` and message are redacted: no userinfo, and secret query parameters
  (`api_key`, `key`, `token`, `access_token`, `secret`, `password`, `sig`,
  `signature`, case-insensitive) are replaced with `<redacted>`.
- Parity guarantees: a loopback suite runs the scenario list through both
  `IOClient` and `ShikKitDioClient` against one server, asserting identical
  core-level outcomes (streams, error frames, 401 retry, 429 limits, 5xx,
  timeouts, cancels, connection drops, request fidelity).
- New `ShikKitDioFailureKind` values may be added in 0.x minor versions.

### Release checklist walkthrough (2026-10-31, pre-merge — no publish)

`docs/RELEASE_CHECKLIST.md` walked for 0.1.0; all publish-time items deferred
by design to the release task. `pub publish` was NOT run.

- Publish order: `shikkit_dio` depends on hosted `shikkit_core ^1.4.0`,
  so it publishes after `shikkit_core` in the checklist's order.
- Generator path-dep replacement: N/A — the package declares no path
  dependencies.
- Release gates (spec 013 T064-T066, vs `48fc6e6`): core/ui `lib/` diff
  empty; Dio confined to `packages/shikkit_dio` (only pubspec hit is its
  own, root workspace member aside; zero `package:dio` imports elsewhere);
  `examples/`, `reference_backend/`, `.idea/` untouched; FR-018 purity holds.
- Post-publish items (zero-override consumer re-run incl. `shikkit_dio`;
  pana re-check with a real `--exit-code-threshold` — the CI pana step is
  informational pre-publish): deferred to the release task.
- **`pub publish`: deferred** — not run in this feature.
