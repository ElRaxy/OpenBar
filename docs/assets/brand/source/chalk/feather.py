"""Fade the matte's shadow band out smoothly (the band had a hard outer edge
where matte.py's 'near' mask stopped). In place on rec/island/*.png.
  python3 feather.py rec/island"""
import glob, sys
import numpy as np
from PIL import Image
from scipy import ndimage
for f in sorted(glob.glob(sys.argv[1] + "/*.png")):
    im = np.asarray(Image.open(f)).copy()
    a = im[..., 3].astype(np.float32)
    solid = a >= 250
    if not solid.any():
        continue
    d = ndimage.distance_transform_edt(~solid)
    fade = np.clip((26.0 - d) / 18.0, 0, 1)          # full up to 8 px, gone by 26 px
    fade = fade * fade * (3 - 2 * fade)              # smoothstep
    out = np.where(solid, a, a * fade)
    im[..., 3] = out.astype(np.uint8)
    Image.fromarray(im, "RGBA").save(f, compress_level=3)
print("feathered")
