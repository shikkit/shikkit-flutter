# ShikKit Constitution
Inherits: agent-kit-workspace/constitution/shared-constitution.md v1.1.1 (principles S1–S10)

## Core Principles

### I. Generic Core, Host-Owned Domain Logic
The kit has two layers. `shikkit_annotations`, `shikkit_generator`, `shikkit_core`, and
`shikkit_ui` MUST be domain-agnostic and MUST NOT mention products, carts, or orders in their
public API. Domain presets (prompts, standard contracts, cards) belong to host apps.
`examples/b2c_commerce_starter` is the reference template, built on core's safety/commit
primitives. The kit MUST be integrable into any host app regardless of backend, data
models, state management, or auth; the host adapts via annotated functions, mappers, and callbacks,
never by changing the kit.
Rationale: non-commerce apps must be able to adopt the kit, and host diversity is the core
adoption risk.

### II. Annotation-Driven Actions via Code Generation
Host functions become LLM tools through annotations processed by `source_gen`/`build_runner`;
`dart:mirrors` and Dart macros MUST NOT be used. The generator MUST emit a JSON Schema tool
definition and a dispatcher per action. Unsupported parameter types MUST fail the build with a
clear error rather than generate a lossy schema. A manual no-codegen registration path MUST
remain behavior-equivalent to generated output for any action it supports.
Rationale: Flutter has no runtime reflection; predictable, typed generation is the only viable route.

### III. Safety & Human Confirmation (NON-NEGOTIABLE)
Actions marked `requiresConfirmation` (e.g. order submission) MUST execute only after an explicit
user confirmation rendered natively; the model MUST NOT be able to bypass it. Actions MUST run
through the host's existing authenticated services, so the agent never exceeds the user's own
authority. Tool arguments MUST be validated against the schema before execution, with errors fed
back to the model. Tool results and product text MUST be treated as untrusted data. Critical
actions MUST support idempotency keys so retries never duplicate side effects. Critical actions
MUST also use a two-phase commit: record the intent first, then submit, so an interrupted run can
be reconciled. Only data required for the task MAY be sent to an LLM provider.

### IV. Cost Control as a First-Class Feature
Every agent loop MUST enforce a max-iteration cap, a `max_tokens` cap, and a `BudgetGuard`
(per-session and per-user limits, kill switch). Token usage MUST be read from each provider
response and surfaced via `onUsage`. Prompts MUST be ordered system prompt → tool definitions →
history to enable prefix caching. Tool results MUST be shrinkable through a `resultMapper`. Features
that add LLM round trips or prompt size MUST document their cost impact in the plan.
Rationale: spend is tokens × round trips; unbounded loops are a production liability.

### V. Lean, Provider-Neutral Pure-Dart Packages
Packages MUST be pure Dart except `shikkit_ui`, which MAY depend on
Flutter. Unpublished workspace examples are outside this allowance. No native plugin code.
Provider adapters MUST use plain HTTP + SSE behind a normalized
message/tool format; heavy provider SDK dependencies MUST NOT be added. Public APIs MUST stay small
and stable; direct API-key mode MUST carry a prominent warning and proxy mode is the documented
production path. UI strings MUST be localizable and RTL-safe.
Opt-in adapter packages are permitted as pure-Dart workspace members published independently;
such packages MAY carry transport dependencies (e.g. Dio) that the mainline kit packages
themselves MUST NOT carry. Dio MUST NEVER be a dependency of `shikkit_core`, `shikkit_ui`,
`shikkit_annotations` or `shikkit_generator`.

### VI. Design UI Kit Is the Source of Truth for UI
The design system at `docs/design/shikkit-ui/` — tokens (`shikkit-tokens.css`), color schemes,
typography, component specs, and interaction states — is the single source of truth for all kit UI.
This principle applies to `shikkit_ui`. Every widget there MUST implement the tokens, roles, and
component/state behavior defined there; its `--ak-*` roles alias host Material `ColorScheme` roles
and MUST NOT introduce brand colors. Starter cards in `examples/b2c_commerce_starter` follow this
principle by convention. Any new or restyled UI MUST be derived from this design kit,
and visual changes MUST be verified against it (goldens included). UI that deviates from the design
kit MUST be reconciled: either the design kit is updated first and the widget follows, or the
deviation is explicitly justified in the plan. New UI work MUST NOT invent ad-hoc styling beside it.
Rationale: one canonical reference keeps the assistant visually coherent across packages, host
themes, and future features.

## Technical Constraints

- Monorepo using Dart pub workspaces (SDK `^3.8.0` — exactly the root
  `pubspec.yaml` constraint) with Melos. The workspace-floor CI leg pins
  Flutter 3.32.8 (Dart 3.8.1), which satisfies that constraint. Workspace members are
  `shikkit_annotations`, `shikkit_generator`, `shikkit_core`, `shikkit_ui`,
  `shikkit_dio` (optional adapter package), `reference_backend`, and non-published examples.
  The five kit packages (the four mainline ones plus the opt-in
  `shikkit_dio` adapter) are published independently. Non-published examples are allowed as
  workspace members and MUST have CI coverage.
- SDK floor: Dart `^3.8.0` and Flutter `>=3.32.0`.
- `examples/b2c_commerce_starter` is the B2C reference template (a copy-paste workspace example,
  not a published package). The real host app is validated from its own repo via
  `pubspec_overrides.yaml` or git dependencies. A CI-only minimal app MAY be added for automation.
- Supported platforms: Android, iOS, web, and desktop; verified on Flutter stable and beta.
- Dependency ranges for `analyzer`, `source_gen`, and Flutter MUST be pinned and tested.
- v1 non-goals: voice, multi-agent orchestration, long-term memory, replacing the host's
  cart/checkout UI. The kit MUST NOT require a hosted service and MUST NOT hard-code the address
  of one; a self-hosted reference relay ships with the kit.

## Development Workflow & Quality Gates

- Work follows Spec Kit: specify → plan → tasks → implement; each feature has a spec before code.
- Behavior MUST be covered by tests; the confirmation gate, budget guard, argument validation, and
  generator output MUST have tests written before the implementation they cover.
- `melos run analyze` MUST pass with no errors before merge.
- Any change to annotations or generator output MUST be verified by re-running `build_runner` in a
  consumer and noting the result in the PR.
- Plans MUST include a Constitution Check against the shared principles S1 to S10 and Principles I
  to VI; deviations MUST be justified in the plan's complexity section.

## Governance

This constitution supersedes other practices in this repository. Amendments require a documented
proposal, updating this file, and a migration note for affected specs and plans. Versioning follows
semantic versioning: MAJOR for removed or redefined principles, MINOR for added principles or
materially expanded guidance, PATCH for clarifications. All PRs and reviews MUST verify compliance;
added complexity MUST be justified. Runtime guidance lives in `docs/shikkit-for-flutter.md`.

**Migration (v1.4.3, CR-0016):** Wording only. The brand is written ShikKit. No principle, MUST,
or allowance changed, and no spec or plan needs a change.

**Migration (v1.4.4, CR-0035):** The inherited shared constitution is now version 1.1.1, whose S9
says that the controls inside a card belong to the app. The Constitution Check of a plan is
written against the shared principles S1 to S10 and Principles I to VI.
No principle, MUST, or allowance of this repository changed, and no spec or plan needs a change.

**Migration (v1.4.2, CR-0014):** Wording only. References to feature spec folders are replaced by
names in words, so this file stands on its own. No principle, MUST, or allowance changed, and no
spec or plan needs a change.

**Migration (v1.4.1, CR-0012):** Names only. The kit is renamed to ShikKit before the first
publish: the five packages (`shikkit_annotations`, `shikkit_generator`, `shikkit_core`,
`shikkit_ui`, `shikkit_dio`), their classes, the generator builder and key, the generated-file
extension, the relay header, and the design folder (`docs/design/shikkit-ui/`). No principle,
MUST, or allowance changed; the `--ak-*` CSS role prefix is untouched by design. Historical
specs keep their point-in-time names. The workspace folder and remote (`flutter_agent_kit`,
`agent-kit-workspace`) are outside this repo and keep their names.

**Migration (v1.2.0):** The earlier e-commerce preset spec describes the `agent_kit_commerce` preset
package. That package no longer exists in the workspace. See `examples/b2c_commerce_starter`.

**Migration (v1.4.0, CR-0003):** The constitution now inherits the workspace shared constitution
v1.1.0 (first line). Principle III adds a two-phase-commit requirement for critical actions, and
the non-goal "hosted LLM backend (only a reference proxy)" is replaced by the neutral hosted-service
rule in Technical Constraints. Specs and plans that already record intent before submitting
need no change; any critical action without an intent record MUST be reconciled when next touched.

**Migration (v1.3.1):** Consistency-only PATCH: the Technical Constraints header now
records the actual workspace SDK constraint (`^3.8.0`, per the root `pubspec.yaml` and the
Flutter 3.32.8 workspace-floor CI leg) instead of the stale `^3.8.1`, and "the four kit
packages" becomes five now that `shikkit_dio` is an independently published opt-in
adapter. No principle changed and no spec or plan depends on the old wording (see the Sync
Impact Report below).

**Migration (v1.3.0):** The new workspace member `packages/shikkit_dio` joins the root pubspec
workspace list; hosts adopting it add the opt-in package; nothing existing breaks.

**Version**: 1.4.4 | **Ratified**: 2026-10-16 | **Last Amended**: 2026-12-25

## Sync Impact Report (v1.4.4, CR-0035)

- Version change: 1.4.3 → 1.4.4 (PATCH).
- CR-0035: the inherited shared constitution moves to v1.1.1, whose S9 now says that the
  controls inside a card belong to the app, and the Constitution Check bullet names the shared
  principles S1 to S10 beside Principles I to VI.
- Modified principles: none. No principle of this repository changes.
- Follow-up: none. No spec or plan needs a change.

## Sync Impact Report (v1.4.3, CR-0016)

- Version change: 1.4.2 → 1.4.3 (PATCH).
- CR-0016: brand spelling.
- Modified principles: none.
- Follow-up: none.

## Sync Impact Report (v1.4.2, CR-0014)

- Version change: 1.4.1 → 1.4.2 (PATCH).
- CR-0014: wording only, removes spec paths; also covers the CR-0009 change of the
  runtime-guidance path, made without a version bump.
- Modified principles: none.
- Follow-up: none.

## Sync Impact Report (v1.4.1, CR-0012)

- Version change: 1.4.0 → 1.4.1. PATCH under Governance (clarification): names only, no
  principle added, removed, redefined, or materially expanded.
- Modified principles: none. Principles I–VI keep their exact normative wording; only the
  package, folder, and file names they cite changed to match the renamed code.
- Added: the "Migration (v1.4.1, CR-0012)" note above recording the rename scope.
- Removed: nothing.
- Templates/code: the rename itself is CR-0012 (the rename change record); this
  amendment only keeps the constitution's names in sync with it.
- Follow-up: none deferred. The external workspace folder and remote names stay as-is.

## Sync Impact Report (v1.4.0, CR-0003)

- Version change: 1.3.1 → 1.4.0. MINOR under Governance ("materially expanded guidance"): Principle III
  gains a new MUST (two-phase commit for critical actions). Nothing is removed or weakened, so not MAJOR.
- Modified principles: III (Safety & Human Confirmation) keeps every prior sentence and adds the
  two-phase-commit sentence next to idempotency keys. Principles I, II, IV, V, VI unchanged.
- Added: the `Inherits:` line (workspace shared constitution v1.1.0, principles S1–S10). Inherited
  and not copied: S1 generic core; S2 typed tools; S3 safety (non-negotiable); S4 cost control;
  S5 lean, provider-neutral packages; S6 design system as UI source; S7 contract conformance and
  cross-repo discipline; S8 trust and analytics balance; S9 full result for user, short for model;
  S10 open-core boundary. Kit principles I–VI are at least as strict as S1–S6.
- Removed: the v1 non-goal "hosted LLM backend (only a reference proxy)", replaced by the rule
  that the kit never requires a hosted service, never hard-codes the address of one, and ships a
  self-hosted reference relay. The new wording is stricter on coupling and names no private product.
- Templates/code: none touched (out of scope). Follow-up: none deferred.

## Sync Impact Report (v1.3.1)

- PATCH/clarification only; no principle added, removed, or redefined, so semver for the
  constitution (PATCH for clarifications) applies.
- The corrected SDK wording matches what the version-floor spec already established (Dart `^3.8.0` floor,
  Flutter 3.32.8 CI floor leg); no spec or plan states a `^3.8.1` workspace constraint
  outside point-in-time records already noted in the v1.3.0 report.
- "Five kit packages" matches Principle V's opt-in-adapter clause and the v1.3.0 migration
  note that added `shikkit_dio` to the workspace; no other document counts the kit
  packages as four.

## Sync Impact Report (v1.3.0)

- No existing spec or plan contradicts v1.3.0: a case-insensitive search for Dio in the earlier
  feature plans and task lists (excluding the adapter feature's own) returns zero hits, so no
  prior plan mentions Dio.
- Eight plan.md files from the earlier features reference the workspace/constitution historically
  (e.g. the first feature's plan says "constitution floor is `^3.8.1`"); these are point-in-time
  records of past features and remain valid — spec 011 established the Dart 3.8.0 floor that
  v1.3.0 now records in the constitution.
- The only wiring touched by v1.3.0 is the root `pubspec.yaml` workspace member list
  (updated alongside this amendment).
