#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""设备截图 → 市场竖版成图。

做什么：
  raw/ 里扔真机原图（随便多宽多高）→ 出 1080×1920 竖版，两个版本：
    plain/     直接居中裁到 9:16，最"截图"、审核最不挑
    framed/    模糊底 + 圆角卡片 + 标题配文，适合当主图位
  另外出 1080×1920 首屏宣传图 hero.png（标题 + 一句话简介 + 手机框）。

用法：
  python engine-ohos/scripts/shot-post.py                 # 处理 raw/ → plain/ + framed/ + hero.png
  python engine-ohos/scripts/shot-post.py --status-bar 96 # 裁掉状态栏高度（避免通知图标进图）
  python engine-ohos/scripts/shot-post.py --only hero
  python engine-ohos/scripts/shot-post.py --only plain

配文：screenshots/captions.txt，每行 `01-首页 | 一张照片，27 种胶片`。
"""
import argparse
import os
import sys

from PIL import Image, ImageDraw, ImageFilter, ImageFont

TARGET_W, TARGET_H = 1080, 1920
HERE = os.path.dirname(os.path.abspath(__file__))
SHOT_DIR = os.path.normpath(os.path.join(HERE, "..", "..", "doc", "06-上架材料", "screenshots"))
RAW_DIR = os.path.join(SHOT_DIR, "raw")
CAPTIONS = os.path.join(SHOT_DIR, "captions.txt")
FONT_CANDIDATES = [
    "C:/Windows/Fonts/msyhbd.ttc",
    "C:/Windows/Fonts/msyh.ttc",
    "C:/Windows/Fonts/NotoSansSC-VF.ttf",
    "C:/Windows/Fonts/simhei.ttf",
]
EXTS = (".png", ".jpg", ".jpeg", ".webp")


def font(size, bold=True):
    for path in FONT_CANDIDATES:
        if os.path.exists(path):
            try:
                return ImageFont.truetype(path, size, index=0)
            except Exception:
                continue
    return ImageFont.load_default()


def load_captions():
    out = {}
    if not os.path.exists(CAPTIONS):
        return out
    for line in open(CAPTIONS, encoding="utf-8"):
        line = line.split("#")[0].strip()
        if not line or "|" not in line:
            continue
        name, text = line.split("|", 1)
        out[name.strip()] = text.strip()
    return out


def cover(im, w, h):
    """等比放大到铺满 w×h（多出来的那一像素靠居中裁剪去掉，不然画布会变成 1081×2341）。"""
    scale = max(w / im.width, h / im.height)
    big = im.resize((max(1, int(im.width * scale) + 1), max(1, int(im.height * scale) + 1)), Image.LANCZOS)
    left, top = (big.width - w) // 2, (big.height - h) // 2
    return big.crop((left, top, left + w, top + h))


def _row_means(im):
    """每行的平均亮度（用 BOX 缩到 1 像素宽，等价于按行求均值）。"""
    return list(im.convert("L").resize((1, im.height), Image.BOX).getdata())


def _black_runs(means, dark=26):
    runs, start = [], None
    for y, v in enumerate(means):
        if v < dark:
            if start is None:
                start = y
        elif start is not None:
            runs.append((start, y))
            start = None
    if start is not None:
        runs.append((start, len(means)))
    return runs


def _pad_or_crop(im, target_h):
    if im.height >= target_h:
        top = (im.height - target_h) // 2
        return im.crop((0, top, TARGET_W, top + target_h))
    canvas = Image.new("RGB", (TARGET_W, target_h), (17, 17, 17))
    canvas.paste(im, (0, (target_h - im.height) // 2))
    return canvas


def smart(im, crop_top, target_h=TARGET_H):
    """缩到 1080 宽后，从"纯黑空行"里剪掉多余高度，凑出 1080×1920。

    为什么这么做：真机是 1260×2844（9:20.3），直接居中裁到 9:16 会把标题和底部导航切掉；
    而这几个界面本来就是黑底、中间大片空行，剪空行不损失任何 UI（也不会被拉伸变形）。
    黑行不够（内容占满整屏）时退回居中裁剪。
    """
    if crop_top:
        im = im.crop((0, crop_top, im.width, im.height))
    im = im.resize((TARGET_W, max(1, round(im.height * TARGET_W / im.width))), Image.LANCZOS)
    excess = im.height - target_h
    if excess <= 0:
        return _pad_or_crop(im, target_h)

    means = _row_means(im)
    runs = [(a, b) for a, b in _black_runs(means) if b - a >= 60 and a > 20 and b < im.height - 20]
    runs.sort(key=lambda r: r[0] - r[1])  # 最长的先剪（长度大的负数更小）

    cuts = []  # (start, end) 要删掉的区间
    need = excess
    for a, b in runs:
        if need <= 0:
            break
        take = min(need, (b - a) // 2)  # 每次最多剪掉一半，保留一点留白
        if take < 20:
            continue
        mid = (a + b) // 2
        cuts.append((mid - take // 2, mid - take // 2 + take))
        need -= take

    if need > 0:  # 空行不够，剩下的居中裁
        out = _pad_or_crop(im, target_h + need)
        return _pad_or_crop(out, target_h)

    # 自下而上拼回去（先处理靠后的区间，索引才不会移位）
    out = im
    for a, b in sorted(cuts, reverse=True):
        out = Image.new("RGB", (TARGET_W, out.height - (b - a)))
        out.paste(im.crop((0, 0, TARGET_W, a)), (0, 0))
        out.paste(im.crop((0, b, TARGET_W, im.height)), (0, a))
        im = out
    return out


def _bg_color(im):
    """取左上角一小块的中位色当画布底色（应用是深色，补边几乎看不出来）。"""
    box = im.crop((0, 0, min(40, im.width), min(40, im.height)))
    px = sorted(box.convert("RGB").getdata(), key=lambda c: sum(c))
    return px[len(px) // 2]


def fit_height(im, crop_top):
    """等比缩到高 1920，左右用应用底色补到 1080（不裁 UI、不拉伸）。

    为什么选它当默认：真机 1260×2844 是 9:20.3，市场只认 9:16，
    裁/剪都会动 UI（剪黑行也救不了内容满屏的那几张），补边则一个元素都不丢。
    """
    if crop_top:
        im = im.crop((0, crop_top, im.width, im.height))
    bg = _bg_color(im)
    scale = TARGET_H / im.height
    w = max(1, round(im.width * scale))
    shot = im.resize((w, TARGET_H), Image.LANCZOS)
    canvas = Image.new("RGB", (TARGET_W, TARGET_H), bg)
    canvas.paste(shot, ((TARGET_W - w) // 2, 0))
    return canvas


FITS = {"height": fit_height, "smart": smart, "crop": lambda im, ct: _pad_or_crop(im.crop((0, ct, im.width, im.height)).resize(
    (TARGET_W, max(1, round(im.height * TARGET_W / im.width))), Image.LANCZOS) if True else im, TARGET_H)}


def plain(im, crop_top, fit="height"):
    return FITS[fit](im, crop_top)


def framed(im, caption):
    crop_top = 0
    bg = cover(im, TARGET_W, TARGET_H).filter(ImageFilter.GaussianBlur(42))
    bg = Image.blend(bg, Image.new("RGB", bg.size, (0, 0, 0)), 0.45)

    margin_x, top_band = 96, 300
    max_w, max_h = TARGET_W - margin_x * 2, TARGET_H - top_band - 120
    scale = min(max_w / im.width, max_h / im.height)
    shot = im.resize((int(im.width * scale), int(im.height * scale)), Image.LANCZOS)

    radius = 40
    mask = Image.new("L", shot.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, shot.width - 1, shot.height - 1], radius, fill=255)

    shadow = Image.new("RGBA", (shot.width + 80, shot.height + 80), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle(
        [40, 50, shot.width + 40, shot.height + 50], radius, fill=(0, 0, 0, 190)
    )
    shadow = shadow.filter(ImageFilter.GaussianBlur(24))

    x = (TARGET_W - shot.width) // 2
    y = top_band + (max_h - shot.height) // 2
    out = bg.convert("RGBA")
    out.alpha_composite(shadow, (x - 40, y - 40))
    out.paste(shot, (x, y), mask)

    draw = ImageDraw.Draw(out)
    if caption:
        f = font(58)
        while draw.textlength(caption, font=f) > TARGET_W - margin_x and f.size > 28:
            f = font(f.size - 2)
        w = draw.textlength(caption, font=f)
        draw.text(((TARGET_W - w) / 2, 165), caption, font=f, fill=(255, 255, 255))
    return out.convert("RGB")


def hero(im, caption, subtitle):
    bg = cover(im, TARGET_W, TARGET_H).filter(ImageFilter.GaussianBlur(56))
    bg = Image.blend(bg, Image.new("RGB", bg.size, (0, 0, 0)), 0.55)
    draw = ImageDraw.Draw(bg)

    title, sub = "LATENT · 潜影", subtitle or "把照片显成胶片的暗房"
    f_title, f_sub = font(96), font(46)
    for text, f, y, color in ((title, f_title, 150, (255, 255, 255)), (sub, f_sub, 275, (210, 210, 210))):
        w = draw.textlength(text, font=f)
        draw.text(((TARGET_W - w) / 2, y), text, font=f, fill=color)

    max_h = 1090
    scale = min((TARGET_W - 220) / im.width, max_h / im.height)
    shot = im.resize((int(im.width * scale), int(im.height * scale)), Image.LANCZOS)
    mask = Image.new("L", shot.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, shot.width - 1, shot.height - 1], 44, fill=255)
    x, y = (TARGET_W - shot.width) // 2, 480
    bg.paste(shot, (x, y), mask)

    if caption:
        f = font(40)
        w = draw.textlength(caption, font=f)
        draw.text(((TARGET_W - w) / 2, y + shot.height + 48), caption, font=f, fill=(235, 235, 235))
    return bg


def main():
    try:  # Windows 终端是 GBK 时中文输出会变成乱码
        sys.stdout.reconfigure(encoding="utf-8")
    except Exception:
        pass
    ap = argparse.ArgumentParser()
    ap.add_argument("--status-bar", type=int, default=0, help="顶部裁掉多少像素（真机状态栏）")
    ap.add_argument("--only", choices=["plain", "framed", "hero"], help="只出某一种")
    ap.add_argument("--fit", choices=["height", "smart", "crop"], default="height",
                    help="plain 的适配方式：height=等比塞满高度+底色补边（默认）；smart=剪黑行；crop=居中裁")
    args = ap.parse_args()

    if not os.path.isdir(RAW_DIR):
        print("还没有 raw/ 目录：" + RAW_DIR)
        print("把真机截图丢进去（paint 里直接拖图），命名建议 01-首页.png / 02-编辑器.png …")
        return 1

    raw = sorted(f for f in os.listdir(RAW_DIR) if f.lower().endswith(EXTS))
    if not raw:
        print("raw/ 是空的：" + RAW_DIR)
        return 1

    caps = load_captions()
    out_dirs = {}
    for kind in ("plain", "framed"):
        if args.only in (None, kind):
            out_dirs[kind] = os.path.join(SHOT_DIR, kind)
            os.makedirs(out_dirs[kind], exist_ok=True)

    first = None
    for name in raw:
        stem = os.path.splitext(name)[0]
        with Image.open(os.path.join(RAW_DIR, name)) as src:
            im = src.convert("RGB")
        # 只算一次：framed/hero 都必须用裁过状态栏的那版，原图会把时间/信号图标带进图里
        proc = plain(im, args.status_bar, args.fit)
        if first is None:
            first = proc
        cap = caps.get(stem, "")
        if "plain" in out_dirs:
            dst = os.path.join(out_dirs["plain"], stem + ".png")
            proc.save(dst, "PNG", optimize=True)
            print("  plain  %-28s %6.1f KB" % (stem, os.path.getsize(dst) / 1024))
        if "framed" in out_dirs:
            dst = os.path.join(out_dirs["framed"], stem + ".png")
            framed(proc, cap).save(dst, "PNG", optimize=True)
            print("  framed %-28s %6.1f KB" % (stem, os.path.getsize(dst) / 1024))

    if args.only in (None, "hero") and first is not None:
        dst = os.path.join(SHOT_DIR, "hero.png")
        hero(first, "27 支胶片 · 7 种相纸 · 10 种画框", "把照片显成胶片的暗房").save(dst, "PNG", optimize=True)
        print("  hero   %-28s %6.1f KB" % ("hero.png", os.path.getsize(dst) / 1024))

    print("\n产物目录：" + SHOT_DIR)
    return 0


if __name__ == "__main__":
    sys.exit(main())
