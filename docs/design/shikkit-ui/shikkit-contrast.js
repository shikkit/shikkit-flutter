/* WCAG contrast pairs for every foreground/background the kit paints.
   Runs in the browser (live audit table) and in node (CI-style check). */
(function (root) {
  const hex = (h) => [1, 3, 5].map((i) => parseInt(h.slice(i, i + 2), 16));
  const lin = (c) => { c /= 255; return c <= 0.03928 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4); };
  const lum = (rgb) => 0.2126 * lin(rgb[0]) + 0.7152 * lin(rgb[1]) + 0.0722 * lin(rgb[2]);
  const ratio = (a, b) => { const x = lum(a), y = lum(b); return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05); };
  const mix = (top, pct, bottom) => top.map((c, i) => Math.round(c * pct + bottom[i] * (1 - pct)));

  // role = 'on-primary' | ['mix', pct, topRole, bottomRole] (top painted at pct over bottom)
  // min: 4.5 text, 3 large text / icon / meaningful non-text
  const PAIRS = [
    ['User bubble text',            'on-primary', 'primary', 4.5],
    ['Assistant bubble text',       'on-surface', 'surface-container-high', 4.5],
    ['Timestamp / caption',         'on-surface-variant', 'surface', 4.5],
    ['Composer text',               'on-surface', 'surface-container-high', 4.5],
    ['Composer placeholder',        'on-surface-variant', 'surface-container-high', 4.5],
    ['Locked composer message',      'on-surface-variant', 'surface', 4.5],
    ['Accept label',                'on-primary', 'primary', 4.5],
    ['Accept label · hover',        'on-primary', ['mix', .10, 'on-primary', 'primary'], 4.5],
    ['Accept label · pressed',      'on-primary', ['mix', .14, 'on-primary', 'primary'], 4.5],
    ['Reject label',                'on-surface', 'surface-container-low', 4.5],
    ['Reject outline (non-text)',   'outline', 'surface-container-low', 3],
    ['Quick-reply label',           'on-surface', 'surface', 4.5],
    ['Quick-reply icon',            'primary', 'surface', 3],
    ['Action label',                'on-surface', 'surface-container-low', 4.5],
    ['Action caption',              'on-surface-variant', 'surface-container-low', 4.5],
    ['Action tile A icon',          'on-primary-container', 'primary-container', 3],
    ['Action tile B icon',          'on-secondary-container', 'secondary-container', 3],
    ['Action tile C icon',          'on-tertiary-container', 'tertiary-container', 3],
    ['Succeeded check',             'primary', 'surface-container-low', 3],
    ['Failed row caption',          'on-error-container', ['mix', .6, 'error-container', 'surface-container-low'], 4.5],
    ['Failed row glyph',            'error', ['mix', .6, 'error-container', 'surface-container-low'], 3],
    ['Strip · error',               'on-error-container', 'error-container', 4.5],
    ['Strip · budget',              'on-tertiary-container', 'tertiary-container', 4.5],
    ['Strip · signed out',          'on-secondary-container', 'secondary-container', 4.5],
    ['Marker · stopped',            'on-surface-variant', 'surface-container-highest', 4.5],
    ['Marker · incomplete',         'on-tertiary-container', 'tertiary-container', 4.5],
    ['Marker · truncated',          'on-surface-variant', 'surface', 4.5],
    ['Confirm · pending chip',      'on-primary-container', 'primary-container', 4.5],
    ['Confirm · approved chip',     'on-primary', 'primary', 4.5],
    ['Confirm · rejected chip',     'on-surface-variant', 'surface-container-highest', 4.5],
    ['Confirm · failed chip',       'on-error-container', 'error-container', 4.5],
    ['Confirm · tier · read',       'on-secondary-container', 'secondary-container', 4.5],
    ['Confirm · tier · change',     'on-tertiary-container', 'tertiary-container', 4.5],
    ['Confirm · tier · critical',   'on-error', 'error', 4.5],
    ['Confirm · critical header',   'on-error-container', 'error-container', 4.5],
    ['Confirm · argument key',      'on-surface-variant', 'surface-container', 4.5],
    ['Confirm · argument value',    'on-surface', 'surface-container', 4.5],
    ['Confirm · “Show full values”', 'primary', 'surface-container', 4.5],
    ['Jump pill label',             'on-surface', 'surface-container-highest', 4.5],
    ['Jump pill arrow',             'primary', 'surface-container-highest', 3],
    ['Jump badge',                  'on-primary', 'primary', 4.5],
    ['Stop button glyph',           'on-inverse-surface', 'inverse-surface', 3],
    ['Typing dots / caret',         'primary', 'surface-container-high', 3],
    ['Usage ring fill',             'primary', 'surface-container-high', 3],
    ['Usage ring track',            'outline', 'surface-container-high', 3],
    ['Inline notice',               'on-surface-variant', 'surface', 4.5]
  ];

  const resolve = (spec, get) => Array.isArray(spec) ? mix(resolve(spec[2], get), spec[1], resolve(spec[3], get)) : hex(get(spec));
  const check = (get) => PAIRS.map((p) => ({ name: p[0], min: p[3], ratio: ratio(resolve(p[1], get), resolve(p[2], get)) }));

  const api = { PAIRS, check, ratio, hex };
  if (typeof module !== 'undefined' && module.exports) module.exports = api; else root.AKContrast = api;
})(typeof window !== 'undefined' ? window : globalThis);
