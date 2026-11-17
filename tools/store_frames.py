#!/usr/bin/env python3
"""Frames App Store screenshots: a headline and a line under it above the real app screenshot, at 1320x2868 (6.9").

    tools/store_frames.py SHOTS_DIR OUT_DIR [--tv BACKGROUND.png]

SHOTS_DIR holds the raw simulator screenshots named "<lang>-<n>-<what>.png" (from StoreShotsUITests). The last frame
puts the "done" screenshot over a living-room picture (--tv) to say where the movie ends up.
"""
import sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter, ImageFont

W, H = 1320, 2868
FONT_BOLD = "/Library/Fonts/Pretendard-ExtraBold.ttf"
FONT_TEXT = "/Library/Fonts/Pretendard-Medium.ttf"

# (shot name, headline, line under it), per language. The claims are the app's own: unchanged footage is copied
# exactly (the export sheet says so); only the parts with a dissolve, text burned in or a speed change are re-encoded.
COPY = {
    "en": [
        ("1-start", "Start editing\nin seconds", "Your videos from Photos, or the samples"),
        ("2-joined", "Join them into\none movie", "Every clip in one timeline"),
        ("3-cut", "Cut with one tap", "Split, delete, bring back. Cut parts stay visible"),
        ("4-speed", "Speed curves\nin one tap", "Montage, Hero, Bullet — or shape your own"),
        ("5-transition", "Transitions\nbetween scenes", "Dissolve, fade, push, zoom and wipe"),
        ("6-text", "Add a title", "Type it, time it, split it where you want"),
        ("7-done", "Save to Photos.\nWatch it on your TV", "MP4 for the TV. Unchanged footage is copied as-is"),
    ],
    "ko": [
        ("1-start", "몇 초 만에\n편집 시작", "사진 앱의 내 영상, 또는 샘플 영상으로"),
        ("2-joined", "한 번에 이어 붙여\n한 편의 영상으로", "모든 영상을 한 타임라인에"),
        ("3-cut", "탭 한 번으로 자르기", "나누고, 지우고, 되살리기. 자른 부분도 보여요"),
        ("4-speed", "곡선 속도도\n탭 한 번", "몽타주, 히어로, 불릿 — 직접 그려도 돼요"),
        ("5-transition", "장면 사이\n전환 효과", "디졸브, 페이드, 밀기, 확대, 와이프"),
        ("6-text", "자막 넣기", "입력하고, 시간 맞추고, 원하는 곳에서 나누기"),
        ("7-done", "앨범에 저장하고\nTV로 함께 보세요", "TV용 MP4. 손대지 않은 부분은 원본 그대로"),
    ],
}

BG_TOP, BG_BOTTOM = (255, 244, 228), (214, 236, 245)      # warm sand to sea blue
INK, INK_SOFT = (24, 28, 36), (86, 92, 104)


def gradient(top, bottom):
    img = Image.new("RGB", (W, H), top)
    px = ImageDraw.Draw(img)
    for y in range(H):
        t = y / (H - 1)
        px.line([(0, y), (W, y)], fill=tuple(round(a + (b - a) * t) for a, b in zip(top, bottom)))
    return img


def rounded(shot, radius):
    mask = Image.new("L", shot.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, shot.size[0] - 1, shot.size[1] - 1], radius=radius, fill=255)
    out = shot.convert("RGBA")
    out.putalpha(mask)
    return out


def phone(canvas, shot, width, top, radius=86, bezel=16):
    """The screenshot in a thin black bezel with a soft shadow, `width` wide, its top at `top`."""
    scale = width / shot.size[0]
    inner = shot.resize((width, round(shot.size[1] * scale)), Image.LANCZOS)
    w, h = inner.size[0] + 2 * bezel, inner.size[1] + 2 * bezel
    x = (W - w) // 2
    shadow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle([x, top + 30, x + w, top + 30 + h], radius=radius + bezel, fill=(0, 0, 0, 90))
    canvas.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(40)))
    body = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    ImageDraw.Draw(body).rounded_rectangle([0, 0, w - 1, h - 1], radius=radius + bezel, fill=(16, 16, 18, 255))
    body.alpha_composite(rounded(inner, radius), (bezel, bezel))
    canvas.alpha_composite(body, (x, top))


def text_block(draw, headline, sub, color, sub_color, top):
    big = ImageFont.truetype(FONT_BOLD, 112)
    small = ImageFont.truetype(FONT_TEXT, 50)
    y = top
    for line in headline.split("\n"):
        w = draw.textlength(line, font=big)
        draw.text(((W - w) / 2, y), line, font=big, fill=color)
        y += 134
    y += 22
    w = draw.textlength(sub, font=small)
    draw.text(((W - w) / 2, y), sub, font=small, fill=sub_color)
    return y + 70


def frame(shot_path, headline, sub, out_path, tv=None):
    shot = Image.open(shot_path).convert("RGB")
    if tv is None:
        canvas = gradient(BG_TOP, BG_BOTTOM).convert("RGBA")
        draw = ImageDraw.Draw(canvas)
        bottom = text_block(draw, headline, sub, INK, INK_SOFT, 150)
        phone(canvas, shot, 980, bottom + 40)
    else:
        # the living room fills the frame; a dark wash at the top carries the headline, the phone sits low
        room = Image.open(tv).convert("RGB")
        scale = max(W / room.size[0], H / room.size[1])
        room = room.resize((round(room.size[0] * scale), round(room.size[1] * scale)), Image.LANCZOS)
        left, upper = (room.size[0] - W) // 2, (room.size[1] - H) // 2
        canvas = room.crop((left, upper, left + W, upper + H)).convert("RGBA")
        wash = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        wd = ImageDraw.Draw(wash)
        for y in range(900):
            wd.line([(0, y), (W, y)], fill=(10, 10, 14, round(200 * (1 - y / 900))))
        canvas.alpha_composite(wash)
        draw = ImageDraw.Draw(canvas)
        text_block(draw, headline, sub, (255, 255, 255), (236, 236, 240), 150)
        phone(canvas, shot, 660, 1480, radius=58, bezel=12)
    canvas.convert("RGB").save(out_path, "PNG", optimize=True)


def main():
    shots, out = Path(sys.argv[1]), Path(sys.argv[2])
    tv = sys.argv[sys.argv.index("--tv") + 1] if "--tv" in sys.argv else None
    out.mkdir(parents=True, exist_ok=True)
    for lang, items in COPY.items():
        for n, (name, headline, sub) in enumerate(items, 1):
            src = shots / f"{lang}-{name}.png"
            if not src.exists():
                print(f"missing {src.name}")
                continue
            dst = out / f"{lang}-69-{n}-{name.split('-', 1)[1]}.png"
            frame(src, headline, sub, dst, tv if name == "7-done" else None)
            print(dst.name)


if __name__ == "__main__":
    main()
