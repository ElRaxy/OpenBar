// Shared helpers for this style's pages (hero, button, demo).
// Pages live in pages/, so the chalk folder (kit/, rec/) is one level up.
window.__ready = false; // render.mjs waits for true
window.ROOT = '../';
window.Q = new URLSearchParams(location.search);

window.loadText = (u) => new Promise((res, rej) => {
  const x = new XMLHttpRequest();
  x.open('GET', u);
  x.onload = () => res(x.responseText);
  x.onerror = () => rej(new Error('load ' + u));
  x.send();
});

// A kit mark (helmet, apple, windows, linux) as a CSS mask, so it takes any colour.
window.markCSS = (name) => `-webkit-mask:url(${ROOT}kit/${name}.svg) center/contain no-repeat;mask:url(${ROOT}kit/${name}.svg) center/contain no-repeat;`;
window.MARK_RATIO = { helmet: 523 / 720, apple: 564 / 720, windows: 1, linux: 620 / 720 };
// The X logo (Simple Icons, CC0).
window.X_PATH = 'M18.901 1.153h3.68l-8.04 9.19L24 22.846h-7.406l-5.8-7.584-6.638 7.584H.474l8.6-9.83L0 1.154h7.594l5.243 6.932ZM17.61 20.644h2.039L6.486 3.24H4.298Z';

window.BUTTONS = {
  mac: { mark: 'apple', title: 'Mac', sub: 'Download · macOS 14+' },
  windows: { mark: 'windows', title: 'Windows', sub: 'Download · Windows 11' },
  linux: { mark: 'linux', title: 'Linux', sub: 'Download · deb, rpm, AppImage' },
  x: { mark: 'x', title: 'Follow', sub: '@_Openbar_ on X' },
};

// Easing.
window.ease = {
  inOut: (x) => (x < 0.5 ? 4 * x * x * x : 1 - Math.pow(-2 * x + 2, 3) / 2),
  out: (x) => 1 - Math.pow(1 - x, 3),
  outExpo: (x) => (x >= 1 ? 1 : 1 - Math.pow(2, -10 * x)),
  sine: (x) => -(Math.cos(Math.PI * x) - 1) / 2,
};
window.clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x));
window.ramp = (t, a, b) => clamp((t - a) / (b - a));

// The recording: rec/meta.json + rec/island/NNNNN.png. Never assume its size or length.
// make.sh may write ../build/timemap.json (idle stretches sped up); without it, time is 1:1.
window.Rec = {
  meta: null, tm: null, cache: new Map(),
  async load() {
    this.meta = JSON.parse(await loadText(ROOT + 'rec/meta.json'));
    try {
      const tm = JSON.parse(await loadText(Q.get('tm') || '../build/timemap.json'));
      if (tm.n === this.meta.n && tm.w === this.meta.w && tm.h === this.meta.h && tm.src.length) this.tm = tm;
    } catch (e) { /* no time map: play as recorded */ }
    return this.meta;
  },
  get dur() { return this.tm ? this.tm.src.length / this.tm.fps : this.meta.n / this.meta.fps; },
  index(t) {
    if (this.tm) return this.tm.src[Math.max(0, Math.min(this.tm.src.length - 1, Math.floor(t * this.tm.fps + 1e-6)))];
    return Math.max(0, Math.min(this.meta.n - 1, Math.floor(t * this.meta.fps + 1e-6)));
  },
  url(i) { return ROOT + 'rec/island/' + String(i).padStart(5, '0') + '.png'; },
  image(i) {
    if (!this.cache.has(i)) {
      this.cache.set(i, new Promise((res) => { const im = new Image(); im.onload = () => res(im); im.onerror = () => res(null); im.src = this.url(i); }));
      if (this.cache.size > 6) this.cache.delete(this.cache.keys().next().value);
    }
    return this.cache.get(i);
  },
  // Show the whole frame for time t in an <img>.
  async show(img, t) {
    const i = this.index(t);
    if (img.dataset.i === String(i)) return i;
    img.dataset.i = String(i);
    img.src = this.url(i);
    try { await img.decode(); } catch (e) { /* keep last */ }
    return i;
  },
  cursor(t) {
    const c = this.meta.cursor;
    return c ? c[this.index(t)] || null : null;
  },
  box(name) {
    const b = this.meta.boxes && this.meta.boxes[name];
    return b || null;
  },
  // Output time (s) at which source frame i shows.
  outTime(i) {
    if (!this.tm) return i / this.meta.fps;
    const k = this.tm.src.findIndex((f) => f >= i);
    return (k < 0 ? this.tm.src.length - 1 : k) / this.tm.fps;
  },
  // Source frames where a click starts.
  clicks() {
    const c = this.meta.cursor || [], out = [];
    for (let i = 0; i < c.length; i++) if (c[i] && c[i][2] && !(c[i - 1] && c[i - 1][2])) out.push(i);
    return out;
  },
  // Story beats in output seconds, from the clicks when there are enough of them
  // (open, allow, ..., focus the reply, send), else spread over the take.
  beats() {
    const k = this.clicks(), n = this.meta.n, T = (i) => this.outTime(i);
    if (k.length >= 4) return { ask: T(k[1]) - 2.2, allow: T(k[1]), answer: T(k[k.length - 2]), send: T(k[k.length - 1]) };
    return { ask: T(n * 0.15), allow: T(n * 0.35), answer: T(n * 0.55), send: T(n * 0.75) };
  },
  // A box grown by pad (frame px) and kept inside the frame: [x, y, w, h].
  crop(name, pad = 0) {
    const m = this.meta, b = this.box(name) || [0, 0, m.w, m.h];
    const x = Math.max(0, b[0] - pad), y = Math.max(0, b[1] - pad);
    return [x, y, Math.min(m.w, b[0] + b[2] + pad) - x, Math.min(m.h, b[1] + b[3] + pad) - y];
  },
  // Panes: parts of the same frame drawn into their own canvases.
  // pane = { box: [x, y, w, h] in frame px, s: scale, x, y: where its canvas sits on the page }
  pane(p, parent = document.body) {
    p.cv = document.createElement('canvas');
    p.cv.width = Math.round(p.box[2] * p.s); p.cv.height = Math.round(p.box[3] * p.s);
    Object.assign(p.cv.style, { position: 'absolute', left: p.x + 'px', top: p.y + 'px' });
    p.ctx = p.cv.getContext('2d');
    p.ctx.imageSmoothingQuality = 'high';
    if (p.before) parent.insertBefore(p.cv, p.before); else parent.appendChild(p.cv);
    return p;
  },
  async drawPanes(t, panes) {
    const im = await this.image(this.index(t));
    if (!im) return;
    for (const p of panes) {
      p.ctx.clearRect(0, 0, p.cv.width, p.cv.height);
      p.ctx.drawImage(im, p.box[0], p.box[1], p.box[2], p.box[3], 0, 0, p.cv.width, p.cv.height);
      if (p.feather) this.feather(p, im);
    }
  },
  // The take's soft shadow stops with a hard edge where the cut-out ended. For a pane with
  // feather: true, fade the shadow out between the opaque body and that edge (measured once
  // on the frame along the pane's middle row and column).
  feather(p, im) {
    if (!p.fz) {
      const c = document.createElement('canvas'); c.width = im.width; c.height = im.height;
      const g = c.getContext('2d'); g.drawImage(im, 0, 0);
      const [bx, by, bw, bh] = p.box, cx = Math.round(bx + bw / 2), cy = Math.round(by + bh / 2);
      const row = g.getImageData(0, cy, im.width, 1).data, col = g.getImageData(cx, 0, 1, im.height).data;
      const edges = (arr, n, a0, a1) => {
        let o0, o1, c0, c1;
        const al = (i) => arr[i * 4 + 3];
        let i = Math.round((a0 + a1) / 2);
        let j = i; while (j > 0 && al(j - 1) >= 250) j--; o0 = j; while (j > 0 && al(j - 1) > 0) j--; c0 = j;
        j = i; while (j < n - 1 && al(j + 1) >= 250) j++; o1 = j; while (j < n - 1 && al(j + 1) > 0) j++; c1 = j;
        return [c0, o0, o1, c1];
      };
      p.fz = { h: edges(row, im.width, bx, bx + bw), v: edges(col, im.height, by, by + bh) };
    }
    const g = p.ctx, W = p.cv.width, H = p.cv.height;
    const tx = (x) => (x - p.box[0]) * p.s, ty = (y) => (y - p.box[1]) * p.s;
    const grad = (lin, [c0, o0, o1, c1], t) => {
      const span = lin ? W : H, q = (v) => Math.max(0, Math.min(1, t(v) / span));
      const gr = lin ? g.createLinearGradient(0, 0, W, 0) : g.createLinearGradient(0, 0, 0, H);
      // Only feather an edge whose shadow is cut off (alpha left at the cut); keep clean ones.
      gr.addColorStop(0, '#000'); gr.addColorStop(q(c0), c0 > 0 ? 'rgba(0,0,0,0)' : '#000');
      gr.addColorStop(q(o0), '#000'); gr.addColorStop(q(o1), '#000');
      gr.addColorStop(q(c1), 'rgba(0,0,0,0)'); gr.addColorStop(1, 'rgba(0,0,0,0)');
      return gr;
    };
    g.save(); g.globalCompositeOperation = 'destination-in';
    g.fillStyle = grad(true, p.fz.h, tx); g.fillRect(0, 0, W, H);
    g.fillStyle = grad(false, p.fz.v, ty); g.fillRect(0, 0, W, H);
    g.restore();
  },
  // The pointer in page px, through whichever pane shows it (first match wins), or null.
  cursorAt(t, panes) {
    const c = this.cursor(t);
    if (!c) return null;
    for (const p of panes) {
      const [bx, by, bw, bh] = p.box;
      if (c[0] >= bx && c[0] <= bx + bw && c[1] >= by && c[1] <= by + bh) {
        return { x: p.x + (c[0] - bx) * p.s, y: p.y + (c[1] - by) * p.s, down: !!c[2], pane: p };
      }
    }
    return null;
  },
};
