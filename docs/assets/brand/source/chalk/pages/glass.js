// Liquid glass over a drawing, per pixel on a canvas (adapted from 05-liquid-glass):
// a signed distance shape, a lens rim that bends the white line work behind it, a
// top-left specular edge, an optional sheen and a contact shadow. Shapes merge with a
// smooth minimum, so drops flow into the island.
//
// The rim samples a sharp copy of the drawing (so lines visibly bend through it) and the
// body a softer one (blurIn), mixed by distance from the edge.

window.SD = {
  box: (cx, cy, hw, hh, r) => (x, y) => {
    const qx = Math.abs(x - cx) - hw + r, qy = Math.abs(y - cy) - hh + r;
    return Math.hypot(Math.max(qx, 0), Math.max(qy, 0)) + Math.min(Math.max(qx, qy), 0) - r;
  },
  circle: (cx, cy, r) => (x, y) => Math.hypot(x - cx, y - cy) - r,
  ellipse: (cx, cy, rx, ry) => (x, y) => { const k = Math.hypot((x - cx) / rx, (y - cy) / ry); return (k - 1) * Math.min(rx, ry); },
  smin: (a, b, k) => { const h = Math.max(0, Math.min(1, 0.5 + 0.5 * (b - a) / k)); return b + (a - b) * h - k * h * (1 - h); },
  union: (fs, k) => (x, y) => { let d = fs[0](x, y); for (let i = 1; i < fs.length; i++) d = SD.smin(d, fs[i](x, y), k); return d; },
};
SD.rbox = (cx, cy, hw, hh, r, ang) => {
  const c = Math.cos(-ang), s = Math.sin(-ang), f = SD.box(0, 0, hw, hh, r);
  return (x, y) => { const dx = x - cx, dy = y - cy; return f(dx * c - dy * s, dx * s + dy * c); };
};

const __bufs = {};
function frosted(key, src, blur, sat) {
  const W = src.width, H = src.height;
  let c = __bufs[key];
  if (!c || c.width !== W || c.height !== H) { c = __bufs[key] = document.createElement('canvas'); c.width = W; c.height = H; }
  const g = c.getContext('2d', { willReadFrequently: true });
  g.save(); g.clearRect(0, 0, W, H);
  g.filter = `${blur > 0 ? `blur(${blur}px) ` : ''}saturate(${sat})`;
  g.drawImage(src, 0, 0); g.restore();
  // over black: transparent parts of the drawing count as black, faint lines as faint
  const d = g.getImageData(0, 0, W, H).data;
  for (let i = 0; i < d.length; i += 4) { const a = d[i + 3] / 255; if (a < 1) { d[i] *= a; d[i + 1] *= a; d[i + 2] *= a; } }
  return d;
}

// dst: visible context (already holding the drawing); src: canvas with the drawing.
// o: band, bend, tint, tintRGB, blur (rim), blurIn (body), sat, chroma, specGain, low,
//    sheen (0..1 brighter top), mag {cx, cy, m}, shadow, shadowY, shadowR, shadowRGB, pad,
//    edge (0..1 extra thin white outline, reads on black), alpha (body opacity, 1 = solid).
window.drawGlass = (dst, src, sdf, bbox, o = {}) => {
  const W = dst.canvas.width, H = dst.canvas.height;
  const band = o.band || 22, bend = o.bend || 26, tint = o.tint ?? 0.5;
  const T = o.tintRGB || [10, 11, 13], sat = o.sat ?? 1, chroma = o.chroma || 0;
  const specGain = o.specGain ?? 1, lowK = o.low ?? 0.08, mag = o.mag, sheen = o.sheen ?? 0.06, edge = o.edge ?? 0.25;
  const pad = o.pad ?? 40;
  const x0 = Math.max(0, Math.floor(bbox[0] - pad)), y0 = Math.max(0, Math.floor(bbox[1] - pad));
  const x1 = Math.min(W, Math.ceil(bbox[2] + pad)), y1 = Math.min(H, Math.ceil(bbox[3] + pad + 20));
  if (x1 <= x0 || y1 <= y0) return;
  const fr = frosted('rim', src, o.blur ?? 0.6, sat);
  const fb = (o.blurIn ?? 6) === (o.blur ?? 0.6) ? fr : frosted('in', src, o.blurIn ?? 6, sat);
  const img = dst.getImageData(x0, y0, x1 - x0, y1 - y0), d = img.data, bw = x1 - x0;
  const Lx = -0.55, Ly = -0.83;
  const sh = o.shadow ?? 0.3, shy = o.shadowY ?? 10, shr = o.shadowR ?? 30, shc = o.shadowRGB || [0, 0, 0];
  const top = bbox[1], hgt = Math.max(1, bbox[3] - bbox[1]);
  const at = (buf, px, py, c) => {
    const sx = Math.max(0, Math.min(W - 1, Math.round(px))), sy = Math.max(0, Math.min(H - 1, Math.round(py)));
    return buf[(sy * W + sx) * 4 + c];
  };
  for (let y = y0; y < y1; y++) {
    for (let x = x0; x < x1; x++) {
      const i = ((y - y0) * bw + (x - x0)) * 4;
      const sd = sdf(x + 0.5, y + 0.5);
      if (sd > 0.5) {
        if (sh > 0) {
          const ss = sdf(x + 0.5, y + 0.5 - shy);
          if (ss < shr) {
            const k = sh * Math.pow(1 - Math.max(0, ss) / shr, 2);
            if (d[i + 3] < 255) {
              d[i] = shc[0]; d[i + 1] = shc[1]; d[i + 2] = shc[2]; d[i + 3] = Math.max(d[i + 3], 255 * k * 1.6);
            } else { d[i] *= 1 - k; d[i + 1] *= 1 - k; d[i + 2] *= 1 - k; }
          }
        }
        continue;
      }
      const e = 1.0;
      let nx = sdf(x + 0.5 + e, y + 0.5) - sdf(x + 0.5 - e, y + 0.5);
      let ny = sdf(x + 0.5, y + 0.5 + e) - sdf(x + 0.5, y + 0.5 - e);
      const nl = Math.hypot(nx, ny) || 1; nx /= nl; ny /= nl;
      const depth = -sd;
      const t = Math.max(0, 1 - depth / band);
      const disp = bend * Math.pow(t, 2.2);
      let bx = x, by = y;
      if (mag) { bx = mag.cx + (x - mag.cx) / mag.m; by = mag.cy + (y - mag.cy) / mag.m; }
      const m = Math.min(1, Math.pow(t, 0.6) * 1.25);
      const sx = bx + nx * disp, sy = by + ny * disp;
      const smp = (c, k) => at(fr, sx + nx * disp * k, sy + ny * disp * k, c) * m + at(fb, bx + nx * disp * k, by + ny * disp * k, c) * (1 - m);
      let r = smp(0, chroma), g = smp(1, 0), b = smp(2, -chroma);
      const tn = tint + 0.08 * t;
      r = r * (1 - tn) + T[0] * tn; g = g * (1 - tn) + T[1] * tn; b = b * (1 - tn) + T[2] * tn;
      // sheen: a little light caught near the top of the shape
      const sy0 = Math.max(0, 1 - (y - top) / hgt);
      const shn = sheen * sy0 * sy0;
      r += (255 - r) * shn; g += (255 - g) * shn; b += (255 - b) * shn;
      const low = lowK * t * Math.max(0, ny);
      r *= 1 - low; g *= 1 - low; b *= 1 - low;
      const rim = Math.exp(-depth / 1.4);
      const dot = nx * Lx + ny * Ly;
      let spec = specGain * (rim * (dot > 0 ? 0.85 * dot : 0.3 * -dot) + 0.12 * Math.exp(-depth / 6) * Math.max(0, dot)) + edge * rim;
      spec = Math.min(1, spec);
      r += (255 - r) * spec; g += (255 - g) * spec; b += (255 - b) * spec;
      const a = Math.max(0, Math.min(1, 0.5 - sd)) * (o.alpha ?? 1);
      const da = d[i + 3] / 255, oa = a + da * (1 - a);
      if (oa <= 0) continue;
      d[i] = (r * a + d[i] * da * (1 - a)) / oa; d[i + 1] = (g * a + d[i + 1] * da * (1 - a)) / oa; d[i + 2] = (b * a + d[i + 2] * da * (1 - a)) / oa;
      d[i + 3] = 255 * oa;
    }
  }
  dst.putImageData(img, x0, y0);
};
