#!/usr/bin/env python3
"""Composes the MacRemote 0.5.2 release images (App menus in Controls) from Simulator captures.

    python3 tools/release-images/compose_appmenus.py

Inputs: tools/release-images/raw/raw-{grid,chrome,safari,notes}.png (not committed), captured from the Debug
build's screenshot demo, which fills the sheet with made-up sample tabs (never real ones):

    -ScreenshotDemo -ScreenshotTab controls                                   -> raw-grid
    ... -ScreenshotAppActions com.google.Chrome -ScreenshotSheetDetent large  -> raw-chrome
    ... -ScreenshotAppActions com.apple.Safari -ScreenshotSheetDetent large   -> raw-safari
    ... -ScreenshotAppActions com.apple.Notes                                 -> raw-notes

Outputs: docs/assets/appmenus/*, docs/assets/screenshots/appmenus-*.jpg, marketing/release-images/appmenus-*.
Same look as compose.py (brand gradient, dark phones, SF Pro). Never put an em dash in any text here.
"""
from PIL import Image, ImageDraw

import compose as c
from compose import ACCENT, MUTED, app_icon, gradient, phone, pill, place, raw, save_jpg, save_png, text

OUT = c.ROOT / "docs/assets/appmenus" if not c._TEST else c.RAW


def hero():
    W, H = 1600, 900
    cv = gradient(W, H).convert("RGBA")
    d = ImageDraw.Draw(cv)
    x0 = 96
    cv.alpha_composite(app_icon(64), (x0, 214))
    text(d, (x0 + 84, 246), "New in MacRemote 0.5.2", 28, "Semibold", fill=MUTED, anchor="lm")
    text(d, (x0, 318), "Long-press", 84, "Heavy")
    text(d, (x0, 414), "any app.", 84, "Heavy")
    text(d, (x0, 530), "Jump to a tab,", 46, "Bold", fill=ACCENT)
    text(d, (x0, 586), "open a new one, or quit.", 46, "Bold", fill=ACCENT)
    for i, line in enumerate(["Hold an app in Controls and your Mac sends",
                              "its menu: browser tabs by window, New Tab,",
                              "New Window, Incognito, Hide and Quit."]):
        text(d, (x0, 670 + i * 36), line, 26, "Regular", fill=MUTED)
    back_h, front_h = 680, 790
    left = phone(raw("grid"), back_h)
    right = phone(raw("safari"), back_h)
    front = phone(raw("chrome"), front_h)
    cx = 1172
    place(cv, left, cx - front.width / 2 - left.width * 0.62, (H - back_h) / 2 + 8, blur=24, opacity=0.5)
    place(cv, right, cx + front.width / 2 - right.width * 0.38, (H - back_h) / 2 + 8, blur=24, opacity=0.5)
    place(cv, front, cx - front.width / 2, (H - front_h) / 2 - 4, blur=34, opacity=0.65)
    save_jpg(cv, OUT / "appmenus-hero.jpg", 84)


def browsers():
    W, H = 1600, 900
    cv = gradient(W, H).convert("RGBA")
    d = ImageDraw.Draw(cv)
    text(d, (W / 2, 80), "Every open tab, one tap away.", 58, "Bold", anchor="mm")
    text(d, (W / 2, 136), "Chrome, Brave, Edge, Vivaldi and Safari list their tabs by window. Tap one to jump to it.",
         26, "Regular", fill=MUTED, anchor="mm")
    ph = 650
    a = phone(raw("chrome"), ph)
    b = phone(raw("safari"), ph)
    gap = 120
    ax = W / 2 - gap / 2 - a.width
    bx = W / 2 + gap / 2
    y = 178
    place(cv, a, ax, y)
    place(cv, b, bx, y)
    text(d, (ax + a.width / 2, y + ph + 38), "Chrome, Brave, Edge, Vivaldi", 24, "Semibold", fill=MUTED, anchor="mm")
    text(d, (bx + b.width / 2, y + ph + 38), "Safari", 24, "Semibold", fill=MUTED, anchor="mm")
    save_jpg(cv, OUT / "appmenus-browsers.jpg")


def social():
    W, H = 1280, 640
    cv = gradient(W, H).convert("RGBA")
    d = ImageDraw.Draw(cv)
    x0 = 72
    cv.alpha_composite(app_icon(88), (x0, 70))
    text(d, (x0 + 112, 114), "MacRemote 0.5.2", 58, "Bold", anchor="lm")
    text(d, (x0, 236), "Long-press any app.", 50, "Bold", anchor="ls")
    text(d, (x0, 298), "Jump to a tab or quit.", 50, "Bold", fill=ACCENT, anchor="ls")
    for i, line in enumerate(["App menus in Controls: browser tabs, New Tab,", "New Window, Hide and Quit, from your phone."]):
        text(d, (x0, 360 + i * 38), line, 27, "Regular", fill=MUTED, anchor="ls")
    x = x0
    for label in ["Tabs by window", "New Incognito Window", "Quit"]:
        x += pill(cv, (x, 466), label, size=22) + 14
    text(d, (x0, 584), "github.com/Eeman1113/MacRemote", 22, "Medium", fill=(150, 150, 200), anchor="ls")
    back = phone(raw("notes"), 500)
    front = phone(raw("chrome"), 580)
    place(cv, back, 1110 - back.width / 2 + 40, 100, blur=22, opacity=0.5)
    place(cv, front, 920 - front.width / 2 + 40, 40, blur=28, opacity=0.6)
    path = OUT / "social-preview-0.5.2.png"
    save_png(cv, path)
    if path.stat().st_size > 1_000_000:
        # Quantise to stay under GitHub's 1 MB social preview limit.
        Image.open(path).convert("RGB").quantize(256, method=Image.MEDIANCUT, dither=Image.FLOYDSTEINBERG).save(path, optimize=True)
        print(f"{path}  requantised  {path.stat().st_size // 1024} KB")


def screenshots():
    for name, src in [("appmenus-chrome", "chrome"), ("appmenus-safari", "safari"), ("appmenus-app", "notes"),
                      ("appmenus-grid", "grid")]:
        im = raw(src)
        im = im.resize((603, round(im.height * 603 / im.width)), Image.LANCZOS)
        save_jpg(im, c.SHOTS / f"{name}.jpg", 86)


def marketing():
    W = H = 1080
    cv = gradient(W, H).convert("RGBA")
    d = ImageDraw.Draw(cv)
    text(d, (W / 2, 104), "App menus, new in MacRemote 0.5.2", 30, "Semibold", fill=MUTED, anchor="mm")
    text(d, (W / 2, 172), "Long-press any app.", 56, "Bold", anchor="mm")
    text(d, (W / 2, 236), "Jump to a tab, open a new one, or quit.", 34, "Bold", fill=ACCENT, anchor="mm")
    a = phone(raw("chrome"), 740)
    b = phone(raw("notes"), 660)
    place(cv, b, W / 2 + 10, 350, blur=24, opacity=0.5)
    place(cv, a, W / 2 - a.width - 10 + 40, 300, blur=30, opacity=0.6)
    save_jpg(cv, c.MARKETING / "appmenus-square-1080.jpg")


if __name__ == "__main__":
    hero(); browsers(); social(); screenshots(); marketing()
