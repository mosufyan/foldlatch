"""Draws the three disguise icons: Sums, Notes and Weather. Ordinary-looking apps, drawn from scratch, not copies of anyone's.
Usage: python3 scripts/make_disguise_icons.py   (writes into Foldlatch/Assets.xcassets)"""
import json, pathlib
from PIL import Image, ImageDraw, ImageFilter

S = 2048  # drawn at twice the size, then reduced, for smooth edges
root = pathlib.Path(__file__).resolve().parents[1] / "Foldlatch/Assets.xcassets"

def gradient(top, bottom, size=S):
    g = Image.new("RGB", (1, size))
    for y in range(size):
        t = y / (size - 1); g.putpixel((0, y), tuple(round(a + (b - a) * t) for a, b in zip(top, bottom)))
    return g.resize((size, size))

def shadow(base, box, radius, blur=40, offset=24, alpha=90):
    m = Image.new("L", base.size, 0); ImageDraw.Draw(m).rounded_rectangle([box[0], box[1] + offset, box[2], box[3] + offset], radius, fill=alpha)
    base.paste((0, 0, 0), (0, 0), m.filter(ImageFilter.GaussianBlur(blur)))

def save(img, name):
    d = root / f"{name}.appiconset"; d.mkdir(exist_ok=True)
    img.resize((1024, 1024), Image.LANCZOS).save(d / "icon.png")
    # A small copy for the picker in Settings, because iOS doesn't let apps show their other icons.
    v = root / f"{name}Preview.imageset"; v.mkdir(exist_ok=True); img.resize((180, 180), Image.LANCZOS).save(v / "preview.png")
    (v / "Contents.json").write_text(json.dumps({"images": [{"filename": "preview.png", "idiom": "universal"}], "info": {"author": "xcode", "version": 1}}))
    (d / "Contents.json").write_text(json.dumps({"images": [{"filename": "icon.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}], "info": {"author": "xcode", "version": 1}}))

def sums():
    im = gradient((58, 64, 82), (24, 27, 38)); d = ImageDraw.Draw(im)
    # Display
    shadow(im, (300, 300, 1748, 700), 90, alpha=110); d.rounded_rectangle((300, 300, 1748, 700), 90, fill=(214, 236, 228))
    d.rounded_rectangle((300, 300, 1748, 700), 90, outline=(255, 255, 255), width=6)
    # Digits as simple bars, so no font is needed: "1 2 8"
    def seg(x, y, on):
        w, h, t = 120, 220, 30; P = {"a": (x, y, x + w, y + t), "b": (x + w - t, y, x + w, y + h // 2), "c": (x + w - t, y + h // 2, x + w, y + h), "d": (x, y + h - t, x + w, y + h), "e": (x, y + h // 2, x + t, y + h), "f": (x, y, x + t, y + h // 2), "g": (x, y + h // 2 - t // 2, x + w, y + h // 2 + t // 2)}
        for k in on: d.rounded_rectangle(P[k], 12, fill=(36, 52, 58))
    for i, on in enumerate(["bc", "abged", "abcdefg"]): seg(1180 + i * 170, 390, on)
    # Keys
    keys = [((236, 238, 244), "+"), ((236, 238, 244), "-"), ((236, 238, 244), "x"), ((236, 238, 244), "/"), ((236, 238, 244), "%"), ((38, 176, 160), "=")]
    for n, (c, sym) in enumerate(keys):
        col, row = n % 3, n // 3; x, y = 300 + col * 500, 860 + row * 470; box = (x, y, x + 448, y + 400)
        shadow(im, box, 110, blur=30, offset=18, alpha=120); d.rounded_rectangle(box, 110, fill=c)
        cx, cy, k = x + 224, y + 200, (255, 255, 255) if sym == "=" else (44, 50, 66)
        if sym in "+-=": d.rounded_rectangle((cx - 90, cy - 18 - (40 if sym == "=" else 0), cx + 90, cy + 18 - (40 if sym == "=" else 0)), 18, fill=k)
        if sym == "=": d.rounded_rectangle((cx - 90, cy + 22, cx + 90, cy + 58), 18, fill=k)
        if sym == "+": d.rounded_rectangle((cx - 18, cy - 90, cx + 18, cy + 90), 18, fill=k)
        if sym == "x":
            for a, b in [((-70, -70), (70, 70)), ((-70, 70), (70, -70))]: d.line((cx + a[0], cy + a[1], cx + b[0], cy + b[1]), fill=k, width=40)
        if sym == "/": d.rounded_rectangle((cx - 90, cy - 18, cx + 90, cy + 18), 18, fill=k); d.ellipse((cx - 26, cy - 96, cx + 26, cy - 44), fill=k); d.ellipse((cx - 26, cy + 44, cx + 26, cy + 96), fill=k)
        if sym == "%": d.line((cx + 70, cy - 80, cx - 70, cy + 80), fill=k, width=36); d.ellipse((cx - 90, cy - 90, cx - 30, cy - 30), fill=k); d.ellipse((cx + 30, cy + 30, cx + 90, cy + 90), fill=k)
    save(im, "IconSums")

def notes():
    im = gradient((255, 214, 102), (247, 170, 62)); d = ImageDraw.Draw(im)
    pad = (360, 300, 1688, 1780); shadow(im, pad, 80, blur=50, offset=34, alpha=110)
    d.rounded_rectangle(pad, 80, fill=(255, 252, 244))
    d.rounded_rectangle((360, 300, 1688, 520), 80, fill=(232, 88, 74)); d.rectangle((360, 440, 1688, 520), fill=(232, 88, 74))
    for i in range(7): x = 470 + i * 180; d.ellipse((x, 250, x + 70, 340), fill=(110, 110, 120))  # spiral rings
    for i in range(8): y = 660 + i * 130; d.rounded_rectangle((470, y, 1580 - (360 if i == 7 else 0), y + 14), 7, fill=(196, 208, 228))
    for i, w in enumerate([780, 980, 640, 900]): y = 600 + i * 130; d.rounded_rectangle((480, y, 480 + w, y + 40), 20, fill=(70, 78, 104))
    # Pencil, across the corner
    p = Image.new("RGBA", (S, S)); q = ImageDraw.Draw(p)
    q.rounded_rectangle((900, 980, 1980, 1150), 40, fill=(62, 122, 214)); q.rectangle((900, 980, 1000, 1150), fill=(230, 196, 150))
    q.polygon([(900, 980), (900, 1150), (740, 1065)], fill=(236, 206, 160)); q.polygon([(790, 1040), (790, 1090), (740, 1065)], fill=(50, 50, 60))
    q.rectangle((1820, 980, 1900, 1150), fill=(200, 205, 215)); q.rounded_rectangle((1900, 980, 1980, 1150), 30, fill=(240, 130, 150))
    p = p.rotate(35, center=(1300, 1065), resample=Image.BICUBIC)
    sh = Image.new("RGBA", (S, S), (0, 0, 0, 0)); sh.putalpha(p.getchannel("A").point(lambda v: v * 0.35).filter(ImageFilter.GaussianBlur(26)))
    im.paste(sh, (10, 40), sh); im.paste(p, (0, 0), p)
    save(im, "IconNotes")

def timer():
    im = gradient((40, 44, 56), (10, 11, 16)); d = ImageDraw.Draw(im)
    c, r = (1024, 1130), 620
    glow = Image.new("L", (S, S), 0); ImageDraw.Draw(glow).ellipse((c[0] - r - 40, c[1] - r - 40, c[0] + r + 40, c[1] + r + 40), fill=110)
    im.paste((56, 200, 120), (0, 0), glow.filter(ImageFilter.GaussianBlur(90)))
    d.rounded_rectangle((924, 300, 1124, 420), 40, fill=(200, 206, 218)); d.rounded_rectangle((984, 400, 1064, 520), 20, fill=(170, 176, 190))
    d.ellipse((c[0] - r, c[1] - r, c[0] + r, c[1] + r), fill=(246, 247, 250)); d.ellipse((c[0] - r + 60, c[1] - r + 60, c[0] + r - 60, c[1] + r - 60), fill=(26, 28, 36))
    d.arc((c[0] - r + 90, c[1] - r + 90, c[0] + r - 90, c[1] + r - 90), -90, 150, fill=(56, 210, 124), width=70)
    import math
    for k in range(12):
        a = math.radians(k * 30); x0, y0 = c[0] + math.sin(a) * (r - 170), c[1] - math.cos(a) * (r - 170); x1, y1 = c[0] + math.sin(a) * (r - 220), c[1] - math.cos(a) * (r - 220)
        d.line((x0, y0, x1, y1), fill=(220, 224, 232), width=22)
    a = math.radians(150); d.line((c[0], c[1], c[0] + math.sin(a) * (r - 240), c[1] - math.cos(a) * (r - 240)), fill=(255, 112, 90), width=34)
    d.ellipse((c[0] - 50, c[1] - 50, c[0] + 50, c[1] + 50), fill=(255, 112, 90))
    save(im, "IconTimer")

sums(); notes(); timer()
