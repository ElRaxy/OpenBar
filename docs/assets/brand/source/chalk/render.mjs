// Render a style page to PNG frames or a still, deterministically.
//
//   node kit/render.mjs still  <page.html?query> <out.png> <w> <h> [t=0] [dsf=2] [--transparent]
//   node kit/render.mjs frames <page.html?query> <outdir>  <w> <h> [fps=25] [dsf=1]
//   node kit/render.mjs gif    <page.html?query> <out.gif> <w> <h> [fps=25] [width=W] [quality=85]
//
// The page contract: set window.LOOP (seconds) and window.seek(t) (sync or
// async, draws the frame at time t), then window.__ready = true. A page with
// no seek() is captured as is. Pages are loaded from file:// with file access,
// so they can read ../../rec/frames/*.png and ../../kit/*.
import fs from 'fs';
import path from 'path';
import { execFileSync } from 'child_process';
import { createRequire } from 'module';
const require = createRequire(import.meta.url);
// playwright-core from PLAYWRIGHT_CORE (a path) or the usual module lookup.
const { chromium } = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

const [mode, page0, out, W, H, a5, a6, a7] = process.argv.slice(2);
if (!mode || !page0 || !out) {
  console.error('usage: render.mjs still|frames|gif page out w h ...');
  process.exit(2);
}
const transparent = process.argv.includes('--transparent');
const w = +W, h = +H;
const dsf = mode === 'still' ? +(a6 || 2) : mode === 'frames' ? +(a6 || 1) : 1;
const url = page0.startsWith('http') || page0.startsWith('file:') ? page0 : 'file://' + path.resolve(page0.split('?')[0]) + (page0.includes('?') ? '?' + page0.split('?').slice(1).join('?') : '');

const browser = await chromium.launch({
  channel: 'chrome', headless: true,
  args: ['--allow-file-access-from-files', '--disable-web-security', '--font-render-hinting=none', '--enable-unsafe-swiftshader', '--use-angle=metal'],
});
const ctx = await browser.newContext({ viewport: { width: w, height: h }, deviceScaleFactor: dsf });
const page = await ctx.newPage();
let errs = 0;
page.on('pageerror', (e) => { errs++; console.error('pageerror', e.message); });
page.on('console', (m) => { if (m.type() === 'error') { errs++; console.error('console', m.text()); } });
await page.goto(url);
await page.waitForFunction(() => window.__ready === true || document.readyState === 'complete', null, { timeout: 120000 });
await page.waitForFunction(() => window.__ready === true || !('__ready' in window) || window.__ready === undefined, null, { timeout: 120000 }).catch(() => {});
await page.evaluate(() => document.fonts && document.fonts.ready);
await page.waitForTimeout(150);
const hasSeek = await page.evaluate(() => typeof window.seek === 'function');
const seek = async (t) => { if (hasSeek) await page.evaluate(async (t) => { await window.seek(t); }, t); };

if (mode === 'still') {
  await seek(+(a5 || 0));
  fs.mkdirSync(path.dirname(path.resolve(out)), { recursive: true });
  await page.screenshot({ path: out, omitBackground: transparent });
} else {
  const fps = +(a5 || 25);
  const loop = await page.evaluate(() => window.LOOP || 4);
  const n = Math.round(loop * fps);
  const dir = mode === 'frames' ? out : fs.mkdtempSync('/private/tmp/rs-frames-');
  fs.rmSync(dir, { recursive: true, force: true });
  fs.mkdirSync(dir, { recursive: true });
  for (let i = 0; i < n; i++) {
    await seek(i / fps);
    await page.screenshot({ path: path.join(dir, String(i).padStart(5, '0') + '.png'), omitBackground: transparent });
  }
  if (mode === 'gif') {
    const gw = +(a6 || w), q = +(a7 || 85);
    const files = fs.readdirSync(dir).filter((f) => f.endsWith('.png')).sort().map((f) => path.join(dir, f));
    execFileSync('gifski', ['--fps', String(fps), '--width', String(gw), '--quality', String(q), '-o', out, ...files], { stdio: 'inherit' });
    fs.rmSync(dir, { recursive: true, force: true });
  }
  console.log(mode, out, n, 'frames');
}
await browser.close();
process.exit(errs ? 1 : 0);
