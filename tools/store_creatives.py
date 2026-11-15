#!/usr/bin/env python3
"""App Store creative assets (iOS 27 product page header and search results).

    store_creatives.py HEADER_SRC SHOTS_DIR OUT_DIR

HEADER_SRC is a landscape photo at least 5244 px wide. SHOTS_DIR holds the raw
simulator shots (<lang>-<n>-<name>.png, 1320x2868). Writes:
  header-5244x2950.png             one header for every language, no text
  <lang>-search-3840x2560.png      three real screens under a short headline
"""
import os
import sys

from PIL import Image, ImageDraw, ImageFilter, ImageFont

FONT_BOLD = "/Library/Fonts/Pretendard-ExtraBold.ttf"
FONT_TEXT = "/Library/Fonts/Pretendard-Medium.ttf"

SCREENS = ["1-pick", "3-cut", "6-export-options"]
COPY = {
    "en": ("Join your clips. Watch on TV.",
           "Lossless: every frame matches the original"),
    "ko": ("찍은 영상을 하나로, TV에서 보세요",
           "무손실 · 원본과 프레임 단위로 일치"),
}


def cover(img, w, h):
    """Scale to cover w x h, then crop the centre."""
    s = max(w / img.width, h / img.height)
    img = img.resize((round(img.width * s), round(img.height * s)), Image.LANCZOS)
    x, y = (img.width - w) // 2, (img.height - h) // 2
    return img.crop((x, y, x + w, y + h))


def rounded(img, radius):
    mask = Image.new("L", img.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, *img.size), radius, fill=255)
    out = img.convert("RGBA")
    out.putalpha(mask)
    return out


def header(src, out_dir):
    img = cover(Image.open(src).convert("RGB"), 5244, 2950)
    img.save(os.path.join(out_dir, "header-5244x2950.png"), optimize=True)


def search(src, shots, lang, out_dir):
    W, H = 3840, 2560
    bg = cover(Image.open(src).convert("RGB"), W, H)
    bg = bg.filter(ImageFilter.GaussianBlur(60))
    bg = Image.blend(bg, Image.new("RGB", bg.size, (10, 10, 14)), 0.55).convert("RGBA")

    draw = ImageDraw.Draw(bg)
    title, sub = COPY[lang]
    big = ImageFont.truetype(FONT_BOLD, 150)
    small = ImageFont.truetype(FONT_TEXT, 78)
    w = draw.textlength(title, font=big)
    draw.text(((W - w) / 2, 170), title, font=big, fill="white")
    w = draw.textlength(sub, font=small)
    draw.text(((W - w) / 2, 380), sub, font=small, fill=(120, 220, 140))

    ph = 1880
    pw = round(ph * 1320 / 2868)
    gap = 140
    x = (W - (3 * pw + 2 * gap)) // 2
    y = 560
    for name in SCREENS:
        shot = Image.open(os.path.join(shots, f"{lang}-{name}.png")).convert("RGB")
        shot = rounded(shot.resize((pw, ph), Image.LANCZOS), 70)
        shadow = Image.new("RGBA", (pw + 120, ph + 120), (0, 0, 0, 0))
        ImageDraw.Draw(shadow).rounded_rectangle((60, 60, pw + 60, ph + 60), 70, fill=(0, 0, 0, 160))
        shadow = shadow.filter(ImageFilter.GaussianBlur(30))
        bg.alpha_composite(shadow, (x - 60, y - 40))
        bg.alpha_composite(shot, (x, y))
        x += pw + gap
    bg.convert("RGB").save(os.path.join(out_dir, f"{lang}-search-3840x2560.png"), optimize=True)


def main():
    src, shots, out = sys.argv[1:4]
    os.makedirs(out, exist_ok=True)
    header(src, out)
    for lang in COPY:
        search(src, shots, lang, out)


if __name__ == "__main__":
    main()
