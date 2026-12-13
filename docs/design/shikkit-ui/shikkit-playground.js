/* Live playground: a scripted assistant driving the real components.
   Everything visible here is built by the same AK.* factories as the gallery. */
(function () {
  const AK = window.AK, t = AK.t, esc = AK.esc;
  const A = (key, st, x) => AK.act(key, st, x);
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  const SCENARIOS = [
    ['quick', 'Quick answer'], ['chain', 'Chain of 5 actions'], ['read', 'Approval · read'], ['change', 'Approval · change'], ['critical', 'Approval · critical'],
    ['error', 'Error → Retry'], ['budget', 'Budget exhausted'], ['auth', 'Signed out'], ['step', 'Step limit reached'], ['long', 'Very long reply'], ['one', 'First delta = 1 char'], ['tall', 'Tall host card']
  ];
  const THINKING = ['thinking', 'responding', 'running'];
  const LABEL = { idle: 'idle', thinking: 'thinking', responding: 'responding', running: 'running action', awaiting: 'awaiting confirmation', error: 'error', budget: 'budget exhausted', auth: 'signed out' };

  let P = null; // live playground state

  function build() {
    const host = document.getElementById('pg'); if (!host) return;
    const S = AK.state;
    const shell = AK.viewport(AK.shell({ empty: true, lane: AK.empty(), dock: AK.chips({ icons: true }), composer: AK.composer(), jump: AK.jump({ hidden: true }), wide: false }), { id: 'playground-phone' });
    host.innerHTML = `<div class="pg-panel" data-od-id="playground-panel">
        <div class="pg-group"><b>Run a scenario</b><div class="pg-btns">${SCENARIOS.map((s) => `<button class="mini" data-run="${s[0]}">${s[1]}</button>`).join('')}</div></div>
        <div class="pg-group"><b>Or</b><p style="font-size:14px;line-height:22px;color:var(--md-on-surface-variant)">Type in the composer and press Enter (Shift+Enter for a new line), tap a starter or a quick reply, press <b>Stop</b> mid-stream, or run a new scenario while a confirmation is pending — it resolves as “Not approved”.</p></div>
        <div class="pg-group"><b>Phase</b><div class="pg-log" id="pg-log" role="status" aria-live="polite"></div></div>
        <div class="pg-group"><button class="mini" data-reset style="align-self:flex-start">Reset conversation</button></div></div>
      ${AK.themeWrap(shell, { scheme: S.scheme, mode: S.mode, follow: true, cls: 'bare' })}`;
    const root = host.querySelector('.ak-viewport');
    P = { root, host, run: 0, phase: 'idle', following: true, unread: 0, last: null, resolver: null, started: false };
    P.tr = root.querySelector('.ak-transcript'); P.lane = P.tr.querySelector('.ak-lane');
    P.dock = root.querySelector('.ak-dock .ak-lane'); P.ta = root.querySelector('.ak-input'); P.send = root.querySelector('.ak-send'); P.field = root.querySelector('.ak-field');
    P.jump = root.querySelector('.ak-jump'); P.log = host.querySelector('#pg-log');
    root.setAttribute('data-playground', '');
    root.removeAttribute('data-bottom');
    P.tr.removeAttribute('data-bottom');
    wire(); setPhase('idle', 'ready');
  }

  function wire() {
    const { root, host } = P;
    host.querySelectorAll('[data-run]').forEach((b) => b.addEventListener('click', () => scenario(b.dataset.run)));
    host.querySelector('[data-reset]').addEventListener('click', reset);
    P.tr.addEventListener('scroll', () => { const near = P.tr.scrollHeight - P.tr.scrollTop - P.tr.clientHeight <= 80; P.following = near; if (near) setJump(0, false); });
    P.ta.addEventListener('input', () => { grow(); syncComposer(); });
    P.ta.addEventListener('keydown', (e) => { if (e.key === 'Enter' && !e.shiftKey && !e.isComposing) { e.preventDefault(); submit(); } });
    root.addEventListener('click', (e) => {
      const el = e.target.closest('[data-ak]'); if (!el) return;
      const k = el.dataset.ak;
      if (k === 'send') { if (P.send.dataset.state === 'running') stop(); else submit(); }
      else if (k === 'retry') retry();
      else if (k === 'chip') chip(el);
      else if (k === 'starter') starter(el);
    });
    P.lane.addEventListener('ak-resolve', (e) => { if (P.resolver) P.resolver(e.detail.state); });
  }

  /* ---- view helpers --------------------------------------------------------- */
  const grow = () => { P.ta.style.height = 'auto'; P.ta.style.height = Math.min(P.ta.scrollHeight, 168) + 'px'; };
  function setJump(n, show) {
    P.unread = n; const j = P.jump; j.classList.toggle('is-hidden', !show); j.tabIndex = show ? 0 : -1; j.setAttribute('aria-hidden', String(!show));
    const old = j.querySelector('.ak-jump-badge'); if (old) old.remove();
    if (n > 0) j.insertAdjacentHTML('beforeend', `<span class="ak-jump-badge" aria-label="${esc(t('jumpNew', { n }))}">${n > 9 ? '9+' : n}</span>`);
  }
  const bottom = () => { P.tr.scrollTop = P.tr.scrollHeight; };
  function follow() { if (P.following) bottom(); }
  function append(html, newRow) {
    if (!P.started) { P.started = true; P.tr.classList.remove('is-empty'); P.lane.innerHTML = AK.time(t('today') + ' · ' + t('t1')); }
    const tpl = document.createElement('template'); tpl.innerHTML = html.trim();
    const el = tpl.content.firstElementChild; P.lane.appendChild(el);
    if (P.following) bottom(); else if (newRow !== false) setJump(P.unread + 1, true);
    return el;
  }
  function syncComposer() {
    const locked = P.phase === 'budget' ? 'budget' : P.phase === 'auth' ? 'auth' : null;
    P.field.classList.toggle('is-locked', !!locked); P.ta.disabled = !!locked;
    P.ta.placeholder = locked === 'budget' ? t('lockedBudget') : locked === 'auth' ? t('lockedAuth') : t('placeholder');
    const running = THINKING.includes(P.phase); const has = P.ta.value.trim().length > 0;
    const st = locked ? 'hidden' : running ? 'running' : has ? 'ready' : 'empty';
    P.send.dataset.state = st; P.send.disabled = st === 'empty';
    const lab = st === 'running' ? t('stop') : t('send'); P.send.setAttribute('aria-label', lab); P.send.title = lab;
  }
  function setPhase(p, msg) {
    P.phase = p;
    const dock = { idle: () => AK.chips({ icons: true }), error: () => AK.strip('error'), budget: () => AK.strip('budget'), auth: () => AK.strip('auth') }[p];
    P.dock.innerHTML = dock ? dock() : AK.chips({ icons: true, disabled: true });
    syncComposer();
    P.log.innerHTML = `phase → <b>${LABEL[p]}</b>${msg ? ` · ${esc(msg)}` : ''}`;
  }
  function reset() {
    P.run++; P.resolver = null; P.started = false; P.last = null; P.following = true;
    P.lane.innerHTML = AK.empty(); P.tr.classList.add('is-empty'); P.ta.value = ''; grow(); setJump(0, false); setPhase('idle', 'reset');
  }

  /* ---- scripted behaviour ---------------------------------------------------- */
  const live = (tok) => P && P.run === tok;
  const fast = () => AK.state.motion === 'reduced';

  async function think(tok, ms) {
    const el = append(AK.group('assistant', [{ typing: true }], { enter: !fast() })); setPhase('thinking', 'typing dots in the transcript');
    await sleep(fast() ? 300 : ms); return live(tok) ? el : null;
  }
  async function streamInto(tok, replaceEl, text, o) {
    o = o || {};
    const firstChunk = [...text][0];
    const grp = tplEl(AK.group('assistant', [{ text: firstChunk, caret: true }]));
    replaceEl.replaceWith(grp); setPhase('responding', o.firstOnly ? 'first delta is one character' : 'caret + token fade');
    follow();
    if (o.pauseAfterFirst) await sleep(o.pauseAfterFirst);
    const p = () => grp.querySelector('.ak-bubble p:last-of-type');
    const caret = () => grp.querySelector('.ak-caret');
    const rest = [...text].slice(1).join('');
    const paras = rest.split('\n\n'); const delay = o.delay ?? (fast() ? 6 : 42);
    for (let pi = 0; pi < paras.length; pi++) {
      if (pi > 0) { caret().remove(); grp.querySelector('.ak-bubble').insertAdjacentHTML('beforeend', '<p><i class="ak-caret" aria-hidden="true"></i></p>'); }
      const words = paras[pi].split(/(?<=\s)/);
      for (const w of words) {
        if (!live(tok)) return grp;
        const c = caret(); c.insertAdjacentHTML('beforebegin', `<span class="ak-tok">${esc(w)}</span>`);
        follow(); await sleep(delay);
      }
    }
    if (!live(tok)) return grp;
    caret().remove(); grp.querySelector('.ak-bubble').removeAttribute('aria-busy');
    grp.querySelector('.ak-stack').insertAdjacentHTML('beforeend', `<div class="ak-meta">${esc(t('t2'))}</div>`);
    follow(); return grp;
  }
  const tplEl = (html) => { const tp = document.createElement('template'); tp.innerHTML = html.trim(); return tp.content.firstElementChild; };

  async function chain(tok, steps, o) {
    o = o || {}; setPhase('running', 'action rows: shimmer + spinner');
    let el = append(AK.chain(steps[0], { live: true, enter: !fast() }));
    for (let i = 0; i < steps.length; i++) {
      if (i > 0) el.replaceWith(el = tplEl(AK.chain(steps[i], { live: i < steps.length - 1 || o.keepLive })));
      follow(); await sleep(fast() ? 250 : (o.ms || 1000)); if (!live(tok)) return null;
    }
    return el;
  }
  const CH = () => [
    [A('cal', 'running')],
    [A('cal', 'succeeded', { cap: t('aCalCap') }), A('search', 'running')],
    [A('cal', 'succeeded', { cap: t('aCalCap') }), A('search', 'succeeded'), A('fares', 'running')],
    [A('cal', 'succeeded', { cap: t('aCalCap') }), A('search', 'succeeded'), A('fares', 'succeeded', { detail: t('aFaresDetail') }), A('hold', 'running')],
    [A('cal', 'succeeded', { cap: t('aCalCap') }), A('search', 'succeeded'), A('fares', 'succeeded', { detail: t('aFaresDetail') }), A('hold', 'failed', { cap: t('aFailCap') }), A('mail', 'declined', { cap: t('aDeclCap') })]
  ];

  function cancelRun() {
    P.run++;
    P.lane.querySelectorAll('.ak-confirm[data-state="pending"]').forEach((c) => AK.resolve(c, 'notapproved'));
    P.lane.querySelectorAll('.ak-caret').forEach((c) => c.remove());
    P.lane.querySelectorAll('.ak-bubble.is-typing').forEach((b) => b.closest('.ak-group').remove());
    P.resolver = null;
  }
  function stop() {
    const grp = [...P.lane.querySelectorAll('.ak-group.is-assistant')].pop();
    const streaming = grp && grp.querySelector('.ak-bubble[aria-busy="true"]');
    cancelRun();
    if (streaming) { streaming.removeAttribute('aria-busy'); grp.querySelector('.ak-stack').insertAdjacentHTML('beforeend', AK.marker('stopped')); }
    else append(AK.notice('stopped'), false);
    follow(); setPhase('idle', 'stopped by the user');
  }
  function userSays(text) {
    cancelRun(); const tok = P.run; P.last = text;
    append(AK.group('user', [text], { enter: !fast() }), true); P.following = true; bottom();
    return tok;
  }

  async function scenario(name, reuse) {
    const text = { quick: t('u1'), chain: t('st2'), read: t('st1'), change: t('st4'), critical: t('st3'), error: t('u1'), budget: t('u2'), auth: t('u1'), step: t('st2'), long: t('u1'), one: t('u2'), tall: t('u1') }[name];
    const tok = reuse ? (cancelRun(), P.run) : userSays(text);
    P.lastScenario = name;
    if (name === 'auth') { const th = await think(tok, 800); if (!th) return; th.remove(); setPhase('auth', 'strip replaces quick replies · composer locked'); return; }
    const th = await think(tok, name === 'one' ? 1400 : 1100); if (!th) return;
    if (name === 'quick') { await streamInto(tok, th, t('streamTxt')); if (live(tok)) setPhase('idle', 'reply complete'); }
    else if (name === 'one') { await streamInto(tok, th, t('helloTxt'), { firstOnly: true, pauseAfterFirst: 1100 }); if (live(tok)) setPhase('idle', 'reply complete'); }
    else if (name === 'long') { await streamInto(tok, th, [t('long1'), t('long2'), t('long3')].join('\n\n'), { delay: fast() ? 2 : 14 }); if (live(tok)) setPhase('idle', 'reply complete'); }
    else if (name === 'chain') {
      th.remove(); const c = await chain(tok, CH(), { ms: 1000 }); if (!c) return;
      const th2 = await think(tok, 700); if (!th2) return; await streamInto(tok, th2, t('a2')); if (live(tok)) setPhase('idle', 'chain finished: 3 done, 1 failed, 1 declined');
    } else if (name === 'step') {
      th.remove(); const c = await chain(tok, CH().slice(0, 4).map((s, i) => s.map((a) => (a.state === 'running' && i === 3 ? { ...a, state: 'succeeded' } : a))), { ms: 700 }); if (!c) return;
      append(AK.notice('step')); setPhase('idle', 'step-limit notice appended to the transcript');
    } else if (name === 'error') {
      const g = await streamInto(tok, th, t('streamTxt').slice(0, 44), { delay: 45 }); if (!live(tok)) return;
      g.querySelector('.ak-meta') && g.querySelector('.ak-meta').remove();
      g.querySelector('.ak-stack').insertAdjacentHTML('beforeend', AK.marker('incomplete')); follow(); setPhase('error', 'connection lost → strip with Retry');
    } else if (name === 'budget') {
      await streamInto(tok, th, t('a2')); if (live(tok)) setPhase('budget', 'strip replaces quick replies · Send hidden');
    } else if (name === 'tall') {
      th.remove(); append(AK.hostCard()); await sleep(500); const th2 = await think(tok, 600); if (!th2) return; await streamInto(tok, th2, t('a2')); if (live(tok)) setPhase('idle', 'host card rendered in the neutral frame');
    } else { // read | change | critical
      th.remove(); const c = await chain(tok, [[A('cal', 'running')], [A('cal', 'succeeded', { cap: t('aCalCap') })]], { ms: 800 }); if (!c) return;
      const card = append(AK.confirm({ tier: name, id: 'pg-confirm-' + name, enter: !fast() })); setPhase('awaiting', 'confirmation card · chips disabled');
      const decision = await new Promise((res) => { P.resolver = res; }); P.resolver = null; if (!live(tok)) return;
      if (decision === 'approved') {
        const c2 = await chain(tok, [[A('hold', 'running')], [A('hold', 'succeeded')]], { ms: 1100 }); if (!c2) return;
        const th2 = await think(tok, 700); if (!th2) return; await streamInto(tok, th2, t('pgDone'));
      } else { const th2 = await think(tok, 700); if (!th2) return; await streamInto(tok, th2, t('pgRejected')); }
      if (live(tok)) setPhase('idle', 'resolved: ' + decision);
    }
  }

  function submit() {
    if (P.send.dataset.state !== 'ready') return;
    const v = P.ta.value.trim(); P.ta.value = ''; grow();
    const tok = userSays(v); P.run = tok;
    (async () => { const th = await think(tok, 1100); if (th) { await streamInto(tok, th, t('streamTxt')); if (live(tok)) setPhase('idle', 'reply complete'); } })();
  }
  function retry() { scenario(P.lastScenario === 'error' ? 'quick' : (P.lastScenario || 'quick'), true); }
  function chip(el) { if (el.disabled) return; const i = [...el.parentElement.children].indexOf(el); scenario(i === 0 ? 'critical' : 'quick'); }
  function starter(el) { const i = [...el.parentElement.children].indexOf(el); scenario(['quick', 'chain', 'critical', 'change'][i] || 'quick'); }

  AK.renderPlayground = build;
})();
