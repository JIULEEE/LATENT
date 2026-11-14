"""生成参数选项缩略图（光源 / 画幅 / 滤镜）。

为什么要有这一版：用户 2026-11 指出「光源、画幅、滤镜」三处仍是超长文字药丸，
要把它们换成图片选项。图片直接随包进 HAP 的 rawfile/opts，运行期用
`$rawfile('opts/<kind>/<id>.png')` 读取，不进 filesDir/spk（那是引擎资源）。

数据源（id 必须与代码里的取值逐字一致）：
  - 画幅：app/entry/src/main/ets/model/frameParams.ets 的 FRAME_FORMATS
  - 滤镜：app/entry/src/main/ets/model/cameraFilters.ets 的 CAMERA_FILTERS
  - 光源：app/entry/src/main/ets/model/printParams.ets 的 ILLUMINANT_OPTIONS

输出：
  app/entry/src/main/resources/rawfile/opts/frame/<id>.png    56×40（片门示意，按真实比例；
                                                               <id> = FRAME_FORMATS.id 或画幅预设 mm）
  app/entry/src/main/resources/rawfile/opts/filter/<id>.png   36×36（圆形滤色片）
  app/entry/src/main/resources/rawfile/opts/source/<id>.png   64×24（按 K 值算的色温渐变条）

用法：
  python engine-ohos/scripts/gen-option-thumbs.py            # 全量重画
  python engine-ohos/scripts/gen-option-thumbs.py --check     # 只校验尺寸/体积/齐全
"""
import argparse
import math
import os

from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT = os.path.join(ROOT, "app/entry/src/main/resources/rawfile/opts")
MAX_TOTAL = 200 * 1024

# ---- 数据（与 .ets 逐字对齐）------------------------------------------------
# (id, acrossMm, alongMm) —— 横画幅比例 = along / across。
FRAMES = [
    ("135", 24.3, 36.25),
    ("135_half", 24, 18),
    ("120_645", 56, 41.5),
    ("120_6x6", 56, 56),
    ("120_6x7", 56, 69.5),
    ("120_6x8", 56, 76),
    ("120_6x9", 56, 84),
    ("135_xpan", 24, 65),
    ("120_6x12", 56, 112),
    ("120_6x17", 56, 168),
]

# 前期「画幅」预设（长边 mm）的片门示意：135 3:2 / 120 6×6 / 4×5 5:4。
# 文件名用 mm 数值，与 model/shootParams.ets 的 FILM_FORMAT_OPTIONS.mm 逐字一致。
FILM_FORMATS = [
    ("35", 24, 36),
    ("60", 56, 56),
    ("127", 4, 5),
]

# (id, 色相, 饱和, 明度) —— Wratten 滤色片的近似视觉色。
FILTERS = [
    ("none", None, None, None),
    ("w8", 52, 0.92, 0.98),
    ("w11", 68, 0.78, 0.92),
    ("w12", 46, 0.96, 1.00),
    ("w15", 38, 0.96, 1.00),
    ("w21", 27, 0.94, 1.00),
    ("w25", 3, 0.90, 0.90),
    ("w47", 215, 0.86, 0.90),
    ("w58", 135, 0.70, 0.70),
]

# (id, 色温 K)。卤素 3400K；Kinoton 75P 按氙灯 3200K；T 为 2856K 钨丝。
SOURCES = [
    ("TH-KG3", 3400),
    ("TH-KG3-L", 3400),
    ("K75P", 3200),
    ("T", 2856),
    ("BB3200", 3200),
    ("BB3400", 3400),
    ("BB3800", 3800),
    ("BB5000", 5000),
    ("D50", 5000),
    ("D65", 6500),
]

BG = (18, 18, 20)


def hsv_rgb(h, s, v):
    """h 0–360，s/v 0–1 → RGB 0–255。"""
    h = h % 360.0
    c = v * s
    x = c * (1 - abs((h / 60.0) % 2 - 1))
    m = v - c
    if h < 60:
        r, g, b = c, x, 0
    elif h < 120:
        r, g, b = x, c, 0
    elif h < 180:
        r, g, b = 0, c, x
    elif h < 240:
        r, g, b = 0, x, c
    elif h < 300:
        r, g, b = x, 0, c
    else:
        r, g, b = c, 0, x
    return tuple(int(round((v_ + m) * 255)) for v_ in (r, g, b))


def kelvin_rgb(k):
    """Tanner Helland 近似：色温 → RGB（0–255）。"""
    t = max(1000.0, min(40000.0, float(k))) / 100.0
    if t <= 66:
        r = 255.0
        g = 99.4708025861 * math.log(t) - 161.1195681661
        b = 0.0 if t <= 19 else 138.5177312231 * math.log(t - 10) - 305.0447927307
    else:
        r = 329.698727446 * math.pow(t - 60, -0.1332047592)
        g = 288.1221695283 * math.pow(t - 60, -0.0755148492)
        b = 255.0
    return tuple(max(0, min(255, int(round(v)))) for v in (r, g, b))


# ---- 画幅 -------------------------------------------------------------------
def draw_frame(name, across, along):
    w, h = 56, 40
    img = Image.new("RGB", (w, h), BG)
    d = ImageDraw.Draw(img)
    ratio = along / across
    max_w, max_h = 48, 32
    if ratio >= max_w / max_h:
        gw, gh = max_w, max_w / ratio
    else:
        gh, gw = max_h, max_h * ratio
    x0 = (w - gw) / 2.0
    y0 = (h - gh) / 2.0
    # 片门深底 + 白框（1.5px 外沿 + 1px 内沿），近似相机取景框。
    d.rectangle([x0, y0, x0 + gw, y0 + gh], fill=(10, 10, 12), outline=(240, 240, 238), width=2)
    d.rectangle([x0 + 3, y0 + 3, x0 + gw - 3, y0 + gh - 3], outline=(110, 110, 116), width=1)
    # 极淡的中心十字，帮助区分竖/横画幅。
    cx, cy = w / 2.0, h / 2.0
    d.line([cx - 4, cy, cx + 4, cy], fill=(60, 60, 66), width=1)
    d.line([cx, cy - 4, cx, cy + 4], fill=(60, 60, 66), width=1)
    return img


# ---- 滤镜 -------------------------------------------------------------------
def draw_filter(name, hue, sat, val):
    size = 36
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    if hue is None:
        # 无滤镜：中性灰圆 + 一条斜线，和彩色片一眼分开。
        d.ellipse([3, 3, size - 4, size - 4], fill=(96, 98, 104, 255), outline=(150, 152, 158, 255), width=2)
        d.line([10, 26, 26, 10], fill=(44, 45, 49, 255), width=3)
        return img
    base = hsv_rgb(hue, sat, val)
    # 径向渐变：中心提亮 18%，边缘压暗 22%，看起来像一片玻璃。
    px = img.load()
    cx = cy = (size - 1) / 2.0
    r = size / 2.0 - 1.5
    for y in range(size):
        for x in range(size):
            dist = math.hypot(x - cx, y - cy)
            if dist > r:
                continue
            k = 1.0 - 0.36 * (dist / r)
            k = min(1.18, k)
            px[x, y] = (
                max(0, min(255, int(base[0] * k))),
                max(0, min(255, int(base[1] * k))),
                max(0, min(255, int(base[2] * k))),
                255,
            )
    d.ellipse([3, 3, size - 4, size - 4], outline=(235, 235, 235, 200), width=1)
    # 左上高光。
    d.arc([7, 7, 24, 24], 195, 255, fill=(255, 255, 255, 120), width=2)
    return img


# ---- 光源 -------------------------------------------------------------------
def draw_source(name, kelvin):
    w, h = 64, 24
    img = Image.new("RGB", (w, h), BG)
    px = img.load()
    full = kelvin_rgb(kelvin)
    dim = tuple(int(v * 0.22) for v in full)
    for x in range(w):
        t = x / (w - 1.0)
        # 左暗右亮，再叠一层中心高光，像一条被点亮的灯带。
        k = 0.22 + 0.78 * t
        k *= 0.86 + 0.14 * math.sin(math.pi * t)
        for y in range(h):
            vy = 1.0 - 0.18 * abs((y - (h - 1) / 2.0) / ((h - 1) / 2.0))
            px[x, y] = tuple(
                max(0, min(255, int((dim[i] * (1 - k) + full[i] * k) * vy)))
                for i in range(3)
            )
    d = ImageDraw.Draw(img)
    d.rectangle([0, 0, w - 1, h - 1], outline=(120, 120, 126), width=1)
    return img


def build():
    targets = []
    for fid, across, along in FRAMES:
        targets.append((os.path.join(OUT, "frame", fid + ".png"), draw_frame(fid, across, along)))
    for fid, across, along in FILM_FORMATS:
        targets.append((os.path.join(OUT, "frame", fid + ".png"), draw_frame(fid, across, along)))
    for fid, hue, sat, val in FILTERS:
        targets.append((os.path.join(OUT, "filter", fid + ".png"), draw_filter(fid, hue, sat, val)))
    for sid, kelvin in SOURCES:
        targets.append((os.path.join(OUT, "source", sid + ".png"), draw_source(sid, kelvin)))
    total = 0
    for path, img in targets:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        img.save(path, "PNG", optimize=True)
        total += os.path.getsize(path)
    print("wrote %d files, %.1f KB" % (len(targets), total / 1024.0))
    if total > MAX_TOTAL:
        raise SystemExit("total %.1f KB > 200 KB" % (total / 1024.0))
    return 0


def check():
    expected = []
    for fid, _a, _b in FRAMES:
        expected.append((os.path.join(OUT, "frame", fid + ".png"), (56, 40)))
    for fid, _a, _b in FILM_FORMATS:
        expected.append((os.path.join(OUT, "frame", fid + ".png"), (56, 40)))
    for fid, *_ in FILTERS:
        expected.append((os.path.join(OUT, "filter", fid + ".png"), (36, 36)))
    for sid, _k in SOURCES:
        expected.append((os.path.join(OUT, "source", sid + ".png"), (64, 24)))
    bad = 0
    total = 0
    for path, size in expected:
        if not os.path.isfile(path):
            print("MISSING", path)
            bad += 1
            continue
        with Image.open(path) as img:
            if img.size != size:
                print("SIZE", path, img.size, "expected", size)
                bad += 1
        total += os.path.getsize(path)
    print("checked %d files, %.1f KB, %d bad" % (len(expected), total / 1024.0, bad))
    if total > MAX_TOTAL:
        print("total exceeds 200 KB")
        bad += 1
    return 1 if bad else 0


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    return check() if args.check else build()


if __name__ == "__main__":
    raise SystemExit(main())
