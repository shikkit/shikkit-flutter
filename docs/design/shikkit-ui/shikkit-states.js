/* States matrix: phases, theme × direction, edge cases, phone vs wide. */
(function () {
  const AK = window.AK, t = AK.t;
  const { stage, section, spec, rules, cols, note, table, item } = AK;
  const A = (key, st, x) => AK.act(key, st, x);

  const PHASES = [
    ['idle', 'Idle', () => '—'],
    ['thinking', 'Thinking', () => t('pThinking')],
    ['responding', 'Responding', () => t('pResponding')],
    ['running', 'Running an action', () => t('pRunning')],
    ['awaiting', 'Awaiting confirmation', () => t('pAwaiting')],
    ['error', 'Error · Retry', () => t('msgError')],
    ['budget', 'Budget exhausted', () => t('msgBudget')],
    ['auth', 'Signed out', () => t('msgAuth')]
  ];
  const phasesSec = section('phases', 'States · 1', 'Phase matrix',
    'Every phase the assistant can be in, as the bottom of the shell: what is in the transcript, what is in the dock, what the composer is doing. Phone width; flip scheme, mode and locale in the top bar.',
    stage('phases', '8 phases', () => `<div class="phases" style="width:100%">${PHASES.map((p) => `<div class="phase"><div class="cap">${p[1]}</div>${AK.phase(p[0])}<div class="live">live region → ${AK.esc(p[2]())}</div></div>`).join('')}</div>`, { fourUp: false }));

  const CELLS = [['light', 'en'], ['dark', 'en'], ['light', 'ar'], ['dark', 'ar']];
  const scenesSec = section('scenes', 'States · 2', 'Theme × direction',
    'The same conversation on two host schemes we did not choose — Baseline and Teal — in light and dark, left-to-right and right-to-left. Arabic strings are real; the layout is mirrored by <code>Directionality</code>, not re-authored.',
    stage('scenes', 'baseline + teal × light + dark × LTR + RTL · phone', () => ['baseline', 'teal'].map((sch) => CELLS.map((c) => AK.withLocale(c[1], () =>
      `<div class="cell"><div class="cap">${sch} · ${c[0]} · ${c[1] === 'ar' ? 'RTL' : 'LTR'}</div>${AK.themeWrap(AK.viewport(AK.scene()), { scheme: sch, mode: c[0], cls: 'bare' })}</div>`)).join('')).join('').replace(/^/, '<div class="matrix" style="width:100%">') + '</div>', { fourUp: false }));

  const edgeSec = section('edge-cases', 'States · 3', 'Transcript edge cases',
    'The cases that break polite layouts: a reply whose first delta is one character, a message long enough to need a scroll of its own, a host card taller than the screen, and strings 35% longer than English (switch the locale to DE).',
    stage('edge-text', 'single-character first delta · very long message', () =>
      item('first delta “' + t('one') + '” — bubble keeps the dots’ 64 × 44 footprint, no jump', AK.lane(AK.group('assistant', [{ text: t('one'), caret: true }])), 340) +
      item('very long message · wraps, selectable, readable width', AK.lane(AK.group('assistant', [{ html: `<p>${AK.esc(t('long1'))}</p><p>${AK.esc(t('long2'))}</p><p>${AK.esc(t('long3'))}</p><p style="font-family:var(--ak-mono);font-size:13px;line-height:20px">TGV-INOUI-2026-05-15-PAR-LYS-14C-FLEX-RETURN-OPTION-0481516234-CONFIRMATION-REFERENCE</p>` }], { time: t('t2') })), 560), { fourUp: true }) +
    stage('edge-tall', 'tall host-injected card mid-transcript', () => {
      const lane = AK.time(t('today') + ' · ' + t('t1')) + AK.group('user', [t('u1')]) + AK.group('assistant', [t('a1')]) + AK.hostCard() + AK.group('assistant', [t('a2')], { time: t('t2') });
      return AK.viewport(AK.shell({ lane, dock: AK.chips({ icons: true }), composer: AK.composer(), jump: AK.jump({ count: 1 }), offset: 120, demoJump: true }), { id: 'tall-card-phone' });
    }, { fourUp: false }) +
    cols(
      rules([
        '<b>Single character:</b> bubble min-width 56 and the typing bubble’s 44 dp height are shared, so “H” appears in place of the dots without resizing; the caret sits after it.',
        '<b>Very long text:</b> <code>overflow-wrap: anywhere</code>; no max height, no “read more”; the transcript scrolls. Wide screens clamp to 560 dp bubbles for ~65 characters per line.',
        '<b>Tall custom card:</b> the frame never clamps height. If the card is taller than the viewport while following, the transcript anchors to the <i>top</i> of the new row, not the bottom, so the user sees where it starts; the jump pill offers the bottom.'
      ]),
      rules([
        '<b>German +35%:</b> buttons wrap to two lines or stack, chips ellipsize, status strips grow to 3 lines, marker capsules wrap; no container has a fixed width or height.',
        '<b>Arabic:</b> everything mirrors; digits stay Western in this demo (host decides); amounts are bidi-isolated.',
        '<b>Text scale 200%:</b> row heights are minimums; the composer field grows; the dock stays one slot.'
      ])
    ));

  const wideSec = section('wide', 'States · 4', 'Phone vs tablet / desktop',
    'Above 600 dp the kit does not stretch: transcript, dock and composer share one centred 720 dp lane (dashed guides), bubbles cap at 560 dp, and the extra width stays host background. Nothing is added at wide sizes except the keyboard-shortcut caption and two-column starters.',
    stage('wide-convo', 'wide · conversation · 1040 × 620', () => AK.viewport(AK.scene({ wide: true }), { vp: 'wide', id: 'wide-conversation' }), { fourUp: false }) +
    stage('wide-empty', 'wide · empty state', () => AK.viewport(AK.shell({ wide: true, empty: true, lane: AK.empty(), composer: AK.composer({ kbd: true }) }), { vp: 'wide', id: 'wide-empty' }), { fourUp: false }) +
    table(['Breakpoint', 'Lane', 'Transcript padding', 'Bubble max', 'Differences'], [
      ['< 600 dp (phone)', 'full width − 32', '16', 'min(560, 85%)', 'starters 1 column · cards stack buttons below 440 dp'],
      ['≥ 600 dp (tablet)', 'centred, max 720', '24', '560', 'starters 2 columns · bubble padding 12/18'],
      ['≥ 1024 dp (desktop)', 'centred, max 720', '24 (+ host gutters)', '560', 'keyboard caption under the composer · hover states']
    ]));

  AK.buildStates = () => {
    document.getElementById('m-root').innerHTML = phasesSec + scenesSec + edgeSec + wideSec;
  };
})();
