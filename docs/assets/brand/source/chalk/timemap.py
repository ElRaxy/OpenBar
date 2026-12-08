"""Time map for the demo: plays the take at 1x wherever something happens on screen
(pixels change, the pointer moves or clicks, plus a little reading time after) and
speeds up the still stretches, so a long take fits a GIF budget.

  python3 timemap.py <rec dir> <out.json> <out fps> [target seconds]

Writes {"n", "w", "h", "fps", "src": [source frame per output frame], "idle_speed"}.
Per-frame activity is cached next to the output (activity.json), keyed on meta.json.
"""
import json
import os
import sys

import numpy as np
from PIL import Image

rec, out, ofps = sys.argv[1], sys.argv[2], float(sys.argv[3])
target = float(sys.argv[4]) if len(sys.argv) > 4 else 26.0
meta = json.load(open(os.path.join(rec, "meta.json")))
n, fps = meta["n"], float(meta["fps"])
sig = [n, meta["w"], meta["h"], os.path.getmtime(os.path.join(rec, "meta.json"))]
os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
cache = os.path.join(os.path.dirname(os.path.abspath(out)), "activity.json")

act = None
if os.path.exists(cache):
    c = json.load(open(cache))
    if c.get("sig") == sig:
        act = c["act"]
if act is None:
    act, prev = [], None
    for i in range(n):
        im = Image.open(os.path.join(rec, "island", f"{i:05d}.png")).convert("RGBA")
        im = im.reduce(4)
        a = np.asarray(im, dtype=np.float32)
        a = a[..., :3] * (a[..., 3:] / 255.0)
        act.append(0.0 if prev is None else float(np.abs(a - prev).mean()))
        prev = a
    json.dump({"sig": sig, "act": act}, open(cache, "w"))

act = np.array(act)
cur = meta.get("cursor") or [None] * n
moving = np.zeros(n, bool)
for i in range(1, n):
    a, b = cur[i - 1], cur[i]
    if b and (b[2] or (a and np.hypot(b[0] - a[0], b[1] - a[1]) > 1.5)):
        moving[i] = True
thr = max(0.08, float(np.percentile(act, 40)) * 1.5)
busy = (act > thr) | moving
# Keep a little lead-in and reading time around every change.
pre, post = int(0.25 * fps), int(0.8 * fps)
keep = np.zeros(n, bool)
for i in np.nonzero(busy)[0]:
    keep[max(0, i - pre): min(n, i + post + 1)] = True
keep[: int(0.6 * fps)] = True


def build(idle):
    sp = np.where(keep, 1.0, idle)
    k = max(1, int(0.3 * fps))
    sp = np.convolve(np.pad(sp, k, mode="edge"), np.ones(2 * k + 1) / (2 * k + 1), mode="same")[k:-k]
    src, t = [], 0.0
    while t < n / fps:
        i = min(n - 1, int(t * fps + 1e-6))
        src.append(i)
        t += sp[i] / ofps
    return src


idle = 2.0
src = build(idle)
while len(src) / ofps > target and idle < 6:
    idle += 0.5
    src = build(idle)
json.dump({"n": n, "w": meta["w"], "h": meta["h"], "fps": ofps, "src": src, "idle_speed": idle}, open(out, "w"))
print(f"  timemap: {n / fps:.1f}s take -> {len(src) / ofps:.1f}s (idle x{idle}, {int(keep.sum())}/{n} frames at 1x)")
