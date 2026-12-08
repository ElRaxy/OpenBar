# Brand assets

The README's pictures look like [openbar.run](https://openbar.run) because they are rendered from it: the site's own pages, served by its dev server, recorded in Chrome.

| File | Use |
| --- | --- |
| `openbar-hero.gif` | The README banner, an eight-second loop at 1600 × 900 (16:9): the site's hero with the Openbar lockup on top, the headline, the upper part of the MacBook with its island opening onto the list of sessions, and the voxel agents beside it. |
| `openbar-hero.png` | A still of the banner, with the island open. |
| `social-preview.png` | The repository's social preview, 1280 × 640: the top half of that still. |
| `../readme/download/*.png` | The download buttons for Mac, Windows and Linux: the site's white button with each system's mark and its current version, at 3×, on a transparent background. |
| `../readme/social/x.png` | The X button (follow @_Openbar_): the same button with the X mark and the handle. |
| `../readme/agents/agents.png`, `../readme/terminals/terminals.png` | The site's agents and terminals sections, every tile at once, at 2×. |
| `../readme/openbar-demo.gif` | The demo as it plays on the site: the MacBook, the camera's way in to the notch, then all six chapters with their tabs and captions. |

## Rendering them again

You need a checkout of openbar-site, the site's repository, with its packages installed (`bun install`), next to this repository or named by `SITE_DIR`, plus Node, Google Chrome, gifski, and Python 3 with Pillow and NumPy.

```sh
bash docs/assets/brand/source/site/build.sh            # or: hero | buttons | grids | demo
```

`build.sh` uses the site's dev server: one already running for that checkout, or one it starts on port 4399 and stops at the end (it refuses to start when something else holds that port). `SITE_URL` points it at another one. A production build won't do, because the demo screen exposes the controls the hero needs only in dev.

`render.mjs` opens the site's home page in Chrome through the site's own `playwright-core`, hides what a README can't use (the nav, the page's buttons, the demo's Pause button) and records. Anything that moves is recorded in Chrome's virtual time: the page's clock, timers and animations stand still between two frames, so no frame comes out late or missing on a slow machine. `Math.random` is seeded, so the agents usually wear the same outfits from one run to the next.

- `hero`: to fit 16:9, the headline is a little smaller than on the site and the MacBook a little larger (`HERO_MAC`, 1.04 of its 1000 px drawing), so the picture ends partway down its screen. `render.mjs` sets that size by patching one line of the site's `show.ts` (and the figures' `macBottom` in `buddies/index.ts`) as the dev server sends them, and stops with an error if either line has changed. The demo screen also shows its text a little larger than on the site, so the island can be read at README size, and its two terminals sit below the island. The island opens onto the list of sessions and closes again. `frames.py loop` fades the frames rendered after the loop's end into its first ones, so the loop has no seam.
- `buttons`: a copy of the site's download button with each mark, label and version. The versions come from `Resources/Info.plist`, `windows/src-tauri/tauri.conf.json` and `windows/src-tauri/tauri.linux.conf.json`, so run `build.sh buttons` after a version bump. The site's white glow under the button is left out, since it would end in a hard edge at the picture's border, and a hairline keeps the white button visible on GitHub's light theme. `build.sh` prints each button's size; the widths in README.md are about 0.92 of those.
- `grids`: the agents and terminals sections in the site's reduced-motion layout, which puts the terminals in rows instead of the rolling strip. When an agent or a terminal joins, add it to the site first, then run `build.sh grids`.
- `demo`: a first run times each chapter, which plays until the demo screen reports that it has played through (18 seconds at most). The second run records it, walking through the chapter's stretch of scroll in that time so the line in its tab fills as it does on the site. The chapters play at 1.5× speed (`DEMO_SPEED`) to keep the GIF near 8 MB, and its last frames fade back into the first.

The GIFs are encoded with gifski at the best quality that fits their budget (5 MB for the hero, a little over 8 MB for the demo). Its lossy mode is never used, because it leaves ghosts of faded parts behind. `frames.py check` then compares every GIF frame with its source frame and fails below 30 dB.

The marks in the pictures belong to their owners; [the terminal marks' sources](../readme/terminals/SOURCES.md) list where each terminal's mark comes from. The lettering is the site's: Mona Sans, Geist Mono and the Saira wordmark, under the SIL Open Font License.
