/* Component gallery: sections 1–11. Each section = rationale + live stages + spec tables. */
(function () {
  const AK = window.AK, t = AK.t, ic = AK.ic, esc = AK.esc;
  const { stage, section, spec, rules, cols, note, table, item, lane, card } = AK;
  const A = (key, st, x) => AK.act(key, st, x);
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const alive = (el) => document.body.contains(el);
  const motionOn = () => AK.state.motion !== 'reduced';
  const comp = (o) => `<div class="ak-composer pad" style="padding:12px"><div class="ak-lane">${AK.composer(o)}</div></div>`;

  /* ---------- 1 · shell ------------------------------------------------------- */
  const anatomy = `<div class="anat" role="img" aria-label="Shell anatomy: transcript, jump pill, dock, composer">
    <div class="anat-zone host">host app bar <i>not part of the kit</i></div>
    <div class="anat-zone tr"><b>Transcript</b><span>reverse list · Expanded · padding 16 · lane ≤ 720</span>
      <div class="anat-pill">jump to latest · overlay · bottom 12</div></div>
    <div class="anat-zone dock"><b>Dock</b><span>quick replies <u>or</u> status strip · 0–56 dp</span></div>
    <div class="anat-zone comp"><b>Composer</b><span>field ≥ 56 · send 48 · outer 8/12/12 + safe area</span></div></div>`;
  const shellSec = section('c-shell', 'Component · 1', 'Chat shell',
    'Four layers in one column: transcript, status indication, quick-reply bar and composer. The shell never draws a Scaffold or app bar — it fills whatever box the host gives it, and clamps its own content to a readable width.',
    stage('shell', 'chat-shell · phone 390 dp', () => `<div style="display:flex;gap:32px;flex-wrap:wrap;justify-content:center;align-items:flex-start;width:100%">${anatomy}${AK.viewport(AK.scene(), { id: 'shell-phone' })}</div>`, { fourUp: false }) +
    cols(
      spec('Layout contract', [
        ['Root', 'Column(children: [Expanded(Stack[transcript, jump]), dock, composer])'],
        ['Dock slot', 'AnimatedSize + AnimatedSwitcher · exactly one child: chips | strip | nothing'],
        ['Why one slot', 'quick replies are disabled during runs and irrelevant when budget is out or signed out, so the strip takes their place and the stack never grows'],
        ['Content width', 'lane = Center(ConstrainedBox(maxWidth: 720)); applies to transcript, dock and composer alike'],
        ['Bottom inset', 'composer bottom = 12 + max(safe-area, keyboard inset)'],
        ['Background', 'transparent — the host Scaffold colour shows through (--ak-bg = surface)']
      ]),
      rules([
        '<b>Nothing permanent but the composer.</b> The old full-width banner is gone: presence lives inline, attention lives in the dock, and both disappear when idle.',
        '<b>No scaffold, no app bar, no outer padding.</b> Hosts decide margins; the kit only owns its internal rhythm.',
        '<b>Reverse list, anchored bottom.</b> Short conversations sit against the composer, not the top of the pane.'
      ])
    ));

  /* ---------- 2 · transcript ---------------------------------------------------- */
  const transcriptLane = () =>
    AK.time(t('today') + ' · ' + t('t1')) +
    AK.group('user', [t('u1')]) + AK.group('assistant', [t('a1')], { time: t('t1') }) +
    AK.group('user', [t('u2')]) + AK.group('assistant', [t('streamTxt')]) +
    AK.time(t('today') + ' · ' + t('t2')) +
    AK.group('user', [t('u1')], { time: t('t2') }) +
    AK.group('assistant', [t('a1')]) +
    AK.chain([A('cal', 'succeeded'), A('search', 'succeeded'), A('fares', 'succeeded')], { collapsed: true, id: 'jump-demo-chain' }) +
    AK.group('assistant', [t('a2')], { time: t('t2') }) +
    AK.group('user', [t('u2')]);
  const transcriptSec = section('c-transcript', 'Component · 2', 'Transcript &amp; jump to latest',
    'A reverse list that follows new content while you are at the bottom and lets go the moment you scroll away. The bare text link is replaced by a floating pill anchored just above the dock, with an unread hint.',
    stage('transcript', 'transcript · scroll the phone to release auto-follow', () => AK.viewport(AK.shell({ lane: transcriptLane(), dock: AK.chips({ icons: true }), composer: AK.composer(), jump: AK.jump({ count: 2 }), offset: 220, demoJump: true }), { id: 'transcript-phone' }), { fourUp: true }) +
    stage('jump', 'jump-to-latest · pill states', () => `
      ${item('no unread · label only', `<div class="pad" style="position:relative;height:84px">${AK.jump().replace('class="ak-jump ', 'style="position:relative;inset:auto;margin:14px auto 0" class="ak-jump ')}</div>`)}
      ${item('3 unread', `<div class="pad" style="position:relative;height:84px">${AK.jump({ count: 3 }).replace('class="ak-jump ', 'style="position:relative;inset:auto;margin:14px auto 0" class="ak-jump ')}</div>`)}
      ${item('long label (DE) truncates before the badge', `<div class="pad" style="position:relative;height:84px;overflow:hidden"><div style="width:230px;margin:14px auto 0">${AK.jump({ count: 12 }).replace('class="ak-jump ', 'style="position:relative;inset:auto;margin:0 auto;max-width:100%" class="ak-jump ')}</div></div>`)}`, { fourUp: true }) +
    cols(
      spec('Auto-follow (behaviour frozen)', [
        ['Following', 'scroll offset within 80 dp of the newest item'],
        ['Released', 'user scroll beyond 80 dp → pill appears, content stops moving'],
        ['Re-engaged', 'reaching the bottom or tapping the pill → pill hides'],
        ['Streaming growth', 'while released the pill shows no number; only completed new rows increment it'],
        ['Unread hint', 'badge = rows added since release · caps at “9+”']
      ]),
      spec('Jump pill', [
        ['Size', '40 dp tall · 48 dp hit area (4 dp slop) · radius 999 · max-width lane − 32'],
        ['Surface', 'surfaceContainerHighest + 1 dp outlineVariant ring · elevation 2'],
        ['Content', 'arrow-down (primary, 18) · label (labelLarge, ellipsizes) · badge (primary, 22)'],
        ['Anchor', 'bottom 12 dp above the dock, horizontally centred in the lane'],
        ['Enter / exit', 'fade + 10 dp rise + 0.98 scale, 200 ms emphasizedDecelerate / 150 ms emphasizedAccelerate'],
        ['Reduced motion', 'appears and disappears instantly; scroll-to-bottom is a jump, not an animation'],
        ['Semantics', 'Button · “Jump to latest, 3 new messages” · liveRegion off (it appears on user scroll)']
      ])
    ) +
    AK.note('Row entry', '<p>New rows animate in only while following: fade 200 ms + 10 dp rise + scale .98→1 over 240 ms, <code>emphasizedDecelerate</code>, from the bottom-<i>end</i> corner for the user and bottom-<i>start</i> for the assistant. Rows inserted while released, and rows restored on rebuild, do not animate. Press <b>Replay</b> on the bubble stage below.</p>'));

  /* ---------- 3 · bubbles -------------------------------------------------------- */
  const bubblesLane = () =>
    AK.time(t('today') + ' · ' + t('t1')) +
    AK.group('user', [t('u1'), t('u2')], { time: t('t1'), enter: true }) +
    AK.group('assistant', [t('a1'), t('a2'), t('a3')], { time: t('t2'), enter: true }) +
    AK.group('user', [t('one')], { enter: true });
  const geo = () => `<div class="geo">
    <div class="ak-group is-user" style="justify-content:flex-end"><div class="ak-stack"><div class="ak-bubble pos-solo geo-b"><span class="g tl">20</span><span class="g tr">20</span><span class="g bl">20</span><span class="g br">6</span>user · tail at the end</div></div></div>
    <div class="ak-group is-assistant"><div class="ak-stack"><div class="ak-bubble pos-solo geo-b"><span class="g tl">20</span><span class="g tr">20</span><span class="g bl">6</span><span class="g br">20</span>assistant · tail at the start</div></div></div></div>`;
  const streamStates = () =>
    item('1 · before first token', `<div class="ak-lane pad">${AK.group('assistant', [{ typing: true }])}</div>`) +
    item('2 · first delta is a single character', `<div class="ak-lane pad">${AK.group('assistant', [{ text: t('one'), caret: true }])}</div>`) +
    item('3 · streaming', `<div class="ak-lane pad">${AK.group('assistant', [{ text: t('streamTxt').slice(0, 74), caret: true }])}</div>`) +
    item('4 · complete', `<div class="ak-lane pad">${AK.group('assistant', [{ text: t('streamTxt') }], { time: t('t2') })}</div>`);
  const bubblesSec = section('c-bubbles', 'Component · 3', 'Message bubbles',
    'Role is carried by three things at once so it survives any host palette: alignment, a solid-vs-tonal fill, and asymmetric corners that make a tail on the speaker’s side. Consecutive bubbles from one speaker fuse into a time-group with a straight spine.',
    stage('bubbles', 'bubbles · grouping, tails, timestamps', () => `<div class="item" style="max-width:480px;flex-basis:420px"><div class="ak-lane pad">${bubblesLane()}</div></div><div class="item" style="max-width:360px;flex-basis:320px"><div class="cap">corner radii, dp</div>${geo()}</div>`, { fourUp: true }) +
    stage('streaming', 'streaming affordance · typing dots → first delta → caret', streamStates, {
      fourUp: false,
      actions: [{ label: 'Run live stream', fn: async (st) => {
        const host = st.querySelector('.stage-body .item:nth-child(2) .ak-lane'); if (!host) return;
        const words = t('streamTxt').split(' '); const label = st.querySelector('.stage-body .item:nth-child(2) .cap'); label.textContent = 'live · running…';
        host.innerHTML = AK.group('assistant', [{ typing: true }]); await wait(motionOn() ? 1400 : 400); if (!alive(host)) return;
        host.innerHTML = AK.group('assistant', [{ text: [...words[0]][0], caret: true }]); await wait(700);
        for (let i = 1; i <= words.length; i++) { if (!alive(host)) return; host.innerHTML = AK.group('assistant', [{ text: words.slice(0, i).join(' '), caret: i < words.length }]); await wait(motionOn() ? 70 : 10); }
        label.textContent = 'live · complete';
      } }]
    }) +
    cols(
      spec('Geometry', [
        ['Radius', '20 dp (bubbleShape) · tail/spine corner 6 dp on the speaker’s side'],
        ['Group joints', 'first: bottom spine 6 · middle: top + bottom 6 · last: top 6, bottom (tail) 6'],
        ['Alignment', 'user → end · assistant → start (AlignmentDirectional), avatar on first row only'],
        ['Padding', 'h16 · v10 (≥600 dp: h18 · v12) · min width 56 so a one-character reply keeps the dots’ footprint'],
        ['Max width', 'min(560 dp, 85% of lane); assistant also reserves 36 dp for the avatar'],
        ['Gaps', '2 dp inside a group · 12 dp between groups'],
        ['Fill', 'user: primary / onPrimary · assistant: surfaceContainerHigh / onSurface · no outline']
      ]),
      spec('Time & grouping', [
        ['New group when', 'speaker changes, or ≥ 5 min since the previous bubble'],
        ['Timestamp', 'once per group, under the last bubble · captionStyle · onSurfaceVariant'],
        ['Time divider', 'centred caption when ≥ 30 min gap or day change (“Today · 9:41”)'],
        ['Text', 'messageStyle 16/24 · SelectionArea · overflow-wrap: anywhere (long URLs wrap)'],
        ['Avatar', '28 dp circle · surfaceContainerHighest · primary spark glyph · host-replaceable'],
        ['Typing bubble', '44 dp tall · 3 × 6 dp dots, 150 ms stagger, 1200 ms loop · primary'],
        ['Caret', '2 × 1.1 em rounded bar · primary · opacity 1 ⇄ .08 over 600 ms ease-in-out (a blend, not a blink)'],
        ['Dots → text', 'cross-fade 120 ms inside the same bubble; no size jump because of the 56 dp floor']
      ])
    ));

  /* ---------- 4 · terminal markers ------------------------------------------------ */
  const markersSec = section('c-markers', 'Component · 4', 'Terminal markers',
    'Stopped, Incomplete and Truncated used to be plain text appended to the reply. They are now meta rows that belong to the bubble: a small icon + one sentence on a tinted or dashed capsule, always beneath the text, never replacing it.',
    stage('markers', 'markers · beneath the assistant bubble', () => `<div class="item" style="flex-basis:420px;max-width:480px"><div class="ak-lane pad">
      ${AK.group('assistant', [{ text: t('streamTxt').slice(0, 52) + '…' }], { marker: 'stopped', time: t('t2') })}
      ${AK.group('assistant', [{ text: t('streamTxt').slice(0, 64) + '…' }], { marker: 'incomplete', time: t('t2') })}
      ${AK.group('assistant', [{ text: t('a1') }], { marker: 'truncated', time: t('t2') })}</div></div>`, { fourUp: true }) +
    cols(
      table(['Marker', 'Meaning', 'Look', 'Tone'], [
        ['Stopped', 'user pressed Stop', 'stop-circle · tonal capsule', 'neutral — an intentional act'],
        ['Incomplete', 'stream ended without a finish signal (connection lost)', 'warning · tertiaryContainer capsule', 'attention — the user may want to retry'],
        ['Truncated', 'hit the length limit', 'ellipsis · dashed outline, no fill', 'quiet — nothing went wrong']
      ]),
      rules([
        '<b>One per assistant message</b>, below the last bubble, 6 dp gap, aligned to the bubble’s spine (start edge in LTR, end edge in RTL).',
        '<b>Not interactive.</b> 28 dp tall, no gesture. Retry belongs to the status strip, not the marker.',
        '<b>Wraps, never clips</b> (German “Antwort unvollständig – Verbindung unterbrochen”). Semantics: <code>Semantics(label: …)</code> read after the message text.'
      ])
    ));

  /* ---------- 5 · action cards ---------------------------------------------------- */
  const chainFinal = () => [A('cal', 'succeeded', { cap: t('aCalCap') }), A('search', 'succeeded'), A('fares', 'succeeded', { detail: t('aFaresDetail'), open: true }), A('hold', 'failed', { cap: t('aFailCap') }), A('mail', 'declined', { cap: t('aDeclCap') })];
  const chainStep = (n) => {
    const S = [
      [A('cal', 'running')],
      [A('cal', 'succeeded'), A('search', 'running')],
      [A('cal', 'succeeded'), A('search', 'succeeded'), A('fares', 'running')],
      [A('cal', 'succeeded'), A('search', 'succeeded'), A('fares', 'succeeded'), A('hold', 'running')],
      chainFinal()
    ];
    return AK.chain(S[n], { live: n < 4, enter: n === 0 });
  };
  const actionsSec = section('c-actions', 'Component · 5', 'Action cards &amp; the neutral container',
    'A chain of five tool calls must not read as five identical grey rows. Adjacent actions fuse into one chain card with a timeline rail; rows differ by state (a running row is taller and alive, a finished one is a single quiet line), and each tool’s tile takes one of three scheme tones from its icon.',
    stage('chain', 'chain · finished, mixed outcomes', () => `<div class="item" style="flex-basis:460px;max-width:560px"><div class="ak-lane pad">${AK.chain(chainFinal(), { id: 'chain-final' })}</div></div>`, { fourUp: true }) +
    stage('chain-live', 'chain · live progression', () => `<div class="item" style="flex-basis:460px;max-width:560px"><div class="ak-lane pad" data-sim-chain>${chainStep(1)}</div></div>`, {
      fourUp: false,
      actions: [{ label: 'Run the chain', fn: async (st) => {
        const h = st.querySelector('[data-sim-chain]');
        for (let n = 0; n < 5; n++) { if (!alive(h)) return; h.innerHTML = chainStep(n); await wait(motionOn() ? 1200 : 500); }
      } }]
    }) +
    stage('single-actions', 'single action cards · every state', () => ['running', 'succeeded', 'failed', 'declined'].map((st) =>
      item(st, AK.lane(card(AK.action(A({ running: 'search', succeeded: 'cal', failed: 'hold', declined: 'mail' }[st], st, { cap: { succeeded: t('aCalCap'), failed: t('aFailCap'), declined: t('aDeclCap') }[st] })))), 250)).join(''), { fourUp: false }) +
    stage('action-block', 'action block · options', () =>
      item('default', `<div class="ak-lane pad">${AK.actionBlock([A('cal', 'succeeded')], { id: 'action-block-default' })}</div>`, 400) +
      item('background, border, radius, padding', `<div class="ak-lane pad">${AK.actionBlock([A('cal', 'succeeded')], { id: 'action-block-styled', style: '--ak-card: var(--md-secondary-container); --ak-hairline: var(--md-primary); --ak-r-card: 6px; --ak-pad-action: 16px 20px;' })}</div>`, 400) +
      item('transparent border', `<div class="ak-lane pad">${AK.actionBlock([A('cal', 'succeeded')], { id: 'action-block-borderless', style: '--ak-hairline: transparent;' })}</div>`, 400) +
      item('no container', `<div class="ak-lane pad">${AK.actionBlock([A('cal', 'succeeded')], { id: 'action-block-plain', plain: true })}</div>`, 400), { fourUp: true }) +
    AK.note('Action block', '<p><code>actionBlock</code> styles every live action group, restored row and restored card: background, borderColor (1 dp), borderRadius, padding and “no container”. The content sits at the same place with or without a container, and nothing is clipped to the rounded corners.</p>') +
    cols(
      table(['State', 'Tile', 'Label · caption', 'End glyph', 'Motion'], [
        ['Running', 'tone tile, breathing .72↔1', 'shimmer sweep · “Running…”', 'spinner 18 dp (3/4 ring)', 'shimmer 1600 · spin 900 · breathe'],
        ['Succeeded', 'tone tile', 'label only (caption optional) · compact 48 dp row', 'check · primary', 'glyph morphs spinner → check 150 ms'],
        ['Failed', 'errorContainer tile + 1 dp error ring', 'caption in onErrorContainer · row tinted 60%', 'error · error', 'none'],
        ['Declined', 'dashed outline, no fill', 'label muted · “You declined this action”', 'block · muted', 'none']
      ]),
      rules([
        '<b>Tone from the icon.</b> <code>tone = [primaryContainer, secondaryContainer, tertiaryContainer][icon.codePoint % 3]</code> — deterministic, no API. In Mono the three collapse and variety comes from state and shape.',
        '<b>Chain header</b> (48 dp, toggles collapse): count + outcome summary. Rail = 2 dp outlineVariant from first to last tile.',
        '<b>Optional detail:</b> rows with detail get a chevron and an in-place disclosure (grid 0fr→1fr, 300 ms standard) in a code-tinted block.',
        '<b>State is more than colour:</b> glyph shape + caption + hidden semantic label (“Hold seat 14C, failed”).'
      ])
    ) +
    AK.note('Neutral container language — for host-injected custom cards', `<p>Anything a host injects into the transcript is wrapped by the same frame, so a custom widget inherits the kit’s manners without the host styling it.</p>${AK.cols(
      spec('Frame (AgentCardFrame)', [['Surface', 'actionBlock.backgroundColor · surfaceContainerLow'], ['Border', '1 dp outlineVariant (actionBlock.borderColor)'], ['Radius · clip', '16 dp · Clip.antiAlias so media bleeds to the edge'], ['Width', 'lane width up to bubble max (560 dp), start-aligned with the assistant'], ['Height', 'unbounded — the card scrolls with the transcript'], ['Padding', '0 by default; hosts add 16 where needed']]),
      spec('Inherited theme inside the frame', [['Text', 'DefaultTextStyle = bodyMedium 14/20 · onSurface'], ['Icons', 'IconTheme · 20 dp · onSurfaceVariant'], ['Dividers', 'DividerTheme · outlineVariant · 1 dp'], ['Lists', 'ListTileTheme · tile colour transparent'], ['Elevation', 'none; a host card may not raise itself above the transcript']]))}`) +
    stage('host-card', 'host-injected card in the frame', () => item('custom widget · AgentCardFrame', AK.lane(AK.hostCard()), 460), { fourUp: true }));

  /* ---------- 6 · confirmation ---------------------------------------------------- */
  const confirmSec = section('c-confirm', 'Component · 6', 'Confirmation card',
    'The one place the kit raises its voice. The card is built to be read in a glance, impossible to confuse with a message, and impossible to mistake for resolved once it is. Hierarchy: <b>who/what</b> (title) → <b>what you are agreeing to</b> (consequence) → <b>what will happen</b> → <b>proposed values</b> → decision.',
    AK.note('Safety boundary', '<p>Title, consequence line and “what will happen” come from the host’s tool registration, not from the model. The model supplies only argument <i>values</i>, which are rendered as inert, bidi-isolated text under a label saying so. Approve exists only as this card’s filled button, so model text cannot spoof it.</p>', 'safety') +
    stage('confirm-tiers', 'severity tiers · pending (press Approve or Reject)', () =>
      ['read', 'change', 'critical'].map((tier) => item(tier === 'read' ? 'tier · read' : tier === 'change' ? 'tier · change (v1 default)' : 'tier · critical', `<div class="ak-lane pad">${AK.confirm({ tier, id: 'confirm-' + tier })}</div>`, 400)).join(''), { fourUp: true }) +
    stage('confirm-resolved', 'after resolution · the card persists, controls disabled', () =>
      [['approved', 'change'], ['rejected', 'change'], ['notapproved', 'critical'], ['failed', 'critical']].map((s) => item(s[0] + ' · ' + s[1], `<div class="ak-lane pad">${AK.confirm({ tier: s[1], state: s[0], id: 'confirm-' + s[0] })}</div>`, 400)).join(''), { fourUp: true }) +
    stage('confirm-values', 'long values · collapsed and expanded', () =>
      item('collapsed (default)', `<div class="ak-lane pad">${AK.confirm({ tier: 'critical', id: 'confirm-collapsed' })}</div>`, 420) +
      item('expanded', `<div class="ak-lane pad">${AK.confirm({ tier: 'critical', expanded: true, id: 'confirm-expanded' })}</div>`, 420), { fourUp: false }) +
    stage('confirm-block', 'confirmation block · options', () =>
      item('default container', `<div class="ak-lane pad">${AK.confirm({ tier: 'change', id: 'confirm-block-default' })}</div>`, 400) +
      item('background, border, radius, padding', `<div class="ak-lane pad">${AK.confirm({ tier: 'change', id: 'confirm-block-styled', style: '--ak-confirm-bg: var(--md-primary-container); border: 1px solid var(--md-primary); border-radius: 8px;' })}</div>`, 400) +
      item('no container', `<div class="ak-lane pad">${AK.confirm({ tier: 'change', id: 'confirm-block-plain', plain: true })}</div>`, 400), { fourUp: true }) +
    stage('confirm-layouts', 'button arrangements · side by side, stacked, full width', () =>
      ['side-by-side', 'stacked', 'full-width'].map((layout) => item(layout, `<div class="ak-lane pad" style="max-width:360px">${AK.confirm({ tier: 'change', layout, id: 'confirm-layout-' + layout })}</div>`, 380)).join(''), { fourUp: true }) +
    AK.cols(
      table(['Tier', 'When (proposed)', 'Visual weight', 'Friction'], [
        ['Read', 'reads data, nothing leaves the device', 'quiet header, secondaryContainer chip “Reads data”', 'none'],
        ['Change <i>(v1: all cards)</i>', 'writes, sends, creates, deletes recoverable', 'tertiaryContainer chip “Makes changes”', 'none'],
        ['Critical', 'spends money or cannot be undone', 'errorContainer header · solid error chip “Spends money” · 18/26 semibold consequence', 'v2: hold-to-approve (not in v1)']
      ]),
      table(['String', 'Source', 'Rendered as'], [
        ['Title · consequence · what will happen', '<span class="tag ok">host tool metadata</span> localized', 'text styles above'],
        ['Argument labels', '<span class="tag ok">host tool metadata</span>', 'caption'],
        ['Argument values', '<span class="tag bad">model-proposed</span>', 'plain mono text · dir=auto · 2-line clamp + “Show full values”'],
        ['Approve · Reject · status words', '<span class="tag">kit l10n</span>', 'button / chip'],
        ['“Values proposed by the assistant”', '<span class="tag">kit l10n</span>', 'caption above the list']
      ])
    ) +
    cols(
      spec('Anatomy (dp)', [
        ['Container', 'radius 20 · confirmationBlock (default surfaceContainerLow) · no border by default (borderColor adds 1 dp) · elevation 1 while pending → flat when resolved'],
        ['Block options', 'background, borderColor, borderRadius, padding and “no container” (no background, border or shadow; content stays put)'],
        ['Header', '16/16/12 · 40 dp icon tile (shield-check; shield-alert for critical) · status chip + tier chip (28 tall) · title 18/24 w500'],
        ['Consequence', 'messageStyle w500 16/24 (critical: 18/26 w600)'],
        ['What will happen', 'caption label + bodyMedium 14/20'],
        ['Arguments', 'radius 12 code-tinted block · key (caption) / value (mono 13/20) rows, 34/66 split · clamp 2 lines · 48 dp “Show full values”'],
        ['Actions', 'Approve (filled, check icon) then Reject (outlined) · accept first in reading direction · 48 tall · min 128 wide · wraps/stacks below 440 dp'],
        ['Buttons', 'confirmationButtons: accept + reject ButtonStyle, kit owns text, order and decision; builders not applied; 48 × 48 touch area'],
        ['Arrangements', 'side by side (default) · stacked (natural width, start side) · full width (equal share of the row)']
      ]),
      table(['State', 'Chip', 'Controls', 'Container'], [
        ['Pending', 'primaryContainer · pulsing dot · “Needs your approval”', 'enabled', 'elevation 1'],
        ['Approved', 'solid primary · check', 'disabled', 'flat'],
        ['Rejected', 'surfaceContainerHighest · close', 'disabled', 'flat'],
        ['Not approved', 'outlined · clock (no decision was made: superseded, expired, session ended)', 'disabled', 'flat'],
        ['Failed', 'errorContainer · error (approved, but the action failed)', 'disabled', 'flat']
      ])
    ) +
    AK.note('Resolution motion', '<p>Chip cross-fades and rises 4 dp over 300 ms (<code>emphasizedDecelerate</code>) inside a fixed-width grid cell, so nothing reflows; the shadow drops to 0, buttons fade to the disabled tone. With <b>disableAnimations</b> all of that happens in one frame. Focus moves to the card title and the chip announces its text politely.</p>'));

  /* ---------- 7 · status ------------------------------------------------------------ */
  const oldBanner = () => `<div style="border-radius:12px;overflow:hidden;background:var(--md-error);color:var(--md-on-error);padding:14px 16px;font:500 14px/20px var(--ak-font);display:flex;justify-content:space-between;gap:12px"><span>${esc(t('msgError'))}</span><span style="text-decoration:underline">${esc(t('retry'))}</span></div>`;
  const statusSec = section('c-status', 'Component · 7', 'Status &amp; phase indication',
    'The solid full-width banner is retired. Presence is inline (dots, caret, action row, card chip) and costs no layout. Only the states that need the user — an error with Retry, an exhausted budget, a signed-out session — get the <b>status strip</b>, a compact floating pill that borrows the quick-reply slot.',
    stage('strips', 'status strip · three tones', () =>
      item('error + Retry · assertive', AK.lane(AK.strip('error')), 400) +
      item('budget exhausted · polite', AK.lane(AK.strip('budget')), 400) +
      item('signed out · polite', AK.lane(AK.strip('auth')), 400) +
      item('signed out + optional host action (v1.1)', AK.lane(AK.strip('auth', { action: true })), 400), { fourUp: true }) +
    stage('banner-compare', 'before / after', () =>
      item('retired · full-width solid banner permanently reserving a row', `<div class="pad" style="padding:12px">${oldBanner()}</div>`, 400) +
      item('now · pill, elevation 1, only while needed, shares the quick-reply slot', AK.lane(AK.strip('error')), 400), { fourUp: false }) +
    stage('status-row', 'status row · thinking, responding, running, waiting', () =>
      ['thinking', 'responding', 'running', 'waiting'].map((state) => item(state, `<div class="ak-lane pad">${AK.presence(state)}</div>`, 400)).join('') +
      item('custom running / waiting colors + radius', `<div class="ak-lane pad" style="--ak-status-running-bg: var(--md-tertiary-container); --ak-status-waiting-bg: var(--md-secondary-container); --ak-status-waiting-fg: var(--md-on-secondary-container); --ak-r-status-row: 14px;">${AK.presence('running')} ${AK.presence('waiting')}</div>`, 400), { fourUp: true }) +
    table(['Phase', 'Inline presence (transcript)', 'Dock', 'Composer', 'Quick replies', 'Live region (copy)'], [
      ['Idle', '—', 'quick replies', 'Send disabled until text', 'enabled', '—'],
      ['Thinking', 'typing dots in an assistant bubble', 'chips (disabled)', 'Stop', 'disabled', 'polite · “Thinking…”'],
      ['Responding', 'streaming text + caret', 'chips (disabled)', 'Stop', 'disabled', 'polite · “Responding…” then completion'],
      ['Running action', 'action row: shimmer + spinner', 'chips (disabled)', 'Stop', 'disabled', 'polite · “Running an action…”'],
      ['Awaiting confirmation', 'confirmation card, chip “Needs your approval”', 'chips (disabled)', 'enabled (frozen behaviour)', 'disabled', 'polite · “Waiting for your approval”'],
      ['Error', 'last bubble gets “Incomplete” marker', 'status strip + Retry', 'keeps the draft', '(replaced)', 'assertive · full sentence'],
      ['Budget exhausted', '—', 'status strip', 'locked · Send hidden', '(replaced)', 'polite · full sentence'],
      ['Signed out', '—', 'status strip', 'locked · Send hidden', '(replaced)', 'polite · full sentence']
    ]) +
    cols(
      spec('Status strip', [
        ['Size', 'min 56 dp · radius 16 · start 16 / end 4 · margin-bottom 8 · max 3 lines'],
        ['Surface', 'error: errorContainer · budget: tertiaryContainer · signed-out: secondaryContainer · neutral: surfaceContainerHighest'],
        ['Action', 'text-style outlined button, 48 × 48 min, same foreground as the message (never changes on hover)'],
        ['Enter', 'fade + 10 dp rise, 200 ms emphasizedDecelerate · exit 150 ms accelerate'],
        ['Dismiss', 'error clears on Retry or next send; budget / signed-out clear when the host state changes'],
        ['Transient toasts', 'same pill, auto-dismiss 4 s, no action — only for confirmations like “Copied”']
      ]),
      spec('Status row settings', [
        ['Running surface', 'statusRunningSurface · default primary · also the held finished line'],
        ['Waiting surface', 'statusWaitingSurface · default onSurface 22% over surfaceContainerLow'],
        ['Waiting text', 'statusWaitingOn · default labelStyle color, then onSurface · label and dots'],
        ['Corner radius', 'statusRowBorderRadius · one value for thinking, responding, running and waiting · default 0 (square) · content not clipped'],
        ['Not changed by', 'any actionBlock, confirmationBlock or confirmationButtons setting'],
        ['Strips', 'error, budget and sign-in strips keep their own tokens and radius']
      ]),
      rules([
        '<b>Copy is one self-contained sentence</b>, safe to be read out of context by a screen reader.',
        '<b>The strip never stacks.</b> If two conditions are true, the most blocking one wins: signed out › budget › error.',
        '<b>Inline presence is decoration over semantics.</b> The typing bubble and caret are excluded from the semantics tree; the live region carries the phase.'
      ])
    ));

  /* ---------- 8 · composer ----------------------------------------------------------- */
  const composerSec = section('c-composer', 'Component · 8', 'Composer',
    'A filled, pill-radius field with one primary affordance. Send and Stop occupy the same 48 dp slot and cross-fade, so the field never shifts when a run starts. Send is hidden — not just disabled — when the budget is gone.',
    stage('composer', 'composer · states (the first field is live: type to enable Send)', () =>
      item('empty → type to enable', comp(), 400) +
      item('ready', comp({ value: t('u2') }), 400) +
      item('multi-line (max 6 lines, then scrolls)', comp({ value: t('a1'), rows: 4 }), 400) +
      item('running · Stop (same slot)', comp({ state: 'running', value: '' }), 400) +
      item('budget exhausted · Send hidden', comp({ locked: 'budget' }), 400) +
      item('signed out · locked', comp({ locked: 'auth' }), 400) +
      item('desktop · keyboard affordance', comp({ value: t('u2'), kbd: true }), 400) +
      item('usage · 62% left', comp({ usage: { left: 62, label: t('usageLeftUntil', { percent: 62, time: t('t2') }) } }), 400) +
      item('usage · near the limit', comp({ usage: { left: 18, label: t('usageLeftUntil', { percent: 18, time: t('t2') }) } }), 400) +
      item('usage · 0% left', comp({ usage: { left: 0, label: t('usageLeftUntil', { percent: 0, time: t('t2') }) } }), 400) +
      item('usage · bubble under 24 h (open)', comp({ usage: { left: 62, label: t('usageLeftUntil', { percent: 62, time: t('t2') }), text: t('usageLeftIn', { percent: 62, time: t('durationHoursMinutes', { hours: 1, minutes: 20 }) }), open: true } }), 400) +
      item('usage · bubble from 24 h (open)', comp({ usage: { left: 38, label: t('usageLeftUntil', { percent: 38, time: 'Jan 2, 3:00 PM' }), text: t('usageLeftUntil', { percent: 38, time: 'Jan 2, 3:00 PM' }), open: true } }), 400) +
      item('usage · RTL (open)', AK.withLocale('ar', () => AK.themeWrap(
        comp({
          value: t('u2'),
          usage: {
            left: 62,
            label: t('usageLeftUntil', { percent: 62, time: t('t2') }),
            text: t('usageLeftIn', { percent: 62, time: t('durationMinutes', { minutes: 45 }) }),
            open: true
          }
        }),
        { scheme: AK.state.scheme, mode: AK.state.mode, label: 'RTL · العربية' }
      )), 400), {
      fourUp: true,
      actions: [{ label: 'Toggle Send ⇄ Stop', fn: (st) => st.querySelectorAll('.ak-send').forEach((b) => { if (b.dataset.state === 'hidden') return; const run = b.dataset.state !== 'running'; b.dataset.state = run ? 'running' : 'ready'; b.disabled = false; b.setAttribute('aria-label', run ? t('stop') : t('send')); b.title = b.getAttribute('aria-label'); }) }],
      after: (st) => st.querySelectorAll('.ak-send').forEach((b) => { b.title = b.getAttribute('aria-label'); })
    }) +
    cols(
      spec('Anatomy', [
        ['Field', 'filled surfaceContainerHigh · radius 28 · min 56 · start padding 20 · no underline'],
        ['Focus', 'inset 2 dp primary ring (replaces the fill border) · 150 ms standard'],
        ['Text', 'messageStyle · placeholder onSurfaceVariant (AA) · grows to 6 lines then scrolls'],
        ['Send slot', '48 × 48 hit, 40 dp disc, 4 dp inset · primary / onPrimary · arrow-up 22'],
        ['Stop', 'inverseSurface disc / onInverseSurface · filled square 16 · same slot'],
        ['Swap', 'AnimatedSwitcher 150 ms, opacity + scale .8 + 30° twist; both children are Positioned inside a fixed 40 × 40 SizedBox'],
        ['Disabled Send', 'onSurface 12% fill · 38% glyph · not focusable'],
        ['Usage ring', 'optional · ~20 dp ring in a 48 dp target at the end side level with Send, beside any end icon · share left from the top clockwise, mirrored in RTL · fill primary 3 dp · track outline 1.5 dp · no number inside · field height unchanged'],
        ['Usage bubble', 'tap, hover or keyboard · above the field · moves nothing, field keeps focus · closes after 5 s or on a tap elsewhere · under 24 h shows usageLeftIn with rounded-up minutes, from 24 h usageLeftUntil with a date and time']
      ]),
      table(['State', 'Field', 'Send slot', 'Placeholder'], [
        ['Empty', 'enabled', 'disabled disc', '“Message”'],
        ['Ready', 'enabled', 'primary disc', '—'],
        ['Running', 'enabled (draft kept)', 'Stop disc', '—'],
        ['Budget exhausted', 'locked, 55% fill + hairline', 'removed (display none)', '“Usage limit reached”'],
        ['Signed out', 'locked', 'removed', '“Sign in to chat”']
      ])
    ) +
    AK.note('Keyboard', '<p>Phones: <code>TextInputAction.send</code>, newline via the return key is multiline-aware per platform. Desktop / hardware keyboard: Enter sends, Shift+Enter inserts a newline (<code>CallbackShortcuts</code>), and a one-line caption under the field shows both keycaps (<code>kbd</code> chips, 11 dp mono). The caption is excluded from semantics — the shortcuts are announced by the Send button’s tooltip (“Send  ↵”).</p>'));

  /* ---------- 9 · chips ----------------------------------------------------------------- */
  const chipsSec = section('c-chips', 'Component · 9', 'Quick replies',
    'Stadium chips on a horizontally scrolling row. Outlined, never filled, so they cannot be mistaken for Approve or Send. They are disabled — not removed — while a run is active, so the row does not jump.',
    stage('chips', 'quick-reply chips', () =>
      item('enabled · with icons', `<div class="ak-dock pad" style="padding:12px 12px 8px"><div class="ak-lane">${AK.chips({ icons: true })}</div></div>`, 400) +
      item('enabled · text only', `<div class="ak-dock pad" style="padding:12px 12px 8px"><div class="ak-lane">${AK.chips()}</div></div>`, 400) +
      item('disabled during a run', `<div class="ak-dock pad" style="padding:12px 12px 8px"><div class="ak-lane">${AK.chips({ disabled: true, icons: true })}</div></div>`, 400) +
      item('waiting on a chip', `<div class="ak-dock pad" style="padding:12px 12px 8px"><div class="ak-lane">${AK.chips({ waiting: 1, icons: true })}</div></div>`, 400), { fourUp: true }) +
    cols(
      spec('Chip', [
        ['Size', '40 dp tall · radius 999 · h16 (with icon: start 12) · 4 dp invisible slop above/below = 48 hit'],
        ['Style', '1 dp outlineVariant · transparent fill · labelLarge · onSurface · icon 18 primary'],
        ['States', 'hover onSurface 8% · pressed 12% · disabled: border 12%, label 38% · waiting: disabled style, 18 dp primary spinner in the icon position (also without an icon), all chips disabled, static ¾ ring under reduced motion'],
        ['Max width', '260 dp, ellipsis + tooltip with the full label'],
        ['Scroll', 'start-aligned to the composer edge, 8 dp gap, no scrollbar, end fade 32 dp (mirrors in RTL)']
      ]),
      rules([
        '<b>Disabled is visible, not hidden:</b> the row keeps its height through every run, so the composer never moves.',
        '<b>Optional icons</b> come from the host; when present they are primary-tinted so the row gains a scheme accent without adding a filled surface.',
        '<b>A waiting chip</b> keeps the disabled style and shows an 18 dp primary spinner in the icon position (also without an icon); under reduced motion it is a static ¾ ring, and every chip is disabled until the check answers.',
        '<b>Long labels</b> (German) ellipsize at 260 dp rather than wrapping — a two-line chip breaks the row rhythm.'
      ])
    ));

  /* ---------- 10 · empty -------------------------------------------------------------------- */
  const emptySec = section('c-empty', 'Component · 10', 'Empty state — the brand moment',
    'The single decorative flourish in the kit: an abstract halo built from the host scheme’s primary, tertiary and secondary containers around a spark. No illustration, no text in an image, and no colour of its own — it is literally the host’s palette, drawn. Starters are optional host prompts.',
    stage('empty', 'empty state · phone', () => AK.viewport(AK.shell({ empty: true, lane: AK.empty(), composer: AK.composer(), dock: '' }), { id: 'empty-phone' }), { fourUp: true }) +
    stage('empty-schemes', 'one graphic, five host schemes (follows light / dark)', () => ['baseline', 'teal', 'amber', 'slate', 'mono'].map((s) =>
      `<div style="flex:1 1 180px;min-width:0">${AK.themeWrap(`<div class="ak-lane">${AK.empty({ starters: false }).replace('<h3>', '<h3 style="font-size:18px;line-height:24px">')}</div>`, { scheme: s, mode: AK.state.mode, followMode: true, label: s })}</div>`).join(''), { fourUp: false }) +
    cols(
      spec('Anatomy', [
        ['Halo', '148 dp · three morphing blobs (primaryContainer, tertiaryContainer 88%, secondaryContainer 92%) + 1 dp onSurface 9% contour on each'],
        ['Core', '60 dp surface disc · elevation 1 · spark glyph 28 · primary'],
        ['Title', 'headlineSmall 24/32 w500 · balanced · max 20ch'],
        ['Body', 'bodyMedium · onSurfaceVariant · max 36ch'],
        ['Starters', 'up to 4 · 56 dp min · radius 16 · surfaceContainerLow + hairline · 32 dp tone tile · 2 columns ≥ 440 dp, else 1'],
        ['Entry', 'fade + rise 300 ms emphasizedDecelerate · blobs drift 9–14 s (static when disableAnimations)']
      ]),
      rules([
        '<b>Degrades by design.</b> In Mono the three containers are identical, so the 1 dp contour lines carry the form — it reads as topographic rings rather than a blank disc.',
        '<b>Host-replaceable:</b> the graphic is a builder slot; an app can supply its own mark and keep the title/body/starters.',
        '<b>Starters are prompts, not buttons:</b> tapping one behaves exactly like typing it and pressing Send.'
      ])
    ));

  /* ---------- 11 · notices ---------------------------------------------------------------------- */
  const noticesSec = section('c-notices', 'Component · 11', 'Inline notices',
    'Step limit reached and Reply stopped are transcript-level facts, not part of one message. They are centred hairline-ruled captions — visible, but quieter than any bubble — so they read as punctuation in the conversation.',
    stage('notices', 'notices · transcript-level meta rows', () => `<div class="item" style="flex-basis:440px;max-width:480px"><div class="ak-lane pad">
      ${AK.group('user', [t('u1')])}
      ${AK.group('assistant', [{ text: t('streamTxt').slice(0, 60) + '…' }], { marker: 'stopped' })}
      ${AK.notice('stopped')}
      ${AK.group('assistant', [t('a2')], { time: t('t2') })}
      ${AK.notice('step')}</div></div>`, { fourUp: true }) +
    cols(
      rules([
        '<b>Notice ≠ marker.</b> A marker belongs to one bubble (left-aligned capsule beneath it). A notice belongs to the conversation (centred, ruled, no fill).',
        '<b>Type:</b> captionStyle 12/16, onSurfaceVariant, 16 dp icon; rules are 1 dp outlineVariant. Contrast AA, no emphasis.',
        '<b>Wrapping:</b> text is capped at 80% of the lane and centred; rules shrink to a 24 dp minimum.'
      ]),
      spec('Semantics', [['Role', 'Semantics(label: …) read in transcript order'], ['Live region', 'none — the preceding state change already announced it'], ['Interactive', 'no']])
    ));

  AK.buildComponents = () => {
    document.getElementById('c-root').innerHTML = shellSec + transcriptSec + bubblesSec + markersSec + actionsSec + confirmSec + statusSec + composerSec + chipsSec + emptySec + noticesSec;
  };
})();
