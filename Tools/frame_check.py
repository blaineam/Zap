#!/usr/bin/env python3
"""Frame gates for the capture rig.

  frame_check.py same A.png B.png   exit 0 when two consecutive captures match
                                    (<1.5% of pixels moved by more than 24/255 —
                                    the menu's ambient sparks drift, so demanding
                                    byte-identical frames would never settle)
  frame_check.py content A.png      exit 1 on a blank / splash frame (almost no
                                    luminance variation across the screen)
  frame_check.py region REF.png A.png x0 y0 x1 y1
                                    exit 1 unless A's box matches the reference
                                    crop REF (a verified-clean capture) — the
                                    menu's drifting orbs love to park on "ZAP"
  frame_check.py pick OUT F1 F2 …   copy the burst frame that differs least from
                                    the others to OUT — drops a frame caught with
                                    a transient spark burst over the wordmark
"""
import sys
from PIL import Image, ImageChops, ImageStat

mode = sys.argv[1]
if mode == "same":
    a = Image.open(sys.argv[2]).convert("L")
    b = Image.open(sys.argv[3]).convert("L")
    if a.size != b.size:
        sys.exit(1)
    diff = ImageChops.difference(a, b).point(lambda v: 255 if v > 24 else 0)
    moved = ImageStat.Stat(diff).mean[0] / 255
    sys.exit(0 if moved < 0.015 else 1)
elif mode == "content":
    im = Image.open(sys.argv[2]).convert("L")
    w, h = im.size
    body = im.crop((0, int(h * 0.08), w, int(h * 0.95)))   # skip the status bar
    sys.exit(0 if ImageStat.Stat(body).stddev[0] > 12 else 1)
elif mode == "region":
    ref = Image.open(sys.argv[2]).convert("L")
    box = tuple(int(v) for v in sys.argv[4:8])
    crop = Image.open(sys.argv[3]).convert("L").crop(box)
    if crop.size != ref.size:
        sys.exit(1)
    diff = ImageChops.difference(ref, crop).point(lambda v: 255 if v > 24 else 0)
    moved = ImageStat.Stat(diff).mean[0] / 255
    sys.exit(0 if moved < 0.0001 else 1)
elif mode == "pick":
    import shutil
    out, frames = sys.argv[2], sys.argv[3:]
    small = [Image.open(f).convert("L").reduce(4) for f in frames]
    def cost(i):
        return sum(ImageStat.Stat(ImageChops.difference(small[i], small[j])).sum[0]
                   for j in range(len(small)) if j != i)
    best = min(range(len(frames)), key=cost)
    shutil.copyfile(frames[best], out)
    sys.exit(0)
sys.exit(2)
