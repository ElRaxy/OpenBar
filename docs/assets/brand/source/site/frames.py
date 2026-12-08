#!/usr/bin/env python3
"""Frame tools for the README set.

  frames.py loop <in dir> <out dir> <loop frames> <blend frames>
      Closes a loop without a seam: the first <blend> frames fade from the frames
      rendered after the loop's end into the loop's own first frames, so the last
      frame runs straight on into the first.
  frames.py fadeout <in dir> <out dir> <frames>
      Fades the last <frames> frames into the first one, so a GIF that plays
      through once comes back to its start without a jump.
  frames.py check <gif> <frames dir>
      Compares each GIF frame with its source frame and prints the lowest PSNR,
      so a frame left behind by the encoder (a ghost) shows up as a low value.
"""
import math
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageSequence


def frames(d):
    return sorted(Path(d).glob("f*.png"))


def loop(src, dst, n, blend):
    files = frames(src)
    if len(files) < n + blend:
        sys.exit(f"need {n + blend} frames, have {len(files)}")
    Path(dst).mkdir(parents=True, exist_ok=True)
    for i in range(n):
        im = Image.open(files[i]).convert("RGB")
        if i < blend:
            tail = Image.open(files[n + i]).convert("RGB")
            t = (i + 0.5) / blend
            # smoothstep, so the fade starts and ends gently
            t = t * t * (3 - 2 * t)
            im = Image.blend(tail, im, t)
        im.save(Path(dst) / f"f{i:05d}.png")


def fadeout(src, dst, blend):
    files = frames(src)
    Path(dst).mkdir(parents=True, exist_ok=True)
    first = Image.open(files[0]).convert("RGB")
    n = len(files)
    for i, f in enumerate(files):
        im = Image.open(f).convert("RGB")
        k = i - (n - blend)
        if k >= 0:
            t = (k + 1) / blend
            im = Image.blend(im, first, t * t * (3 - 2 * t))
        im.save(Path(dst) / f.name)


def check(gif, src):
    files = frames(src)
    worst = (math.inf, -1)
    gif_frames = [f.convert("RGB") for f in ImageSequence.Iterator(Image.open(gif))]
    cache = {}

    def ref(j, size):
        if j not in cache:
            im = Image.open(files[j]).convert("RGB")
            if im.size != size:
                im = im.resize(size, Image.LANCZOS)
            cache[j] = np.asarray(im, dtype=np.float32)
        return cache[j]

    # gifski merges identical frames, so a GIF frame is matched with the closest source frame
    # near its place in time.
    for i, g in enumerate(gif_frames):
        b = np.asarray(g, dtype=np.float32)
        at = round(i * (len(files) - 1) / max(1, len(gif_frames) - 1))
        best = -math.inf
        for j in range(max(0, at - 4), min(len(files), at + 5)):
            mse = float(np.mean((ref(j, g.size) - b) ** 2))
            best = max(best, math.inf if mse == 0 else 10 * math.log10(255**2 / mse))
        worst = min(worst, (best, i))
        if len(cache) > 32:
            for k in sorted(cache)[:16]:
                del cache[k]
    print(f"  {Path(gif).name}: {len(gif_frames)} frames, lowest PSNR {worst[0]:.1f} dB at frame {worst[1]}")
    return worst[0]


if __name__ == "__main__":
    cmd, *rest = sys.argv[1:]
    if cmd == "loop":
        loop(rest[0], rest[1], int(rest[2]), int(rest[3]))
    elif cmd == "fadeout":
        fadeout(rest[0], rest[1], int(rest[2]))
    elif cmd == "check":
        sys.exit(0 if check(rest[0], rest[1]) >= 30 else 1)
    else:
        sys.exit(__doc__)
