"""Draws the Foldlatch icon: an open folded sheet, held shut by a latch across the crease. Usage: make_icon.py <folder>"""
from PIL import Image, ImageDraw, ImageFilter
import sys
S = 2048
def grad(t, b):
    return Image.composite(Image.new("RGB", (S, S), b), Image.new("RGB", (S, S), t), Image.linear_gradient("L").resize((S, S)))
def mask(f):
    m = Image.new("L", (S, S)); f(ImageDraw.Draw(m)); return m
def poly(pts, r=60):
    def f(d):
        d.polygon(pts, fill=255); d.line(pts + [pts[0], pts[1]], fill=255, width=r * 2, joint="curve")
        for x, y in pts: d.ellipse((x - r, y - r, x + r, y + r), fill=255)
    return mask(f)
def shadow(img, m, dy, blur, a):
    s = Image.new("L", (S, S)); s.paste(a, (0, dy), m); img.paste((0, 0, 0), mask=s.filter(ImageFilter.GaussianBlur(blur)))
def render(bg, left, right, latch):
    i = grad(*bg); c = S // 2
    L = poly([(470, 480), (c, 620), (c, 1640), (470, 1500)], 46); R = poly([(c, 620), (1578, 480), (1578, 1500), (c, 1640)], 46)
    ImageDraw.Draw(L).rectangle((c, 0, S, S), fill=0); ImageDraw.Draw(R).rectangle((0, 0, c - 1, S), fill=0)
    both = Image.new("L", (S, S)); both.paste(255, mask=L); both.paste(255, mask=R); shadow(i, both, 70, 70, 170)
    i.paste(grad(*left), mask=L); i.paste(grad(*right), mask=R)
    b = mask(lambda d: d.rounded_rectangle((690, 955, 1358, 1165), 105, fill=255)); shadow(i, b, 34, 30, 150); i.paste(grad(*latch), mask=b)
    i.paste(grad(*bg), mask=mask(lambda d: d.ellipse((738, 1003, 852, 1117), fill=255)))
    return i.resize((1024, 1024), Image.LANCZOS)
out = sys.argv[1]
render(((41, 43, 82), (19, 20, 43)), ((255, 158, 128), (255, 122, 98)), ((240, 92, 74), (205, 62, 58)), ((255, 249, 238), (240, 226, 204))).save(out + "/icon.png")
render(((24, 25, 48), (8, 8, 20)), ((255, 146, 116), (240, 108, 86)), ((222, 80, 64), (184, 52, 50)), ((250, 243, 230), (228, 214, 192))).save(out + "/icon-dark.png")
render(((30, 30, 30), (8, 8, 8)), ((215, 215, 215), (185, 185, 185)), ((150, 150, 150), (120, 120, 120)), ((255, 255, 255), (240, 240, 240))).convert("L").save(out + "/icon-tinted.png")
