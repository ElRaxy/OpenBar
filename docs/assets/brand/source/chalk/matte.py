"""Cut the island and the demo Terminal window out of a take shot over a white
backdrop, into RGBA frames + rec/meta.json for the demo page.

  python3 matte.py <take> rec [fps=25] [scale=0.625]

<take>.mov is an obcap recording (no cursor) and <take>.jsonl its pointer log.

Over pure white, everything that is not the backdrop is either an opaque
shape (island, window: alpha 1 after filling holes) or a black shadow /
anti-aliased black edge, where pixel = (1 - a) * 255, so a = 1 - min(rgb)/255
exactly. Menu bar items are dropped by keeping only the big components.
The window title (it shows the account name and the tmux command) is
repainted as "orbit-docs". The cursor is not in the video; its track comes
from the obcap pointer log and goes into meta.json for styles to draw.
"""
import json
import os
import shutil
import subprocess
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFont
from scipy import ndimage

base, out = sys.argv[1], sys.argv[2]
fps = float(sys.argv[3]) if len(sys.argv) > 3 else 25.0
scale = float(sys.argv[4]) if len(sys.argv) > 4 else 0.625

SW, SH = 3024, 1964                      # capture px (2x points)
X0, Y0, X1, Y1 = 760, 0, 2264, 1832      # crop in capture px (union of island + window + shadow)
WIN_TITLE = (980, 862, 2110, 912)        # title text area of the window, capture px
OW, OH = round((X1 - X0) * scale), round((Y1 - Y0) * scale)

log = [json.loads(l) for l in open(base + ".jsonl")]
t0 = [l for l in log if l.get("meta") == "firstFrame"][0]["pts"]
stop = [l for l in log if l.get("meta") == "stop"][0]
dur = stop["lastPTS"] - t0
pts = [(l["t"] - t0, l["x"], l["y"], l.get("l", 0)) for l in log if "x" in l]
pts.sort()

idir = os.path.join(out, "island")
shutil.rmtree(idir, ignore_errors=True)
os.makedirs(idir)

font = ImageFont.truetype("/System/Library/Fonts/SFNS.ttf", 26)

proc = subprocess.Popen(
    ["ffmpeg", "-v", "error", "-i", base + ".mov", "-vf", f"fps={fps},crop={X1-X0}:{Y1-Y0}:{X0}:{Y0}",
     "-f", "rawvideo", "-pix_fmt", "rgb24", "-"], stdout=subprocess.PIPE)
fw, fh = X1 - X0, Y1 - Y0
n = 0
cursor = []
st = np.ones((3, 3), bool)
while True:
    buf = proc.stdout.read(fw * fh * 3)
    if len(buf) < fw * fh * 3:
        break
    a = np.frombuffer(buf, np.uint8).reshape(fh, fw, 3).copy()
    # Repaint the window title: sample the bar colour right of the text.
    tx0, ty0, tx1, ty1 = (WIN_TITLE[0] - X0, WIN_TITLE[1] - Y0, WIN_TITLE[2] - X0, WIN_TITLE[3] - Y0)
    bar = a[ty0 + 4:ty1 - 4, tx1 + 20:tx1 + 40].reshape(-1, 3)
    if len(bar):
        col = tuple(int(v) for v in np.median(bar, 0))
        if sum(col) < 300:   # only when the bar is there (dark title bar)
            a[ty0:ty1, tx0:tx1] = col
            im = Image.fromarray(a)
            d = ImageDraw.Draw(im)
            w = d.textlength("orbit-docs", font=font)
            cx = (tx0 + tx1) / 2
            d.text((cx - w / 2, ty0 + 9), "orbit-docs", font=font, fill=(200, 200, 205))
            a = np.asarray(im).copy()

    dark = 255 - a.min(2).astype(np.int16)          # departure from white
    core = dark > 150                               # opaque shapes; shadows stay below
    lab, k = ndimage.label(core)
    if k:
        sizes = ndimage.sum(core, lab, range(1, k + 1))
        keep = np.isin(lab, [i + 1 for i, s in enumerate(sizes) if s > 15000])
    else:
        keep = core
    keep = ndimage.binary_closing(keep, st, iterations=2)
    solid = ndimage.binary_fill_holes(keep)
    inner = ndimage.binary_erosion(solid, st, iterations=2)
    # Shadows only near the kept shapes (dilated on an 8x coarser grid: fast).
    q = 8
    small = solid[: fh // q * q, : fw // q * q].reshape(fh // q, q, fw // q, q).any(axis=(1, 3))
    small = ndimage.binary_dilation(small, st, iterations=6)
    near = np.zeros_like(solid)
    near[: fh // q * q, : fw // q * q] = np.repeat(np.repeat(small, q, 0), q, 1)
    soft = np.clip(dark.astype(np.float32) / 255.0, 0, 1) * near
    alpha = np.where(inner, 1.0, soft)
    rgb = np.where(inner[..., None], a, 0).astype(np.uint8)
    # Band between inner and soft: un-premultiply against white where the shape is light.
    band = solid & ~inner
    if band.any():
        al = np.maximum(alpha[band], 1e-3)[:, None]
        rgb[band] = np.clip((a[band].astype(np.float32) - (1 - al) * 255) / al, 0, 255).astype(np.uint8)
    rgba = np.dstack([rgb, (alpha * 255).astype(np.uint8)])
    img = Image.fromarray(rgba, "RGBA").resize((OW, OH), Image.LANCZOS)
    img.save(os.path.join(idir, f"{n:05d}.png"), optimize=False, compress_level=3)

    # Cursor at this frame time (points -> output px).
    t = n / fps
    j = max(0, min(len(pts) - 1, np.searchsorted([p[0] for p in pts], t) - 1)) if pts else -1
    if j >= 0:
        _, x, y, down = pts[j]
        cx, cy = (x * 2 - X0) * scale, (y * 2 - Y0) * scale
        cursor.append([round(cx, 1), round(cy, 1), int(bool(down))])
    else:
        cursor.append(None)
    n += 1
    if n % 100 == 0:
        print(n, "frames", flush=True)
proc.wait()

def box(x0, y0, x1, y1):
    return [round((x0 - X0) * scale), round((y0 - Y0) * scale), round((x1 - x0) * scale), round((y1 - y0) * scale)]

meta = {
    "placeholder": False, "w": OW, "h": OH, "fps": fps, "n": n, "scale": scale,
    "note": "Real take: Openbar island (5 agents) + one Terminal window, cut from a white backdrop. "
            "Story: list of sessions -> Apple Pay agent asks to push -> Allow -> docs agent asks -> reply typed in the island lands in the terminal.",
    "boxes": {"island": box(954, 0, 2070, 656), "island_closed": box(1176, 0, 1848, 64), "window": box(801, 859, 2223, 1786)},
    "cursor": cursor,
}
json.dump(meta, open(os.path.join(out, "meta.json"), "w"))
print("frames", n, "size", OW, OH, "dur", round(dur, 2))
