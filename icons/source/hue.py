# Hue-rotated copies of an icon. Usage: hue.py source.png outdir Name=degrees ...
import sys
from PIL import Image
src, out = sys.argv[1], sys.argv[2]
im = Image.open(src).convert("RGB").convert("HSV")
h, s, v = im.split()
for arg in sys.argv[3:]:
    name, deg = arg.split("=")
    shift = int(int(deg) * 256 / 360)
    Image.merge("HSV", (h.point(lambda x: (x + shift) % 256), s, v)).convert("RGB").save(f"{out}/{name}.png")
