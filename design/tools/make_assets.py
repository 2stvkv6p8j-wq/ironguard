"""Generates IronGuard's design assets from one geometry source.

Outputs (paths relative to the repo root):
  design/mascot/ferro.svg, design/mascot/ferro-<mood>.svg   - Ferro in every mood
  design/app-icon/app-icon.svg                              - master icon artwork
  ios/IronGuardApp/App/Resources/Assets.xcassets/...        - AppIcon (light, dark, tinted) 1024 px PNG
                                                              and AccentColor

The mascot geometry mirrors FerroDrawing.draw in
ios/Packages/IronGuardKit/Sources/DesignSystem/Mascot.swift (200x200 grid). If you change one,
change the other. Run:  python design/tools/make_assets.py
"""
from __future__ import annotations

import json
import math
import os
import sys

from PIL import Image, ImageDraw

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))

# Light-mode palette (IG.Palette in Tokens.swift).
P = {
    "canvas": "#FBF7F0", "ink": "#18202E", "inkMuted": "#5B6475",
    "guardTeal": "#0E8F7E", "guardTealDeep": "#0A6B5F", "coral": "#C2412D",
    "gold": "#C08A12", "foxOrange": "#E8793A", "foxCream": "#FFF1DD", "steel": "#7C8BA6",
    "white": "#FFFFFF", "indigo": "#3D4FC4", "amber": "#B86A00", "mint": "#D4F4EC",
}
MOODS = ["welcome", "preparing", "activating", "protected", "celebrating", "concerned", "calm", "resting"]

# ---------------------------------------------------------------- shape model
# A shape is a dict: {"d": [cmds] | None, "ellipse": (cx,cy,rx,ry) | None,
#                     "fill": color|None, "stroke": color|None, "width": float, "opacity": float}
# Path commands: ("M",x,y) ("L",x,y) ("Q",cx,cy,x,y) ("Z",)


def ell(cx, cy, rx, ry, fill, opacity=1.0):
    return {"ellipse": (cx, cy, rx, ry), "fill": fill, "opacity": opacity}


def path(cmds, fill=None, stroke=None, width=0.0, opacity=1.0):
    return {"d": cmds, "fill": fill, "stroke": stroke, "width": width, "opacity": opacity}


def shield_cmds(x, y, w, h):
    return [("M", x + w / 2, y),
            ("Q", x + w * 0.8, y + h * 0.02, x + w, y + h * 0.18),
            ("L", x + w, y + h * 0.45),
            ("Q", x + w, y + h * 0.85, x + w / 2, y + h),
            ("Q", x, y + h * 0.85, x, y + h * 0.45),
            ("L", x, y + h * 0.18),
            ("Q", x + w * 0.2, y + h * 0.02, x + w / 2, y),
            ("Z",)]


def ear_cmds(left, tilt):
    s = 1 if left else -1

    def pt(x, y):
        px, py = 100 + s * (x - 100), y
        if tilt:  # rotate around (100, 50)
            a = (-1 if left else 1) * 0.18
            dx, dy = px - 100, py - 50
            px, py = 100 + dx * math.cos(a) - dy * math.sin(a), 50 + dx * math.sin(a) + dy * math.cos(a)
        return px, py

    o = [("M", *pt(50, 58)), ("Q", *pt(44, 26), *pt(60, 10)), ("Q", *pt(78, 18), *pt(90, 40)), ("Z",)]
    i = [("M", *pt(58, 50)), ("Q", *pt(55, 32), *pt(63, 22)), ("Q", *pt(74, 28), *pt(82, 42)), ("Z",)]
    return o, i


def ferro(mood: str, head_only: bool = False, blink: bool = False) -> list[dict]:
    """Ferro's shapes, painter's order. head_only drops body, tail and shield (for the icon)."""
    S: list[dict] = []
    ink = P["ink"]
    if not head_only:
        S.append(ell(100, 192, 58, 6, "#000000", 0.08))
        S.append(path([("M", 138, 160), ("Q", 182, 158, 186, 112), ("Q", 196, 168, 150, 176), ("Z",)], fill=P["foxOrange"]))
        S.append(ell(184, 118, 8, 10, P["foxCream"]))
        S.append(ell(100, 146, 50, 44, P["foxOrange"]))
        S.append(ell(100, 154, 29, 28, P["foxCream"]))
        S.append(ell(80, 184, 13, 8, P["foxCream"]))
        S.append(ell(120, 184, 13, 8, P["foxCream"]))
    tilt = mood in ("concerned", "resting")
    for left in (True, False):
        o, i = ear_cmds(left, tilt)
        S.append(path(o, fill=P["foxOrange"]))
        S.append(path(i, fill=P["foxCream"]))
    S.append(ell(100, 84, 58, 50, P["foxOrange"]))
    S.append(ell(100, 104, 36, 25, P["foxCream"]))
    S.append(path([("M", 56, 62), ("Q", 100, 24, 144, 62), ("L", 141, 72), ("Q", 100, 40, 59, 72), ("Z",)], fill=P["steel"]))
    S.append(path(shield_cmds(93, 40, 14, 16), fill=P["guardTeal"]))
    closed = blink or mood in ("calm", "resting")
    happy = mood in ("protected", "celebrating")
    for cx in (80, 120):
        if happy:
            S.append(path([("M", cx - 10, 88), ("Q", cx, 74, cx + 10, 88)], stroke=ink, width=4.5))
        elif closed:
            S.append(path([("M", cx - 9, 86), ("Q", cx, 93, cx + 9, 86)], stroke=ink, width=4))
        else:
            look = -3 if mood == "preparing" else 0
            S.append(ell(cx, 85, 11, 13, P["white"]))
            S.append(ell(cx + 1.5, 87 + look, 6.8, 7.6, ink))
            S.append(ell(cx + 4, 83 + look, 2.4, 2.4, P["white"]))
    if mood in ("concerned", "activating"):
        tilt_b = -4 if mood == "concerned" else 4
        for cx, d in ((80, 1), (120, -1)):
            S.append(path([("M", cx - 9, 70 + d * tilt_b * -0.5), ("L", cx + 9, 70 + d * tilt_b * 0.5)], stroke=ink, width=3.5))
    S.append(path([("M", 94, 99), ("Q", 100, 95, 106, 99), ("Q", 100, 108, 94, 99), ("Z",)], fill=ink))
    if mood == "celebrating":
        S.append(path([("M", 90, 110), ("Q", 100, 126, 110, 110), ("Z",)], fill=P["coral"]))
    elif mood == "concerned":
        S.append(path([("M", 93, 116), ("Q", 100, 110, 107, 116)], stroke=ink, width=3))
    elif mood == "preparing":
        S.append(ell(100, 114, 3.5, 4, ink))
    else:
        S.append(path([("M", 91, 110), ("Q", 95, 116, 100, 116), ("Q", 105, 116, 109, 110)], stroke=ink, width=3))
    if happy or mood == "welcome":
        S.append(ell(66, 102, 7, 4.5, P["coral"], 0.35))
        S.append(ell(134, 102, 7, 4.5, P["coral"], 0.35))
    if not head_only:
        sy = 112 if mood == "activating" else 128
        S.append(path(shield_cmds(132, sy, 40, 46), fill=P["guardTealDeep"]))
        S.append(path(shield_cmds(136, sy + 4, 32, 37), fill=P["guardTeal"]))
        S.append(ell(152, sy + 18, 4.5, 4.5, P["foxCream"]))
        x, y, w, h = 150.3, sy + 20, 3.4, 10
        S.append(path([("M", x, y), ("L", x + w, y), ("L", x + w, y + h), ("L", x, y + h), ("Z",)], fill=P["foxCream"]))
    if mood == "resting":
        S.append({"text": ("z", 150, 34, 16), "fill": P["inkMuted"]})
        S.append({"text": ("z", 162, 22, 11), "fill": P["inkMuted"]})
    if mood == "celebrating":
        for x, y, r in ((30, 40, 5), (170, 30, 4), (24, 120, 3.5), (182, 80, 3)):
            pts = [(x, y - r * 2), (x + r * .5, y - r * .5), (x + r * 2, y), (x + r * .5, y + r * .5),
                   (x, y + r * 2), (x - r * .5, y + r * .5), (x - r * 2, y), (x - r * .5, y - r * .5)]
            S.append(path([("M", *pts[0])] + [("L", *p) for p in pts[1:]] + [("Z",)], fill=P["gold"]))
    return S

# ---------------------------------------------------------------- SVG output


def fmt(v):
    return f"{v:.2f}".rstrip("0").rstrip(".")


def svg_shape(s):
    op = f' opacity="{fmt(s["opacity"])}"' if s.get("opacity", 1) != 1 else ""
    if "text" in s:
        t, x, y, size = s["text"]
        return (f'<text x="{fmt(x)}" y="{fmt(y + size * 0.35)}" font-family="ui-rounded, SF Pro Rounded, system-ui, sans-serif" '
                f'font-weight="700" font-size="{size}" text-anchor="middle" fill="{s["fill"]}">{t}</text>')
    if s.get("ellipse"):
        cx, cy, rx, ry = s["ellipse"]
        return f'<ellipse cx="{fmt(cx)}" cy="{fmt(cy)}" rx="{fmt(rx)}" ry="{fmt(ry)}" fill="{s["fill"]}"{op}/>'
    d = " ".join(c[0] + " ".join(fmt(v) for v in c[1:]) for c in s["d"])
    if s.get("stroke"):
        return (f'<path d="{d}" fill="none" stroke="{s["stroke"]}" stroke-width="{fmt(s["width"])}" '
                f'stroke-linecap="round" stroke-linejoin="round"{op}/>')
    return f'<path d="{d}" fill="{s["fill"]}"{op}/>'


def mascot_svg(mood: str, title: str) -> str:
    body = "\n  ".join(svg_shape(s) for s in ferro(mood))
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 200" width="200" height="200" role="img">\n'
            f'  <title>{title}</title>\n  {body}\n</svg>\n')


ICON_BG = {"light": ("#14A08C", "#0A6B5F"), "dark": ("#0E2A2A", "#071615")}


def icon_svg(variant="light") -> str:
    top, bottom = ICON_BG[variant]
    head = "\n    ".join(svg_shape(s) for s in ferro("welcome", head_only=True))
    # Head occupies roughly x 42..158, y 10..134 on the mascot grid; scale and centre it.
    return f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">
  <title>IronGuard app icon</title>
  <defs><linearGradient id="bg" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="{top}"/><stop offset="1" stop-color="{bottom}"/></linearGradient></defs>
  <rect width="1024" height="1024" fill="url(#bg)"/>
  <ellipse cx="512" cy="900" rx="330" ry="40" fill="#000" opacity="0.12"/>
  <g transform="translate(512 556) scale(5.6) translate(-100 -78)">
    {head}
  </g>
</svg>
'''

# ---------------------------------------------------------------- raster output (PIL)


def hex_rgba(c, opacity=1.0):
    c = c.lstrip("#")
    return (int(c[0:2], 16), int(c[2:4], 16), int(c[4:6], 16), int(round(255 * opacity)))


def flatten(cmds, T):
    """Path commands -> list of polylines in device space (T maps grid point to device point)."""
    polys, cur, start, pos = [], [], None, (0, 0)
    for c in cmds:
        if c[0] == "M":
            if cur:
                polys.append(cur)
            pos = (c[1], c[2]); start = pos; cur = [T(*pos)]
        elif c[0] == "L":
            pos = (c[1], c[2]); cur.append(T(*pos))
        elif c[0] == "Q":
            (x0, y0), (cx, cy), (x1, y1) = pos, (c[1], c[2]), (c[3], c[4])
            for k in range(1, 25):
                t = k / 24
                x = (1 - t) ** 2 * x0 + 2 * (1 - t) * t * cx + t * t * x1
                y = (1 - t) ** 2 * y0 + 2 * (1 - t) * t * cy + t * t * y1
                cur.append(T(x, y))
            pos = (x1, y1)
        elif c[0] == "Z":
            if start:
                cur.append(T(*start))
    if cur:
        polys.append(cur)
    return polys


def paint(img: Image.Image, shapes, T, scale):
    for s in shapes:
        if "text" in s:
            continue  # text is mood decoration only; not used in raster outputs
        layer = Image.new("RGBA", img.size, (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        col = hex_rgba(s.get("fill") or s.get("stroke"), s.get("opacity", 1.0))
        if s.get("ellipse"):
            cx, cy, rx, ry = s["ellipse"]
            (x0, y0), (x1, y1) = T(cx - rx, cy - ry), T(cx + rx, cy + ry)
            d.ellipse([x0, y0, x1, y1], fill=col)
        elif s.get("stroke"):
            w = max(1, int(round(s["width"] * scale)))
            for poly in flatten(s["d"], T):
                d.line(poly, fill=col, width=w, joint="curve")
                for (x, y) in (poly[0], poly[-1]):
                    d.ellipse([x - w / 2, y - w / 2, x + w / 2, y + w / 2], fill=col)
        else:
            for poly in flatten(s["d"], T):
                d.polygon(poly, fill=col)
        img.alpha_composite(layer)


def icon_png(variant: str, size=1024, ss=3) -> Image.Image:
    N = size * ss
    img = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    if variant == "tinted":
        # Tinted icons are grayscale on black; the system applies the user's tint.
        img.paste((0, 0, 0, 255), [0, 0, N, N])
    else:
        top, bottom = (hex_rgba(c) for c in ICON_BG[variant])
        grad = Image.new("RGBA", (1, N))
        for y in range(N):
            t = y / (N - 1)
            grad.putpixel((0, y), tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(4)))
        img.paste(grad.resize((N, N)), (0, 0))
    k = N / 1024
    scale = 5.6 * k

    def T(x, y):
        return ((512 + (x - 100) * 5.6) * k, (556 + (y - 78) * 5.6) * k)

    shadow = Image.new("RGBA", img.size, (0, 0, 0, 0))
    ImageDraw.Draw(shadow).ellipse([182 * k, 860 * k, 842 * k, 940 * k], fill=(0, 0, 0, 31))
    img.alpha_composite(shadow)
    paint(img, ferro("welcome", head_only=True), T, scale)
    img = img.resize((size, size), Image.LANCZOS)
    if variant == "tinted":
        img = img.convert("L").convert("RGBA")
    return img.convert("RGB")  # App Store icons must be opaque


def write(path_rel, text):
    p = os.path.join(ROOT, path_rel)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    return p


def main():
    out = []
    out.append(write("design/mascot/ferro.svg", mascot_svg("welcome", "Ferro, the IronGuard mascot")))
    for m in MOODS:
        out.append(write(f"design/mascot/ferro-{m}.svg", mascot_svg(m, f"Ferro ({m})")))
    for v in ("light", "dark"):
        out.append(write(f"design/app-icon/app-icon-{v}.svg", icon_svg(v)))

    xc = os.path.join(ROOT, "ios/IronGuardApp/App/Resources/Assets.xcassets")
    write("ios/IronGuardApp/App/Resources/Assets.xcassets/Contents.json",
          json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2) + "\n")
    iconset = os.path.join(xc, "AppIcon.appiconset")
    os.makedirs(iconset, exist_ok=True)
    images = []
    for v, fn, appearance in (("light", "AppIcon-1024.png", None),
                              ("dark", "AppIcon-1024-dark.png", "dark"),
                              ("tinted", "AppIcon-1024-tinted.png", "tinted")):
        icon_png(v).save(os.path.join(iconset, fn), optimize=True)
        out.append(os.path.join(iconset, fn))
        entry = {"filename": fn, "idiom": "universal", "platform": "ios", "size": "1024x1024"}
        if appearance:
            entry["appearances"] = [{"appearance": "luminosity", "value": appearance}]
        images.append(entry)
    write("ios/IronGuardApp/App/Resources/Assets.xcassets/AppIcon.appiconset/Contents.json",
          json.dumps({"images": images, "info": {"author": "xcode", "version": 1}}, indent=2) + "\n")
    # Also a PNG copy for the design board / README.
    icon_png("light", size=512).save(os.path.join(ROOT, "design/app-icon/app-icon-512.png"), optimize=True)

    def comp(h):
        h = h.lstrip("#")
        return {k: f"0x{h[i:i+2]}" for k, i in (("red", 0), ("green", 2), ("blue", 4))} | {"alpha": "1.000"}
    write("ios/IronGuardApp/App/Resources/Assets.xcassets/AccentColor.colorset/Contents.json", json.dumps({
        "colors": [
            {"color": {"color-space": "srgb", "components": comp("#0E8F7E")}, "idiom": "universal"},
            {"appearances": [{"appearance": "luminosity", "value": "dark"}],
             "color": {"color-space": "srgb", "components": comp("#3CCFB7")}, "idiom": "universal"}],
        "info": {"author": "xcode", "version": 1}}, indent=2) + "\n")
    for p in out:
        print(os.path.relpath(p, ROOT))


if __name__ == "__main__":
    sys.exit(main())
