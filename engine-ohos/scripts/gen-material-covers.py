"""生成「边框 / 相纸」卡片素材（v0.20.1 重画）。

为什么重画：v0.14 那版是「色块 + 一个灰框」，17 张在 320×400 卡片里几乎分不出
谁是谁——用户 2026-11-05 反馈「边框和相纸不能都是白的」「边框你好歹把边框画出来」。
这一版画**底片条本体**和**纸样 + 小印样**：

  边框卡：竖向底片条 + 真实齿孔（135 系）/ 无数齿孔的 120 版式（120 系）
         + 按 FRAME_FORMATS 实际长宽比的片窗 + 中性灰影像占位（淡灰渐变 + 地平线）
         + 旋转 90° 的边码（KODAK 400TX 135 / 12 ▷）+ 片基色 + 画幅数字牌。
  相纸卡：整幅纸基（暖白 / 冷白 / 中性白）+ 纤维颗粒 + 卷边阴影
         + 约 55% 宽的小印样（下沿留宽白边）+ 极小的纸种英文名。

用法：
  python engine-ohos/scripts/gen-material-covers.py            # 重画全部 17 张 + contact sheet
  python engine-ohos/scripts/gen-material-covers.py --check     # 只校验尺寸/体积/齐全
  python engine-ohos/scripts/gen-material-covers.py --sheet     # 只重拼 contact sheet
输出：app/entry/src/main/resources/rawfile/spk/covers/{frame,paper}_*.png（320×400）
      产物：covers-sheet.png（17 张拼图，5 列，供目检）
"""
import argparse
import io
import math
import os

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

W, H = 320, 400
BG = (11, 11, 12)          # 卡片外底色（与 App 深色底接近）
MAX_BYTES = 60 * 1024      # 单张预算：≤ 60 KB
SOFT_BYTES = 58 * 1024     # 超过就先降色深（留出余量，别贴着上限）

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT = os.path.join(ROOT, "app/entry/src/main/resources/rawfile/spk/covers")
QA = os.path.join(ROOT, "qa_tmp")

# ---------------------------------------------------------------- 常量表 ----
# 边框卡：一张一条。改这里就能调单张卡的观感。
#   ratio  片窗 宽/高（＝ model/frameParams.ets 的 FRAME_FORMATS.ratio）
#   win_w  片窗宽（px，高按 ratio 反算；越大越「满幅」）
#   family '135' 有齿孔 / '120' 无齿孔、用画幅数字牌
#   base   片基色 RGB（135 黑白片偏冷，120 偏棕）
#   holes  沿片窗高度排几孔（135 系经典：全画幅 4 孔）
#   edge   左边码（旋转 90°）；note 数字牌 / 右边短码
FRAME_CARDS = [
    dict(id="135", ratio=1.492, win_w=216, family="135", base=(44, 38, 38), holes=4,
         edge="KODAK 400TX 135", note="12"),
    dict(id="135_half", ratio=0.75, win_w=140, family="135", base=(40, 40, 43), holes=7,
         edge="ILFORD HP5 135", note="18A"),
    dict(id="135_xpan", ratio=2.708, win_w=214, family="135", base=(52, 38, 28), holes=6,
         edge="KODAK XPAN 135", note="7"),
    dict(id="120_645", ratio=1.349, win_w=206, family="120", base=(84, 62, 40), holes=0,
         edge="120 645 FORMAT  12 ", note="645"),
    dict(id="120_6x6", ratio=1.0, win_w=188, family="120", base=(58, 56, 52), holes=0,
         edge="120 6x6 SQUARE  12 ", note="6x6"),
    dict(id="120_6x7", ratio=1.241, win_w=190, family="120", base=(96, 70, 44), holes=0,
         edge="120 6x7 IDEAL  12 ", note="6x7"),
    dict(id="120_6x8", ratio=1.357, win_w=206, family="120", base=(44, 50, 44), holes=0,
         edge="120 6x8 FORMAT  12 ", note="6x8"),
    dict(id="120_6x9", ratio=1.5, win_w=210, family="120", base=(70, 66, 56), holes=0,
         edge="120 6x9 FORMAT  12 ", note="6x9"),
    dict(id="120_6x12", ratio=2.0, win_w=210, family="120", base=(44, 42, 44), holes=0,
         edge="120 6x12 PANO  12 ", note="6x12"),
    dict(id="120_6x17", ratio=3.0, win_w=210, family="120", base=(74, 56, 36), holes=0,
         edge="120 6x17 ULTRA  12 ", note="6x17"),
]

# 相纸卡：纸基色 + 印样色调 + 印样尺寸 + 标签。
#   tone  'warm' / 'cool' / 'neutral' / 'bw' —— 印样（照片）的调子
#   size  印样宽（px），约 55% 卡宽上下浮动
#   hint  印样在纸上的纵位置系数（0.2 偏上，0.5 居中）
PAPER_CARDS = [
    dict(id="paper_kodak_portra_endura", base=(243, 231, 206), tone="warm", size=176,
         hint=0.42, label="PORTRA ENDURA", sub="RA-4  F"),
    dict(id="paper_fujifilm_crystal_archive_typeii", base=(222, 234, 238), tone="cool", size=180,
         hint=0.50, label="CRYSTAL ARCHIVE II", sub="RA-4  CA"),
    dict(id="paper_ilford_multigrade_iv_rc", base=(231, 231, 225), tone="bw", size=170,
         hint=0.36, label="MULTIGRADE IV RC", sub="B&W  RC"),
    dict(id="paper_kodak_endura_premier", base=(246, 236, 213), tone="warm", size=174,
         hint=0.46, label="ENDURA PREMIER", sub="RA-4  F"),
    dict(id="paper_kodak_supra_endura", base=(237, 235, 226), tone="neutral", size=178,
         hint=0.54, label="SUPRA ENDURA", sub="RA-4  N"),
    dict(id="paper_kodak_ultra_endura", base=(249, 234, 205), tone="warm", size=172,
         hint=0.48, label="ULTRA ENDURA", sub="RA-4  F"),
    dict(id="paper_kodak_ektacolor_edge", base=(223, 231, 240), tone="cool", size=182,
         hint=0.40, label="EKTACOLOR EDGE", sub="RA-4  E"),
]


# ---------------------------------------------------------------- 小工具 ----
def font(size: int) -> ImageFont.FreeTypeFont:
    """Pillow ≥10.1 自带的可缩放字体，不依赖系统字体（保证可重复）。"""
    return ImageFont.load_default(size=size)


def seed_of(name: str) -> int:
    """稳定种子（不能用内置 hash：字符串 hash 每次进程都变）。"""
    s = 0
    for ch in name:
        s = (s * 131 + ord(ch)) & 0x7FFFFFFF
    return s


def rng_for(name: str) -> np.random.Generator:
    """按名字派生固定随机流：同一张卡每次生成完全一致。"""
    return np.random.default_rng(seed_of(name))


def grain(arr: np.ndarray, sigma: float, rng: np.random.Generator) -> np.ndarray:
    """极低幅度颗粒。σ 压在 1 以下：PNG 体积对逐像素噪声极其敏感。"""
    if sigma <= 0:
        return arr
    return arr + rng.normal(0, sigma, arr.shape[:2])[:, :, None]


def soft_noise(w: int, h: int, sigma: float, scale: int, rng) -> np.ndarray:
    """低频斑块（纸浆云斑）：低分辨率噪声放大，省体积。

    返回 shape=(h,w)、标准差≈sigma 的浮点数组。
    """
    sh, sw = max(1, h // scale), max(1, w // scale)
    small = rng.normal(0, 1.0, (sh, sw)).astype(np.float32)
    img = Image.fromarray(np.clip(small * 40 + 128, 0, 255).astype(np.uint8))
    img = img.resize((w, h), Image.BILINEAR)
    return (np.asarray(img, np.float32) - 128.0) / 40.0 * sigma


def vignette(w: int, h: int, strength: float = 0.20) -> np.ndarray:
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    r = np.sqrt(((xx - w / 2) / (w / 2)) ** 2 + ((yy - h / 2) / (h / 2)) ** 2)
    return np.clip(1.0 + strength * 0.6 - strength * r ** 2, 0, 1)[:, :, None]


def backdrop(rng) -> Image.Image:
    """卡片深色底：自上而下的极淡渐变 + 一点光晕，避免死黑。"""
    yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
    t = yy / (H - 1)
    base = (np.array([23, 23, 25], np.float32)[None, None, :] * (1 - t)[:, :, None]
            + np.array([12, 12, 13], np.float32)[None, None, :] * t[:, :, None])
    glow = np.exp(-(((xx - W * 0.5) ** 2) / (2 * (W * 0.62) ** 2)
                    + ((yy - H * 0.42) ** 2) / (2 * (H * 0.62) ** 2)))
    arr = grain(base + glow[:, :, None] * 7.0, 0.15, rng)
    return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8))


def vtext(img: Image.Image, xy, text, size=8, fill=(170, 164, 152), angle=90):
    """把文字旋转 90° 贴上（模拟底片边缘的竖排边码）。"""
    f = font(size)
    bbox = f.getbbox(text)
    tw, th = bbox[2] - bbox[0], bbox[3] - bbox[1]
    tmp = Image.new("RGBA", (tw + 4, th + 6), (0, 0, 0, 0))
    ImageDraw.Draw(tmp).text((2 - bbox[0], 3 - bbox[1]), text, font=f,
                             fill=(fill[0], fill[1], fill[2], 235))
    tmp = tmp.rotate(angle, expand=True, resample=Image.BICUBIC)
    img.paste(tmp, (int(xy[0]), int(xy[1])), tmp.getchannel("A"))


def photo_patch(w: int, h: int, seed: int, tone: str = "neutral",
                horizon: float = 0.62) -> Image.Image:
    """中性灰「影像占位」：淡灰渐变天空 + 一条地平线 + 一点暖高光。

    不画具体景物（不做假照片），只要让片窗 / 印样有灰度层次，
    从而在深色卡片上不会退化成一块纯白。
    """
    rng = np.random.default_rng(seed)
    w, h = max(4, int(w)), max(4, int(h))
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    ty = yy / max(1, h - 1)
    tx = xx / max(1, w - 1)

    if tone == "warm":
        sky_t, sky_b = (196, 186, 168), (172, 158, 136)
        gnd_t, gnd_b = (128, 110, 88), (86, 72, 56)
    elif tone == "cool":
        sky_t, sky_b = (184, 194, 200), (160, 172, 180)
        gnd_t, gnd_b = (106, 116, 124), (72, 80, 88)
    elif tone == "bw":
        sky_t, sky_b = (194, 194, 194), (168, 168, 168)
        gnd_t, gnd_b = (112, 112, 112), (74, 74, 74)
    else:
        sky_t, sky_b = (192, 191, 187), (166, 165, 161)
        gnd_t, gnd_b = (118, 115, 110), (82, 80, 76)

    k = 0.9 / max(1, h)
    t_sky = np.clip(ty / max(1e-6, horizon), 0, 1)
    t_gnd = np.clip((ty - horizon) / max(1e-6, 1 - horizon), 0, 1)
    mix = np.clip((horizon + k - ty) / (2 * k), 0, 1)[:, :, None]
    sky = (np.array(sky_t, np.float32)[None, None, :] * (1 - t_sky)[:, :, None]
           + np.array(sky_b, np.float32)[None, None, :] * t_sky[:, :, None])
    gnd = (np.array(gnd_t, np.float32)[None, None, :] * (1 - t_gnd)[:, :, None]
           + np.array(gnd_b, np.float32)[None, None, :] * t_gnd[:, :, None])
    arr = sky * mix + gnd * (1 - mix)

    # 远处的山脊：只比天空暗 8–10 个灰阶，给「有纵深」的暗示，不做具体景物。
    ridge = 0.5 + 0.5 * np.sin(tx * (2.2 + rng.random()) * 3.0 + rng.random() * 6.0)
    ridge_y = horizon - 0.055 - 0.035 * ridge
    band = np.clip((ridge_y - ty) / 0.03, 0, 1) * np.clip((ty - (horizon - 0.16)) / 0.04, 0, 1)
    arr = arr - band[:, :, None] * 9.0

    # 地平线上的雾光带
    haze = np.exp(-((ty - horizon) ** 2) / (2 * 0.010 ** 2))[:, :, None]
    arr = arr + haze * 9.0

    # 暖高光（太阳位置随卡不同，避免 17 张一样）
    sx = 0.28 + 0.44 * rng.random()
    sy = horizon * (0.20 + 0.5 * rng.random())
    r2 = (tx - sx) ** 2 * (w / max(1, h)) ** 2 + (ty - sy) ** 2
    glow = np.exp(-r2 / (2 * 0.045 ** 2))[:, :, None]
    hi = np.array((252, 244, 226) if tone != "bw" else (232, 232, 232), np.float32)
    arr = arr * (1 - 0.40 * glow) + hi[None, None, :] * 0.40 * glow

    arr = grain(arr, 0.06, rng) * vignette(w, h, 0.15)
    img = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8))
    return img.filter(ImageFilter.GaussianBlur(0.3))


# ---------------------------------------------------------------- 边框卡 ----
def draw_frame_card(card) -> Image.Image:
    rng = rng_for("frame-" + card["id"])
    base_rgb = np.array(card["base"], np.float32)
    ratio, win_w, fam = card["ratio"], card["win_w"], card["family"]

    win_h = win_w / ratio
    gutter = 32 if fam == "135" else 26      # 片窗到片边（放齿孔 / 边码）
    strip_w = win_w + 2 * gutter             # 条宽 → 卡边留白，条才像「一条片」
    strip_x0, strip_x1 = (W - strip_w) / 2, (W + strip_w) / 2
    win_x0, win_y0 = (W - win_w) / 2, (H - win_h) / 2
    win_x1, win_y1 = win_x0 + win_w, win_y0 + win_h

    img = backdrop(rng)
    arr = np.asarray(img, np.float32).copy()

    # --- 片基：横向提亮的柔和坡度 + 沿长度的轻微不匀 ---
    yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
    u = (xx - strip_x0) / max(1.0, strip_w)
    sheen = 0.78 + 0.36 * np.maximum(0.0, np.sin(np.pi * np.clip(u, 0, 1))) ** 0.7
    long_var = 1 + 0.05 * np.sin(yy / 52.0 + rng.random() * 6.28)
    fill = base_rgb[None, None, :] * (sheen * long_var)[:, :, None]
    inside = (xx >= strip_x0) & (xx <= strip_x1)
    arr[inside] = fill[inside]
    # 片边：外侧一条亮线 + 更外侧一条暗线（裁切边缘的观感）
    for x0 in (int(strip_x0), int(strip_x1) - 1):
        arr[:, x0] = np.clip(base_rgb * 1.75 + 20, 0, 255)
    # 条身对暗场的投影：紧贴片边外侧压暗，让片「立」在背景上
    for dx in range(1, 13):
        f = 0.30 * (1 - dx / 13.0) ** 1.6
        for xi in (int(strip_x0) - dx, int(strip_x1) + dx - 1):
            if 0 <= xi < W:
                arr[:, xi] *= (1 - f)
    arr = grain(arr, 0.07, rng)
    img = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8))
    d = ImageDraw.Draw(img, "RGBA")

    if fam == "135":
        # --- 齿孔：两列穿透孔（背后打光＝浅灰），孔距按片窗高度分配 ---
        hole_w, hole_h = 12, 15
        n = max(3, card["holes"])
        # 片窗很扁（XPAN）时 4–6 孔会挤成一列，孔距下限 = 孔高 + 6
        pitch = max(hole_h + 6.0, (win_h + 18) / n)
        y = win_y0 - 9 + (pitch - hole_h) / 2
        while y < win_y1 + 11:
            for x0 in (strip_x0 + 4, strip_x1 - 4 - hole_w):
                d.rounded_rectangle((x0 - 1.5, y - 1.5, x0 + hole_w + 1.5, y + hole_h + 1.5),
                                    radius=4, fill=(8, 8, 9, 120))       # 孔口投影
                d.rounded_rectangle((x0, y, x0 + hole_w, y + hole_h),
                                    radius=3, fill=(206, 200, 188))     # 打光透出的孔
                d.rounded_rectangle((x0, y, x0 + hole_w, y + 4),
                                    radius=3, fill=(168, 162, 152))     # 孔上沿稍暗
            y += pitch
    else:
        # --- 120：没有齿孔，只有卷纸边线 + 一排小刻线 + 画幅数字牌 ---
        for x0 in (strip_x0 + 6, strip_x1 - 6):
            d.line((x0, 3, x0, H - 3), fill=(248, 238, 220, 55))
        for y in range(8, H - 8, 24):
            d.line((strip_x0 + 8, y, strip_x0 + 8, y + 8), fill=(28, 24, 20, 160))
            d.line((strip_x1 - 8, y, strip_x1 - 8, y + 8), fill=(28, 24, 20, 160))

    # --- 主片窗：影像占位（先画，因为相邻片窗要用同一张图裁剪当「邻格」）---
    patch = photo_patch(win_w, win_h, seed=seed_of(card["id"]))
    p_arr = np.asarray(patch, np.float32)

    # --- 上下相邻片窗的「半个窗」：同一张影像的边角 + 压暗 + 虚焦 ---
    adj = 16
    slivers = ((win_y0 - adj - 6, win_y0 - 6, p_arr[-adj:]),      # 上方邻格 = 本格下缘
               (win_y1 + 6, win_y1 + 6 + adj, p_arr[:adj]))       # 下方邻格 = 本格上缘
    for ya, yb, src in slivers:
        ya_i, yb_i = int(max(1, ya)), int(min(H - 2, yb))
        if yb_i - ya_i < 4:
            continue
        rows = src[: yb_i - ya_i] if src.shape[0] >= yb_i - ya_i else src
        sl = Image.fromarray(np.clip(rows * 0.45, 0, 255).astype(np.uint8))
        sl = sl.resize((int(win_w), yb_i - ya_i), Image.BILINEAR).filter(
            ImageFilter.GaussianBlur(1.4))
        img.paste(sl, (int(win_x0), ya_i))
    d = ImageDraw.Draw(img, "RGBA")
    for ya, yb, _ in slivers:
        ya_i, yb_i = int(max(1, ya)), int(min(H - 2, yb))
        if yb_i - ya_i >= 4:
            d.rectangle((win_x0 - 1, ya_i - 1, win_x1 + 1, yb_i + 1), outline=(8, 8, 9, 230))

    img.paste(patch, (int(win_x0), int(win_y0)))
    d = ImageDraw.Draw(img, "RGBA")
    d.rectangle((win_x0 - 2.5, win_y0 - 2.5, win_x1 + 2.5, win_y1 + 2.5),
                outline=(8, 8, 9, 245), width=3)

    # --- 边码：竖排（左 band），片窗上下两段 ---
    # 左 band 夹在「齿孔/片边」与「片窗」之间：135 贴片窗左缘，120 贴片边。
    if fam == "135":
        band_l = max(win_x0 - 15, strip_x0 + 18)   # 齿孔右缘与片窗之间
    else:
        band_l = min(win_x0 - 15, strip_x0 + 11)
    band_r = max(win_x1 + 3, strip_x1 - 16)
    txt_col = (214, 200, 178) if fam == "120" else (208, 202, 194)
    segs = [(8, win_y0 - 14), (win_y1 + 16, H - 8)]
    for i, (ya, yb) in enumerate(segs):
        if yb - ya < 26:
            continue
        if i == 0:
            vtext(img, (band_l, ya), card["edge"], size=8, fill=txt_col)
            # 片身方向的「走片箭头」：一排小三角，画出来比字体里的 ▷ 稳
            if fam == "135" and yb - ya > 70:
                ay = ya + len(card["edge"]) * 4.6 + 14
                for k in range(2):
                    yy0 = ay + k * 12
                    d.polygon([(band_l + 2, yy0 + 4), (band_l + 9, yy0), (band_l + 9, yy0 + 8)],
                              fill=(txt_col[0], txt_col[1], txt_col[2], 200))
        elif yb - ya > 50:
            vtext(img, (band_l, yb - 40), "12", size=8, fill=txt_col)

    # --- 120：片边大号帧号（真 120 卷纸背印的观感，不框不底）---
    if fam == "120":
        by = win_y0 - adj - 6 - 27            # 摆在「上方邻格」之外，不压片
        if by < 6:
            by = win_y1 + 6 + adj + 6
        f = font(15)
        tw = f.getlength(card["note"])
        d.text(((W - tw) / 2, by), card["note"], font=f, fill=(238, 230, 212, 210))
        f2 = font(7)
        t2 = "120"
        d.text(((W - f2.getlength(t2)) / 2, by - 9), t2, font=f2, fill=(232, 222, 202, 150))

    # --- 右 band：DX 条码状刻线（纯质感，不承载信息）---
    ya, yb = (8, win_y0 - 14) if win_y0 - 22 > 30 else (win_y1 + 16, H - 8)
    y, k = ya + 4, 0
    while y < yb - 10 and k < 12:
        d.rectangle((band_r, y, band_r + 2 + (k * 7) % 3, y + 10), fill=(24, 21, 20, 170))
        y += 13
        k += 1

    arr = np.asarray(img, np.float32) * (vignette(W, H, 0.16) * 0.55 + 0.45)
    return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8))


# ---------------------------------------------------------------- 相纸卡 ----
def draw_paper_card(card) -> Image.Image:
    rng = rng_for("paper-" + card["id"])
    base = np.array(card["base"], np.float32)
    img = backdrop(rng)

    sx0, sy0, sx1, sy1 = 28, 26, 292, 374      # 四周留暗场：纸边 + 投影才看得出来
    sw, sh = sx1 - sx0, sy1 - sy0

    # --- 投影：柔和的大块暗影，纸「浮」在深底上 ---
    sh_mask = Image.new("L", (W, H), 0)
    ImageDraw.Draw(sh_mask).rounded_rectangle(
        (sx0 + 2, sy0 + 8, sx1 + 2, sy1 + 8), radius=3, fill=140)
    sh_mask = sh_mask.filter(ImageFilter.GaussianBlur(12))
    img.paste(Image.new("RGB", (W, H), (3, 3, 4)), (0, 0), sh_mask)

    # --- 纸面：纸基色 + 云斑 + 卷边明暗 ---
    arr = np.asarray(img, np.float32).copy()
    paper = np.zeros((sh, sw, 3), np.float32) + base[None, None, :]
    yy, xx = np.mgrid[0:sh, 0:sw].astype(np.float32)
    u, v = xx / (sw - 1), yy / (sh - 1)

    mott = soft_noise(sw, sh, 1.6, 34, rng)      # 纸浆云斑（很淡、很慢）
    paper = paper * (1 + mott[:, :, None] * 0.012)   # 低频起伏：调色板后仍能看见

    # 斜向柔光：RC 相纸表面的一层光泽，也是最省体积的「不是纯色块」手段
    sheen = np.exp(-(((u * 0.72 + v * 0.28) - 0.30) ** 2) / (2 * 0.26 ** 2))
    paper = paper * (1 + 0.055 * sheen)[:, :, None]

    # 卷边：左上亮、右下暗；四条边各压一点，做出「一张纸」的体积
    shade = (1.0 + 0.035 * (1 - u) + 0.030 * (1 - v)
             - 0.055 * u ** 2 - 0.050 * v ** 2)
    paper = paper * shade[:, :, None]
    for pos, sgn in ((0.008, -1), (0.992, -1)):
        paper = paper * np.clip(1 + sgn * 0.09 * np.exp(-((u - pos) ** 2) / 4e-4), 0, 2)[:, :, None]
    for pos in (0.006, 0.994):
        paper = paper * np.clip(1 - 0.10 * np.exp(-((v - pos) ** 2) / 4e-4), 0, 2)[:, :, None]

    paper_img = Image.fromarray(np.clip(paper, 0, 255).astype(np.uint8))
    fd = ImageDraw.Draw(paper_img, "RGBA")
    # 纸纤维：极短、极淡的短线；比逐像素噪声省体积，也比噪声更像纸
    for _ in range(int(sw * sh / 700)):
        fx, fy = rng.uniform(0, sw), rng.uniform(0, sh)
        ln = rng.uniform(1.8, 4.6)
        ang = rng.uniform(-0.7, 0.7)
        bright = rng.random() > 0.45
        fd.line((fx, fy, fx + ln * math.cos(ang), fy + ln * math.sin(ang)),
                fill=(255, 255, 250, 30) if bright else (126, 118, 102, 20), width=1)
    paper_img = Image.fromarray(np.clip(
        np.asarray(paper_img, np.float32) + grain(np.zeros((sh, sw, 3), np.float32), 0.07, rng),
        0, 255).astype(np.uint8))

    arr[sy0:sy1, sx0:sx1] = np.asarray(paper_img, np.float32)
    img = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8))
    d = ImageDraw.Draw(img, "RGBA")
    d.rounded_rectangle((sx0, sy0, sx1, sy1), radius=2, outline=(0, 0, 0, 30))
    d.line((sx0 + 1, sy0 + 1, sx1 - 1, sy0 + 1), fill=(255, 255, 255, 60))

    # --- 小印样：白边 + 影像 + 下沿宽边（真实相纸的观感）---
    pw = card["size"]
    ph = pw / 1.5
    b_lr, b_t, b_b = 11, 11, 22
    blk_w, blk_h = pw + 2 * b_lr, ph + b_t + b_b
    blk_arr = np.zeros((int(blk_h), int(blk_w), 3), np.float32)
    blk_arr[:, :, :] = np.array([251, 248, 241], np.float32)   # 印样白边＝纸基白，不用死白
    blk = Image.fromarray(np.clip(blk_arr, 0, 255).astype(np.uint8))
    blk.paste(photo_patch(pw, ph, seed=seed_of("print-" + card["id"]), tone=card["tone"]),
              (int(b_lr), int(b_t)))

    px = int((W - blk_w) / 2)
    py = int(sy0 + 54 + (sh - blk_h - 108) * card["hint"])

    # 印样的薄投影
    ps = Image.new("L", (int(blk_w) + 28, int(blk_h) + 28), 0)
    ImageDraw.Draw(ps).rectangle((14 + 2, 14 + 5, 14 + blk_w + 2, 14 + blk_h + 5), fill=165)
    ps = ps.filter(ImageFilter.GaussianBlur(7))
    img.paste(Image.new("RGB", ps.size, (18, 16, 14)), (px - 14, py - 14), ps)

    ang = {"paper_kodak_portra_endura": -0.55,
           "paper_fujifilm_crystal_archive_typeii": 0.5,
           "paper_ilford_multigrade_iv_rc": -0.35,
           "paper_kodak_endura_premier": 0.7,
           "paper_kodak_supra_endura": -0.5,
           "paper_kodak_ultra_endura": 0.4,
           "paper_kodak_ektacolor_edge": -0.65}[card["id"]]
    rot = blk.convert("RGBA").rotate(ang, resample=Image.BICUBIC, expand=True,
                                     fillcolor=(255, 255, 253, 0))
    img.paste(rot, (int(px - (rot.size[0] - blk_w) / 2),
                    int(py - (rot.size[1] - blk_h) / 2)), rot)

    # --- 纸种英文名：极小字，压在纸基下沿 ---
    d = ImageDraw.Draw(img, "RGBA")
    ink = tuple(int(max(0, c * 0.40)) for c in card["base"])
    f = font(9)
    lw = f.getlength(card["label"])
    lx, ly = sx1 - 18 - lw, sy1 - 36
    d.text((lx, ly), card["label"], font=f, fill=ink + (210,))
    f2 = font(7)
    d.text((lx + lw - f2.getlength(card["sub"]), ly + 12), card["sub"], font=f2,
           fill=ink + (150,))

    arr = np.asarray(img, np.float32) * (vignette(W, H, 0.14) * 0.6 + 0.4)
    return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8))


# ---------------------------------------------------------------- 输出 ----
def shrink_png(img: Image.Image, palette_first: bool = False) -> bytes:
    """压到预算内。

    相纸卡大面积浅色渐变用真彩要 64–66 KB（超限），而 256 色调色板只要 46 KB，
    肉眼无法分辨 → 相纸卡直接走调色板；边框卡真彩只有 38–50 KB，保真彩。
    """
    if palette_first:
        buf = io.BytesIO()
        img.quantize(256, method=Image.MEDIANCUT, dither=Image.FLOYDSTEINBERG).save(
            buf, format="PNG", optimize=True)
        if len(buf.getvalue()) <= MAX_BYTES:
            return buf.getvalue()
    buf = io.BytesIO()
    img.save(buf, format="PNG", optimize=True)
    if len(buf.getvalue()) <= SOFT_BYTES:
        return buf.getvalue()
    for colors in (256, 192, 128):
        buf = io.BytesIO()
        img.quantize(colors, method=Image.MEDIANCUT, dither=Image.NONE).save(
            buf, format="PNG", optimize=True)
        if len(buf.getvalue()) <= MAX_BYTES:
            return buf.getvalue()
    return buf.getvalue()


def contact_sheet(paths, dst) -> None:
    cols, tile_w, tile_h, pad = 5, W, H, 12
    rows = (len(paths) + cols - 1) // cols
    sheet = Image.new("RGB", (cols * (tile_w + pad) + pad,
                              rows * (tile_h + pad + 18) + pad), (24, 24, 26))
    d = ImageDraw.Draw(sheet)
    for i, p in enumerate(paths):
        r, c = divmod(i, cols)
        x = pad + c * (tile_w + pad)
        y = pad + r * (tile_h + pad + 18)
        sheet.paste(Image.open(p).convert("RGB"), (x, y))
        d.text((x, y + tile_h + 3), os.path.basename(p)[:-4], font=font(10),
               fill=(170, 170, 168))
    sheet.save(dst)


def draw_none_card() -> Image.Image:
    """v0.47「无胶片」卡：中性灰片门 + 居中「无」。

    它不是一支胶片，所以不画乳剂色、不画齿孔边码；只留一块被均匀照亮的
    中性灰片门（四角轻微压暗）和一行小字，和真实胶片卡并排时一眼能看出
    「这里没有片子」。文字优先用系统中文黑体，找不到就退回默认字体。
    """
    rng = rng_for("film-none")
    img = backdrop(rng)
    arr = np.asarray(img, np.float32).copy()

    # 片门：一块比卡略窄的中性灰，顶部受光、底部沉一点。
    x0, x1, y0, y1 = 46, W - 46, 92, 300
    yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
    t = np.clip((yy - y0) / max(1.0, y1 - y0), 0, 1)
    grey = np.array([150, 149, 146], np.float32)[None, None, :] * (1.06 - 0.16 * t)[:, :, None]
    inside = (xx >= x0) & (xx <= x1) & (yy >= y0) & (yy <= y1)
    arr[inside] = grey[inside]
    # 四角轻压暗，避免读成纯白块。
    vig = vignette(W, H, 0.12)
    arr = arr * vig
    # 片门边缘：外侧暗线 + 内侧亮线。
    arr[y0:y0 + 1, x0:x1 + 1] *= 1.12
    arr[y1:y1 + 1, x0:x1 + 1] *= 0.72
    arr[y0:y1 + 1, x0:x0 + 1] *= 1.10
    arr[y0:y1 + 1, x1:x1 + 1] *= 0.72
    arr = grain(arr, 0.10, rng)
    img = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8))
    d = ImageDraw.Draw(img, "RGBA")

    def cjk(size: int):
        for path in (r"C:\Windows\Fonts\msyh.ttc", r"C:\Windows\Fonts\simhei.ttf",
                     "/System/Library/Fonts/PingFang.ttc"):
            try:
                return ImageFont.truetype(path, size)
            except OSError:
                continue
        return font(size)

    big = cjk(104)
    bbox = d.textbbox((0, 0), "无", font=big)
    tw, th = bbox[2] - bbox[0], bbox[3] - bbox[1]
    d.text(((W - tw) / 2 - bbox[0], (y0 + y1 - th) / 2 - bbox[1]), "无",
           font=big, fill=(54, 54, 56, 235))
    small = font(11)
    label = "NO FILM"
    lb = d.textbbox((0, 0), label, font=small)
    d.text(((W - (lb[2] - lb[0])) / 2 - lb[0], y1 - 34), label,
           font=small, fill=(84, 84, 86, 220))
    return img


def all_paths():
    return ([os.path.join(OUT, "film_none.png")]
            + [os.path.join(OUT, "frame_%s.png" % c["id"]) for c in FRAME_CARDS]
            + [os.path.join(OUT, c["id"] + ".png") for c in PAPER_CARDS])


def check() -> int:
    ok = True
    paths = all_paths()
    for p in paths:
        name = os.path.basename(p)
        if not os.path.exists(p):
            print("MISSING", name)
            ok = False
            continue
        im = Image.open(p)
        size = os.path.getsize(p)
        flag = ""
        if im.size != (W, H):
            flag += " SIZE"
            ok = False
        if size > MAX_BYTES:
            flag += " BIG"
            ok = False
        if im.mode not in ("RGB", "P"):
            flag += " MODE"
        print("%-46s %s %6.1f KB%s" % (name, im.size, size / 1024.0, flag))
    print("none 1 · frames %d · papers %d · bytes ok %s"
          % (len(FRAME_CARDS), len(PAPER_CARDS), "YES" if ok else "NO"))
    return 0 if ok else 1


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", action="store_true", help="只校验已有素材")
    ap.add_argument("--sheet", action="store_true", help="只重拼 contact sheet")
    args = ap.parse_args()

    os.makedirs(OUT, exist_ok=True)
    os.makedirs(QA, exist_ok=True)

    if not args.check and not args.sheet:
        for card in FRAME_CARDS:
            data = shrink_png(draw_frame_card(card))
            open(os.path.join(OUT, "frame_%s.png" % card["id"]), "wb").write(data)
            print("frame %-10s %5.1f KB" % (card["id"], len(data) / 1024.0))
        for card in PAPER_CARDS:
            data = shrink_png(draw_paper_card(card), palette_first=True)
            open(os.path.join(OUT, card["id"] + ".png"), "wb").write(data)
            print("paper %-40s %5.1f KB" % (card["id"], len(data) / 1024.0))
        data = shrink_png(draw_none_card(), palette_first=True)
        open(os.path.join(OUT, "film_none.png"), "wb").write(data)
        print("film  %-10s %5.1f KB" % ("none", len(data) / 1024.0))

    if not args.check:
        dst = os.path.join(QA, "covers-sheet.png")
        contact_sheet(all_paths(), dst)
        print("contact sheet ->", dst)

    return check()


if __name__ == "__main__":
    raise SystemExit(main())
