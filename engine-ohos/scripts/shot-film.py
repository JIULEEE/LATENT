#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""胶片条式介绍图：每张截图都是「一格片基」，版式语言照搬 App 的边框功能。

产物：
  screenshots/film/0N-*.png        1080×1920 竖版，市场截图位直接用
  screenshots/film-banner.png      1600×1000 横版（顶部/底部跑片基齿孔）
  screenshots/film-banner-1080.png 1080×675

设计要点（和竞品拉开距离的地方）：
  · 左右两条齿孔贯穿整张 → 整张图就是"一格底片"，不是"手机放在背景板前"
  · 片基边字竖排旋转（SAFETY FILM / 帧号 / 36 EXP）→ App 里本来就画边字，这里保持一致
  · 编号用 mono 琥珀色、标题左对齐 → 不做居中大标题那种电商海报感
  · 截图上方一行「FRAME 07A · 显影完成」→ 把显影流程写进版式
"""
import argparse
import os
import re
import sys

from PIL import Image, ImageDraw, ImageFilter, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
SHOT_DIR = os.path.normpath(os.path.join(HERE, "..", "..", "doc", "06-上架材料", "screenshots"))
PLAIN_DIR = os.path.join(SHOT_DIR, "plain")
CONF = os.path.join(SHOT_DIR, "film.md")

W, H = 1080, 1920
BG = (11, 11, 12)
INK = (245, 245, 245)
DIM = (176, 176, 180)
FAINT = (110, 110, 116)
EDGE = (74, 74, 80)          # 片基边字
HOLE = (32, 32, 36)          # 齿孔（底色是黑，孔只能用微亮的灰表达"透明"）
ACCENT = (232, 163, 61)
BORDER = (38, 38, 42)

CJK = ["C:/Windows/Fonts/msyhbd.ttc", "C:/Windows/Fonts/msyh.ttc",
       "C:/Windows/Fonts/NotoSansSC-VF.ttf", "C:/Windows/Fonts/simhei.ttf"]
CJK_REG = ["C:/Windows/Fonts/msyh.ttc", "C:/Windows/Fonts/NotoSansSC-VF.ttf",
           "C:/Windows/Fonts/simhei.ttf"]
MONO = ["C:/Windows/Fonts/consolab.ttf", "C:/Windows/Fonts/consola.ttf", "C:/Windows/Fonts/courbd.ttf"]
HANG = "。，、；：？！）》」』”’·—…"


def _font(paths, size):
    for p in paths:
        if os.path.exists(p):
            try:
                return ImageFont.truetype(p, size, index=0)
            except Exception:
                continue
    return ImageFont.load_default()


def cjk(size, bold=False):
    return _font(CJK if bold else CJK_REG, size)


def mono(size):
    return _font(MONO, size)


def wrap(draw, text, f, max_w):
    lines, cur = [], ""
    for tok in re.findall(r"[A-Za-z0-9@._/×+-]+|\s|[^\s]", text):
        trial = cur + tok
        if draw.textlength(trial, font=f) <= max_w or not cur:
            cur = trial
        elif tok in HANG:
            cur = trial
        else:
            lines.append(cur.rstrip())
            cur = tok.lstrip()
    if cur:
        lines.append(cur.rstrip())
    return lines


def rounded(im, r):
    m = Image.new("L", im.size, 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, im.width - 1, im.height - 1], r, fill=255)
    return m


def sprocket(draw, x, y0, y1, w=58, h=46, gap=26):
    """一列齿孔。x 是左边界。"""
    y = y0
    while y < y1:
        draw.rounded_rectangle([x, y, x + w, y + h], 10, fill=HOLE)
        y += h + gap


def vtext(canvas, text, x, y, size, color, up=True):
    """竖排旋转文字（片基边字）。up=True 时自下而上读，和真胶片的边字方向一致。"""
    f = mono(size)
    tmp = Image.new("RGBA", (10, 10), (0, 0, 0, 0))
    d = ImageDraw.Draw(tmp)
    tw = int(d.textlength(text, font=f)) + 8
    tmp = Image.new("RGBA", (tw, size + 14), (0, 0, 0, 0))
    ImageDraw.Draw(tmp).text((0, 0), text, font=f, fill=color)
    canvas.paste(tmp.rotate(90 if up else -90, expand=True), (x, y), tmp.rotate(90 if up else -90, expand=True))


def parse(path, footer_default=""):
    head, cards, footer = ("", ""), [], footer_default
    if not os.path.exists(path):
        raise SystemExit("缺配置：" + path)
    for raw in open(path, encoding="utf-8"):
        s = raw.strip()
        if not s or s.startswith("//"):
            continue
        if s.startswith("# "):
            t = s[2:]
            head = tuple(p.strip() for p in t.split("|", 1)) if "|" in t else (t, "")
        elif s.startswith(">"):
            footer = s[1:].strip()
        else:
            parts = [p.strip() for p in s.split("|")]
            if len(parts) >= 4:
                cards.append(parts[:4])
    return head, cards, footer


# ---------------------------------------------------------------- 竖版卡片
def card(no, title, body, shot_name, head, total):
    canvas = Image.new("RGB", (W, H), BG)
    d = ImageDraw.Draw(canvas)

    sprocket(d, 26, -18, H)                 # 左齿孔
    sprocket(d, W - 26 - 58, -18, H)        # 右齿孔

    vtext(canvas, "%s   135   SAFETY FILM" % head[0], 100, 6, 22, EDGE, up=True)
    vtext(canvas, "%s   FRAME %02dA   36 EXP" % (head[1], int(no)), W - 142, 6, 22, EDGE, up=False)

    x0 = 164                                 # 内容左边界（齿孔与边字之外）
    cw = W - x0 - 164
    y = 96

    d.text((x0, y), "%s / %02d" % (no, total), font=mono(26), fill=ACCENT)
    tw = d.textlength("LATENT", font=mono(26))
    d.text((W - x0 - tw, y), "LATENT", font=mono(26), fill=FAINT)
    y += 74

    f_h = cjk(64, bold=True)
    for line in wrap(d, title, f_h, cw):
        d.text((x0, y), line, font=f_h, fill=INK)
        y += 80
    y += 18

    f_b = cjk(31)
    for line in wrap(d, body, f_b, cw):
        d.text((x0, y), line, font=f_b, fill=DIM)
        y += 52
    y += 40

    src = os.path.join(PLAIN_DIR, shot_name + ".png")
    if not os.path.exists(src):
        print("  WARN 缺截图：" + src)
    else:
        shot = Image.open(src).convert("RGB")
        avail = H - y - 150
        w = min(cw, round(shot.width * avail / shot.height))
        shot = shot.resize((w, round(shot.height * w / shot.width)), Image.LANCZOS)
        x = (W - w) // 2
        d.text((x, y - 34), "FRAME %02dA   EXPOSED" % int(no), font=mono(21), fill=FAINT)
        canvas.paste(shot, (x, y), rounded(shot, 26))
        d.rounded_rectangle([x, y, x + shot.width - 1, y + shot.height - 1], 26, outline=BORDER, width=2)

    foot = "LATENT FILM   ·   com.latentfilm.app"
    d.text(((W - d.textlength(foot, font=mono(20))) / 2, H - 78), foot, font=mono(20), fill=FAINT)
    return canvas


# ---------------------------------------------------------------- 横版 banner
def banner(phone, head, tagline, w=1600, h=1000):
    canvas = Image.new("RGB", (w, h), BG)
    d = ImageDraw.Draw(canvas)

    band = int(h * 0.052)
    sprocket_h(d, 0, w, y=0, h=band)                       # 顶部齿孔带
    sprocket_h(d, 0, w, y=h - band - 46, h=band)           # 底部齿孔带

    x = int(w * 0.062)
    y = band + int(h * 0.10)

    d.text((x, y), "%s    135    SAFETY FILM" % head[0], font=mono(24), fill=EDGE)
    y += 76
    d.text((x, y), tagline, font=cjk(96, bold=True), fill=INK)
    y += 140
    d.text((x, y), "135 · ISO 1600", font=mono(30), fill=ACCENT)
    y += 84
    f_b = cjk(30)
    for line in wrap(d, "打开照片，挑一支胶片、一种相纸，剩下的交给显影。", f_b, int(w * 0.52)):
        d.text((x, y), line, font=f_b, fill=DIM)
        y += 52

    # 左下角补三行参数：填掉中段空白，也把卖点说全
    f_s = cjk(28)
    yy = int(h * 0.635)
    for line in ("27 支胶片 · 7 种相纸 · 10 种画框",
                 "负片 · 相纸 · 成片，三段分开调",
                 "不联网 · 不上传 · 不要权限"):
        d.text((x, yy), "· " + line, font=f_s, fill=DIM)
        yy += 56

    # 片基边字
    d.text((x, h - band - 78), "FRAME 07A   36 EXP   SAFETY FILM", font=mono(22), fill=FAINT)

    src = os.path.join(PLAIN_DIR, phone + ".png")
    if not os.path.exists(src):
        raise SystemExit("缺截图：" + src)
    shot = Image.open(src).convert("RGB")
    ph_h = h - band * 2 - 96
    ph_w = round(shot.width * ph_h / shot.height)
    shot = shot.resize((ph_w, ph_h), Image.LANCZOS)
    px, py = w - ph_w - int(w * 0.075), band + 48

    shadow = Image.new("RGBA", (ph_w + 140, ph_h + 140), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle([70, 76, ph_w + 70, ph_h + 76], 30, fill=(0, 0, 0, 190))
    shadow = shadow.filter(ImageFilter.GaussianBlur(30))
    canvas.paste(shadow, (px - 70, py - 50), shadow)
    canvas.paste(shot, (px, py), rounded(shot, 30))
    d.rounded_rectangle([px, py, px + ph_w - 1, py + ph_h - 1], 30, outline=BORDER, width=3)
    return canvas


def sprocket_h(d, x0, x1, y, h):
    """横向齿孔带（banner 上下边用）。"""
    x = x0 - 12
    while x < x1:
        d.rounded_rectangle([x, y, x + 42, y + h], 10, fill=HOLE)
        x += 42 + 26


def main():
    try:
        sys.stdout.reconfigure(encoding="utf-8")
    except Exception:
        pass
    ap = argparse.ArgumentParser()
    ap.add_argument("--phone", default="02-编辑器", help="banner 右侧放哪张")
    ap.add_argument("--tagline", default="把照片洗成胶片", help="banner 大标题")
    ap.add_argument("--only", choices=["cards", "banner"], help="只出某一种")
    a = ap.parse_args()

    head, cards, footer = parse(CONF, "把照片洗成胶片")
    os.makedirs(os.path.join(SHOT_DIR, "film"), exist_ok=True)

    if a.only != "banner":
        for no, title, body, shot in cards:
            im = card(no, title, body, shot, head, len(cards))
            name = "%s-%s.png" % (no, title.replace("/", "_"))
            out = os.path.join(SHOT_DIR, "film", name)
            im.save(out, "PNG", optimize=True)
            print("  film/%-30s %d×%d  %.2f MB" % (name, im.width, im.height,
                                                   os.path.getsize(out) / 1048576))

    if a.only != "cards":
        for w, h, name in ((1600, 1000, "film-banner.png"), (1080, 675, "film-banner-1080.png")):
            im = banner(a.phone, head, a.tagline, w, h)
            out = os.path.join(SHOT_DIR, name)
            im.save(out, "PNG", optimize=True)
            print("  %-22s %d×%d  %.2f MB" % (name, im.width, im.height, os.path.getsize(out) / 1048576))
    return 0


if __name__ == "__main__":
    sys.exit(main())
