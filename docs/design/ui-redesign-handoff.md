# UI Redesign Handoff — `shikkit_ui` (Flutter ShikKit)

**Date:** 2026-10-24
**Audience:** UI/UX designer
**Owner:** flutter_agent_kit maintainers
**Status:** Ready for design

---

## 1. Why this document exists

Flutter ShikKit is a Flutter package that app developers embed to get a full
AI assistant chat experience — transcript, composer, streaming replies, tool
"action" cards, human-in-the-loop confirmations, quick replies, and error /
budget / signed-out states — for the cost of one widget.

The UI the kit ships today is **functional but visually dated**: it renders with
bare Material 3 defaults, has no brand identity, no motion, no depth strategy,
and several affordances (plain-text links, full-width solid color banners,
all-identical bubbles) read as 2018-era chat UI. Every host app inherits this
look by default, so it defines the perceived quality of the whole kit.

**The ask:** a complete visual and interaction redesign of the kit-owned UI —
component library, theming system, states, and motion — that any host app gets
for free and that holds up next to modern AI chat products (ChatGPT, Gemini,
Claude, Copilot) while staying neutral enough to sit inside arbitrary host apps.

---

## 2. What the kit is (30-second product context)

- Host apps embed `AgentChatView` (embedded) or `AgentChatScreen` (full screen
  with app bar) wired to an `AgentChatController`.
- The assistant can call **actions** (tools). Actions appear in the transcript
  as status cards; actions flagged as needing confirmation render a
  **confirmation card** with Accept / Reject controls before they run.
- Replies **stream** token-by-token. The user can Stop mid-reply, and Retry
  after a provider error.
- The kit handles hard edges the design must cover: budget exhausted, user
  signed out, step limit reached, truncated replies, stopped replies.
- Hosts can theme everything, localize every string, and register custom cards
  per action (e.g. the commerce example renders a cart summary card inside the
  transcript). **Your design must remain legible with arbitrary host-provided
  cards inserted into it.**

---

## 3. Inventory of kit-owned surfaces (what exists today)

Everything below is owned by the kit and is in scope for redesign. File
references are to `packages/shikkit_ui/lib/src/`.

### 3.1 Chat shell — `view/agent_chat_view.dart`

Vertical stack, top to bottom:

1. Transcript (`MessageList`) or empty state
2. Status banner (only while a run is active or a terminal phase is reached)
3. Quick-reply chip bar (optional, host-provided list)
4. Composer

Background is a flat `colorScheme.surface` `Material`. Keyboard inset handled
via `viewInsets`.

### 3.2 Transcript — `view/message_list.dart`

Reverse `ListView` that auto-follows the newest entry; when the user scrolls
up, following stops and a bare **"Jump to latest" text button** floats at the
bottom center over the list. Entry types rendered:

| Entry | Current rendering |
|---|---|
| User message | Right-aligned bubble |
| Assistant message | Left-aligned bubble, streams live, optional marker line ("Stopped", "Incomplete", "Truncated") inside the bubble |
| Action result | Default `ActionCard` or host-registered custom card |
| Confirmation | `ConfirmationCard` with Accept / Reject |
| Notice | Plain small caption text (step limit, stopped); error/budget/sign-out notices render nothing here (the banner covers them) |

**Gaps a redesign should feel free to fix:** no timestamps, no avatars, no
day separators, no entry animations, no max bubble width (bubbles stretch on
wide/tableet layouts), jump-to-latest is an unstyled text button.

### 3.3 Message bubbles — `view/message_bubble.dart`

- Both roles: same shape, `RoundedRectangleBorder` radius **16 on all four
  corners**, no tail, no asymmetry, no role differentiation beyond color.
- User: `primaryContainer` fill. Assistant: `surfaceContainerHighest` fill.
- Text is `bodyLarge`, `SelectableText`, per-message BiDi direction detection.
- Terminal markers ("Stopped", "Truncated note") are a plain `bodySmall` line
  appended inside the bubble.
- Padding 16, gap 8 between rows (these exact values are the current tokens).

**Critique:** identical geometry for both roles, no typing/streaming
affordance beyond text appearing, markers are easy to miss, no selection/
copy affordance discovery, no grouped-by-time behavior.

### 3.4 Default action card — `view/action_card.dart`

One row: status icon (`hourglass_top` / `check_circle` / `error` / `block`) +
localized status line ("Running Checkout…", "Done: Checkout", "Checkout
failed", "Checkout declined"). Card shape, `surface` fill, no elevation, no
progress affordance, raw results are never shown by the default card.

**Critique:** text-only, monotone across all actions, no expandable detail, a
long tool chain renders as an undifferentiated stack of gray rows.

### 3.5 Confirmation card — `view/confirmation_card.dart`

The most safety-critical surface. Structure:

- Title: "Confirm ⟨action label⟩"
- Static body line explaining what confirming does
- "What will happen" line (from host presentation or the tool definition)
- Arguments block: label + stringified value per argument; values >N chars
  collapse to 2 lines with a Show more / Show less text button (host may
  replace this whole block via `confirmationDetail`)
- Optional status line after resolution (Approved / Rejected / Not approved /
  Failed)
- Accept / Reject as two side-by-side `TextButton`s (48px min height), colored
  `primary` / `error`

**Hard rules that must survive any redesign:**
- Copy on this card comes **only** from kit strings, the registered
  presentation, and the tool's declared confirmation text/description — never
  from model output or action results.
- Accept/Reject are the only controls that decide the call; a host
  `confirmationDetail` widget can never accept/reject.
- After resolution the card stays in the transcript showing its final status;
  controls disable.

**Critique:** reads like a settings form. No visual hierarchy between the
consequence line and argument rows, plain text buttons for an irreversible
action, no differentiation between "this will spend money" and "this will
read data" severity levels (if we want severity tiers, that's a design
question worth answering).

### 3.6 Status banner — `view/status_banner.dart`

Full-width solid `ColoredBox` between transcript and composer while the phase
is: thinking / responding / running action / awaiting confirmation / error /
budget exceeded / signed out. Flat color per phase (secondary, primary,
tertiary, error…), `Semantics` live region, optional Retry `TextButton` on
error.

**Critique:** a solid colored slab is the single most "old" element in the
kit. It occupies permanent vertical space, the color language is arbitrary
(`tertiary` = budget?), and it duplicates information the transcript could
carry more elegantly (inline typing indicator, inline error card).

### 3.7 Composer — `view/composer.dart`

Filled `TextField` (`OutlineInputBorder`, `surfaceContainerHighest` fill,
1–4 lines) + a `TextButton` to the right. The button is **Send** (icon +
label, disabled when empty) and swaps to **Stop** while a run is in progress.
Send disappears entirely when budget is exhausted.

**Critique:** outline border on a filled field, text button for the primary
action, no send-on-enter affordance beyond default, no attachment/voice
affordances (may be out of scope — flag if you think they should be), stop
replacing send causes layout shift.

### 3.8 Quick replies — `controller/quick_reply.dart` + bar

Host-provided preset actions rendered as chips in a horizontal bar between
banner and composer; disabled during any run; optional icon per chip;
`isAvailable` gate.

**Critique:** chips are fine as a primitive but they have no styling story,
no overflow/scroll affordance, and they sit in dead space.

### 3.9 Empty state — `_DefaultEmptyState`

Centered two-line text (title + body). No illustration, no suggested prompts,
no brand moment.

### 3.10 Notices — inline captions

Step-limit and stopped notices are a single `bodySmall` text row. Nearly
invisible.

### 3.11 Screen wrapper — `view/agent_chat_screen.dart`

`AgentChatScreen` = host app bar with `title` + `AgentChatView`. Nothing else
is drawn by the kit above the chat.

---

## 4. The theming system (what "restyling" means here)

All visual decisions flow through **`AgentChatTheme`**, a Material
`ThemeExtension` in `theme/agent_chat_theme.dart`. Resolution order:

1. `theme:` argument on `AgentChatView` (scoped override)
2. `ThemeData.extensions` (host app-wide)
3. **Kit defaults derived from the host's `ColorScheme` + `TextTheme`**

Current token set (all fields a host can set today):

- Colors: `userBubbleColor`, `userTextColor`, `assistantBubbleColor`,
  `assistantTextColor`, `cardColor`, `acceptColor`, `rejectColor`,
  `thinkingColor`, `errorColor`, `budgetColor`
- Type: `messageStyle`, `labelStyle`, `captionStyle`
- Shape: `bubbleShape`, `cardShape`, `chipShape`
- Misc: `composerDecoration` (a whole `InputDecoration`), `padding` (one
  value used everywhere), `gap` (one value)

**Design implication:** your design must be expressible as tokens that derive
from a host `ColorScheme`, because most hosts will never touch the theme —
the defaults *are* the design. If your concept needs tokens that don't exist
(e.g. separate bubble paddings, banner surface color, avatar style, elevation,
motion durations), **propose the expanded token list explicitly** — adding
tokens is an API addition we will scope with you, removing/renaming is
breaking and needs strong justification.

---

## 5. States the design must cover (the full matrix)

Please design each surface in **light and dark**, **LTR and RTL**, and at
**phone and tablet/desktop widths** (today the layout is edge-to-edge with no
readable-width constraint on wide screens — a known problem).

**Phases (drive banner + composer + quick replies):**

| Phase | Meaning | Today |
|---|---|---|
| `idle` | Ready | Nothing |
| `thinking` | Model called, no text yet | Banner "Thinking…" |
| `responding` | Text streaming | Banner "Responding…" |
| `runningAction` | Tool executing | Banner "Running ⟨action⟩…" (holds 1 frame if instant) |
| `awaitingConfirmation` | Card pending | Banner "Waiting for confirmation" |
| `error` | Provider failed / step limit | Banner + Retry button |
| `budgetExceeded` | Usage limit hit | Banner, composer send hidden |
| `signedOut` | Auth required | Banner "Sign in required" |

**Entry/terminal states:** streaming → complete; stopped by user; incomplete
(provider error); truncated (length limit); action running/succeeded/failed/
declined; confirmation pending/approved/rejected/not-approved (+
action-failed-after-approval).

**Empty state:** no entries yet.

**Transcript edge cases:** single-character first delta; very long single
message; custom host card of arbitrary height inserted mid-transcript; jump-
to-latest visible vs hidden.

---

## 6. Constraints the redesign must respect

1. **Behavior contract is frozen.** Send/Stop/Retry semantics, confirmation
   gating, auto-follow vs manual scroll, streaming granularity, phase
   transitions — all tested and depended on. Visual redesign only; any
   interaction change (e.g. moving Stop into the composer field, inline retry
   on the failed message instead of the banner) is welcome as a *proposal*
   but is a separate review.
2. **Accessibility is non-negotiable.** The banner is a semantics live region;
   completed replies are announced via `SemanticsService` once; all
   interactive targets ≥48dp; per-message RTL/BiDi detection stays; commerce
   cards use `excludeSemantics` + full-sentence labels — match that bar.
3. **Localization.** Every string is host-overridable; designs must survive
   +30–40% string length (German), no text baked into images, no assumptions
   about word order.
4. **Host theming.** The kit must look good with a default M3 `ColorScheme`
   we did not choose. Brand moments (empty-state illustration, motion) should
   degrade gracefully to scheme-derived colors.
5. **Custom cards must fit in.** Hosts and presets inject arbitrary widgets
   as action result cards and confirmation detail blocks. Your transcript
   design needs a "neutral container" language that flatters foreign content.
6. **Safety copy rules** on the confirmation card (section 3.5) are legal/
   trust boundaries, not style preferences.

---

## 7. Known problems, prioritized (our critique, argue with it)

1. **Status banner as a solid color slab** — dominates the layout, arbitrary
   color language, permanent space cost. Biggest single win available.
2. **No streaming affordance** — the only "working…" signal outside the
   banner is text appearing. Modern chat has typing dots / caret /
   shimmering placeholder inside the assistant bubble.
3. **Uniform bubbles** — same radius, no tails, no role geometry, no grouping,
   no timestamps; the transcript reads as a form, not a conversation.
4. **Composer** — outline-bordered filled field, TextButton send, stop swap
   layout jump.
5. **Confirmation card has no gravity** — the single most consequential UI in
   the kit looks like a settings dialog. Needs hierarchy, severity language,
   and clearly primary Accept.
6. **Action cards are monotone** — a turn with five tool calls renders five
   identical gray rows; running state has no progress feel.
7. **Jump-to-latest is a text link** floating unanchored.
8. **Empty state is two lines of text** — the brand moment is being wasted.
9. **No motion at all** — entries pop, banners appear, no transitions.
10. **No wide-layout story** — full-width bubbles on tablets/desktop.
11. **Inline notices nearly invisible** (step limit, stopped).

---

## 8. Deliverables we need from you

1. **Design direction** — 1–2 concepts (moodboards/hero frames) for
   stakeholder pick, incl. how the kit stays "neutral by default, branded
   when themed".
2. **Component specs** — Figma library covering every surface in §3, in all
   states from §5, light + dark, LTR + RTL.
3. **Token map** — your components expressed against the `AgentChatTheme`
   token list in §4, plus a proposed **additions** list (new tokens needed:
   e.g. per-surface padding, banner/error surfaces, motion duration/curve
   tokens, avatar, elevation/depth).
4. **Motion spec** — entry/exit, streaming caret, banner transitions,
   confirmation resolution, scroll-to-latest; with durations/easing suitable
   for `flutter_animate`-style implementation; respect `MediaQuery
   disableAnimations`.
5. **Wide-layout spec** — max content width, alignment strategy for phone →
   desktop.
6. **Accessibility annotations** — contrast checks against both default
   schemes, focus order, live-region copy, touch target audit.
7. **Handoff review session** — walk engineering through anything that
   implies behavior or API changes so we can split v1 (pure restyle) from
   v2 (API/behavior additions).

---

## 9. Out of scope for this pass

- Host-owned surfaces (app bar, surrounding app chrome, navigation).
- Core behavior: turn lifecycle, confirmation gating logic, action execution.
- Commerce example card *content* (it inherits the new container language).
- Copy/voice rewrite of kit strings (localization keys stay; wording can be
  revisited in a follow-up).

---

## 10. Appendix — where to look in code

| Surface | Path (under `packages/shikkit_ui/lib/src/`) |
|---|---|
| Shell / layout | `view/agent_chat_view.dart` |
| Full-screen wrapper | `view/agent_chat_screen.dart` |
| Transcript list | `view/message_list.dart` |
| Bubbles | `view/message_bubble.dart` |
| Action card | `view/action_card.dart` |
| Confirmation card | `view/confirmation_card.dart` |
| Status banner | `view/status_banner.dart` |
| Composer | `view/composer.dart` |
| Custom-card resolution + fallbacks | `presentation/result_card_registry.dart`, `presentation/action_presentation.dart` |
| Theme tokens + defaults | `theme/agent_chat_theme.dart` |
| Phases / entries (state model) | `controller/chat_phase.dart`, `controller/chat_entry.dart`, `controller/agent_chat_controller.dart` |
| Default strings | `l10n/` |

Run the example app (`melos` workspace; see repo README) to feel the current
UI live, including the commerce example cards.
