// Renders the README's pictures from openbar.run's own pages, served by the
// site's dev server, so they always look like the site.
//   node render.mjs <part> <out dir>
// part: hero | buttons | grids | demo. Env: SITE_URL (the dev server), SITE_DIR
// (the openbar-site checkout, for playwright-core), VERSIONS (JSON, for the buttons).
// Moving parts go through Chrome's virtual time: the page's clock, timers and
// animations stand still between frames, so no frame is ever dropped or late.
import { createRequire } from "node:module";
import { mkdirSync } from "node:fs";
import { join, resolve } from "node:path";

const [part, out] = process.argv.slice(2);
const SITE = (process.env.SITE_URL ?? "http://localhost:4321").replace(/\/$/, "");
const SITE_DIR = process.env.SITE_DIR;
if (!part || !out || !SITE_DIR) {
  console.error("usage: SITE_URL=… SITE_DIR=… node render.mjs hero|buttons|grids|demo <out dir>");
  process.exit(2);
}
const { chromium } = createRequire(resolve(SITE_DIR, "package.json"))("playwright-core");

/** Same outfits and moods on every run: the figures and the demo draw from Math.random. */
const SEED = Number(process.env.SEED ?? 7);
function seeded(seed) {
  let s = seed >>> 0 || 1;
  Math.random = () => {
    s ^= s << 13;
    s >>>= 0;
    s ^= s >> 17;
    s ^= s << 5;
    s >>>= 0;
    return s / 4294967296;
  };
  // The demo screen tells the page when an act has played through.
  window.__actsDone = [];
  addEventListener("message", (e) => {
    if (e.data?.source === "openbar-screen" && e.data.type === "act-done") window.__actsDone.push(e.data.id);
  });
}

/**
 * Sets the MacBook's width on the hero (1 = 1000 CSS px), where the site would fit the whole
 * device under the headline. The figures beside it then fill the picture's height instead of
 * reaching down to the device's base, which is out of the picture.
 */
async function sizeMac(context, scale) {
  const patches = [
    // src/scripts/show.ts, measure(), the hero's framing
    [/s0 = (Math\.min\(vw \* \.6, 880, \(vh - heroBottom - 36\) \/ \.8\) \/ 1e3);/, `s0 = ${scale};`],
    // src/scripts/buddies/index.ts, layout()
    [/const macBottom = (y0 \+ \(stageEl\?\.offsetHeight \?\? 800\) \* s0);/, "const macBottom = Math.min(vh, $1);"],
  ];
  await context.route(/\/src\/scripts\/(show|buddies\/index)\.ts(\?|$)/, async (route) => {
    const response = await route.fetch();
    let body = await response.text();
    const [re, to] = route.request().url().includes("buddies") ? patches[1] : patches[0];
    if (!re.test(body)) throw new Error(`the site's code changed: ${re} no longer matches ${route.request().url()}`);
    body = body.replace(re, to);
    await route.fulfill({ response, body });
  });
}

async function open(viewport, { scale = 1, reducedMotion = "no-preference", path = "/", macScale = null } = {}) {
  const browser = await chromium.launch({ channel: "chrome" });
  const context = await browser.newContext({ viewport, deviceScaleFactor: scale, reducedMotion, colorScheme: "dark" });
  // Nothing leaves the machine: no visit counts, no GitHub API.
  await context.route("https://openbar-stats.vercel.app/**", (r) => r.fulfill({ status: 204 }));
  await context.route("https://api.github.com/**", (r) => r.fulfill({ status: 503, body: "{}" }));
  await context.addInitScript(seeded, SEED);
  if (macScale) await sizeMac(context, macScale);
  const page = await context.newPage();
  await page.goto(SITE + path, { waitUntil: "load" });
  await page.evaluate(() => document.fonts.ready);
  const cdp = await context.newCDPSession(page);
  /** Stops the page's clock; `tick(ms)` then moves it on by exactly that much. */
  const freeze = () => cdp.send("Emulation.setVirtualTimePolicy", { policy: "pause" });
  const tick = (ms) =>
    new Promise((resolve) => {
      cdp.once("Emulation.virtualTimeBudgetExpired", resolve);
      void cdp.send("Emulation.setVirtualTimePolicy", { policy: "advance", budget: ms });
    });
  return { browser, page, freeze, tick };
}

const screenFrame = (page) => page.frames().find((f) => f.url().includes("/screen"));
async function waitFor(fn, what, ms = 20000) {
  const end = Date.now() + ms;
  for (;;) {
    if (await fn()) return;
    if (Date.now() > end) throw new Error(`timed out waiting for ${what}`);
    await new Promise((r) => setTimeout(r, 100));
  }
}
const pad = (i) => String(i).padStart(5, "0");

// The hero, as the top of openbar.run in 16:9: the lockup where the nav sits, the headline, and
// the upper part of a larger MacBook with the agents beside it. The demo screen shows a little
// larger text, so the island reads at README size, and its island opens on the list of sessions,
// then closes again.
async function hero() {
  const W = 1600, H = 900, FPS = 25, LOOP = 8, BLEND = 0.6;
  const ZOOM = Number(process.env.HERO_ZOOM ?? 1.4);
  const MAC = Number(process.env.HERO_MAC ?? 1.04);
  const { browser, page, freeze, tick } = await open({ width: W, height: H + 1 }, { macScale: MAC });
  await page.addStyleTag({
    content: `
      [data-nav], .show-ctas, .show-acts, .skip { display: none !important; }
      .show-hero { top: 34px !important; }
      .show-title { font-size: 62px !important; }
      .show-sub { margin-top: 12px !important; font-size: 17px !important; }
      .rd-lockup { display: flex; align-items: center; justify-content: center; gap: 10px; margin: 0 0 20px; color: var(--color-ink); }
      .rd-lockup .rd-helmet { width: 20px; height: 28px; background: var(--color-ink);
        -webkit-mask: url(/brand/helmet.svg) center / contain no-repeat; mask: url(/brand/helmet.svg) center / contain no-repeat; }
      .rd-lockup .wordmark { font-size: 24px; }
      .mbp-frame { width: calc(1512px / ${ZOOM}) !important; height: calc(982px / ${ZOOM}) !important;
        transform: scale(calc(var(--wn) * 0.966 / 1512 * ${ZOOM})) !important; }
    `,
  });
  await page.evaluate(() => {
    const lockup = document.createElement("div");
    lockup.className = "rd-lockup";
    lockup.innerHTML = '<span class="rd-helmet"></span><span class="wordmark">Openbar</span>';
    document.querySelector("[data-hero]").prepend(lockup);
  });
  // A new size makes the page measure the hero again without its buttons.
  await page.setViewportSize({ width: W, height: H });
  await waitFor(() => screenFrame(page)?.evaluate(() => !!window.__demo).catch(() => false), "the demo screen");
  await waitFor(() => page.evaluate(() => !!document.querySelector(".buddies:not([hidden])")), "the figures");
  // The lid has opened and the figures have hopped in.
  await page.waitForTimeout(3500);
  const camS = await page.evaluate(() => document.querySelector("[data-stage]").style.getPropertyValue("--cam-s"));
  if (Math.abs(Number(camS) - MAC) > 1e-6) throw new Error(`the MacBook is at ${camS}, not ${MAC}: the site's show.ts changed`);
  const screen = screenFrame(page);
  await screen.evaluate((zoom) => {
    const { scenes, world } = window.__demo;
    scenes.sceneSee();
    // The screen is 1512 / zoom points wide now: both windows sit lower and narrower, side by side,
    // so the open island has the wallpaper around it and covers only their title bars.
    const w = Math.round(1512 / zoom);
    const frames = {
      "t-pay": { x: 34, y: 300, w: Math.round(w * 0.5) - 44, h: 330 },
      "t-ledger": { x: Math.round(w * 0.5) + 10, y: 270, w: Math.round(w * 0.5) - 44, h: 320 },
    };
    world.useWorld.setState((s) => ({
      terms: s.terms.map((t) => (frames[t.id] ? { ...t, frame: frames[t.id] } : t)),
      revision: s.revision + 1,
    }));
  }, ZOOM);
  await page.waitForTimeout(800);
  await freeze();
  const total = Math.round((LOOP + BLEND) * FPS);
  const at = (s) => Math.round(s * FPS);
  for (let i = 0; i < total; i++) {
    if (i === at(0.7)) await screen.evaluate(() => window.__demo.useIsland.getState().pointerEnter());
    if (i === at(6.5)) await screen.evaluate(() => window.__demo.useIsland.getState().pointerExit());
    await page.screenshot({ path: join(out, `f${pad(i)}.png`) });
    await tick(1000 / FPS);
  }
  await browser.close();
  console.log(JSON.stringify({ fps: FPS, frames: total, loop: at(LOOP), blend: at(BLEND), still: at(4) }));
}

// The download buttons and the X button: the site's own button, with each system's mark,
// name and version, on a transparent background.
async function buttons() {
  const versions = JSON.parse(process.env.VERSIONS ?? "{}");
  const { browser, page } = await open({ width: 600, height: 160 }, { scale: 3 });
  const X = "M14.234 10.162 22.977 0h-2.072l-7.591 8.824L7.251 0H.258l9.168 13.343L.258 24H2.33l8.016-9.318L16.749 24h6.993zm-2.837 3.299-.929-1.329L3.076 1.56h3.182l5.965 8.532.929 1.329 7.754 11.09h-3.182z";
  const items = [
    { name: "mac", mark: "/desktop/apple.svg", label: "Download for Mac", tail: versions.mac },
    { name: "windows", mark: "/brand/windows.svg", label: "Download for Windows", tail: versions.windows },
    { name: "linux", mark: "/brand/linux.svg", label: "Download for Linux", tail: versions.linux },
    {
      name: "x",
      mark: `data:image/svg+xml,${encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="${X}"/></svg>`)}`,
      label: "Follow on X",
      tail: "@_Openbar_",
    },
  ];
  const sizes = {};
  for (const it of items) {
    if (it.name !== "x" && !it.tail) throw new Error(`no version for ${it.name}`);
    const box = await page.evaluate((it) => {
      const src = document.querySelector(".show-ctas .dl");
      const btn = src.cloneNode(true);
      btn.removeAttribute("data-download");
      btn.removeAttribute("href");
      const mark = btn.querySelector(".dl-mark");
      mark.removeAttribute("data-dl-mark");
      mark.style.setProperty("--mark", `url("${it.mark}")`);
      if (it.name === "linux") mark.style.width = "16px";
      if (it.name === "x") mark.style.width = "14px";
      btn.querySelector(".dl-label").textContent = it.label;
      // Without release data at build time the site's button has no version: add the slot.
      let tail = btn.querySelector(".dl-version");
      if (!tail) {
        tail = document.createElement("span");
        tail.className = "dl-version";
        // The site's scoped styles match on the component's data-astro-cid attribute.
        for (const a of btn.querySelector(".dl-label").attributes)
          if (a.name.startsWith("data-astro-cid")) tail.setAttribute(a.name, a.value);
        btn.append(tail);
      }
      tail.textContent = it.tail;
      // The site's white glow under the button would end in a hard edge at the picture's border,
      // and on GitHub's light theme the white pill needs a hairline to stand out.
      btn.style.boxShadow = "inset 0 1px 0 rgb(255 255 255 / 0.9), 0 0 0 1px rgb(0 0 0 / 0.1), 0 1px 2px rgb(0 0 0 / 0.3)";
      document.querySelector("#rd-stage")?.remove();
      const stage = document.createElement("div");
      stage.id = "rd-stage";
      stage.style.cssText = "position:fixed;inset:0;z-index:2147483647;display:flex;align-items:center;justify-content:center;background:transparent";
      stage.append(btn);
      document.body.append(stage);
      document.documentElement.style.background = "transparent";
      document.body.style.background = "transparent";
      for (const el of document.body.children) if (el !== stage) el.style.visibility = "hidden";
      const r = btn.getBoundingClientRect();
      return { x: r.x, y: r.y, width: r.width, height: r.height };
    }, it);
    // Room for the hairline and the small shadow below it.
    const m = 3;
    await page.screenshot({
      path: join(out, `${it.name}.png`),
      omitBackground: true,
      clip: { x: box.x - m, y: box.y - m, width: box.width + 2 * m, height: box.height + 2 * m },
    });
    sizes[it.name] = { width: Math.round(box.width + 2 * m), height: Math.round(box.height + 2 * m) };
  }
  await browser.close();
  console.log(JSON.stringify(sizes));
}

// The agents and the terminals, as their sections on the site: every tile at once, the
// terminals in rows instead of the rolling strip (the site's own reduced-motion layout).
async function grids() {
  const { browser, page } = await open({ width: 1200, height: 900 }, { scale: 2, reducedMotion: "reduce" });
  await page.addStyleTag({
    content: `
      [data-nav], footer, .show, .skip { display: none !important; }
      main > section { display: none !important; }
      main > section.rd-on { display: block !important; }
      [data-reveal] [data-reveal-item] { opacity: 1 !important; transform: none !important; filter: none !important; }
      .agents .seg, .agents .agents-body, .agents .agents-toggle-row, .agents .agents-more, .agent-tip,
      .terms .terms-note, .terms .terms-more { display: none !important; }
      .agents { padding: 56px 20px 60px !important; }
      .agents-head { margin-bottom: 8px; }
      .terms { padding: 56px 0 60px !important; }
      .terms-track { padding: 8px 40px !important; }
      body { background: #0a0a0b !important; }
    `,
  });
  const shots = {};
  for (const [name, sel] of [
    ["agents", "section.agents"],
    ["terminals", "section.terms"],
  ]) {
    await page.evaluate((sel) => {
      for (const s of document.querySelectorAll("main > section")) s.classList.toggle("rd-on", s.matches(sel));
      const more = document.querySelector("[data-agents-more]");
      if (more && more.getAttribute("aria-expanded") === "false") more.click();
      for (const r of document.querySelectorAll("[data-reveal]")) r.dataset.reveal = "in";
      scrollTo(0, 0);
    }, sel);
    // A lazy icon (Terminal's) in a section that was hidden may not have loaded yet.
    await page.evaluate(async (sel) => {
      const imgs = [...document.querySelectorAll(`${sel} img`)];
      for (const img of imgs) img.loading = "eager";
      await Promise.all(imgs.map((img) => img.decode().catch(() => {})));
    }, sel);
    await page.waitForTimeout(800);
    const el = page.locator(sel);
    await el.screenshot({ path: join(out, `${name}.png`) });
    shots[name] = await el.boundingBox();
  }
  await browser.close();
  console.log(JSON.stringify(shots));
}

// The demo, as it plays on openbar.run: the MacBook, the camera's way in to the notch, then
// each act with its tab and caption while the scroll moves through it (the tab's line fills).
// A first run only times the acts (each plays until the screen says it has played through);
// the second records them, walking each act's stretch of scroll in that time.
async function demo() {
  const FPS = Number(process.env.DEMO_FPS ?? 20);
  // The acts play faster than on the site, so all six fit in one GIF of a sensible length and size.
  const SPEED = Number(process.env.DEMO_SPEED ?? 1.5);
  const timing = await playDemo(FPS, SPEED, null);
  const result = await playDemo(FPS, SPEED, timing);
  console.log(JSON.stringify({ fps: FPS, speed: SPEED, frames: result.frames, acts: timing }));
}

async function playDemo(FPS, SPEED, timing) {
  const W = 1600, H = 900;
  const capture = !!timing;
  const { browser, page, freeze, tick } = await open({ width: W, height: H + 1 });
  await page.addStyleTag({ content: "[data-nav], .show-ctas, .show-tools, .skip { display: none !important; }" });
  await page.setViewportSize({ width: W, height: H });
  await waitFor(() => screenFrame(page)?.evaluate(() => !!window.__demo).catch(() => false), "the demo screen");
  await waitFor(() => page.evaluate(() => !!document.querySelector(".buddies:not([hidden])")), "the figures");
  await page.waitForTimeout(3500);
  const stage = await page.evaluate(() => {
    const show = document.querySelector("[data-show]");
    const probe = document.createElement("div");
    probe.style.cssText = "position:absolute;height:100svh";
    show.append(probe);
    const svh = probe.offsetHeight;
    probe.remove();
    const pills = [...document.querySelectorAll("[data-pill]")].map((b) => b.dataset.pill);
    return { top: show.offsetTop, svh, pills };
  });
  // src/data/stage.ts
  const LEAD = 0.62, ACT = 0.42;
  const scrollY = (y) =>
    page.evaluate((y) => {
      if (window.lenis) window.lenis.scrollTo(y, { immediate: true, force: true });
      else scrollTo(0, y);
    }, y);
  await freeze();
  let i = 0;
  const step = async (speed = 1) => {
    if (capture) await page.screenshot({ path: join(out, `f${pad(i)}.png`) });
    i++;
    await tick((1000 * speed) / FPS);
  };
  const ease = (t) => (t < 0.5 ? 2 * t * t : 1 - Math.pow(-2 * t + 2, 2) / 2);
  // The whole MacBook for a moment, then the camera moves in to the first act.
  for (let k = 0; k < FPS * 1.2; k++) await step();
  const to = stage.top + stage.svh * (LEAD + 0.02);
  const zoomFrames = Math.round(FPS * 2.4);
  for (let k = 1; k <= zoomFrames; k++) {
    await scrollY(to * ease(k / zoomFrames));
    await step();
  }
  const longest = Math.round((FPS * Number(process.env.ACT_MAX ?? 18)) / SPEED);
  const beat = Math.round((FPS * 1.2) / SPEED);
  const acts = [];
  for (const [n, id] of stage.pills.entries()) {
    const start = stage.top + stage.svh * (LEAD + n * ACT);
    await page.evaluate(() => (window.__actsDone.length = 0));
    const length = timing ? timing[n].frames : longest;
    let doneAt = -1;
    let k = 0;
    for (; k < length; k++) {
      await scrollY(start + stage.svh * ACT * Math.min(0.97, 0.03 + (0.94 * k) / Math.max(1, length - 1)));
      await step(SPEED);
      if (timing) continue;
      if (doneAt < 0 && (await page.evaluate((id) => window.__actsDone.includes(id), id))) doneAt = k;
      if (doneAt >= 0 && k - doneAt >= beat) break;
    }
    acts.push({ id, frames: Math.min(k + 1, length), done: doneAt >= 0 });
  }
  await browser.close();
  return timing ? { frames: i } : acts;
}

const run = { hero, buttons, grids, demo }[part];
if (!run) {
  console.error(`unknown part ${part}`);
  process.exit(2);
}
mkdirSync(out, { recursive: true });
await run();
