#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""把 story.md（文案）+ plain/ 截图排成一张介绍长图。

产物：story.png（1080 宽，高度自动，深色底 = 应用本色）
      另出 story-page-*.png（按 1080×1920 切页，方便贴到只收竖图的地方）

语法见 story.md 头部注释：# 标题|副标题 / ## 小节 / 普通行=正文 / [img: 文件名] / > 页脚
"""
import os
import re
import sys

from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
SHOT_DIR = os.path.normpath(os.path.join(HERE, "..", "..", "doc", "06-上架材料", "screenshots"))
SRC_MD = os.path.join(SHOT_DIR, "story.md")
PLAIN_DIR = os.path.join(SHOT_DIR, "plain")
ICON = os.path.normpath(os.path.join(HERE, "..", "..", "design", "assets", "icon", "icon-1024.png"))

W = 1080
M = 84                      # 左右留白
CW = W - M * 2              # 正文宽 912
BG = (11, 11, 12)
INK = (245, 245, 245)
DIM = (176, 176, 178)
ACCENT = (232, 163, 61)
LINE = (32, 32, 34)
HANG = "。，、；：？！）》」』”’·—…"
FONTS = ["C:/Windows/Fonts/msyh.ttc", "C:/Windows/Fonts/msyhbd.ttc",
         "C:/Windows/Fonts/NotoSansSC-VF.ttf", "C:/Windows/Fonts/simhei.ttf"]
BOLD = ["C:/Windows/Fonts/msyhbd.ttc", "C:/Windows/Fonts/msyh.ttc",
        "C:/Windows/Fonts/NotoSansSC-VF.ttf", "C:/Windows/Fonts/simhei.ttf"]


def font(size, bold=False):
    for path in (BOLD if bold else FONTS):
        if os.path.exists(path):
            try:
                return ImageFont.truetype(path, size, index=0)
            except Exception:
                continue
    return ImageFont.load_default()


def wrap(draw, text, f, max_w):
    """按测量宽度断行：中文逐字断，ASCII 单词尽量不劈开。"""
    lines, cur = [], ""
    for tok in re.findall(r"[A-Za-z0-9@._/×+-]+|\s|[^\s]", text):
        trial = cur + tok
        if draw.textlength(trial, font=f) <= max_w or not cur:
            cur = trial
        elif tok in HANG:                      # 标点不落行首，直接挂在上一行（宁可行尾超出一点）
            cur = trial
        else:
            lines.append(cur.rstrip())
            cur = tok.lstrip()
    if cur:
        lines.append(cur.rstrip())
    return lines


def parse(md):
    """# 标题|副标题  ## 小节  [img: 名]  普通行=正文  > 页脚  // 注释"""
    hero, blocks, footer = ("", ""), [], ""
    for raw in open(md, encoding="utf-8"):
        s = raw.strip()
        if not s or s.startswith("//"):
            continue
        if s.startswith("## "):
            blocks.append([s[3:], [], []])
        elif s.startswith("# "):
            t = s[2:]
            hero = tuple(p.strip() for p in t.split("|", 1)) if "|" in t else (t, "")
        elif s.startswith("[img:"):
            name = s[5:].rstrip("]").strip()
            if blocks:
                blocks[-1][2].append(name)
        elif s.startswith(">"):
            footer = s[1:].strip()
        else:
            if blocks:
                blocks[-1][1].append(s)
    return hero, blocks, footer


def rounded(im, radius):
    m = Image.new("L", im.size, 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, im.width - 1, im.height - 1], radius, fill=255)
    return m


def main():
    try:
        sys.stdout.reconfigure(encoding="utf-8")
    except Exception:
        pass
    if not os.path.exists(SRC_MD):
        print("缺少 story.md：" + SRC_MD)
        return 1
    hero, blocks, footer = parse(SRC_MD)

    # ---- 先量高度：把所有内容排成绘制指令，再一次性画到足尺寸画布 ----
    probe = ImageDraw.Draw(Image.new("RGB", (W, 10), BG))
    ops, y, spans = [], 110, []

    if os.path.exists(ICON):
        icon = Image.open(ICON).convert("RGBA").resize((188, 188), Image.LANCZOS)
        ops.append(("icon", M, y, icon))
        tx = M + 188 + 40
    else:
        tx = M
    f_title, f_sub = font(78, bold=True), font(40)
    ops.append(("text", tx, y + 14, hero[0], f_title, INK))
    if hero[1]:
        ops.append(("text", tx, y + 112, hero[1], f_sub, ACCENT))
    y += 188 + 90
    ops.append(("rule", M, y, W - M))
    y += 78

    f_h, f_b = font(54, bold=True), font(36)
    for title, paras, imgs in blocks:
        for line in wrap(probe, title, f_h, CW):
            ops.append(("text", M, y, line, f_h, INK))
            y += 78
        y += 20
        for para in paras:
            for line in wrap(probe, para, f_b, CW):
                ops.append(("text", M, y, line, f_b, DIM))
                y += 62
            y += 14
        y += 16
        for name in imgs:
            path = os.path.join(PLAIN_DIR, name + ".png")
            if not os.path.exists(path):
                print("  WARN 缺图：" + path)
                continue
            shot = Image.open(path).convert("RGB")
            w = 768
            shot = shot.resize((w, round(shot.height * w / shot.width)), Image.LANCZOS)
            x = (W - w) // 2
            ops.append(("img", x, y, shot))
            spans.append((y, y + shot.height))
            y += shot.height + 26
        y += 96

    if footer:
        ops.append(("rule", M, y, W - M))
        y += 54
        f_f = font(34, bold=True)
        for line in wrap(probe, footer, f_f, CW):
            ops.append(("ctext", W // 2, y, line, f_f, ACCENT))
            y += 52
        y += 40
    y += 60

    canvas = Image.new("RGB", (W, y), BG)
    draw = ImageDraw.Draw(canvas)
    for op in ops:
        kind = op[0]
        if kind == "icon":
            _, x, yy, im = op
            canvas.paste(im, (x, yy), rounded(im, 44))
        elif kind == "text":
            _, x, yy, text, f, color = op
            draw.text((x, yy), text, font=f, fill=color)
        elif kind == "ctext":
            _, cx, yy, text, f, color = op
            draw.text((cx - draw.textlength(text, font=f) / 2, yy), text, font=f, fill=color)
        elif kind == "rule":
            _, x1, yy, x2 = op
            draw.line([(x1, yy), (x2, yy)], fill=LINE, width=2)
        elif kind == "img":
            _, x, yy, im = op
            canvas.paste(im, (x, yy), rounded(im, 40))
            draw.rounded_rectangle([x, yy, x + im.width - 1, yy + im.height - 1], 40, outline=(38, 38, 40), width=2)

    out = os.path.join(SHOT_DIR, "story.png")
    canvas.save(out, "PNG", optimize=True)
    print("  story.png  %d×%d  %.2f MB" % (canvas.width, canvas.height, os.path.getsize(out) / 1048576))

    # ---- 每节另出一张 1080×1920 卡片（内容整块，不切图）----
    for i, (title, paras, imgs) in enumerate(blocks, 1):
        card = Image.new("RGB", (W, 1920), BG)
        cd = ImageDraw.Draw(card)
        yy = 150
        for line in wrap(cd, title, f_h, CW):
            cd.text((M, yy), line, font=f_h, fill=INK)
            yy += 78
        yy += 26
        for para in paras:
            for line in wrap(cd, para, f_b, CW):
                cd.text((M, yy), line, font=f_b, fill=DIM)
                yy += 62
            yy += 10
        yy += 34
        if imgs:
            name = imgs[0]
            src = os.path.join(PLAIN_DIR, name + ".png")
            if os.path.exists(src):
                shot = Image.open(src).convert("RGB")
                avail_h = 1920 - yy - 110
                w = min(768, round(shot.width * avail_h / shot.height)) if avail_h < shot.height else 768
                shot = shot.resize((w, round(shot.height * w / shot.width)), Image.LANCZOS)
                x = (W - w) // 2
                card.paste(shot, (x, yy), rounded(shot, 40))
                cd.rounded_rectangle([x, yy, x + shot.width - 1, yy + shot.height - 1], 40,
                                     outline=(38, 38, 40), width=2)
        out = os.path.join(SHOT_DIR, "story-card-%02d.png" % i)
        card.save(out, "PNG", optimize=True)
        print("  story-card-%02d.png  %d×%d  %.2f MB" % (i, card.width, card.height,
                                                         os.path.getsize(out) / 1048576))
    return 0


if __name__ == "__main__":
    sys.exit(main())
