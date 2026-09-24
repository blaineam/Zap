#!/usr/bin/env python3
"""Exit 1 when a portrait iPhone capture shows the Dynamic Island as a black
pill — i.e. a Live Activity / system animation was mid-flight. A clean
simulator capture paints app content behind the island. Only meaningful for
1320-wide (6.9") iPhone frames; anything else passes."""
import sys
from PIL import Image

im = Image.open(sys.argv[1]).convert("RGB")
w, h = im.size
if w != 1320:
    sys.exit(0)
box = im.crop((560, 45, 760, 95))          # island centre band
px = list(box.get_flattened_data()) if hasattr(box, "get_flattened_data") else list(box.getdata())
dark = sum(1 for r, g, b in px if r < 12 and g < 12 and b < 12) / len(px)
side = im.crop((300, 45, 500, 95))          # same band, left of the island
sdark = sum(1 for r, g, b in (side.get_flattened_data() if hasattr(side, "get_flattened_data") else side.getdata()) if r < 12 and g < 12 and b < 12) / (200 * 50)
sys.exit(1 if dark > 0.85 and sdark < 0.5 else 0)
