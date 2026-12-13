/* Stage manager: every specimen is a registered render function so the page can
   re-render it for a new locale, replay its entry animation, or show it on four
   themes side by side (Baseline + Teal × light + dark). */
(function () {
  const AK = window.AK, ic = AK.ic;
  const REG = {};
  const FOUR = [['baseline', 'light'], ['baseline', 'dark'], ['teal', 'light'], ['teal', 'dark']];
  const cap = (s) => s[0].toUpperCase() + s.slice(1);
  const btnIc = (n) => `<svg aria-hidden="true"><use href="#i-${n}"/></svg>`;

  AK.stage = function (id, title, fn, o) {
    o = o || {};
    REG[id] = { fn, o };
    return `<div class="stage" data-stage="${id}" data-od-id="stage-${id}">
      <div class="stage-bar"><span class="stage-title">${title}</span>
        ${(o.actions || []).map((a, i) => `<button class="mini" data-act="${i}">${a.label}</button>`).join('')}
        ${o.replay === false ? '' : `<button class="mini" data-replay>${btnIc('refresh')}Replay</button>`}
        ${o.fourUp === false ? '' : `<button class="mini" data-4up aria-pressed="false">${btnIc('grid')}Compare 4 themes</button>`}
      </div><div class="stage-body"></div></div>`;
  };

  AK.renderStage = function (el) {
    const r = REG[el.dataset.stage]; if (!r) return;
    const S = AK.state, body = el.querySelector('.stage-body');
    const four = el.dataset.fourup === '1';
    body.innerHTML = four
      ? `<div class="stage-4up">${FOUR.map((f) => AK.themeWrap(r.fn(), { scheme: f[0], mode: f[1], label: `${cap(f[0])} · ${f[1]}`, cls: r.o.cls })).join('')}</div>`
      : AK.themeWrap(r.fn(), { scheme: S.scheme, mode: S.mode, follow: true, cls: r.o.cls });
    AK.stickBottom(body);
    if (r.o.after) r.o.after(el);
    AK.dedupeIds();
  };

  // repeated specimens (4-up, matrices) must keep unique data-od-id values
  AK.dedupeIds = () => { const seen = new Set(); document.querySelectorAll('#main [data-od-id]').forEach((el) => { let id = el.dataset.odId; if (seen.has(id)) { let n = 2; while (seen.has(id + '-' + n)) n++; id = id + '-' + n; el.dataset.odId = id; } seen.add(id); }); };

  AK.renderStages = (root) => (root || document).querySelectorAll('.stage[data-stage]').forEach(AK.renderStage);

  document.addEventListener('click', (e) => {
    const st = e.target.closest('.stage[data-stage]'); if (!st) return;
    const b = e.target.closest('.stage-bar .mini'); if (!b) return;
    if (b.hasAttribute('data-replay')) AK.renderStage(st);
    else if (b.hasAttribute('data-4up')) {
      const on = st.dataset.fourup !== '1'; st.dataset.fourup = on ? '1' : '0';
      b.setAttribute('aria-pressed', String(on)); AK.renderStage(st);
    } else if (b.dataset.act) REG[st.dataset.stage].o.actions[+b.dataset.act].fn(st);
  });

  /* section scaffold shared by the generated sections */
  AK.section = (id, eyebrow, title, lead, body) => `<section class="sec" id="${id}" data-od-id="section-${id}"><div class="sec-head"><span class="eyebrow">${eyebrow}</span><h2>${title}</h2><p class="lead">${lead}</p></div>${body}</section>`;
  AK.spec = (title, rows) => `<dl class="spec"><div class="spec-head">${title}</div>${rows.map((r) => `<dt>${r[0]}</dt><dd>${r[1]}</dd>`).join('')}</dl>`;
  AK.rules = (items) => `<ul class="rules">${items.map((i) => `<li>${i}</li>`).join('')}</ul>`;
  AK.cols = (...c) => `<div class="cols">${c.join('')}</div>`;
  AK.note = (title, body, cls) => `<div class="note ${cls || ''}"><b>${title}</b>${body}</div>`;
  AK.table = (head, rows, cls) => `<div class="tbl-wrap"><table class="tbl ${cls || ''}"><thead><tr>${head.map((h) => `<th>${h}</th>`).join('')}</tr></thead><tbody>${rows.map((r) => `<tr>${r.map((c) => `<td>${c}</td>`).join('')}</tr>`).join('')}</tbody></table></div>`;
  AK.item = (c, html, w) => `<div class="item" ${w ? `style="flex-basis:${w}px"` : ''}><div class="cap">${c}</div>${html}</div>`;
  AK.lane = (html) => `<div class="ak-lane pad">${html}</div>`;
  AK.card = (html) => `<div class="ak-card">${html}</div>`;
})();
