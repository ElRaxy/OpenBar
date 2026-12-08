# Brand assets

| File | Use |
| --- | --- |
| `openbar-hero.gif` | The README banner, a six-second loop at 1600 × 450: Openbar in white chalk, and a glass island over a chalk sketch of its sessions with a costumed Clawd in each row. |
| `openbar-hero.png` | A still frame of the banner. |
| `social-preview.png` | The repository's social preview, 1280 × 640: the banner on black. |
| `../readme/download/*.png` | The README's download buttons for Mac, Windows and Linux, 1120 × 320, on a transparent background. |
| `../readme/social/x.png` | The README's X button (follow @_Openbar_), 1120 × 320, like the download buttons. |
| `../readme/agents/*.svg`, `../readme/terminals/*.svg` | The agent and terminal grids, drawn in chalk on a black panel in both GitHub themes. |
| `../readme/openbar-demo.gif` | The README demo: a real recording of the island on a chalkboard. |

## The chalk set

Everything in the table is drawn by the pages in `source/chalk/pages/`, which Chrome renders frame by frame through Playwright. `scene.js` holds the look: grainy chalk strokes on black, Caveat and Cabin Sketch handwriting, and clear glass that bends the chalk at its rim (`glass.js`). The mascots are the app's own sprites: `build.sh` bundles `windows/src/sessions/clawd` into the pages, and `pages/mascot.js` picks generic outfits only.

To render it all again (needs Node with `playwright-core`, Google Chrome, bun, gifski, and Python 3 with Pillow, NumPy and fontTools):

```sh
bash docs/assets/brand/source/chalk/build.sh            # or: grids | buttons | hero | demo
```

When an agent or a terminal joins the grids, update the plain grids in `source/chalk/base/` (as `../readme/section-label.py` labels them), then run `build.sh grids`. `grids.py` restyles them from `grid.json` and `gridfix.py` adds the tiles and the black panel.

The demo needs a take in `source/chalk/rec/`, which is not committed. A take is the island and one Terminal window recorded on a pure white backdrop without the cursor, plus the pointer log. `matte.py` cuts them out to transparent frames and `meta.json` (the shapes become opaque, the shadows become black with alpha), and `feather.py` softens the shadow's outer edge. `timemap.py` then speeds up the still stretches so the GIF stays under 8 MB.

The fonts in `source/chalk/fonts/` (Caveat, Cabin Sketch, Architects Daughter) are under the SIL Open Font License; `pages/rough.js` is rough.js 4.6.6 (MIT).

## The earlier glass banner

`source/glass.html` draws the helmet and the word into a mask, turns the mask into a rounded bevel with a distance field, and lights it in a WebGL shader: smoky violet glass, a lavender rim and a beam that crosses the word once per loop. The lettering is [Saira](https://fonts.google.com/specimen/Saira) Black, stretched wide, under the SIL Open Font License.

To record it again, serve this folder and run the recorder with Playwright:

```sh
cd docs/assets/brand/source
python3 -m http.server 5288 &
node record.mjs "http://127.0.0.1:5288/glass.html" frames 1280 360 150 6 2
gifski --fps 25 --width 1600 --quality 85 -o ../openbar-hero.gif frames/f*.png
```

The page takes query parameters: `text`, `w`, `h`, `fill`, `stretch`, `bevel`, `period`, `t` for a still at a given second, and `tag` for a line under the word, which the social preview uses (`?w=1280&h=640&fill=0.72&tag=…`).

## The earlier glass download buttons

The same page draws an operating system's mark in place of the helmet: `mark` takes an SVG (`marks/apple.svg`, `marks/windows.svg`, `marks/linux.svg`). The Apple mark is from [Simple Icons](https://simpleicons.org) (CC0); the Windows panes and the Tux are drawn here. Record each one, then put the cards together:

```sh
for b in apple:mac:Mac windows:windows:Windows linux:linux:Linux; do
  IFS=: read mark name text <<<"$b"
  node record.mjs "http://127.0.0.1:5288/glass.html?w=540&h=112&mark=marks/$mark.svg&text=$text&stretch=1.25&t=1.2" glass/$name.png 540 112 1 6 2
done
python3 buttons.py glass ../../readme/download
```
