# UI Redesign — Developer Handoff (design → code)

**Date:** 2026-10-24
**Audience:** engineer implementing the redesign in `packages/shikkit_ui`
**Design source of truth:** [`docs/design/shikkit-ui/shikkit-design-system.html`](shikkit-ui/shikkit-design-system.html) — open it in a browser; every section is interactive (scheme / light-dark / RTL / DE-length / reduced-motion controls in the top bar). The folder is registered with OpenDesign (project "ShikKit UI — Flutter Assistant Redesign"), so designers may keep editing it there.
**Companion doc:** [`ui-redesign-handoff.md`](ui-redesign-handoff.md) (the original design brief — the critique, constraints, and state matrix referenced below)

---

## 1. The scope rule (read this first)

**Our scope: restyle the surfaces the kit owns today, exactly as they behave today.** The design is the visual target; the kit's current widget tree, controller contract, and data model are the boundary.

The design artifact was written against a slightly richer product than the kit. Wherever it shows something that depends on **data, metadata, callbacks, or behavior the kit does not have**, that feature is **out of scope for this pass** — implement the surface with the closest supported fallback and move on. The exclusions are enumerated in §4; when in doubt, check §4 before building anything new.

Behavior is frozen: Send/Stop/Retry semantics, confirmation gating, auto-follow vs manual scroll, streaming granularity, and phase transitions are all covered by existing tests and MUST NOT change. Accessibility contracts (banner live region, `SemanticsService` completion announcement, ≥48 dp targets, per-message BiDi detection) must survive the restyle — see §7.

---

## 2. What changes, per surface

Design section → current file (under `packages/shikkit_ui/lib/src/`).

| # | Surface | File(s) | What the design asks |
|---|---|---|---|
| 1 | Theme defaults | `theme/agent_chat_theme.dart` | Re-point every existing field's derived default; add the v1 token additions (§3). Theme file only. |
| 2 | Bubbles | `view/message_bubble.dart` | Role-differentiated geometry via the **tail rule** (below), `createdAt`-based time-grouping with tight gap inside a group, bubble max width 560, timestamps as caption row. Text stays `SelectableText` with per-message BiDi detection. |
| 3 | Streaming affordances | `view/message_bubble.dart` | Typing dots while `thinking` (before first delta), blended caret while streaming, token-chunk fade-in. Terminal markers ("Stopped"/"Incomplete"/"Truncated") become a distinct caption+icon meta row inside the bubble, not appended body text. |
| 4 | Action cards | `view/action_card.dart` | Status icon + tone from an icon-derived container pair (3 pairs rotating by action — breaks the "identical gray rows" problem), running state = spinner/shimmer, succeeded/failed/declined glyph+color, radius 10 tiles. Adjacent action entries may render as one visually grouped "chain" container (grouping of consecutive `ActionEntry` rows is presentation only — entry order untouched). |
| 5 | Confirmation card | `view/confirmation_card.dart` | One radius notch above `cardShape` (radius 20), header/body/actions rhythm per the design's padding table, **filled primary Approve** (48 dp) + tonal secondary Reject, status chip as a live region after resolution, disabled controls dim (not hidden), argument values bidi-isolated (wrap in U+2068…U+2069). All current copy sources and gating rules unchanged (§8). |
| 6 | Status banner → status strip | `view/status_banner.dart`, `view/agent_chat_view.dart` | Remove the full-width solid slab. Replace with a slim elevated strip using container pairs (`errorContainer`, `tertiaryContainer`, `secondaryContainer`) that appears only for **error (with Retry) / budget exceeded / signed out**, plus inline presence in the transcript (typing dots) for thinking/responding/runningAction/awaitingConfirmation. The strip inherits the banner's `Semantics(liveRegion)` role and the Retry action. |
| 7 | Composer | `view/composer.dart` | Filled field, radius 28, no border at rest, 2 dp primary focus ring, 48 dp circular send button (icon, not text), Send⇄Stop as a crossfade inside the same fixed-size slot (no layout shift), send disabled for empty/whitespace, hidden when budget exhausted — all current semantics. |
| 8 | Quick replies | `view/quick_reply_bar.dart` | `StadiumBorder` with hairline, 40 dp chips + 4 dp invisible inset (48 dp target), disabled during runs, horizontally scrollable. |
| 9 | Jump to latest | `view/message_list.dart` | Replace the floating text button with an elevated pill (level 2) anchored bottom-center over the transcript; label reuses the existing localized string. |
| 10 | Empty state | `view/agent_chat_view.dart` (`_DefaultEmptyState`) | Scheme-derived geometric graphic (no asset), existing title/body strings, increased presence. If the host passed quick replies, they already render in the chip bar — no starter list is added (§4). |
| 11 | Inline notices | `view/message_list.dart` | Step-limit / stopped notices render as a quiet meta row with icon (28 dp, non-interactive), visibly distinct from body text. |
| 12 | Wide layout | `view/agent_chat_view.dart`, `view/message_list.dart` | Clamp content to `maxContentWidth` 720 centered; transcript horizontal padding 16 → 24 at ≥600 dp. |
| 13 | Motion | all view files | `AgentChatMotion` (§3) drives entries/exits/crossfades; everything gated on `MediaQuery.disableAnimationsOf` with the static fallbacks in the design's motion table. |

### The tail rule (bubbles, no API change)

If `bubbleShape` is a `RoundedRectangleBorder` with directional radius, derive role geometry from its radius *r*: on the aligned side (end for user, start for assistant) the bottom corner — and the top corner too when continuing a time-group — drops to `min(6, r)`. Any other shape is used as given for both roles, so a host's custom `bubbleShape` is never rewritten. The design's default is radius 20.

---

## 3. Theme work (`theme/agent_chat_theme.dart`)

### 3.1 Re-point existing defaults in `_resolve`

All optional fields, so this is API-non-breaking (it is a **visual** breaking change for hosts that relied on old defaults — call it out in the changelog):

| Field | Current default | New default (design) |
|---|---|---|
| `userBubbleColor` / `userTextColor` | `primaryContainer` / `onPrimaryContainer` | `primary` / `onPrimary` |
| `assistantBubbleColor` | `surfaceContainerHighest` | `surfaceContainerHigh` |
| `cardColor` | `surface` | `surfaceContainerLow` |
| `rejectColor` | `error` | `onSurface` (Reject is tonal-secondary, not alarm-red) |
| `thinkingColor` | `secondary` | `primary` |
| `bubbleShape` | radius 16 uniform | radius 20 directional (tail derived) |
| `cardShape` | radius 12 | radius 16 + `outlineVariant` hairline side |
| `chipShape` | `StadiumBorder()` | `StadiumBorder(side: outlineVariant)` |
| `composerDecoration` | filled `surfaceContainerHighest`, `OutlineInputBorder` | filled `surfaceContainerHigh`, radius 28 borderless, 2 dp primary focus border |
| `padding` | `EdgeInsets.all(16)` | `EdgeInsetsDirectional.symmetric(h16, v8)` (transcript) |
| `gap` | 8 | 12 (between groups) |

Design principles to preserve: **solid primary only ever appears on the user's bubble, Send, and Approve** ("primary belongs to the person"); hierarchy is tonal (`surfaceContainerLow` cards → `High` assistant bubble/composer → `Highest` pills); status uses container pairs, never raw hues; state is never color alone (always glyph + label).

### 3.2 v1 token additions (new optional fields, scheme-derived defaults)

Add to `AgentChatTheme` (plus `copyWith`, `lerp`, `==`, `hashCode`), each with a derived default so nothing is required:

- **Colour:** `statusErrorSurface/On` (`errorContainer/onErrorContainer`), `statusBudgetSurface/On` (`tertiaryContainer/onTertiaryContainer`), `statusAuthSurface/On` (`secondaryContainer/onSecondaryContainer`), `hairlineColor` (`outlineVariant`), `actionToneColors` (primary/secondary/tertiary container pairs), `avatarBackground/Foreground` (`surfaceContainerHighest`/`primary`), `codeBackground` (`surfaceContainer`), `jumpSurface/On` (`surfaceContainerHighest`/`onSurface`)
- **Shape:** `tailRadius` (6), `confirmationShape` (radius 20), `statusShape` (16), `actionTileShape` (10)
- **Spacing:** `bubblePadding` (h16 v10), `cardPadding` (h16 v12), `chipPadding` (h16), `composerPadding`, `statusPadding`, `tightGap` (2), `maxContentWidth` (720), `bubbleMaxWidth` (560)
- **Elevation:** `confirmationElevation` (1), `statusElevation` (1), `jumpElevation` (2), `shadowColor` (`colorScheme.shadow`)
- **Typography:** `titleStyle` (`titleMedium`), `bodyStyle` (`bodyMedium`), `codeStyle` (monospace 13/20), `emptyTitleStyle` (`headlineSmall`)
- **Motion:** `motion` (`AgentChatMotion`: fast 150 ms / base 200 ms / emphasis 300 ms; `Easing.emphasizedDecelerate` enter, `Easing.emphasizedAccelerate` exit, `Easing.standard`), `respectDisableAnimations` (true)

Depth policy: **only floating surfaces get shadows** (pending confirmation, status strip level 1; jump pill level 2). Bubbles, cards, chain rows, host cards, and the composer are flat/tonal.

**Dependency decision:** the design's motion samples use `flutter_animate`, but everything specified is achievable with plain `AnimatedSwitcher`/`implicit animations`/`AnimationController`. Recommendation: **do not add the dependency**; implement `AgentChatMotion` with core Flutter animations. If the team prefers `flutter_animate`, that's a pubspec decision to make in PR 1, not per-widget.

---

## 4. Out of scope — present in the design, NOT in this pass

The design (correctly) explores beyond what the kit supports today. These are **excluded**; build the fallback, not the feature:

| Design feature | Why it's out | v1 fallback |
|---|---|---|
| Confirmation **severity tiers** (read / change / critical styling, tier chips) | Needs per-tool risk metadata the kit doesn't collect (v2 per design) | Every confirmation card renders the single "change" treatment |
| **Hold-to-approve** for the spend tier | New interaction on a safety-critical surface (v2) | Standard Approve button |
| **Action-specific Approve labels** ("Pay €48.20") | Tool metadata the kit doesn't have (v2) | Existing localized Approve string |
| **Tool-supplied expandable `detail`** on action rows | New API on action presentation (v1.1 per design) | No expandable detail; host custom cards already cover rich results via the existing registry |
| **`onSignIn` action** in the signed-out strip | Kit has no sign-in callback (v2) | Copy-only strip (existing strings) |
| **Unread badge** ("{n} new") on the jump pill | Requires new unread tracking; not part of current behavior | Pill without badge. (If trivially derivable from entries appended while unfollowed, a count may be added later — do not block on it) |
| **User avatars / `avatarBuilder`** | No avatar data; design itself marks it v1.1 | No avatars in v1. Optional: static assistant spark glyph next to the typing bubble if it costs nothing |
| **Empty-state prompt starters** | Would duplicate the existing quick-reply mechanism | Empty state shows graphic + existing title/body only |
| **`emptyGraphicBuilder`**, `stateLayerOpacity`, `statusNeutralSurface` (toasts), sentence-boundary streaming announcements | Design marks these v1.1 / optional polish | Default geometric graphic; standard state layers; no toasts; announce once at reply start/end as today |
| **Demo harness** (5 demo schemes, locale/length/contrast-audit controls, live playground JS) | Artifact-internal tooling for reviewing the design | Not kit code. The demo schemes are useful as golden-test seeds (§9) |
| Host app chrome, app bar, navigation; commerce example card **content**; copy/voice rewrite of kit strings | Frozen per the original brief §9 | — |

Kit strings are NOT rewritten: every new visual state reuses existing localization keys; no new strings are required for v1.

---

## 5. Suggested PR sequence

Each PR is independently reviewable and leaves the package green:

1. **Theme** — re-pointed defaults + v1 additions + `AgentChatMotion` (theme file only)
2. **Bubbles** — tail rule, grouping gaps (via `createdAt`), max width, timestamps
3. **Streaming** — typing dots, caret, token fade, terminal markers, inline notices
4. **Composer + quick replies + jump pill**
5. **Status** — remove solid banner; status strip + inline presence (live region + Retry preserved)
6. **Action cards + chain grouping**
7. **Confirmation card**
8. **Empty state + wide-layout clamp**
9. **Motion pass** (if not landed incrementally) + `disableAnimations` fallbacks
10. **Golden test sweep** (§9)

---

## 6. Frozen behavior — verify in review, do not "fix"

- Send disabled for empty/whitespace; Stop replaces Send while a run is active; Retry re-sends the last request.
- Auto-follow engages at the bottom, releases on manual scroll; the jump pill is its only affordance.
- A confirmation card never auto-resolves; Accept/Reject are the only deciding controls; after resolution the card persists with final status and disabled controls.
- Budget exhausted hides Send; phases and their transitions are unchanged (only their rendering moves).

## 7. Accessibility bar (non-negotiable)

- All interactive targets ≥48 dp (chips 40 visible + 4 dp inset; send disc 40 visible + inset; markers/notices 28 dp and non-interactive).
- Status strip inherits the banner's `Semantics(liveRegion)`; error assertive, others polite; completed replies still announced once via `SemanticsService`.
- Typing dots and caret excluded from semantics; streaming announced at start/end only.
- Confirmation card is a labelled semantics group; the status chip is a live region.
- Every state = glyph + label, never color alone. All motion gated on `MediaQuery.disableAnimationsOf` with distinct static fallbacks. Text scales to 200% — heights are minimums. Contrast is AA by construction on the container pairs (the design's live audit covers 5 schemes × light/dark — spot-check the pairs you introduce).

## 8. Safety copy rules (unchanged, restated)

Confirmation card copy comes only from kit strings, the registered presentation, and the tool's declared confirmation text — never from model output or action results. Argument values are model-proposed data: plain bidi-isolated text, never markdown/links/widgets.

## 9. Verification

- **Existing widget/controller tests pass unchanged** — they encode the frozen behavior; failures mean a behavior regression, not a test to update.
- **Goldens:** 5 seeds (`#6750A4`, `#00796B`, `#8D6E00`, `#7A7F85`, mono) × light/dark × LTR/RTL × phone(390)/wide(≥720 clamped) for the 8 phase scenes.
- **Manual:** open the design artifact, set the top-bar controls (scheme / dark / العربية / DE / Reduced), and compare side-by-side with the example app running the commerce example (custom host cards must sit comfortably in the new container language).
