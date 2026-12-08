// Openbar's agent mascots (the real pixel Clawd / Codex sprites from the app,
// via clawd.js) drawn crisp at any scale. Only generic wardrobe parts.
//   drawMascot(ctx, {costume, character, motion, t, cx, cy, px, alpha})
// cx, cy = centre of the 17x14 body frame; px = size of one sprite pixel.
window.MASCOTS = {
  chef:     { shell: 'clay',  hat: 'chef',        eyewear: 'none',    extra: 'coffee' },
  beanie:   { shell: 'sky',   hat: 'beanie',      eyewear: 'glasses', extra: 'scarf' },
  topHat:   { shell: 'orchid', hat: 'topHat',     eyewear: 'monocle', extra: 'bowTie' },
  crown:    { shell: 'amber', hat: 'crown',       eyewear: 'none',    extra: 'none' },
  party:    { shell: 'mint',  hat: 'party',       eyewear: 'shades',  extra: 'none' },
  propeller:{ shell: 'rose',  hat: 'propeller',   eyewear: 'round',   extra: 'flower' },
  wizard:   { shell: 'iris',  hat: 'sorcererHat', eyewear: 'none',    extra: 'none' },
  cap:      { shell: 'coral', hat: 'cap',         eyewear: 'none',    extra: 'headphones' },
  beret:    { shell: 'moss',  hat: 'beret',       eyewear: 'none',    extra: 'bow' },
  codex:    { shell: 'clay',  hat: 'none',        eyewear: 'none',    extra: 'none' },
};
const _spriteCache = new Map();
window.mascotSprite = (costume, character = 'clawd', motion = 'rest', t = 0.3) => {
  const C = window.Clawd, seed = C.seed(JSON.stringify(costume) + character);
  const key = JSON.stringify([costume, character, motion, Math.round(t * 12)]);
  if (_spriteCache.has(key)) return _spriteCache.get(key);
  const g = C.grid(costume, C.pose(motion, t, seed, {}), character);
  const c = document.createElement('canvas'); c.width = 24; c.height = 22;
  const x = c.getContext('2d');
  g.forEach((row, y) => row.forEach((col, xx) => { if (col) { x.fillStyle = col; x.fillRect(xx, y, 1, 1); } }));
  _spriteCache.set(key, c);
  return c;
};
window.drawMascot = (ctx, o) => {
  const sp = mascotSprite(o.costume, o.character || 'clawd', o.motion || 'rest', o.t || 0);
  const p = o.px || 3;
  ctx.save();
  ctx.imageSmoothingEnabled = false;
  ctx.globalAlpha = o.alpha ?? 1;
  // body frame 17x14 starts at sprite (3, 8): centre it on (cx, cy)
  ctx.drawImage(sp, Math.round(o.cx - (3 + 8.5) * p), Math.round(o.cy - (8 + 7) * p), 24 * p, 22 * p);
  ctx.restore();
};
