#!/usr/bin/env python3
"""Composes MacRemote's Window release images from real iPhone captures.

    python3 tools/release-images/compose.py

Inputs: tools/release-images/raw/raw-*.png (not committed; copy the chosen captures there) (real 1179x2556 iPhone 16 screenshots, or 2556x1179 landscape).
Outputs: docs/assets/window/*.jpg|png, docs/assets/screenshots/window*.jpg, marketing/release-images/*.

Style follows docs/assets/hero.jpg and social-preview.png: the brand gradient (maroon, purple, indigo, blue),
dark phones with soft shadows, SF Pro headlines in white with a light-blue second line.
Never put an em dash in any text here.
"""
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parents[2]
import os
# RELEASE_IMAGES_TEST=<dir> reads raw-*.png from and writes everything to <dir> (layout tests).
_TEST = os.environ.get("RELEASE_IMAGES_TEST")
RAW = Path(_TEST) if _TEST else ROOT / "tools/release-images/raw"
OUT = RAW if _TEST else ROOT / "docs/assets/window"
SHOTS = RAW if _TEST else ROOT / "docs/assets/screenshots"
MARKETING = RAW if _TEST else ROOT / "marketing/release-images"
ICON = ROOT / "docs/assets/icon-512.png"
SF = "/System/Library/Fonts/SFNS.ttf"

WHITE = (255, 255, 255)
ACCENT = (170, 200, 255)      # the light blue second line in social-preview.png
MUTED = (214, 208, 240)
SS = 2                        # supersampling for phone frames


# MARK: Text

def font(size, weight="Bold"):
    f = ImageFont.truetype(SF, size)
    f.set_variation_by_name(weight)
    return f


def text(draw, xy, s, size, weight="Bold", fill=WHITE, anchor="la", tracking=0):
    assert "\u2014" not in s, "no em dashes"
    f = font(size, weight)
    if not tracking:
        draw.text(xy, s, font=f, fill=fill, anchor=anchor)
        return draw.textlength(s, font=f)
    x, y = xy
    for ch in s:
        draw.text((x, y), ch, font=f, fill=fill, anchor=anchor)
        x += draw.textlength(ch, font=f) + tracking
    return x - xy[0]


# MARK: Background

def gradient(w, h):
    """Bilinear blend of the hero's four corner colours with a purple glow through the middle."""
    tl, tr, bl, br = (89, 15, 40), (21, 53, 140), (18, 13, 157), (73, 14, 42)
    small = Image.new("RGB", (2, 2))
    small.putdata([tl, tr, bl, br])
    base = small.resize((w, h), Image.BILINEAR)
    # Bilinear on a 2x2 image only spans the inner half; redo with a proper corner-anchored blend.
    px = []
    for y in range(0, h, 4):
        fy = y / (h - 1)
        row = []
        for x in range(0, w, 4):
            fx = x / (w - 1)
            c = [
                tl[i] * (1 - fx) * (1 - fy) + tr[i] * fx * (1 - fy) + bl[i] * (1 - fx) * fy + br[i] * fx * fy
                for i in range(3)
            ]
            row.append(tuple(int(v) for v in c))
        px.append(row)
    coarse = Image.new("RGB", (len(px[0]), len(px)))
    coarse.putdata([p for row in px for p in row])
    base = coarse.resize((w, h), Image.BICUBIC)
    glow = Image.new("RGB", (w, h), (52, 18, 104))
    mask = Image.new("L", (w, h), 0)
    ImageDraw.Draw(mask).ellipse((w * 0.12, h * 0.05, w * 0.88, h * 0.95), fill=150)
    mask = mask.filter(ImageFilter.GaussianBlur(min(w, h) * 0.28))
    base = Image.composite(glow, base, mask)
    # A whisper of noise-free vignette keeps edges rich.
    return base


# MARK: Phone

def rounded_mask(size, radius):
    m = Image.new("L", size, 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, size[0] - 1, size[1] - 1), radius=radius, fill=255)
    return m


def phone(screen, height):
    """A dark iPhone 16 around a real capture, `height` px tall (portrait) or wide side `height` (landscape)."""
    screen = screen.convert("RGB")
    landscape = screen.width > screen.height
    sw, sh = (screen.height, screen.width) if landscape else screen.size  # portrait 1179x2556
    # Proportions of iPhone 16 (bezel ~ 4% of screen width, screen corner ~ 14% of width).
    scale = (height * SS) / (sh * 1.075)
    bez = round(sw * 0.045 * scale)
    scr_w, scr_h = round(sw * scale), round(sh * scale)
    W, H = scr_w + 2 * bez, scr_h + 2 * bez
    r_scr = round(sw * 0.142 * scale)
    r_out = r_scr + bez

    body = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(body)
    # Titanium rim, a thin highlight, then the black bezel.
    d.rounded_rectangle((0, 0, W - 1, H - 1), radius=r_out, fill=(58, 58, 68, 255))
    d.rounded_rectangle((2 * SS, 2 * SS, W - 1 - 2 * SS, H - 1 - 2 * SS), radius=r_out - 2 * SS, fill=(116, 114, 132, 255))
    d.rounded_rectangle((4 * SS, 4 * SS, W - 1 - 4 * SS, H - 1 - 4 * SS), radius=r_out - 4 * SS, fill=(10, 10, 14, 255))

    scr = screen.resize((scr_w, scr_h) if not landscape else (scr_h, scr_w), Image.LANCZOS)
    if landscape:
        scr = scr.rotate(-90, expand=True)  # draw portrait (the body turns +90 at the end, so the picture ends upright)
    body.paste(scr, (bez, bez), rounded_mask((scr_w, scr_h), r_scr))

    # Dynamic Island (126 x 37 pt, 11 pt from the top).
    pt = scr_w / 393
    iw, ih, top = 126 * pt, 37 * pt, 11 * pt
    cx = W / 2
    d.rounded_rectangle((cx - iw / 2, bez + top, cx + iw / 2, bez + top + ih), radius=ih / 2, fill=(0, 0, 0, 255))

    if landscape:
        body = body.rotate(90, expand=True)  # island on the left, like holding it with the notch left
    out_size = (round(body.width / SS), round(body.height / SS))
    return body.resize(out_size, Image.LANCZOS)


def shadow(img, blur=28, opacity=0.55, offset=(0, 22)):
    a = img.split()[3]
    pad = blur * 3
    sh = Image.new("RGBA", (img.width + 2 * pad, img.height + 2 * pad), (0, 0, 0, 0))
    m = Image.new("L", sh.size, 0)
    m.paste(a, (pad, pad))
    m = m.filter(ImageFilter.GaussianBlur(blur)).point(lambda v: int(v * opacity))
    sh.putalpha(m)
    return sh, pad


def place(canvas, img, x, y, blur=28, opacity=0.55, offset=(0, 22)):
    """Paste `img` with its top-left at (x, y), with a soft drop shadow."""
    sh, pad = shadow(img, blur, opacity)
    canvas.alpha_composite(sh, (int(x - pad + offset[0]), int(y - pad + offset[1])))
    canvas.alpha_composite(img, (int(x), int(y)))


def pill(canvas, xy, label, size=24, pad=(22, 12), weight="Semibold"):
    d = ImageDraw.Draw(canvas)
    f = font(size, weight)
    w = d.textlength(label, font=f)
    x, y = xy
    h = size + 2 * pad[1]
    box = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    bd = ImageDraw.Draw(box)
    bd.rounded_rectangle((x, y, x + w + 2 * pad[0], y + h), radius=h / 2, fill=(255, 255, 255, 34),
                         outline=(255, 255, 255, 70), width=1)
    canvas.alpha_composite(box)
    text(d, (x + pad[0], y + h / 2), label, size, weight, anchor="lm")
    return w + 2 * pad[0]


def app_icon(size):
    ic = Image.open(ICON).convert("RGBA").resize((size, size), Image.LANCZOS)
    m = rounded_mask((size, size), round(size * 0.225))
    ic.putalpha(ImageChops.multiply(ic.split()[3], m))
    return ic


def save_jpg(img, path, quality=86):
    path.parent.mkdir(parents=True, exist_ok=True)
    img.convert("RGB").save(path, "JPEG", quality=quality, optimize=True, progressive=True)
    print(f"{path}  {img.width}x{img.height}  {path.stat().st_size // 1024} KB")


def save_png(img, path):
    path.parent.mkdir(parents=True, exist_ok=True)
    img.convert("RGB").save(path, "PNG", optimize=True)
    print(f"{path}  {img.width}x{img.height}  {path.stat().st_size // 1024} KB")


def raw(name):
    return Image.open(RAW / f"raw-{name}.png").convert("RGB")


def callout_box(canvas, rect, color=(170, 200, 255), width=4, radius=12):
    layer = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    ImageDraw.Draw(layer).rounded_rectangle(rect, radius=radius, outline=color + (255,), width=width)
    glow = layer.filter(ImageFilter.GaussianBlur(6))
    canvas.alpha_composite(glow)
    canvas.alpha_composite(layer)


# MARK: Images

def hero():
    W, H = 1600, 820
    c = gradient(W, H).convert("RGBA")
    d = ImageDraw.Draw(c)
    # Copy, left.
    x0 = 96
    c.alpha_composite(app_icon(64), (x0, 196))
    text(d, (x0 + 84, 228), "New in MacRemote 0.5", 28, "Semibold", fill=MUTED, anchor="lm")
    text(d, (x0, 300), "Window", 92, "Heavy")
    text(d, (x0, 410), "Your Mac's screen,", 50, "Bold")
    text(d, (x0, 470), "live on your phone.", 50, "Bold", fill=ACCENT)
    for i, line in enumerate(["Watch, zoom in to read the small print,",
                              "and tap to click. End-to-end encrypted,",
                              "on your own Wi-Fi."]):
        text(d, (x0, 562 + i * 36), line, 26, "Regular", fill=MUTED)
    # Phones, right: stats (back left), split (back right), overview (front).
    back_h, front_h = 620, 730
    left = phone(raw("stats"), back_h)
    right = phone(raw("split"), back_h)
    front = phone(raw("overview"), front_h)
    cx = 1172
    place(c, left, cx - front.width / 2 - left.width * 0.62, (H - back_h) / 2 + 8, blur=24, opacity=0.5)
    place(c, right, cx + front.width / 2 - right.width * 0.38, (H - back_h) / 2 + 8, blur=24, opacity=0.5)
    place(c, front, cx - front.width / 2, (H - front_h) / 2 - 4, blur=34, opacity=0.65)
    save_jpg(c, OUT / "window-hero.jpg", 84)
    return c


def zoom():
    W, H = 1600, 900
    c = gradient(W, H).convert("RGBA")
    d = ImageDraw.Draw(c)
    text(d, (W / 2, 92), "Zoom in. The detail is real.", 58, "Bold", anchor="mm")
    text(d, (W / 2, 150), "Pinch to zoom and the Mac streams more pixels, so small text stays sharp.", 26,
         "Regular", fill=MUTED, anchor="mm")
    ph = 690
    a = phone(raw("overview"), ph)
    b = phone(raw("zoom"), ph)
    gap = 240
    ax = W / 2 - gap / 2 - a.width
    bx = W / 2 + gap / 2
    y = 196
    place(c, a, ax, y)
    place(c, b, bx, y)
    # Mark the zoomed region on the overview phone and connect it to the zoomed phone.
    zr = ZOOM_REGION  # fraction of the overview capture (x0, y0, x1, y1)
    bez = a.width * 0.045 / 1.09
    sx, sy = ax + bez, y + bez
    sw, sh = a.width - 2 * bez, a.height - 2 * bez
    rect = (sx + zr[0] * sw, sy + zr[1] * sh, sx + zr[2] * sw, sy + zr[3] * sh)
    callout_box(c, rect, width=3, radius=6)
    layer = Image.new("RGBA", c.size, (0, 0, 0, 0))
    ld = ImageDraw.Draw(layer)
    for (px, py), (qx, qy) in [((rect[2], rect[1]), (bx + 6, y + 70)), ((rect[2], rect[3]), (bx + 6, y + ph - 70))]:
        ld.line((px, py, qx, qy), fill=ACCENT + (150,), width=2)
    c.alpha_composite(layer)
    text(d, (ax + a.width / 2, y + ph + 34), "Whole screen", 24, "Semibold", fill=MUTED, anchor="mm")
    text(d, (bx + b.width / 2, y + ph + 34), "Zoomed in", 24, "Semibold", fill=MUTED, anchor="mm")
    save_jpg(c, OUT / "window-zoom.jpg")


def split():
    W, H = 1600, 900
    c = gradient(W, H).convert("RGBA")
    d = ImageDraw.Draw(c)
    x0 = 130
    text(d, (x0, 250), "TRACKPAD + SCREEN", 22, "Semibold", fill=ACCENT, tracking=3)
    text(d, (x0, 330), "Watch the pointer", 64, "Bold")
    text(d, (x0, 404), "as you move it.", 64, "Bold", fill=ACCENT)
    for i, line in enumerate(["Turn on Show Screen in the Trackpad tab and the",
                              "Mac's live screen sits right above a smaller",
                              "trackpad. Pinch the preview to zoom, too."]):
        text(d, (x0, 500 + i * 38), line, 27, "Regular", fill=MUTED)
    ph = 790
    p = phone(raw("split"), ph)
    place(c, p, 1130 - p.width / 2, (H - ph) / 2 - 6, blur=34, opacity=0.65)
    save_jpg(c, OUT / "window-split.jpg")


def displays():
    W, H = 1600, 900
    c = gradient(W, H).convert("RGBA")
    d = ImageDraw.Draw(c)
    text(d, (W / 2, 92), "Every display, one tap away.", 58, "Bold", anchor="mm")
    text(d, (W / 2, 150), "Pick the built-in screen or an external display from the top bar. Turn the phone for a wider view.",
         26, "Regular", fill=MUTED, anchor="mm")
    lp = phone(raw("landscape"), 1040)  # landscape: `height` is the long side of the screen
    pp = phone(raw("picker"), 660)
    total = lp.width + 70 + pp.width
    x = (W - total) / 2
    place(c, lp, x, 210 + (660 - lp.height) / 2, blur=30, opacity=0.6)
    place(c, pp, x + lp.width + 70, 210, blur=30, opacity=0.6)
    save_jpg(c, OUT / "window-displays.jpg")


def social():
    W, H = 1280, 640
    c = gradient(W, H).convert("RGBA")
    d = ImageDraw.Draw(c)
    x0 = 72
    c.alpha_composite(app_icon(88), (x0, 70))
    text(d, (x0 + 112, 114), "MacRemote 0.5", 58, "Bold", anchor="lm")
    text(d, (x0, 236), "See your Mac's screen", 50, "Bold", anchor="ls")
    text(d, (x0, 298), "live on your phone.", 50, "Bold", fill=ACCENT, anchor="ls")
    for i, line in enumerate(["Window: watch, zoom in to read small text,", "and tap to click on your Mac."]):
        text(d, (x0, 360 + i * 38), line, 27, "Regular", fill=MUTED, anchor="ls")
    x = x0
    for label in ["Live and encrypted", "Zoom to read", "Tap to click"]:
        x += pill(c, (x, 466), label, size=22) + 14
    text(d, (x0, 584), "github.com/Eeman1113/MacRemote", 22, "Medium", fill=(150, 150, 200), anchor="ls")
    back = phone(raw("zoom"), 500)
    front = phone(raw("overview"), 580)
    place(c, back, 1110 - back.width / 2 + 40, 100, blur=22, opacity=0.5)
    place(c, front, 920 - front.width / 2 + 40, 40, blur=28, opacity=0.6)
    save_png(c, OUT / "social-preview-0.5.0.png")


def screenshots():
    for name, src in [("window", "overview"), ("window-split", "split")]:
        im = raw(src).resize((603, 1311), Image.LANCZOS)
        save_jpg(im, SHOTS / f"{name}.jpg", 86)


def marketing():
    """Square and portrait cuts for posts (X, Reddit, Product Hunt gallery)."""
    W = H = 1080
    c = gradient(W, H).convert("RGBA")
    d = ImageDraw.Draw(c)
    text(d, (W / 2, 104), "Window, new in MacRemote 0.5", 30, "Semibold", fill=MUTED, anchor="mm")
    text(d, (W / 2, 172), "Your Mac's screen, live on your phone.", 46, "Bold", anchor="mm")
    a = phone(raw("overview"), 760)
    b = phone(raw("zoom"), 680)
    place(c, b, W / 2 + 10, 300, blur=24, opacity=0.5)
    place(c, a, W / 2 - a.width - 10 + 40, 250, blur=30, opacity=0.6)
    save_jpg(c, MARKETING / "window-square-1080.jpg")


ZOOM_REGION = (0.0, 0.0, 1.0, 1.0)

if __name__ == "__main__":
    import json
    cfg = json.loads((Path(__file__).parent / "zoom-region.json").read_text())
    ZOOM_REGION = tuple(cfg["region"])
    hero(); zoom(); split(); displays(); social(); screenshots(); marketing()
