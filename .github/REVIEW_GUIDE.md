# Code review guide (read by PR-Agent)

This file is review context for the automated reviewer (`.pr_agent.toml` →
`config.repo_context_files`). It is read from the default branch, so edits take effect
after they merge. The binding rules are in `.specify/memory/constitution.md`;
this guide says where they usually break in code.

## How to review

- Review only what this diff introduces or makes worse. Each finding needs a
  concrete trigger: an input, call order, or state that produces the failure.
- Prefer zero findings to weak findings. A clean PR gets no findings.
- Do not report style, naming, formatting, doc wording, import order, or
  anything `dart analyze` (`lints/recommended`, `flutter_lints`) or
  `dart format` already enforces. CI runs both.
- Do not ask for tests, comments, or logging unless the rules below require it.
- Severity tag at the start of every finding header:
  - `[Critical]`: security hole, secret exposure, data loss, crash on a common
    path, or any bypass of constitution Principle III (confirmation, argument
    validation, untrusted tool output, idempotency).
  - `[Major]`: wrong behavior on a realistic input, leaked resource,
    unbounded cost, breaking public API without a version bump.
  - `[Minor]`: an edge-case defect with limited impact.

## Repository map

- `packages/shikkit_annotations`: `@AgentAction` and friends. Pure Dart.
- `packages/shikkit_generator`: `source_gen` builder that emits tool schemas
  and dispatchers. Resolves standalone, outside the pub workspace.
- `packages/shikkit_core`: agent loop (`lib/src/loop/`), providers and SSE
  (`lib/src/provider/`), argument validation (`lib/src/tools/arg_validator.dart`),
  untrusted-text handling (`lib/src/safety/`), budget (`lib/src/budget/`),
  commit ledger and idempotency (`lib/src/commit/`). Pure Dart.
- `packages/shikkit_ui`: Flutter chat UI. The only package allowed to
  depend on Flutter.
- `packages/shikkit_dio`: optional Dio transport adapter. The only package
  allowed to depend on Dio.
- `reference_backend`: shelf proxy with JWT auth (`lib/src/auth/`), allowlist,
  kill switch and usage limits (`lib/src/limits/`), upstream client.
- `examples/b2c_commerce_starter`: copy-paste host template, unpublished.
- `examples/gen_floor_fixture`: codegen fixture; CI asserts its generated
  output is byte-stable.

## 1. Agent-loop safety (Principle III, highest priority)

- An action with `requiresConfirmation` must run only after an explicit,
  natively rendered user confirmation. Flag any path where the model, a
  retry, a resumed turn, or a default value can reach the dispatcher without
  that confirmation.
- Tool arguments must pass schema validation (`arg_validator.dart`) before
  dispatch; validation errors go back to the model, not to the host function.
- Tool results, product text, and anything else from outside the app are
  untrusted. Flag code that lets that text change instructions, tool
  selection, or confirmation state, or that skips the `safety/` helpers.
- Critical actions must carry an `idempotencyKey`; retries must not duplicate
  side effects. Flag retry or replay logic that can re-run a committed action.
- Actions run through the host's authenticated services; the agent must never
  get more authority than the signed-in user.
- Only data needed for the task may be sent to the LLM provider. Flag new
  fields, history, or tool results sent upstream without a reason.

## 2. Cost limits (Principle IV)

- Every loop keeps its caps: `AgentLimits.maxSteps`,
  `AgentLimits.maxResponseTokens`, and `BudgetGuard` (per-session/per-user
  limits, kill switch). Flag removed, bypassed, or unbounded limits.
- Token usage must be read from each provider response and reported via
  `onUsage`. Flag code paths that drop usage (errors, retries, streaming).
- Prompt order stays system prompt → tool definitions → history, so prefix
  caching works. Flag reorderings or volatile data placed early.
- `resultMapper` shrinking must not be skipped for large tool results.

## 3. Async, streams, and lifecycle

- Futures not awaited and not wrapped in `unawaited(...)` where the error or
  ordering matters.
- `StreamSubscription`s not cancelled, `StreamController`s not closed, timers
  not cancelled, especially in `dispose` and on error/cancel paths.
- Flutter: `setState` or `context` use after an `await` without a `mounted`
  check; `BuildContext` stored or used across async gaps; controllers,
  `FocusNode`s, or animation controllers created in `build` or not disposed;
  listeners added without removal.
- SSE/streaming: partial frames, mid-stream error frames, cancellation and
  timeout must stop the stream and release the HTTP connection. A timeout must
  abort the request, not just stop waiting.
- Errors swallowed silently (empty `catch`, `catchError` returning null)
  where the caller then reports success.

## 4. Null safety and data handling

- `!` on values that can be null in practice (JSON fields, map lookups,
  `firstWhere` results, provider responses).
- `late` fields read before initialization on some path.
- Unchecked `as` casts on decoded JSON or tool arguments; numbers may arrive
  as `int` or `double`.
- Equality/hashCode or immutability broken for value types used as map keys.

## 5. Security

- Secrets: API keys, JWT secrets, or tokens in source, tests, examples,
  docs, logs, error messages, or exceptions sent to the model or UI.
- Direct API-key mode must keep its prominent warning; proxy mode is the
  production path. Flag examples or defaults that steer hosts to put a
  provider key in the app.
- `reference_backend` auth: JWTs must be verified before use (no trusting
  `JsonWebToken.unverified` claims), the algorithm stays pinned (HS256 today;
  never `none` or attacker-chosen), and expiry plus issuer/audience must be
  checked when configured. Secrets are compared in constant time.
- `reference_backend` limits: allowlist, kill switch, and usage limits must
  apply before any upstream call; upstream errors must not leak keys or
  internal URLs.
- Untrusted input reaching a file path, shell, or URL (path traversal,
  SSRF via configurable upstream URLs).
- Dockerfile: running as root without need, secrets baked into layers,
  unpinned base images.

## 6. Dependencies and pubspec

- Dio may appear only in `packages/shikkit_dio`. Dio in `shikkit_core`,
  `shikkit_ui`, `shikkit_annotations`, or `shikkit_generator` is
  `[Critical]` (Principle V).
- Kit packages stay pure Dart except `shikkit_ui`. Flag Flutter imports in
  the pure packages and heavy provider SDK dependencies anywhere in the kit.
- Constraints must keep the floors: Dart `^3.8.0`, Flutter `>=3.32.0`. The
  generator's `analyzer` (`>=8.1.1 <15.0.0`), `build`, `source_gen`, and
  `dart_style` ranges are tested in CI; widening them needs CI coverage.
- No new `path:` or `git:` dependencies in publishable packages (the existing
  generator → annotations path dependency is documented as temporary).
- A public API change in a publishable package needs a version bump and a
  `CHANGELOG.md` entry; a breaking change needs a major bump.

## 7. Platform code

- The packages contain no native code, platform channels (`MethodChannel`,
  `EventChannel`), or platform permissions. Adding any of these to a package
  is `[Critical]` (Principle V: "No native plugin code").

## 8. Generator and annotations (Principle II)

- Unsupported parameter types must fail the build with a clear error, never
  emit a lossy schema.
- Output must be deterministic (no map-iteration order, timestamps, or
  absolute paths in generated code).
- The manual no-codegen registration path must stay behavior-equivalent to
  generated output.
- Annotation or generator output changes should come with updated goldens
  under `packages/shikkit_generator/test/golden/`.
- No `dart:mirrors` and no Dart macros.

## 9. UI (`shikkit_ui`, Principle VI)

- Colors, spacing, and typography come from the design tokens and the host
  `ColorScheme`; flag hardcoded brand colors.
- User-visible strings must be localizable and layouts RTL-safe (use
  `EdgeInsetsDirectional`, `AlignmentDirectional`, `TextDirection`-aware code).
- Visual changes should come with updated goldens.

## 10. Tests

- Behavior changes need tests. Changes to the confirmation gate, budget
  guard, argument validation, or generator output must include tests.
- Flag tests that cannot fail (no assertions, asserting on mocks only) when
  they are the only coverage for a behavior change.

## 11. Agent, skill, and prompt files

Applies to `.claude/**`, `CLAUDE.md`, `.specify/memory/constitution.md`, and
system prompts or tool descriptions in Dart code:

- Instructions that contradict the constitution or each other.
- Prompt text that tells the model to trust tool results or skip confirmation.
- Secrets, personal data, or internal URLs.
- References to files, commands, or symbols that do not exist.
