"""Puts UI test screenshots side by side for review. Usage: contact_sheet.py out.png shot1.png ..."""
import sys
from PIL import Image
ims = [Image.open(p).convert("RGB") for p in sys.argv[2:]]
h = 1100; ims = [i.resize((int(i.width * h / i.height), h)) for i in ims]
s = Image.new("RGB", (sum(i.width + 16 for i in ims), h), "white"); x = 0
for i in ims: s.paste(i, (x, 0)); x += i.width + 16
s.save(sys.argv[1])
