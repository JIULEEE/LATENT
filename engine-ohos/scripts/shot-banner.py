#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""横版宣传图（浅底 + 左侧文案 + 右侧手机截图），对应市场「预览」里那张 banner。

产物：banner.png（默认 1600×1000，另出 1080×675 小图）

用法：
  python engine-ohos/scripts/shot-banner.py
  python engine-ohos/scripts/shot-banner.py --phone 05-边框特写 --title2 "留在齿孔里。"
"""
import argparse
import os
import sys

from PIL import Image, ImageDraw, ImageFilter, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
SHOT_DIR = os.path.normpath(os.path.join(HERE, "..", "..", "doc", "06-上架材料", "screenshots"))
PLAIN_DIR = os.path.join(SHOT_DIR, "plain")
BG = (244, 241, 234)          # 米白，和深色 App 形成对比但不刺眼
INK = (28, 27, 25)
DIM = (110, 106, 99)
ACCENT = (200, 121, 43)
BOLD = ["C:/Windows/Fonts/msyhbd.ttc", "C:/Windows/Fonts/msyh.ttc",
        "C:/Windows/Fonts/NotoSansSC-VF.ttf", "C:/Windows/Fonts/simhei.ttf"]
REG = ["C:/Windows/Fonts/msyh.ttc", "C:/Windows/Fonts/NotoSansSC-VF.ttf", "C:/Windows/Fonts/simhei.ttf"]


def font(size, bold=True):
    for path in (BOLD if bold else REG):
        if os.path.exists(path):
            try:
                return ImageFont.truetype(path, size, index=0)
            except Exception:
                continue
    return ImageFont.load_default()


def rounded(im, r):
    m = Image.new("L", im.size, 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, im.width - 1, im.height - 1], r, fill=255)
    return m


def build(w, h, phone, tag, title1, title2, sub, brand):
    canvas = Image.new("RGB", (w, h), BG)
    draw = ImageDraw.Draw(canvas)

    # 右侧手机：稍微出血，营造"截图从边上进来"的感觉
    shot_path = os.path.join(PLAIN_DIR, phone + ".png")
    if not os.path.exists(shot_path):
        raise SystemExit("缺截图：" + shot_path)
    shot = Image.open(shot_path).convert("RGB")
    ph_h = int(h * 0.92)
    ph_w = round(shot.width * ph_h / shot.height)
    shot = shot.resize((ph_w, ph_h), Image.LANCZOS)
    px, py = w - ph_w - int(w * 0.055), (h - ph_h) // 2

    shadow = Image.new("RGBA", (ph_w + 120, ph_h + 120), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle([60, 70, ph_w + 60, ph_h + 70], 46, fill=(120, 105, 80, 90))
    shadow = shadow.filter(ImageFilter.GaussianBlur(28))
    canvas.paste(shadow, (px - 60, py - 60), shadow)
    canvas.paste(shot, (px, py), rounded(shot, 42))
    draw.rounded_rectangle([px, py, px + ph_w - 1, py + ph_h - 1], 42, outline=(214, 208, 196), width=3)

    # 左侧文案区：留出手机占位
    text_w = px - int(w * 0.075) - 40
    x = int(w * 0.075)
    y = int(h * 0.16)

    f_tag = font(int(h * 0.030), bold=False)
    draw.text((x, y), tag, font=f_tag, fill=ACCENT)
    y += int(h * 0.030) + int(h * 0.045)

    f_title = font(int(h * 0.098), bold=True)
    for line in (title1, title2):
        if line:
            draw.text((x, y), line, font=f_title, fill=INK)
            y += int(h * 0.120)

    y += int(h * 0.020)
    f_sub = font(int(h * 0.031), bold=False)
    for chunk in _wrap(draw, sub, f_sub, text_w):
        draw.text((x, y), chunk, font=f_sub, fill=DIM)
        y += int(h * 0.045)

    f_brand = font(int(h * 0.030), bold=True)
    draw.text((x, int(h * 0.86)), brand, font=f_brand, fill=INK)
    return canvas


def _wrap(draw, text, f, max_w):
    lines, cur = [], ""
    for ch in text:
        trial = cur + ch
        if draw.textlength(trial, font=f) <= max_w or not cur:
            cur = trial
        else:
            lines.append(cur)
            cur = ch
    if cur:
        lines.append(cur)
    return lines


def main():
    try:
        sys.stdout.reconfigure(encoding="utf-8")
    except Exception:
        pass
    ap = argparse.ArgumentParser()
    ap.add_argument("--phone", default="02-编辑器", help="右边放哪张截图（plain/ 下的文件名）")
    ap.add_argument("--tag", default="胶片 · 相纸 · 画框")
    ap.add_argument("--title1", default="把照片")
    ap.add_argument("--title2", default="洗成胶片。")
    ap.add_argument("--sub", default="27 支胶片、7 种相纸、10 种画框。挑一个，照片就变味了。")
    ap.add_argument("--brand", default="LATENT · 潜影")
    a = ap.parse_args()

    os.makedirs(SHOT_DIR, exist_ok=True)
    for w, h, name in ((1600, 1000, "banner.png"), (1080, 675, "banner-1080.png")):
        im = build(w, h, a.phone, a.tag, a.title1, a.title2, a.sub, a.brand)
        out = os.path.join(SHOT_DIR, name)
        im.save(out, "PNG", optimize=True)
        print("  %-16s %d×%d  %.2f MB" % (name, im.width, im.height, os.path.getsize(out) / 1048576))
    return 0


if __name__ == "__main__":
    sys.exit(main())
