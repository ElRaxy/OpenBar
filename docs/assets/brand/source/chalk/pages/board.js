// White line work on black, drawn on a canvas (so the glass can bend it).
// rough.js (vendored, MIT) makes the strokes; we draw its paths ourselves so every
// stroke can be revealed progressively (k = 0..1) and styled per pen.
//
//   const I = Ink(ctx)                       toolkit bound to one canvas
//   I.line(x1, y1, x2, y2, pen, k)           pen: {w, a, rough, bow, multi, dash, color, chalk, seed}
//   I.rect / rrect / circle / ellipse / path / arrow / dim / balloon / box / grid / text
window.SVGNS = 'http://www.w3.org/2000/svg';
const __gen = rough.generator();
const __lenSvg = document.createElementNS(SVGNS, 'svg');
const __lenPath = document.createElementNS(SVGNS, 'path');
__lenSvg.appendChild(__lenPath);
__lenSvg.style.cssText = 'position:absolute;width:0;height:0;visibility:hidden';
document.documentElement.appendChild(__lenSvg);
const __lens = new Map();
const pathLen = (d) => {
  let L = __lens.get(d);
  if (L === undefined) { __lenPath.setAttribute('d', d); L = __lenPath.getTotalLength(); __lens.set(d, L); }
  return L;
};
const __p2d = new Map();
const p2d = (d) => { let p = __p2d.get(d); if (!p) { p = new Path2D(d); __p2d.set(d, p); } return p; };

// Seeded random for deterministic extras.
window.rng = (seed) => () => { seed = (seed * 16807) % 2147483647; return seed / 2147483647; };

// Pre-loaded marks (white SVGs in kit/), tinted on demand.
window.MARKS = {};
window.loadMarks = (names = ['helmet', 'apple', 'windows', 'linux']) => Promise.all(names.map((n) => new Promise((res) => {
  const im = new Image(); im.onload = () => { MARKS[n] = im; res(); }; im.onerror = () => res(); im.src = ROOT + 'kit/' + n + '.svg';
})));
window.X_IMG = null;
window.loadX = () => new Promise((res) => {
  const im = new Image();
  im.onload = () => { X_IMG = im; res(); };
  im.src = 'data:image/svg+xml;utf8,' + encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="240" height="240"><path fill="#fff" d="${X_PATH}"/></svg>`);
});

window.Ink = (ctx) => {
  const I = {};
  const opts = (p, seed) => ({
    seed: (p.seed || 1) + seed, roughness: p.rough ?? 0.35, bowing: p.bow ?? 0.4,
    strokeWidth: p.w ?? 1.6, stroke: '#fff', disableMultiStroke: !p.multi, preserveVertices: true,
    ...(p.fill ? { fill: '#fff', fillStyle: p.fillStyle || 'hachure', hachureGap: p.hgap || 6, fillWeight: p.fw || 1, hachureAngle: p.hangle ?? -41 } : {}),
  });
  // Draw a rough drawable with pen p, revealed to k (0..1).
  I.draw = (dr, p, k = 1) => {
    if (k <= 0) return;
    const paths = __gen.toPaths(dr);
    const col = p.color || '#fff', a = p.a ?? 1;
    ctx.save();
    ctx.lineCap = p.cap || 'round'; ctx.lineJoin = 'round';
    ctx.strokeStyle = col; ctx.fillStyle = col;
    const strokes = paths.filter((q) => q.stroke && q.stroke !== 'none');
    const total = strokes.reduce((s, q) => s + pathLen(q.d), 0) || 1;
    let acc = 0;
    for (const q of paths) {
      if (q.fill && q.fill !== 'none' && (!q.stroke || q.stroke === 'none')) {
        ctx.globalAlpha = a * (p.fa ?? 0.2) * k; ctx.fill(p2d(q.d)); continue;
      }
      const L = pathLen(q.d);
      const f = Math.max(0, Math.min(1, (k * total - acc) / L));
      acc += L;
      if (f <= 0) continue;
      const passes = p.chalk ? 3 : 1;
      for (let s = 0; s < passes; s++) {
        ctx.save();
        if (p.chalk) { ctx.translate((s - 1) * 0.7, (s % 2 ? 0.6 : -0.4)); ctx.globalAlpha = a * (s === 1 ? 0.75 : 0.35); } else ctx.globalAlpha = a;
        ctx.lineWidth = (q.strokeWidth || p.w || 1.6) * (p.chalk && s !== 1 ? 0.55 : 1);
        if (p.dash && f >= 1) ctx.setLineDash(p.dash);
        else if (f < 1) ctx.setLineDash([L * f, L + 2]);
        ctx.stroke(p2d(q.d));
        ctx.restore();
      }
    }
    ctx.restore();
  };
  // Seeds come from the geometry, so a shape looks the same in every frame (no boil).
  const S = (...n) => { let h = 7; for (const v of n.flat(2)) h = (h * 31 + Math.round(+v * 10)) % 9973; return Math.abs(h) + 1; };
  I.line = (x1, y1, x2, y2, p, k) => I.draw(__gen.line(x1, y1, x2, y2, opts(p, S(x1, y1, x2, y2))), p, k);
  I.rect = (x, y, w, h, p, k) => I.draw(__gen.rectangle(x, y, w, h, opts(p, S(x, y, w, h))), p, k);
  I.circle = (x, y, d, p, k) => I.draw(__gen.circle(x, y, d, opts(p, S(x, y, d))), p, k);
  I.ellipse = (x, y, w, h, p, k) => I.draw(__gen.ellipse(x, y, w, h, opts(p, S(x, y, w, h))), p, k);
  I.path = (d, p, k) => I.draw(__gen.path(d, opts(p, S(d.length, d.slice(1, 12).split(/[ ,A-Z]/).filter(Boolean)))), p, k);
  I.poly = (pts, p, k) => I.draw(__gen.linearPath(pts, opts(p, S(pts))), p, k);
  I.rrectD = (x, y, w, h, r) => {
    r = Math.min(r, w / 2, h / 2);
    return `M${x + r} ${y} H${x + w - r} Q${x + w} ${y} ${x + w} ${y + r} V${y + h - r} Q${x + w} ${y + h} ${x + w - r} ${y + h} H${x + r} Q${x} ${y + h} ${x} ${y + h - r} V${y + r} Q${x} ${y} ${x + r} ${y} Z`;
  };
  I.rrect = (x, y, w, h, r, p, k) => I.path(I.rrectD(x, y, w, h, r), p, k);
  // Box drawn as four lines that run past the corners (construction style).
  I.box = (x, y, w, h, over, p, k = 1) => {
    const e = [[x - over, y, x + w + over, y], [x + w, y - over, x + w, y + h + over], [x + w + over, y + h, x - over, y + h], [x, y + h + over, x, y - over]];
    e.forEach((l, i) => I.line(...l, p, clamp(k * 4 - i)));
  };
  // Curved arrow with an open head.
  I.arrow = (x1, y1, x2, y2, bend, p, k = 1, head = 14) => {
    const mx = (x1 + x2) / 2, my = (y1 + y2) / 2, dx = x2 - x1, dy = y2 - y1;
    const cx = mx - dy * bend, cy = my + dx * bend;
    I.path(`M${x1} ${y1} Q${cx} ${cy} ${x2} ${y2}`, p, clamp(k * 1.25));
    const a = Math.atan2(y2 - cy, x2 - cx), hk = clamp(k * 5 - 4);
    for (const s of [-1, 1]) I.line(x2, y2, x2 - head * Math.cos(a + s * 0.42), y2 - head * Math.sin(a + s * 0.42), p, hk);
  };
  // Dimension line: extension ticks, arrowheads at both ends, a label at the middle.
  // o: {head, filled, tick, gap (break the line for the label), label font {..text opts}, off (label offset)}
  I.dim = (x1, y1, x2, y2, label, p, k = 1, o = {}) => {
    const a = Math.atan2(y2 - y1, x2 - x1), L = Math.hypot(x2 - x1, y2 - y1);
    const h = o.head || 13, sp = o.spread || 0.3, tick = o.tick ?? 9;
    const ux = Math.cos(a), uy = Math.sin(a), nx = -uy, ny = ux;
    const kk = clamp(k * 1.3);
    if (o.gap && label) {
      const g = o.gap / 2, mx = (x1 + x2) / 2, my = (y1 + y2) / 2;
      I.line(x1, y1, mx - ux * g, my - uy * g, p, kk);
      I.line(x2, y2, mx + ux * g, my + uy * g, p, kk);
    } else I.line(x1, y1, x2, y2, p, kk);
    const hk = clamp(k * 4 - 2.6);
    for (const [x, y, d] of [[x1, y1, 1], [x2, y2, -1]]) {
      if (o.filled) {
        if (hk > 0) {
          ctx.save(); ctx.globalAlpha = (p.a ?? 1) * hk; ctx.fillStyle = p.color || '#fff';
          ctx.beginPath(); ctx.moveTo(x, y);
          ctx.lineTo(x + d * h * Math.cos(a + sp * 0.6), y + d * h * Math.sin(a + sp * 0.6));
          ctx.lineTo(x + d * h * Math.cos(a - sp * 0.6), y + d * h * Math.sin(a - sp * 0.6));
          ctx.closePath(); ctx.fill(); ctx.restore();
        }
      } else {
        I.line(x, y, x + d * h * Math.cos(a + sp), y + d * h * Math.sin(a + sp), p, hk);
        I.line(x, y, x + d * h * Math.cos(a - sp), y + d * h * Math.sin(a - sp), p, hk);
      }
      if (tick) I.line(x - nx * tick, y - ny * tick, x + nx * tick, y + ny * tick, p, hk);
    }
    if (label && o.font) {
      const off = o.off ?? 0, mx = (x1 + x2) / 2 + nx * off, my = (y1 + y2) / 2 + ny * off;
      I.text(label, mx, my, { align: 'center', base: 'middle', ...o.font, k: clamp(k * 2 - 1), rot: o.rot ? a : 0 });
    }
    return L;
  };
  // Numbered balloon with a leader to (tx, ty) ending in a dot.
  I.balloon = (x, y, r, num, tx, ty, p, k = 1, font = {}) => {
    const a = Math.atan2(ty - y, tx - x);
    I.circle(x, y, r * 2, p, clamp(k * 2));
    I.line(x + r * Math.cos(a), y + r * Math.sin(a), tx, ty, p, clamp(k * 2 - 0.8));
    if (k > 0.9) { ctx.save(); ctx.globalAlpha = (p.a ?? 1) * clamp((k - 0.9) * 10); ctx.fillStyle = p.color || '#fff'; ctx.beginPath(); ctx.arc(tx, ty, p.dot ?? 3.5, 0, 7); ctx.fill(); ctx.restore(); }
    if (num != null) I.text(String(num), x, y + (font.dy ?? 1), { align: 'center', base: 'middle', size: r * 1.15, ...font, k: clamp(k * 3 - 0.6) });
  };
  // Even grid (crisp, not rough): minor and major lines.
  I.grid = (x0, y0, x1, y1, step, a, major = 0, ma = 0, col = '#fff') => {
    ctx.save(); ctx.strokeStyle = col; ctx.lineWidth = 1;
    const run = (st, al) => {
      ctx.globalAlpha = al; ctx.beginPath();
      for (let x = x0 + ((st - (x0 % st)) % st); x <= x1; x += st) { ctx.moveTo(Math.round(x) + 0.5, y0); ctx.lineTo(Math.round(x) + 0.5, y1); }
      for (let y = y0 + ((st - (y0 % st)) % st); y <= y1; y += st) { ctx.moveTo(x0, Math.round(y) + 0.5); ctx.lineTo(x1, Math.round(y) + 0.5); }
      ctx.stroke();
    };
    if (a) run(step, a);
    if (major && ma) run(major, ma);
    ctx.restore();
  };
  // Text. f: {font, size, weight, color, a, align, base, spacing, k (left-to-right reveal), rot}
  I.text = (str, x, y, f = {}) => {
    const k = f.k ?? 1;
    if (k <= 0) return;
    ctx.save();
    ctx.font = `${f.style || ''} ${f.weight || 400} ${f.size || 22}px '${f.font || 'Arch'}'`;
    ctx.fillStyle = f.color || '#fff'; ctx.globalAlpha = f.a ?? 1;
    ctx.textAlign = f.align || 'left'; ctx.textBaseline = f.base || 'alphabetic';
    if (f.spacing) ctx.letterSpacing = f.spacing + 'px';
    ctx.translate(x, y);
    if (f.rot) ctx.rotate(f.rot);
    const lines = String(f.upper ? str.toUpperCase() : str).split('\n');
    const lh = (f.lh || 1.2) * (f.size || 22);
    if (k < 1) {
      const w = Math.max(...lines.map((l) => ctx.measureText(l).width));
      const x0 = f.align === 'center' ? -w / 2 : f.align === 'right' ? -w : 0;
      ctx.beginPath(); ctx.rect(x0 - 4, -(f.size || 22) * 2, (w + 8) * k, lh * lines.length + (f.size || 22) * 4); ctx.clip();
    }
    lines.forEach((l, i) => ctx.fillText(l, 0, i * lh));
    ctx.restore();
  };
  I.measure = (str, f = {}) => {
    ctx.save(); ctx.font = `${f.style || ''} ${f.weight || 400} ${f.size || 22}px '${f.font || 'Arch'}'`;
    if (f.spacing) ctx.letterSpacing = f.spacing + 'px';
    const w = ctx.measureText(f.upper ? str.toUpperCase() : str).width; ctx.restore(); return w;
  };
  // A kit mark, tinted. (x, y) is the centre; h the height.
  I.mark = (name, x, y, h, color = '#fff', a = 1) => {
    const im = name === 'x' ? X_IMG : MARKS[name];
    if (!im) return;
    const ratio = name === 'x' ? 1 : (MARK_RATIO[name] || 1), w = h * ratio;
    const c = document.createElement('canvas'); c.width = Math.ceil(w * 2); c.height = Math.ceil(h * 2);
    const g = c.getContext('2d'); g.drawImage(im, 0, 0, c.width, c.height);
    g.globalCompositeOperation = 'source-in'; g.fillStyle = color; g.fillRect(0, 0, c.width, c.height);
    ctx.save(); ctx.globalAlpha = a; ctx.drawImage(c, x - w / 2, y - h / 2, w, h); ctx.restore();
  };
  // A kit mark as a white outline only (lw px), for line drawings of the helmet.
  I.markOutline = (name, x, y, h, lw = 2, color = '#fff', a = 1) => {
    const im = MARKS[name];
    if (!im) return;
    const w = h * (MARK_RATIO[name] || 1), pad = Math.ceil(lw * 2 + 2);
    const c = document.createElement('canvas'); c.width = Math.ceil(w + pad * 2); c.height = Math.ceil(h + pad * 2);
    const g = c.getContext('2d');
    for (let i = 0; i < 16; i++) { const an = i / 16 * Math.PI * 2; g.drawImage(im, pad + Math.cos(an) * lw, pad + Math.sin(an) * lw, w, h); }
    g.globalCompositeOperation = 'destination-out'; g.drawImage(im, pad, pad, w, h);
    g.globalCompositeOperation = 'source-in'; g.fillStyle = color; g.fillRect(0, 0, c.width, c.height);
    ctx.save(); ctx.globalAlpha = a; ctx.drawImage(c, x - w / 2 - pad, y - h / 2 - pad); ctx.restore();
  };
  // Dot grid (notebook).
  I.dots = (x0, y0, x1, y1, step, r, a, col = '#fff') => {
    ctx.save(); ctx.fillStyle = col; ctx.globalAlpha = a; ctx.beginPath();
    for (let y = y0; y <= y1; y += step) for (let x = x0; x <= x1; x += step) { ctx.moveTo(x + r, y); ctx.arc(x, y, r, 0, 7); }
    ctx.fill(); ctx.restore();
  };
  // Chalk grain: black specks over everything drawn so far (static, seeded).
  I.grain = (amount = 0.5, seed = 11) => {
    const W = ctx.canvas.width, H = ctx.canvas.height, key = `${W}x${H}:${seed}`;
    if (!window.__grain || __grain.key !== key) {
      const c = document.createElement('canvas'); c.width = W; c.height = H;
      const g = c.getContext('2d'), r = rng(seed);
      g.fillStyle = '#000';
      for (let i = 0; i < W * H * 0.09; i++) { g.globalAlpha = 0.3 + r() * 0.7; g.fillRect(Math.floor(r() * W), Math.floor(r() * H), 1 + (r() < 0.2), 1); }
      window.__grain = { key, c };
    }
    ctx.save(); ctx.globalAlpha = amount; ctx.drawImage(__grain.c, 0, 0); ctx.restore();
  };
  I.ctx = ctx;
  return I;
};
