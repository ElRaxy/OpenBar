// The chalk set: thick grainy chalk strokes on black, big loose handwriting (Caveat,
// Cabin Sketch), clear glass that barely tints and only bends the chalk at its rim, and
// the app's own costumed agents. Loaded by hero.html, button.html and demo.html.
(() => {
  const CH = { w: 3.2, a: 0.9, rough: 1.5, bow: 1.3, chalk: true };
  const CH2 = { w: 2.2, a: 0.6, rough: 1.7, bow: 1.4, chalk: true };
  const NOTE = { font: 'Caveat', weight: 700, color: '#F4F4F4' };
  const GLASS = { tintRGB: [26, 27, 29], tint: 0.14, blur: 0.4, blurIn: 0.4, band: 30, bend: 48, sheen: 0.03, edge: 0.45, specGain: 1.7, shadow: 0 };
  const scribble = (I, x0, x1, y, amp, pen, k = 1, seed = 1) => {
    const r = rng(seed), pts = [];
    for (let x = x0; x <= x1; x += 22) pts.push([x, y + (r() - 0.5) * amp]);
    I.poly(pts, pen, k);
  };

  // ---------------- hero ----------------
  const hero = {
    LOOP: 6,
    draw(t, K) {
      const { B, O, W, H } = K, ph = (t / 6) * Math.PI * 2;
      // left: the name in chalk, underlined twice
      B.mark('helmet', 150, 196, 150, '#F2F2F2', 0.95);
      B.text('Openbar', 246, 252, { font: 'Cabin Sketch', weight: 700, size: 136, color: '#F4F4F4' });
      scribble(B, 252, 772, 284, 7, CH, 1, 3);
      scribble(B, 300, 700, 300, 6, { ...CH2, a: 0.45 }, 1, 5);
      B.text('every coding agent, one notch.', 254, 372, { ...NOTE, size: 44, a: 0.82 });
      // right: what the island holds, drawn in chalk; the glass hangs over it
      B.rrect(1110, 14, 140, 30, 15, { ...CH2, a: 0.7, fill: true, hgap: 7, fa: 0 });
      [72, 118, 164].forEach((y, i) => {
        B.circle(958, y, 26, { ...CH2, a: 0.75 });
        scribble(B, 990, 1170 + i * 30, y - 6, 4, { ...CH2, a: 0.7 }, 1, 11 + i);
        scribble(B, 990, 1090, y + 8, 3, { ...CH2, a: 0.4 }, 1, 21 + i);
        B.rrect(1350, y - 12, 66, 24, 12, { ...CH2, a: 0.6 });
      });
      // one note, drawn in and wiped each loop
      const on = (a, b) => ease.inOut(ramp(t, a, b)), off = 1 - ease.inOut(ramp(t, 5.3, 5.85));
      B.text('allow · answer · reply', 1262, 328, { ...NOTE, size: 40, k: on(0.5, 1.4), a: off * 0.95 });
      B.arrow(1470, 300, 1430, 206, 0.35, { ...CH, w: 2.6, a: 0.85 * off }, on(1.3, 2.0), 16);
      B.circle(1180, 390, 70, { ...CH2, a: 0.35 });
      B.grain(0.6, 5);
      // the agents: a costumed Clawd in each avatar circle (static pose, a small
      // bob on the loop's own phase so frame 0 == frame LOOP)
      const bob = (i) => Math.round(Math.sin(ph + i * 2.1) * 1.5);
      [['chef', 'clawd'], ['beanie', 'clawd'], ['codex', 'codex']].forEach(([m, ch], i) =>
        drawMascot(K.bc, { costume: MASCOTS[m], character: ch, motion: 'rest', t: 0.3, cx: 958, cy: [72, 118, 164][i] + 3 + bob(i), px: 2.5 }));
      // and one riding up in the drop, from the chalk circle into the island
      const u = Math.pow((1 - Math.cos(ph + 0.6)) / 2, 3);
      const dy = 392 - u * 176, dr = 38 + 6 * u;
      K.blit();
      // clear glass island breathing a little, the drop rising into it
      const hh = 150 + 8 * (1 - Math.cos(ph)) / 2;
      const isl = SD.box(1180, 42 - (150 - hh) * 0, 296, hh, 84);
      const drop = SD.circle(1180, dy, dr);
      K.glass(SD.union([isl, drop], 44), [870, 0, 1490, 430], GLASS);
      // the passenger sits on top of the glass so the tint doesn't dim it
      drawMascot(K.oc, { costume: MASCOTS.topHat, character: 'clawd', motion: 'rest', t: 0.3, cx: 1180, cy: dy + 4, px: 2.5, alpha: 0.95 * (1 - ease.inOut(ramp(u, 0.7, 0.95))) });
    },
  };

  // ---------------- buttons ----------------
  const button = (K, k, b) => {
    const { B, bc } = K, x = k === 'x';
    const px = 8, py = 6, pw = 544, ph = 146, r = 36, cx = 82, cy = 79;
    const plate = new Path2D(B.rrectD(px, py, pw, ph, r));
    bc.save(); bc.shadowColor = 'rgba(0,0,0,.35)'; bc.shadowBlur = 6; bc.shadowOffsetY = 2;
    bc.fillStyle = '#0A0A0A'; bc.fill(plate); bc.restore();
    bc.save(); bc.clip(plate);
    B.line(156, 22, 152, 138, { ...CH2, w: 2, a: 0.6 });
    B.grain(0.5, 9);
    bc.restore();
    B.rrect(px + 2, py + 2, pw - 4, ph - 4, r - 2, { ...CH, w: 2.6, a: 0.9 });
    K.blit();
    const O = K.over();
    if (x) O.mark('x', cx, cy, 40, '#F6F6F6');
    else O.mark(b.mark, cx, cy - 2, { apple: 50, windows: 44, linux: 52 }[b.mark], '#F6F6F6');
    O.text(b.title, 180, x ? 84 : 82, { font: 'Cabin Sketch', weight: 700, size: x ? 64 : 58, color: '#F6F6F6' });
    O.text(b.sub, 182, x ? 126 : 124, { font: 'Caveat', weight: 700, size: x ? 34 : 31, color: '#DADADA' });
  };

  // ---------------- demo ----------------
  let L = {};
  const demo = {
    IN: 0.8, OUT: 0.8,
    async layout(K) {
      const { W, H } = K;
      const ib = Rec.crop('island', 0), wb = Rec.crop('window', 30);
      const si = K.fit(ib, 600, 350), sw = K.fit(wb, 450, 290);
      const is = K.pane({ box: ib, s: si, x: Math.round(W - 60 - ib[2] * si), y: 0 });
      const wi = K.pane({ box: wb, s: sw, feather: true, x: 26, y: H - 26 - wb[3] * sw });
      for (const p of [wi, is]) p.cv.parentNode.insertBefore(p.cv, document.getElementById('top'));
      K.P = [wi, is];
      const I = K.rect(is, 'island'), T = K.rect(wi, 'window');
      L = { I, T, bx: I[0] + I[2] * 0.023, bw: I[2] * 0.954, B: Rec.beats() };
      // A big Clawd drawn in chalk in the empty space right of the terminal; it is
      // wiped into "and it lands here" when the reply arrives.
      const sp = mascotSprite(MASCOTS.topHat, 'clawd', 'rest', 0.3), d = sp.getContext('2d').getImageData(0, 0, 24, 22).data;
      const r = rng(77), px = [];
      for (let y = 0; y < 22; y++) for (let x = 0; x < 24; x++) {
        const i = (y * 24 + x) * 4; if (d[i + 3] < 10) continue;
        const lum = (0.3 * d[i] + 0.59 * d[i + 1] + 0.11 * d[i + 2]) / 255;
        if (lum < 0.18) continue;                       // eyes and dark seams stay black
        px.push({ x, y, a: 0.35 + 0.62 * lum, o: y + r() * 2.2, v: Math.floor(r() * 4) });
      }
      px.sort((p, q) => p.o - q.o);
      // overlapping chalk dabs (P+4 wide on a P grid) so it reads as strokes, not tiles
      const P = 11, Q = P + 4, tiles = [0, 1, 2, 3].map((k) => {
        const c = mkCanvas(Q, Q), g = c.getContext('2d'), rr = rng(300 + k);
        for (let n = 0; n < Q * Q * 2.4; n++) {
          const x = rr() * Q, y = rr() * Q, e = Math.min(x, y, Q - x, Q - y) / 3;   // softer at the edges
          g.fillStyle = `rgba(244,244,244,${(0.25 + rr() * 0.75) * Math.min(1, e)})`; g.fillRect(x, y, 1 + (rr() < 0.35), 1);
        }
        return c;
      });
      const cx = T[0] + T[2] + 215, cy = T[1] + T[3] * 0.8 - 70;
      L.chalk = { px, P, tiles, ox: Math.round(cx - 12 * P), oy: Math.round(cy - 13 * P), layer: mkCanvas(24 * P + 4, 22 * P + 4) };
    },
    draw(t, tt, a, K, cur) {
      const { B, O, T: TI, W, H } = K, { I, T, bx, bw } = L, Bt = L.B, IN = this.IN;
      const ib = I[1] + I[3], lx = bx - 10, row = I[1] + I[3] * 0.19;
      B.rrect(bx - 16, -40, bw + 32, ib + 56, 54, { ...CH2, a: 0.6 * a });
      const note = (s0, s1) => { const st = IN + Math.max(0.3, s0), en = IN + s1; return [ease.out(ramp(t, st, st + 0.8)), a * (1 - ease.inOut(ramp(t, en, en + 0.5)))]; };
      let [k, o] = note(Bt.ask, Bt.allow + 2.6);
      if (k > 0 && o > 0) {
        B.text('it asks first', lx - 50, row + 62, { ...NOTE, size: 40, k, a: o, align: 'right' });
        B.arrow(lx - 70, row + 30, lx - 6, row + 2, 0.3, { ...CH, w: 2.6, a: 0.9 * o }, clamp(k * 1.4 - 0.3));
      }
      [k, o] = note(Bt.answer - 0.4, Bt.send + 0.6);
      if (k > 0 && o > 0) {
        B.text('answer it here', lx - 40, ib - 16, { ...NOTE, size: 40, k, a: o, align: 'right' });
        B.arrow(lx - 34, ib - 34, lx - 4, ib - 52, -0.3, { ...CH, w: 2.6, a: 0.9 * o }, clamp(k * 1.4 - 0.3));
      }
      [k, o] = note(Bt.send + 0.2, Rec.dur + 5);
      if (k > 0 && o > 0) {
        const tx = T[0] + T[2] + 8, ty = T[1] + T[3] * 0.8;
        B.text('and it lands here', tx + 40, ty - 34, { ...NOTE, size: 38, k, a: o });
        B.arrow(tx + 60, ty - 26, tx + 2, ty, 0.25, { ...CH, w: 2.6, a: 0.9 * o }, clamp(k * 1.4 - 0.3));
      }
      B.text('every coding agent, one notch.', W - 40, H - 34, { ...NOTE, size: 30, align: 'right', a: 0.75 * a });
      B.text('31 agents', 70, 130, { ...NOTE, size: 54, a: 0.85 * a });
      B.text('16 terminals', 110, 196, { ...NOTE, size: 54, a: 0.6 * a });
      scribble(B, 70, 300, 150, 5, { ...CH2, a: 0.5 * a }, 1, 31);
      { // chalk Clawd: drawn in, held, then smudged away just before the reply note
        const C = L.chalk, tq = t - IN, send = Bt.send + 0.2;
        const drawK = ease.inOut(ramp(tq, 0.4, Math.max(2, Math.min(8, send - 3))));
        const wipe = ease.inOut(ramp(tq, send - 1.5, send + 0.25));
        if (drawK > 0 && wipe < 1) {
          const g = C.layer.getContext('2d'), n = Math.floor(drawK * C.px.length);
          g.clearRect(0, 0, C.layer.width, C.layer.height);
          for (let i = 0; i < n; i++) { const p = C.px[i]; g.globalAlpha = p.a; g.drawImage(C.tiles[p.v], 2 + p.x * C.P - 2, 2 + p.y * C.P - 2); }
          g.globalAlpha = 1;
          const bc = K.bc;
          bc.save();
          if (wipe > 0) {
            bc.filter = `blur(${(wipe * 6).toFixed(2)}px)`;
            for (const sx of [-1, 1, -2]) { bc.globalAlpha = a * 0.3 * wipe * (1 - wipe); bc.drawImage(C.layer, C.ox + sx * wipe * 34, C.oy + wipe * 8 * Math.abs(sx)); }
          }
          bc.globalAlpha = a * (1 - wipe);
          bc.drawImage(C.layer, C.ox, C.oy);
          bc.restore();
        }
      }
      // the logo in the corner, drawn in chalk like the rest (no glass pill)
      B.mark('helmet', W - 226, H - 116, 40, '#F2F2F2', 0.95 * a);
      B.text('Openbar', W - 196, H - 100, { font: 'Cabin Sketch', weight: 700, size: 44, color: '#F4F4F4', a });
      // the five agents of the take, standing on a chalk line under the words
      scribble(B, 64, 340, 290, 4, { ...CH2, a: 0.55 * a }, 1, 41);
      B.grain(0.55, 5);
      const tq = t - IN, asking = tq > Bt.ask && tq < Bt.allow + 0.3, question = tq > Bt.allow + 1.6 && tq < Bt.send;
      [['chef', 'clawd', asking ? 'ask' : 'work'], ['beanie', 'clawd', question ? 'ask' : 'work'], ['wizard', 'clawd', 'work'],
       ['party', 'clawd', 'work'], ['codex', 'codex', 'work']].forEach(([m, ch, mo], i) =>
        drawMascot(K.bc, { costume: MASCOTS[m], character: ch, motion: mo, t: t + i * 0.37, cx: 90 + i * 56, cy: 262, px: 2.6, alpha: a }));
      K.blit();
      if (cur) {
        const r = cur.down ? 11 : 14;
        drawGlass(K.tc, K.under(), SD.circle(cur.x, cur.y, r), [cur.x - r, cur.y - r, cur.x + r, cur.y + r], { ...GLASS, tint: 0.1, band: 9, bend: 9, pad: 10, edge: 0.7, shadow: 0.25, shadowY: 3, shadowR: 7 });
        if (cur.down) TI.circle(cur.x, cur.y, 40, { w: 2.2, a: 0.9, rough: 1.2, bow: 1 });
      }
    },
  };

  window.SCENE = { bg: '#080808', hero, button, demo };
})();
