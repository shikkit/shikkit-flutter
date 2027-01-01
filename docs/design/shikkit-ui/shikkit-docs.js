/* Page orchestration: controls, foundations widgets, token tables, contrast audit. */
(function () {
  const AK = window.AK, S = AK.state, esc = AK.esc;
  const $ = (s, r) => (r || document).querySelector(s);
  const SCHEMES = ['baseline', 'teal', 'amber', 'slate', 'mono'];

  /* ---------- state + theme ------------------------------------------------------- */
  // localStorage throws in sandboxed previews (opaque origin) — every access is guarded.
  const store = { get: () => { try { return localStorage.getItem('ak-doc-state'); } catch (e) { return null; } }, set: (v) => { try { localStorage.setItem('ak-doc-state', v); } catch (e) { /* ignore */ } } };
  const saved = store.get();
  try { Object.assign(S, JSON.parse(saved || '{}')); } catch (e) { /* ignore corrupt state */ }
  if (!saved && window.matchMedia && matchMedia('(prefers-reduced-motion: reduce)').matches) S.motion = 'reduced';
  if (!AK.locales[S.locale]) S.locale = 'en';

  function applyTheme() {
    const b = document.body;
    b.dataset.scheme = S.scheme; b.dataset.mode = S.mode; b.dataset.motion = S.motion;
    document.querySelectorAll('.ak-wrap').forEach((w) => {
      w.dataset.motion = S.motion;
      if (w.hasAttribute('data-follow')) { w.dataset.scheme = S.scheme; w.dataset.mode = S.mode; }
      else if (w.hasAttribute('data-follow-mode')) w.dataset.mode = S.mode;
    });
    document.querySelectorAll('.seg[data-ctl]').forEach((g) => g.querySelectorAll('button').forEach((bt) => bt.setAttribute('aria-pressed', String(S[g.dataset.ctl] === bt.dataset.v))));
    store.set(JSON.stringify(S));
    renderRoles(); renderContrast();
  }

  document.querySelector('.ctls').addEventListener('click', (e) => {
    const bt = e.target.closest('.seg[data-ctl] button'); if (!bt) return;
    const k = bt.parentElement.dataset.ctl; if (S[k] === bt.dataset.v) return;
    S[k] = bt.dataset.v;
    applyTheme();
    if (k === 'locale') renderAll();
    if (k === 'motion') { AK.renderStages(); }   // replay so loops/entries visibly switch
  });

  /* ---------- colour probes (resolved --md-* for every scheme × mode) ------------------ */
  const ROLES = ['primary', 'on-primary', 'primary-container', 'on-primary-container', 'secondary', 'on-secondary', 'secondary-container', 'on-secondary-container', 'tertiary', 'on-tertiary', 'tertiary-container', 'on-tertiary-container', 'error', 'on-error', 'error-container', 'on-error-container', 'surface', 'on-surface', 'on-surface-variant', 'surface-container-lowest', 'surface-container-low', 'surface-container', 'surface-container-high', 'surface-container-highest', 'outline', 'outline-variant', 'inverse-surface', 'on-inverse-surface'];
  const COLORS = {};
  function probe() {
    SCHEMES.forEach((s) => ['light', 'dark'].forEach((m) => {
      const el = document.createElement('div'); el.className = 'ak'; el.dataset.scheme = s; el.dataset.mode = m; el.style.display = 'none'; document.body.appendChild(el);
      const cs = getComputedStyle(el); COLORS[s + '/' + m] = {};
      ROLES.forEach((r) => { COLORS[s + '/' + m][r] = cs.getPropertyValue('--md-' + r).trim(); });
      el.remove();
    }));
  }
  const cur = () => COLORS[S.scheme + '/' + S.mode];

  /* ---------- colour role table ---------------------------------------------------------- */
  const ROLE_ROWS = [
    ['User bubble', 'userBubbleColor · userTextColor', 'primary / onPrimary', 'on-primary', 'primary'],
    ['Assistant bubble', 'assistantBubbleColor · assistantTextColor', 'surfaceContainerHigh / onSurface', 'on-surface', 'surface-container-high'],
    ['Action block · confirmation block', 'actionBlock.backgroundColor · confirmationBlock.backgroundColor', 'surfaceContainerLow / onSurface', 'on-surface', 'surface-container-low'],
    ['Approve · Send · running row', 'confirmationButtons.accept · statusRunningSurface', 'primary / onPrimary', 'on-primary', 'primary'],
    ['Reject · waiting row', 'confirmationButtons.reject · statusWaitingSurface', 'onSurface text · outline border · waiting: onSurface 22% over surfaceContainerLow', 'on-surface', 'surface-container-low'],
    ['Status waiting row text', 'statusWaitingOn <span class="tag new">old: labelStyle.color</span>', 'labelLarge text color onSurface', 'on-surface', 'surface-container-low'],
    ['Dots, caret, spinner', 'thinkingColor', 'primary (on the assistant bubble)', 'primary', 'surface-container-high'],
    ['Error strip · failed row', 'errorColor <span class="tag new">+ statusError*</span>', 'errorContainer / onErrorContainer', 'on-error-container', 'error-container'],
    ['Budget strip · incomplete marker', 'budgetColor <span class="tag new">+ statusBudget*</span>', 'tertiaryContainer / onTertiaryContainer', 'on-tertiary-container', 'tertiary-container'],
    ['Signed-out strip', '<span class="tag new">statusAuth*</span>', 'secondaryContainer / onSecondaryContainer', 'on-secondary-container', 'secondary-container'],
    ['Composer field', 'composerDecoration', 'surfaceContainerHigh · focus ring primary', 'on-surface', 'surface-container-high'],
    ['Action tile tone A / B / C', '<span class="tag new">actionToneColors</span>', 'primary- / secondary- / tertiaryContainer', 'on-primary-container', 'primary-container']
  ];
  function renderRoles() {
    const tb = $('#role-table tbody'); if (!tb) return; const c = cur();
    const sw = (r) => `<span class="swc"><i style="background:${c[r]}"></i><span class="mono">${c[r]}</span></span>`;
    tb.innerHTML = ROLE_ROWS.map((r) => `<tr><td>${r[0]}</td><td class="mono">${r[1]}</td><td class="dim">${r[2]}</td><td>${sw(r[3])}</td><td>${sw(r[4])}</td></tr>`).join('');
  }

  /* ---------- contrast audit ----------------------------------------------------------------- */
  function renderContrast() {
    const tb = $('#contrast-table tbody'); if (!tb || !window.AKContrast) return;
    const now = AKContrast.check((k) => cur()[k]);
    const worst = {};
    Object.keys(COLORS).forEach((key) => AKContrast.check((k) => COLORS[key][k]).forEach((r) => { if (!worst[r.name] || r.ratio < worst[r.name]) worst[r.name] = r.ratio; }));
    let fails = 0;
    tb.innerHTML = now.map((r) => {
      const w = worst[r.name]; const ok = w >= r.min; if (!ok) fails++;
      return `<tr><td>${esc(r.name)}</td><td class="mono">${r.min}:1</td><td class="mono">${r.ratio.toFixed(2)}:1</td><td class="mono">${w.toFixed(2)}:1</td><td><span class="tag ${ok ? 'ok' : 'bad'}">${ok ? 'pass' : 'fail'}</span></td></tr>`;
    }).join('') + `<tr><td colspan="5" class="dim">${now.length} pairs × ${Object.keys(COLORS).length} scheme/mode combinations · ${fails} failing</td></tr>`;
  }

  /* ---------- foundations widgets ---------------------------------------------------------------- */
  function typeScale() {
    const t = AK.t, el = $('#type-scale'); if (!el) return;
    const rows = [
      ['messageStyle', 'bodyLarge', t('a1'), 'var(--ak-message-size)/var(--ak-message-line)', '400', 'var(--ak-message-track)', '16/24 · w400 · +0.5 (RTL 0)'],
      ['titleStyle', 'titleMedium+ · new', t('xTitle'), 'var(--ak-title-size)/var(--ak-title-line)', '500', '0', '18/24 · w500'],
      ['labelStyle', 'labelLarge', t('ctaAccept') + ' · ' + t('more'), 'var(--ak-label-size)/var(--ak-label-line)', '500', 'var(--ak-label-track)', '14/20 · w500 · +0.1'],
      ['bodyStyle', 'bodyMedium · new', t('cWhat'), 'var(--ak-body-size)/var(--ak-body-line)', '400', 'var(--ak-body-track)', '14/20 · w400 · +0.25'],
      ['captionStyle', 'bodySmall', t('today') + ' · ' + t('t1') + ' — ' + t('lFrom'), 'var(--ak-caption-size)/var(--ak-caption-line)', '400', 'var(--ak-caption-track)', '12/16 · w400 · +0.4'],
      ['codeStyle', 'monospace · new', t('vPay') + ' · ' + t('vFare'), 'var(--ak-code-size)/var(--ak-code-line)', '400', '0', '13/20 · mono'],
      ['emptyTitleStyle', 'headlineSmall · new', t('emptyTitle'), 'var(--ak-hero-size)/var(--ak-hero-line)', '500', '0', '24/32 · w500']
    ];
    el.innerHTML = rows.map((r) => `<div class="type-row"><span class="k">${r[0]}<br><span style="opacity:.8">${r[1]}</span></span><span style="font:${r[4]} ${r[3]} ${r[1].includes('mono') ? 'var(--ak-mono)' : 'var(--ak-font)'};letter-spacing:${r[5]}">${esc(r[2])}</span><span class="v">${r[6]}</span></div>`).join('');
  }

  function spacing() {
    const el = $('#space-bars'); if (!el) return;
    el.innerHTML = [[1, 4], [2, 8], [3, 12], [4, 16], [5, 20], [6, 24], [8, 32]].map((s) => `<div class="space-bar"><span>sp-${s[0]} · ${s[1]}</span><i style="width:${s[1] * 8}px"></i></div>`).join('');
  }

  function shapes() {
    const el = $('#shape-grid'); if (!el) return;
    const S1 = [
      ['Bubble', 'bubbleShape', '20 · tail 6', '132px', '56px', '20px 20px 6px 20px'], ['Card', 'actionBlock.borderColor · actionBlock.borderRadius', '16 + 1 dp hairline', '132px', '56px', '16px'],
      ['Confirmation', 'confirmationBlock.borderRadius', '20', '132px', '56px', '20px'], ['Chip', 'chipShape', 'stadium', '132px', '40px', '999px'],
      ['Composer', 'composerDecoration', '28 · min height 56', '150px', '56px', '28px'], ['Status strip', 'statusShape (new)', '16', '132px', '56px', '16px'],
      ['Status row', 'statusRowBorderRadius', '0 (default)', '132px', '40px', '0px'],
      ['Action tile', 'actionTileShape (new)', '10', '48px', '48px', '10px'], ['Nested block', 'args · detail', '12', '132px', '48px', '12px']
    ];
    el.innerHTML = S1.map((s) => `<div class="shape"><div class="ex"><div style="width:${s[3]};height:${s[4]};border-radius:${s[5]}">${s[2].split(' ')[0]}</div></div><b>${s[0]}</b><span>${s[1]} · ${s[2]}</span></div>`).join('');
  }

  const CURVES = [
    ['emphasizedDecelerate', '.05,.7,.1,1', 'Easing.emphasizedDecelerate', 'entries: rows, strip, pill, card state'],
    ['emphasizedAccelerate', '.3,0,.8,.15', 'Easing.emphasizedAccelerate', 'exits: pill out, strip out'],
    ['standard', '.2,0,0,1', 'Easing.standard', 'crossfades, collapse, send ⇄ stop'],
    ['linear', '0,0,1,1', 'Curves.linear', 'shimmer, spinner']
  ];
  function curves() {
    const el = $('#curves'); if (!el) return;
    el.innerHTML = CURVES.map((c) => {
      const [x1, y1, x2, y2] = c[1].split(',').map(Number);
      const d = `M0,60 C${x1 * 100},${60 - y1 * 60} ${x2 * 100},${60 - y2 * 60} 100,0`;
      return `<div class="curve"><b>${c[0]}</b><svg class="plot" viewBox="-4 -4 108 68" aria-hidden="true"><rect class="gd" x="0" y="0" width="100" height="60"/><path class="gd" d="M0,60 L100,0" stroke-dasharray="3 3"/><path class="ln" d="${d}"/></svg><code>cubic-bezier(${c[1]}) · ${c[2]}</code><span style="font-size:13px;line-height:18px;color:var(--md-on-surface-variant)">${c[3]}</span><div class="track"><i class="ball" style="--c:cubic-bezier(${c[1]})"></i></div><button class="mini" data-curve style="align-self:flex-start">Run curve</button></div>`;
    }).join('');
    el.addEventListener('click', (e) => { const b = e.target.closest('[data-curve]'); if (!b) return; const ball = b.parentElement.querySelector('.ball'); ball.classList.remove('go'); void ball.offsetWidth; ball.classList.add('go'); });
  }

  const ICONS = [['arrow-up', 'arrow_upward_rounded'], ['stop', 'stop_rounded'], ['arrow-down', 'arrow_downward_rounded'], ['check', 'check_rounded'], ['close', 'close_rounded'], ['block', 'block_rounded'], ['error', 'error_outline_rounded'], ['warning', 'warning_amber_rounded'], ['info', 'info_outline_rounded'], ['refresh', 'refresh_rounded'], ['chevron-down', 'expand_more_rounded'], ['clock', 'schedule_rounded'], ['stop-circle', 'stop_circle_outlined'], ['ellipsis', 'more_horiz_rounded'], ['spark', 'auto_awesome_rounded'], ['shield-check', 'verified_user_outlined'], ['shield-alert', 'gpp_maybe_outlined'], ['eye', 'visibility_outlined'], ['edit', 'edit_outlined'], ['card', 'credit_card_rounded'], ['wallet', 'account_balance_wallet_outlined'], ['lock', 'lock_outline_rounded'], ['list', 'checklist_rounded'], ['search', 'search_rounded'], ['calendar', 'calendar_today_rounded'], ['mail', 'mail_outline_rounded'], ['train', 'train_outlined'], ['return', 'keyboard_return_rounded']];
  function icons() {
    const el = $('#icon-grid'); if (!el) return;
    el.innerHTML = ICONS.map((i) => `<div class="icon-cell"><svg aria-hidden="true"><use href="#i-${i[0]}"/></svg><span>Icons.${i[1]}</span></div>`).join('');
  }

  /* ---------- token tables ------------------------------------------------------------------------- */
  const MAP = [
    ['userBubbleColor', 'cs.primary', '--ak-user-bubble', 'user bubble'],
    ['userTextColor', 'cs.onPrimary', '--ak-user-text', 'user bubble text'],
    ['assistantBubbleColor', 'cs.surfaceContainerHigh', '--ak-assistant-bubble', 'assistant bubble, composer fill'],
    ['assistantTextColor', 'cs.onSurface', '--ak-assistant-text', 'assistant text'],
    ['actionBlock.backgroundColor / confirmationBlock.backgroundColor', 'cs.surfaceContainerLow', '--ak-card', 'chain, confirmation, host frame, starters'],
    ['confirmationButtons.accept / statusRunningSurface', 'cs.primary · on: cs.onPrimary', '--ak-accept · --ak-on-accept', 'Approve button, Send disc'],
    ['confirmationButtons.reject / statusWaitingSurface', 'cs.onSurface · outline: cs.outline', '--ak-reject · --ak-reject-outline', 'Reject button'],
    ['thinkingColor', 'cs.primary', '--ak-thinking', 'typing dots, caret, spinner, shimmer'],
    ['statusForegroundColor', 'cs.onSurface', '--ak-presence-fg', 'presence row label + dots (full-tone rows; awaiting-confirmation keeps labelStyle)'],
    ['errorColor', 'cs.error', '--ak-error', 'failed glyph, critical chip, error strip accents'],
    ['budgetColor', 'cs.tertiary (surfaces use tertiaryContainer)', '--ak-budget · --ak-status-budget-bg/fg', 'budget strip, “Incomplete” marker'],
    ['messageStyle', 'tt.bodyLarge · 16/24', '--ak-message-size/line/track', 'bubbles, consequence line, composer text'],
    ['labelStyle', 'tt.labelLarge · 14/20 w500', '--ak-label-size/line/track', 'buttons, chips, action labels, chain header'],
    ['captionStyle', 'tt.bodySmall · 12/16 · onSurfaceVariant', '--ak-caption-size/line/track', 'timestamps, markers, notices, arg keys'],
    ['bubbleShape', 'RoundedRectangleBorder(BorderRadiusDirectional 20); tail 6 derived', '--ak-r-bubble · --ak-r-tail', 'message bubbles'],
    ['actionBlock.borderRadius · actionBlock.borderColor', 'RoundedRectangleBorder(16, side: outlineVariant)', '--ak-r-card · --ak-hairline', 'chain, host frame, starters'],
    ['chipShape', 'StadiumBorder(side: outlineVariant)', '--ak-r-chip', 'quick replies, jump pill'],
    ['composerDecoration', 'InputDecoration(filled, surfaceContainerHigh, r28, focus 2 dp primary)', '--ak-field · --ak-r-field', 'composer'],
    ['padding', 'EdgeInsetsDirectional.symmetric(h16, v8) · wide h24', '--ak-pad-transcript', 'transcript'],
    ['gap', '12', '--ak-gap', 'between groups'],
    ['actionBlock', 'background surfaceContainerLow · side outlineVariant · radius 16 · padding 16/8/16/12 (restored row bottom 8)', '--ak-card · --ak-hairline · --ak-r-card · --ak-pad-action · --ak-pad-action-row', 'action groups, restored row, restored card'],
    ['confirmationBlock', 'background surfaceContainerLow · radius 20 · no border · padding 16/12', '--ak-confirm-bg · --ak-r-confirm · --ak-pad-card', 'confirmation card'],
    ['confirmationButtons', 'ButtonStyle accept + reject · layout sideBySide', '--ak-accept · --ak-reject · --ak-reject-outline', 'confirmation buttons; stacked / fullWidth arrangements'],
    ['statusRunningSurface', 'cs.primary', '--ak-status-running-bg', 'running status row, held finished line'],
    ['statusWaitingSurface', 'cs.onSurface 22% over cs.surfaceContainerLow', '--ak-status-waiting-bg', 'waiting status row'],
    ['statusWaitingOn', 'labelStyle.color, else onSurface', '--ak-status-waiting-fg', 'waiting status row label + dots'],
    ['statusRowBorderRadius', 'BorderRadius.zero', '--ak-r-status-row', 'thinking, responding, running, waiting rows']
  ];
  const ADD = [
    ['Colour', 'statusErrorSurface / statusErrorOn', 'errorContainer / onErrorContainer', 'v1', 'replaces the solid banner with a container pair that is AA in every scheme'],
    ['Colour', 'statusBudgetSurface / statusBudgetOn', 'tertiaryContainer / onTertiaryContainer', 'v1', 'budget strip + Incomplete marker'],
    ['Colour', 'statusAuthSurface / statusAuthOn', 'secondaryContainer / onSecondaryContainer', 'v1', 'signed-out strip'],
    ['Colour', 'statusNeutralSurface / statusNeutralOn', 'surfaceContainerHighest / onSurface', 'v1.1', 'transient toasts'],
    ['Colour', 'hairlineColor', 'outlineVariant', 'v1', 'one border colour for cards, chips, notices, dividers'],
    ['Colour', 'actionToneColors', '[primary, secondary, tertiary] container pairs', 'v1', 'icon-derived variety in action chains'],
    ['Colour', 'avatarBackground / avatarForeground', 'surfaceContainerHighest / primary', 'v1', 'assistant avatar'],
    ['Colour', 'codeBackground', 'surfaceContainer', 'v1', 'arguments block, action detail'],
    ['Colour', 'jumpSurface / jumpOn', 'surfaceContainerHighest / onSurface', 'v1', 'jump-to-latest pill'],
    ['Colour', 'stateLayerOpacity', 'hover .10 · focus .12 · press .14', 'v1.1', 'consistent hover/press without changing foregrounds'],
    ['Shape', 'tailRadius', '6', 'v1', 'spine / tail corner on bubbles'],
    ['Shape', 'confirmationBlock.borderRadius', 'RoundedRectangleBorder(20)', 'v1', 'one notch above the action block = more gravity'],
    ['Shape', 'statusShape · actionTileShape', '16 · 10', 'v1', 'strip, action tiles'],
    ['Spacing', 'bubblePadding · confirmationBlock.padding · chipPadding', 'h16 v10 · h16 v12 · h16', 'v1', 'per-surface padding instead of one global value'],
    ['Spacing', 'composerPadding · statusPadding', 'fromLTRB(12,8,12,12) · start16 end4 v4', 'v1', 'dock and composer rhythm'],
    ['Spacing', 'tightGap', '2', 'v1', 'inside a time-group (gap stays 12 between groups)'],
    ['Spacing', 'maxContentWidth · bubbleMaxWidth', '720 · 560', 'v1', 'wide-screen clamping'],
    ['Elevation', 'confirmationElevation · statusElevation · jumpElevation · shadowColor', '1 · 1 · 2 · cs.shadow', 'v1', 'depth only for floating surfaces'],
    ['Avatar', 'showAvatar · avatarBuilder', 'true · spark glyph', 'v1.1', 'host-replaceable mark'],
    ['Typography', 'titleStyle · bodyStyle · codeStyle · emptyTitleStyle', 'titleMedium 18/24 w500 · bodyMedium · monospace 13/20 · headlineSmall', 'v1', 'card titles, descriptions, argument values, empty state'],
    ['Motion', 'motion: AgentChatMotion', 'fast 150 · base 200 · emphasis 300 · enter/exit/standard curves · typing 1200 · caret 600 · shimmer 1600', 'v1', 'durations and curves in one overridable object'],
    ['Motion', 'respectDisableAnimations', 'true', 'v1', 'escape hatch for hosts that manage reduced motion themselves'],
    ['Empty state', 'emptyGraphicBuilder', 'scheme halo', 'v1.1', 'brand slot; default needs no asset'],
    ['Confirmation', 'confirmationTierStyles (read · change · critical)', 'tokens defined; all cards render “change”', 'v2', 'wiring needs per-tool risk metadata'],
    ['Block', 'actionBlock', 'background surfaceContainerLow · border 1 dp · radius 16 · padding 8/16/12', '0.11.0', 'one setting for every action group, restored row and restored card; the earlier settings were removed in 0.13.0'],
    ['Block', 'confirmationBlock', 'background surfaceContainerLow · no border · radius 20 · padding 16/12', '0.11.0', 'styles only the confirmation card; transparent border removes it; no container removes background, border and shadow'],
    ['Buttons', 'confirmationButtons', 'today’s buttons · accept and reject ButtonStyle · sideBySide', '0.11.0', 'stacked and fullWidth arrangements; kit owns text, order and decision; builders not applied; 48×48 touch area'],
    ['Colour', 'statusRunningSurface · statusWaitingSurface · statusWaitingOn', 'cs.primary · cs.onSurface 22% over cs.surfaceContainerLow · labelStyle.color', '0.11.0', 'running strip and held line · waiting strip background and text'],
    ['Shape', 'statusRowBorderRadius', '0 (square)', '0.11.0', 'one corner radius for thinking, responding, running and waiting rows; strips untouched']
  ];
  function tables() {
    $('#map-table tbody').innerHTML = MAP.map((r) => `<tr><td class="mono">${r[0]}</td><td class="mono">${esc(r[1])}</td><td class="mono">${r[2]}</td><td class="dim">${r[3]}</td></tr>`).join('');
    const tag = (p) => `<span class="tag ${p === 'v1' || p === '0.11.0' ? 'new' : ''}">${p}</span>`;
    $('#add-table tbody').innerHTML = ADD.map((r) => `<tr><td>${r[0]}</td><td class="mono">${r[1]}</td><td class="mono dim">${esc(r[2])}</td><td>${tag(r[3])}</td><td class="dim">${r[4]}</td></tr>`).join('');
    const MO = [
      ['Row · user', 'new row while following', 'fade + 10 dp rise + scale .98→1 from bottom-end', '200 fade / 240 move · emphasizedDecelerate', 'rendered at rest, no transition'],
      ['Row · assistant', 'new row while following', 'same, origin bottom-start', 'same', 'same'],
      ['Row exit', 'row removed (rare)', 'fade out', '150 · emphasizedAccelerate', 'removed instantly'],
      ['Typing dots', 'thinking phase', '3 dots rise 3 dp and fade .4→1, 150 ms stagger', '1200 loop · standard', 'static dots at .45 / .7 / 1 opacity'],
      ['Dots → first token', 'first delta', 'cross-fade inside the same bubble', '120 · standard', 'swap'],
      ['Streaming caret', 'responding', 'opacity 1 ⇄ .08, blended not blinked', '600 alternate · easeInOut', 'solid caret'],
      ['Token fade', 'each delta chunk', 'chunk fades in', '160 · standard', 'none'],
      ['Action row · running', 'running state', 'label shimmer, tile breathing .72→1, spinner', '1600 · 1600 · 900 · linear', 'plain label, static ¾ ring, no breathing'],
      ['Action row · result', 'running → succeeded / failed', 'glyph cross-fade, failed tint fades in', '150 / 200 · standard', 'instant'],
      ['Chain · detail', 'toggle', 'height 0→auto (grid rows) + chevron 180°', '300 · standard / 200', 'instant'],
      ['Confirmation resolve', 'pending → resolved', 'status chip cross-fade + 4 dp rise; shadow → 0; buttons dim', '300 · emphasizedDecelerate', 'single frame, same final state'],
      ['Status strip', 'condition appears / clears', 'fade + 10 dp rise; exit fade', '200 decel / 150 accel', 'instant'],
      ['Dock swap', 'chips ⇄ strip', 'AnimatedSwitcher cross-fade + AnimatedSize', '200 · standard', 'instant'],
      ['Jump pill', 'scroll away / return', 'fade + rise + scale .92→1; scroll-to-bottom eases', '200 decel / 150 accel', 'instant; scroll jumps'],
      ['Send ⇄ Stop', 'run starts / ends', 'cross-fade + scale .8 + 30° twist inside a fixed 40 dp box', '150 · standard', 'opacity only'],
      ['Chip / button state layer', 'hover · press', 'state layer 10 / 14%', '100 · standard', 'colour only'],
      ['Empty state in', 'first build', 'fade + rise', '300 · emphasizedDecelerate', 'rendered at rest'],
      ['Halo drift', 'idle', 'blob radii morph + rotate 18–40°', '9–14 s alternate · easeInOut', 'static']
    ];
    $('#motion-table tbody').innerHTML = MO.map((r) => `<tr><td>${r[0]}</td><td class="dim">${r[1]}</td><td>${r[2]}</td><td class="mono">${r[3]}</td><td class="dim">${r[4]}</td></tr>`).join('');
  }

  /* ---------- hero + orchestration ----------------------------------------------------------------- */
  function hero() {
    const el = $('#hero-demo'); if (!el) return;
    el.innerHTML = AK.themeWrap(AK.viewport(AK.scene(), { id: 'hero-phone' }), { scheme: S.scheme, mode: S.mode, follow: true, cls: 'bare' });
    AK.stickBottom(el);
  }
  function renderAll() {
    document.documentElement.lang = 'en';
    AK.renderStages(); hero(); typeScale(); AK.renderPlayground(); applyTheme();
  }

  function spy() {
    const links = [...document.querySelectorAll('.side a')]; const map = new Map(links.map((a) => [a.getAttribute('href').slice(1), a]));
    if (!('IntersectionObserver' in window)) return;
    const io = new IntersectionObserver((es) => es.forEach((en) => { if (en.isIntersecting) { links.forEach((a) => a.removeAttribute('aria-current')); const a = map.get(en.target.id); if (a) { a.setAttribute('aria-current', 'true'); } } }), { rootMargin: '-20% 0px -70% 0px' });
    map.forEach((a, id) => { const s = document.getElementById(id); if (s) io.observe(s); });
  }

  const bar = document.querySelector('.topbar');
  const setBar = () => document.documentElement.style.setProperty('--topbar-h', (getComputedStyle(bar).position === 'sticky' ? bar.offsetHeight : 0) + 'px');
  if ('ResizeObserver' in window) new ResizeObserver(setBar).observe(bar); window.addEventListener('resize', setBar); setBar();

  AK.buildComponents(); AK.buildStates();
  probe(); spacing(); shapes(); curves(); icons(); tables();
  AK.bind(document.getElementById('main'));
  renderAll();
  AK.dedupeIds();
  spy();
})();
