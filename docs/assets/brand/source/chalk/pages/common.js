// Plumbing shared by the hero, button and demo pages: which variant (?v=a..f), its
// scene file (styles/21-glass-sketch[--v]/src/scene.js) and the fonts it needs.
window.V = (Q.get('v') || 'a').toLowerCase();
window.loadScene = () => new Promise((res, rej) => {
  const s = document.createElement('script');
  s.src = 'scene.js';
  s.onload = () => res(window.SCENE); s.onerror = () => rej(new Error('scene ' + s.src));
  document.head.appendChild(s);
});
window.loadFonts = async () => {
  const fams = ["400 20px Arch", "400 20px Caveat", "700 20px Caveat", "400 20px 'Cabin Sketch'", "700 20px 'Cabin Sketch'"];
  await Promise.all(fams.map((f) => document.fonts.load(f, 'Openbar 0123')));
  await document.fonts.ready;
};
window.mkCanvas = (W, H) => { const c = document.createElement('canvas'); c.width = W; c.height = H; return c; };
