/* Component builders — one function per kit widget. Pure HTML-string factories
   so the gallery, the 4-up theme matrix and the playground share one source. */
(function () {
  const AK = window.AK, t = AK.t, esc = AK.esc;
  let uid = 0;
  const ic = (n, cls) => `<svg class="ic ${cls || ''}" aria-hidden="true" focusable="false"><use href="#i-${n}"/></svg>`;
  AK.ic = ic;
  const toneOf = (name) => 'abc'[[...name].reduce((a, c) => a + c.charCodeAt(0), 0) % 3];
  AK.toneOf = toneOf;
  const paras = (s) => s.split('\n\n').map((p) => `<p>${esc(p)}</p>`).join('');

  /* ---- messages ---------------------------------------------------------- */
  AK.typing = (pos) => `<div class="ak-bubble pos-${pos || 'solo'} is-typing" role="status" aria-label="${esc(t('pThinking'))}" data-od-id="typing-indicator"><i class="ak-dot"></i><i class="ak-dot"></i><i class="ak-dot"></i></div>`;

  AK.bubble = function (it, pos) {
    if (typeof it === 'string') it = { text: it };
    if (it.typing) return AK.typing(pos);
    let inner = it.html != null ? it.html : paras(it.text || '');
    if (it.caret) inner = inner.replace(/<\/p>$/, '<i class="ak-caret" aria-hidden="true"></i></p>');
    return `<div class="ak-bubble pos-${pos}" ${it.caret ? 'aria-busy="true"' : ''}>${inner}</div>`;
  };

  AK.marker = (kind) => {
    const m = { stopped: ['stop-circle', 'mStopped'], incomplete: ['warning', 'mIncomplete'], truncated: ['ellipsis', 'mTruncated'] }[kind];
    return `<div class="ak-marker" data-kind="${kind}" role="note" data-od-id="marker-${kind}">${ic(m[0])}<span>${esc(t(m[1]))}</span></div>`;
  };

  AK.group = function (role, items, o) {
    o = o || {};
    const n = items.length;
    const bub = items.map((it, i) => AK.bubble(it, n === 1 ? 'solo' : i === 0 ? 'first' : i === n - 1 ? 'last' : 'mid')).join('');
    const av = role === 'assistant' ? `<span class="ak-avatar ${o.avatar === false ? 'is-ghost' : ''}" aria-hidden="true">${ic('spark')}</span>` : '';
    return `<div class="ak-group is-${role} ${o.enter ? 'ak-enter' : ''}" ${o.id ? `data-od-id="${o.id}"` : ''}>${av}<div class="ak-stack">${bub}${o.marker ? AK.marker(o.marker) : ''}${o.time ? `<div class="ak-meta">${esc(o.time)}</div>` : ''}</div></div>`;
  };
  AK.time = (label) => `<div class="ak-time">${esc(label)}</div>`;
  AK.notice = (kind) => `<div class="ak-notice" role="note" data-od-id="notice-${kind}"><span>${ic(kind === 'step' ? 'info' : 'stop-circle')}${esc(t(kind === 'step' ? 'nStep' : 'nStopped'))}</span></div>`;

  /* ---- action chain -------------------------------------------------------- */
  const ACT = {
    cal: ['calendar', 'aCal'], search: ['search', 'aSearch'], fares: ['list', 'aFares'], hold: ['lock', 'aHold'], mail: ['mail', 'aMail']
  };
  AK.act = (key, state, extra) => Object.assign({ icon: ACT[key][0], label: t(ACT[key][1]), state }, extra || {});

  AK.action = function (a) {
    const st = a.state;
    const cap = a.cap || (st === 'running' ? t('sRunning') : '');
    const stateWord = { running: 'sRunning', succeeded: 'sDone', failed: 'sFailed', declined: 'sDeclined' }[st];
    const hasCap = !!cap;
    const label = `<span class="ak-act-label">${esc(a.label)}</span>${hasCap ? `<span class="ak-act-cap">${esc(cap)}</span>` : `<span class="ak-vh">, ${esc(t(stateWord))}</span>`}`;
    const glyph = { running: '<i class="ak-spin" role="progressbar" aria-label="' + esc(t('sRunning')) + '"></i>', succeeded: ic('check'), failed: ic('error'), declined: ic('block') }[st];
    const main = a.detail
      ? `<button class="ak-act-hit ak-reset" aria-expanded="${a.open ? 'true' : 'false'}" data-ak="act">${label}</button>`
      : label;
    return `<div class="ak-act ${hasCap ? 'has-cap' : ''} ${a.open ? 'is-open' : ''}" data-state="${st}" data-tone="${a.tone || toneOf(a.icon)}" data-od-id="action-${esc(a.icon)}-${st}">
      <span class="ak-act-tile" aria-hidden="true">${ic(a.icon)}</span>
      <div class="ak-act-main">${main}</div>
      <span class="ak-act-end">${glyph}${a.detail ? ic('chevron-down', 'chev') : ''}</span>
      ${a.detail ? `<div class="ak-collapse"><div><div class="ak-act-detail">${esc(a.detail)}</div></div></div>` : ''}
    </div>`;
  };

  AK.chain = function (acts, o) {
    o = o || {};
    const c = (s) => acts.filter((a) => a.state === s).length;
    const title = o.live ? t('chainLive', { n: acts.length }) : t('chainTitle', { n: acts.length });
    const sum = o.live ? '' : t('chainSum', { a: c('succeeded'), b: c('failed'), c: c('declined') });
    return `<section class="ak-card ak-chain ${o.collapsed ? 'is-collapsed' : ''} ${o.plain ? 'is-no-container' : ''} ${o.enter ? 'ak-enter' : ''}" data-od-id="${o.id || 'action-chain'}" aria-label="${esc(title)}"${o.style ? ` style="${o.style}"` : ''}>
      <button class="ak-chain-head ak-reset" aria-expanded="${o.collapsed ? 'false' : 'true'}" data-ak="chain">${ic('list')}<span class="ak-chain-text"><span class="ak-chain-title">${esc(title)}</span>${sum ? `<span class="ak-chain-sum">${esc(sum)}</span>` : ''}</span>${ic('chevron-down', 'chev')}</button>
      <div class="ak-collapse"><div><div class="ak-chain-rows">${acts.map(AK.action).join('')}</div></div></div></section>`;
  };

  /* ---- blocks, status row --------------------------------------------------- */
  AK.actionBlock = (acts, o) => {
    o = o || {};
    const cls = ['ak-block', o.row ? 'is-row' : '', o.plain ? 'is-plain' : ''].filter(Boolean).join(' ');
    return `<section class="${cls}" data-od-id="${o.id || 'action-block'}"${o.style ? ` style="${o.style}"` : ''}>${acts.map(AK.action).join('')}</section>`;
  };

  AK.presence = function (state, text) {
    const s = state || 'thinking';
    const dots = '<i class="ak-dot"></i><i class="ak-dot"></i><i class="ak-dot"></i>';
    return `<div class="ak-presence" data-state="${s}" role="status" data-od-id="status-row-${s}">${dots}<span>${esc(text || t(s === 'waiting' ? 'pAwaiting' : s === 'running' ? 'pRunning' : s === 'responding' ? 'pResponding' : 'pThinking'))}</span></div>`;
  };

  AK.hostCard = () => `<section class="ak-card" data-od-id="host-custom-card" aria-label="${esc(t('hcTitle'))}"><div class="ak-host">
    <h5>${esc(t('hcTitle'))}</h5>
    <div class="ak-host-media" role="img" aria-label="${esc(t('hcMedia'))}">${esc(t('hcMedia'))}</div>
    ${[['hcOut', 'hcOutV'], ['hcBack', 'hcBackV'], ['hcSeat', 'hcSeatV'], ['hcBag', 'hcBagV'], ['hcTotal', 'hcTotalV']].map((r) => `<div class="ak-host-row"><span>${esc(t(r[0]))}</span><span>${esc(t(r[1]))}</span></div>`).join('')}
  </div></section>`;

  /* ---- confirmation ---------------------------------------------------------- */
  const TIER = {
    read:     { title: 'rTitle', cons: 'rCons', what: 'rWhat', tier: 'tRead',     tierIcon: 'eye',  icon: 'shield-check', args: [['kRange', 'vRange'], ['kScope', 'vScope']] },
    change:   { title: 'cTitle', cons: 'cCons', what: 'cWhat', tier: 'tChange',   tierIcon: 'edit', icon: 'shield-check', args: [['kTitle', 'vTitle'], ['kWhen', 'vWhen'], ['kGuest', 'vGuest']] },
    critical: { title: 'xTitle', cons: 'xCons', what: 'xWhat', tier: 'tCritical', tierIcon: 'card', icon: 'shield-alert', args: [['kRoute', 'vRoute'], ['kDep', 'vDep'], ['kFare', 'vFare'], ['kPay', 'vPay'], ['kNote', 'vNote', true]] }
  };
  AK.confirm = function (o) {
    const T = TIER[o.tier || 'change'];
    const state = o.state || 'pending';
    const id = 'cf' + ++uid;
    const hasLong = T.args.some((a) => a[2]);
    const dis = state === 'pending' ? '' : 'disabled';
    const layout = o.layout || 'side-by-side';
    return `<article class="ak-confirm ${state === 'pending' ? '' : 'is-resolved'} ${o.plain ? 'is-no-container' : ''} ${o.enter ? 'ak-enter' : ''}" data-tier="${o.tier || 'change'}" data-state="${state}" role="group" aria-labelledby="${id}-t" data-od-id="${o.id || 'confirm-card-' + (o.tier || 'change')}"${o.style ? ` style="${o.style}"` : ''}>
      <header class="ak-cf-head">
        <span class="ak-cf-icon" aria-hidden="true">${ic(T.icon)}</span>
        <div class="ak-cf-headtext">
          <div class="ak-cf-chips">
            <span class="ak-schips">
              <span class="ak-schip" data-s="pending"><i class="ak-pulse"></i>${esc(t('cfPending'))}</span>
              <span class="ak-schip" data-s="approved">${ic('check')}${esc(t('cfApproved'))}</span>
              <span class="ak-schip" data-s="rejected">${ic('close')}${esc(t('cfRejected'))}</span>
              <span class="ak-schip" data-s="notapproved">${ic('clock')}${esc(t('cfNot'))}</span>
              <span class="ak-schip" data-s="failed">${ic('error')}${esc(t('cfFailed'))}</span>
            </span>
            <span class="ak-tier">${ic(T.tierIcon)}${esc(t(T.tier))}</span>
          </div>
          <h4 class="ak-cf-title" id="${id}-t">${esc(t(T.title))}</h4>
        </div>
      </header>
      <div class="ak-cf-body">
        <p class="ak-cf-cons">${esc(t(T.cons))}</p>
        <div class="ak-cf-what"><span class="ak-cf-label">${esc(t('lWhat'))}</span><p>${esc(t(T.what))}</p></div>
        <div class="ak-args ${o.expanded ? 'is-expanded' : ''}">
          <div class="ak-args-head"><span class="ak-cf-label">${esc(t('lDetails'))}</span><span class="ak-cf-label">${esc(t('lFrom'))}</span></div>
          ${T.args.map((a) => `<div class="ak-arg"><span class="ak-arg-k">${esc(t(a[0]))}</span><p class="ak-arg-v ${a[2] ? 'is-long' : ''}" dir="auto">${esc(t(a[1]))}</p></div>`).join('')}
          ${hasLong ? `<button class="ak-args-more ak-reset" data-ak="args" aria-expanded="${o.expanded ? 'true' : 'false'}"><span data-more="${esc(t('more'))}" data-less="${esc(t('less'))}">${esc(o.expanded ? t('less') : t('more'))}</span>${ic('chevron-down')}</button>` : ''}
        </div>
      </div>
      <footer class="ak-cf-actions is-${layout}">
        <button class="ak-btn ak-btn-accept" data-ak="approve" ${dis}>${ic('check')}${esc(t('ctaAccept'))}</button>
        <button class="ak-btn ak-btn-reject" data-ak="reject" ${dis}>${esc(t('ctaReject'))}</button>
      </footer>
      <div class="ak-vh" role="status" aria-live="polite" data-live></div>
    </article>`;
  };

  AK.resolve = function (card, state) {
    if (card.dataset.state !== 'pending') return;
    card.dataset.state = state;
    card.classList.add('is-resolved');
    card.querySelectorAll('.ak-btn').forEach((b) => (b.disabled = true));
    const chip = card.querySelector(`.ak-schip[data-s="${state}"]`);
    const live = card.querySelector('[data-live]');
    if (live && chip) live.textContent = chip.textContent.trim();
    card.dispatchEvent(new CustomEvent('ak-resolve', { bubbles: true, detail: { state } }));
  };

  /* ---- status strip, jump, chips, composer, empty ------------------------------ */
  AK.strip = function (kind, o) {
    o = o || {};
    const m = { error: ['error', 'msgError', 'error'], budget: ['wallet', 'msgBudget', 'budget'], auth: ['lock', 'msgAuth', 'auth'] }[kind];
    const btn = kind === 'error' ? `<button class="ak-strip-btn ak-reset" data-ak="retry">${ic('refresh')}${esc(t('retry'))}</button>` : kind === 'auth' && o.action ? `<button class="ak-strip-btn ak-reset" data-ak="signin">${esc(t('signIn'))}</button>` : '';
    return `<div class="ak-strip" data-tone="${m[2]}" role="${kind === 'error' ? 'alert' : 'status'}" data-od-id="status-strip-${kind}">${ic(m[0])}<span class="ak-strip-msg">${esc(t(m[1]))}</span>${btn}</div>`;
  };

  AK.jump = (o) => {
    o = o || {};
    return `<button class="ak-jump ${o.hidden ? 'is-hidden' : ''}" data-ak="jump" data-od-id="jump-to-latest" ${o.hidden ? 'tabindex="-1" aria-hidden="true"' : ''}>${ic('arrow-down')}<span class="ak-jump-label">${esc(t('jump'))}</span>${o.count ? `<span class="ak-jump-badge" aria-label="${esc(t('jumpNew', { n: o.count }))}">${o.count}</span>` : ''}</button>`;
  };

  AK.chips = function (o) {
    o = o || {};
    const icons = ['check', 'clock', 'card', 'calendar'];
    const waiting = o.waiting;
    const disabled = o.disabled || waiting != null;
    return `<div class="ak-chips" role="group" data-od-id="quick-replies" ${disabled ? 'aria-disabled="true"' : ''}>${['qr1', 'qr2', 'qr3', 'qr4'].map((k, i) => {
      const isWaiting = waiting === i;
      const cls = ['ak-chip', o.icons || isWaiting ? 'has-icon' : ''].filter(Boolean).join(' ');
      const glyph = isWaiting ? '<i class="ak-spin" aria-hidden="true"></i>' : (o.icons ? ic(icons[i]) : '');
      return `<button class="${cls}" data-ak="chip" ${isWaiting ? 'data-state="waiting" aria-busy="true"' : ''} ${disabled ? 'disabled' : ''}>${glyph}<span>${esc(t(k))}</span></button>`;
    }).join('')}</div>`;
  };

  AK.composer = function (o) {
    o = o || {};
    const locked = o.locked;                       // 'budget' | 'auth' | undefined
    let state = o.state || (o.value ? 'ready' : 'empty');
    if (locked) state = 'hidden';
    const ph = locked === 'budget' ? t('lockedBudget') : locked === 'auth' ? t('lockedAuth') : t('placeholder');
    const endIcon = o.endIcon ? `<span class="ak-field-end" aria-hidden="true">${ic(o.endIcon)}</span>` : '';
    let usage = '';
    if (o.usage) {
      const left = Math.max(0, Math.min(100, Number(o.usage.left) || 0));
      const text = o.usage.text || '';
      const label = o.usage.label || text;
      const fill = left > 0
        ? `<circle class="ak-usage-fill" cx="10" cy="10" r="8.5" pathLength="100" stroke-dasharray="${left} 100"/>`
        : '';
      usage = `<div class="ak-usage-wrap">
        <button class="ak-usage ak-reset" data-ak="usage" data-od-id="usage-ring" aria-label="${esc(label)}" aria-expanded="${o.usage.open ? 'true' : 'false'}">
          <svg viewBox="0 0 20 20" aria-hidden="true"><circle class="ak-usage-track" cx="10" cy="10" r="8.5"/>${fill}</svg>
        </button>
        ${text ? `<div class="ak-usage-bubble" role="tooltip" data-od-id="usage-bubble" ${o.usage.open ? '' : 'hidden'}>${esc(text)}</div>` : ''}
      </div>`;
    }
    return `<div class="ak-field ${locked ? 'is-locked' : ''}" data-od-id="composer-field">
      <textarea class="ak-input" rows="${o.rows || 1}" placeholder="${esc(ph)}" aria-label="${esc(t('placeholder'))}" ${locked ? 'disabled' : ''} data-ak="input">${esc(o.value || '')}</textarea>
      ${endIcon}${usage}
      <button class="ak-send ak-reset" data-ak="send" data-state="${state}" data-od-id="send-button" aria-label="${esc(state === 'running' ? t('stop') : t('send'))}" ${state === 'empty' ? 'disabled' : ''} title="${esc(state === 'running' ? t('stop') : t('send'))}">
        <span class="ak-send-disc d-send">${ic('arrow-up')}</span><span class="ak-send-disc d-stop">${ic('stop')}</span>
      </button>
    </div>${o.kbd ? `<div class="ak-kbd" aria-hidden="true"><span><kbd>↵</kbd>${esc(t('kbdSend'))}</span><span><kbd>⇧ ↵</kbd>${esc(t('kbdNewline'))}</span></div>` : ''}`;
  };

  AK.empty = (o) => {
    o = o || {};
    return `<section class="ak-empty" data-od-id="empty-state"><div class="ak-orb" aria-hidden="true"><i class="o1"></i><i class="o2"></i><i class="o3"></i><span class="core">${ic('spark')}</span></div>
      <div class="ak-empty-copy"><h3>${esc(t('emptyTitle'))}</h3><p>${esc(t('emptyBody'))}</p></div>
      ${o.starters === false ? '' : `<div class="ak-starters">${[['st1', 'calendar'], ['st2', 'clock'], ['st3', 'train'], ['st4', 'mail']].map((s) => `<button class="ak-starter" data-ak="starter" ${o.disabled ? 'disabled' : ''}><span class="ak-starter-tile" aria-hidden="true">${ic(s[1])}</span><span>${esc(t(s[0]))}</span></button>`).join('')}</div>`}</section>`;
  };

  /* ---- shell + canned scenes --------------------------------------------------- */
  AK.shell = (o) => `<div class="ak-shell ${o.wide ? 'ak-wide' : ''}" data-od-id="${o.id || 'chat-shell'}">
    <div class="ak-tw"><div class="ak-transcript ${o.empty ? 'is-empty' : ''}" data-bottom data-offset="${o.offset || 0}" ${o.demoJump ? 'data-demo-jump' : ''}><div class="ak-lane">${o.lane}</div></div>${o.jump || ''}</div>
    <div class="ak-dock"><div class="ak-lane">${o.dock || ''}</div></div>
    <div class="ak-composer"><div class="ak-lane">${o.composer}</div></div></div>`;

  AK.viewport = (inner, o) => {
    const vp = (o && o.vp) || 'phone';
    const host = vp === 'crop' ? '' : `<div class="ak-hostbar" aria-hidden="true"><span class="ak-hostbar-dot"></span><span>host app bar · not part of the kit</span></div>`;
    return `<div class="ak-viewport" data-vp="${vp}" ${vp === 'wide' && !(o && o.noGuides) ? 'data-guides' : ''} ${o && o.id ? `data-od-id="${o.id}"` : ''}>${host}<div class="ak-viewport-body">${inner}</div></div>`;
  };

  AK.withLocale = (loc, fn) => { const prev = AK.state.locale; AK.state.locale = loc; try { return fn(); } finally { AK.state.locale = prev; } };

  // o.follow: scheme + mode track the top-bar controls; o.followMode: only mode does (fixed scheme)
  AK.themeWrap = (inner, o) => `<div class="ak ak-wrap ${o.cls || ''}" data-scheme="${o.scheme}" data-mode="${o.mode}" ${o.follow ? 'data-follow' : ''} ${o.followMode ? 'data-follow-mode' : ''} data-motion="${AK.state.motion}" dir="${AK.locales[AK.state.locale].dir}" lang="${AK.state.locale}">${o.label ? `<div class="ak-wrap-label">${o.label}</div>` : ''}${inner}</div>`;

  AK.scene = function (o) {
    o = o || {};
    const lane = AK.time(t('today') + ' · ' + t('t1')) +
      AK.group('user', [t('u1')], { time: t('t1') }) +
      AK.group('assistant', [t('a1')]) +
      AK.chain([AK.act('cal', 'succeeded', { cap: t('aCalCap') }), AK.act('search', 'succeeded'), AK.act('fares', 'running')], { live: true, id: 'scene-chain' }) +
      AK.confirm({ tier: 'change', id: 'scene-confirm' });
    return AK.shell({ wide: o.wide, lane, dock: AK.chips({ disabled: true }), composer: AK.composer({ kbd: o.wide }) });
  };

  AK.phase = function (p) {
    const u = AK.group('user', [t('u2')]);
    const run = { composer: AK.composer({ state: 'running' }), dock: AK.chips({ disabled: true }) };
    const S = {
      idle:      { lane: AK.group('assistant', [t('a2')], { time: t('t2') }), dock: AK.chips({ icons: true }), composer: AK.composer() },
      thinking:  Object.assign({ lane: u + AK.group('assistant', [{ typing: true }], { enter: true }) }, run),
      responding: Object.assign({ lane: u + AK.group('assistant', [{ text: t('streamTxt'), caret: true }]) }, run),
      running:   Object.assign({ lane: u + AK.chain([AK.act('cal', 'succeeded'), AK.act('hold', 'running')], { live: true, id: 'phase-chain' }) }, run),
      awaiting:  { lane: u + AK.confirm({ tier: 'critical', id: 'phase-confirm' }), dock: AK.chips({ disabled: true }), composer: AK.composer() },
      error:     { lane: u + AK.group('assistant', [{ text: t('streamTxt').slice(0, 48) + '…' }], { marker: 'incomplete' }), dock: AK.strip('error'), composer: AK.composer({ value: t('u2') }) },
      budget:    { lane: AK.group('assistant', [t('a2')], { time: t('t2') }), dock: AK.strip('budget'), composer: AK.composer({ locked: 'budget' }) },
      auth:      { lane: AK.group('assistant', [t('a2')], { time: t('t2') }), dock: AK.strip('auth'), composer: AK.composer({ locked: 'auth' }) }
    }[p];
    return AK.viewport(AK.shell(S), { vp: 'crop' });
  };

  /* ---- interaction (delegated; works for every specimen and the playground) ----- */
  AK.bind = function (root) {
    root.addEventListener('click', (e) => {
      const el = e.target.closest('[data-ak]');
      if (!el || !root.contains(el)) return;
      const kind = el.dataset.ak;
      if (kind === 'chain') {
        const c = el.closest('.ak-chain'); const col = c.classList.toggle('is-collapsed');
        el.setAttribute('aria-expanded', String(!col));
      } else if (kind === 'act') {
        const a = el.closest('.ak-act'); const open = a.classList.toggle('is-open');
        el.setAttribute('aria-expanded', String(open));
      } else if (kind === 'args') {
        const a = el.closest('.ak-args'); const ex = a.classList.toggle('is-expanded');
        el.setAttribute('aria-expanded', String(ex));
        const s = el.querySelector('span'); s.textContent = ex ? s.dataset.less : s.dataset.more;
      } else if (kind === 'jump') {
        const tr = el.closest('.ak-tw').querySelector('.ak-transcript');
        tr.scrollTo({ top: tr.scrollHeight, behavior: AK.state.motion === 'reduced' ? 'auto' : 'smooth' });
      } else if (kind === 'usage') {
        const wrap = el.closest('.ak-usage-wrap');
        const bub = wrap && wrap.querySelector('.ak-usage-bubble');
        if (bub) {
          const open = bub.hasAttribute('hidden');
          if (open) bub.removeAttribute('hidden'); else bub.setAttribute('hidden', '');
          el.setAttribute('aria-expanded', String(open));
        }
      } else if (kind === 'approve' || kind === 'reject') {
        AK.resolve(el.closest('.ak-confirm'), kind === 'approve' ? 'approved' : 'rejected');
      }
    });
    root.addEventListener('input', (e) => {
      const ta = e.target.closest('textarea.ak-input'); if (!ta || ta.closest('[data-playground]')) return;
      const send = ta.closest('.ak-field').querySelector('.ak-send');
      if (send.dataset.state === 'running' || send.dataset.state === 'hidden') return;
      const has = ta.value.trim().length > 0;
      send.dataset.state = has ? 'ready' : 'empty'; send.disabled = !has;
    });
  };

  document.addEventListener('scroll', (e) => {
    const el = e.target;
    if (!el.matches || !el.matches('.ak-transcript[data-demo-jump]')) return;
    const far = el.scrollHeight - el.scrollTop - el.clientHeight > 80;
    const j = el.closest('.ak-tw').querySelector('.ak-jump');
    if (j) { j.classList.toggle('is-hidden', !far); j.tabIndex = far ? 0 : -1; j.setAttribute('aria-hidden', String(!far)); }
  }, true);

  AK.stickBottom = (root) => root.querySelectorAll('[data-bottom]').forEach((el) => { el.scrollTop = el.scrollHeight - (+el.dataset.offset || 0); });
})();
