#!/usr/bin/env python3
# 做什么：在宿主上复现 watermark.ets 的绘制规则，验证「右下角区域均值显著低于其它区域」。
# 为什么不在 node 里跑：ArkTS 的 OffscreenCanvas 只在设备运行时可用，宿主没有 Canvas 实现。
#         这里用 Pillow 按**同一套参数**（3% 短边距、短边 5% 字号、白字 + 1px 黑描边）复现，
#         验的是几何规则能否让水印落在预期位置并造成可测量的像素差。
# 用法：  python engine-ohos/tests/arkts/watermark_pixels.py
# 退出码：0 = 通过；1 = 均值差不显著
import os
import sys

from PIL import Image, ImageDraw, ImageFont

W = H = 200
POSITION = 'br'
SIZE = 'lg'
TEXT = 'LATENT'
SHORT = min(W, H)
MARGIN = max(1, round(SHORT * 0.03))          # 6
FONT_SIZE = max(12, round(SHORT * 0.05))      # 10 → 下限 12
STROKE = max(1, round(FONT_SIZE * 0.06))      # 1

FONT_CANDIDATES = [
    'C:/Windows/Fonts/arial.ttf',
    'C:/Windows/Fonts/segoeui.ttf',
    '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
]


def load_font(size):
    for path in FONT_CANDIDATES:
        if os.path.exists(path):
            return ImageFont.truetype(path, size)
    return ImageFont.load_default(size=size)


def draw_watermark(img):
    draw = ImageDraw.Draw(img)
    font = load_font(FONT_SIZE)
    left = POSITION in ('bl', 'tl')
    top = POSITION in ('tl', 'tr')
    x = MARGIN if left else W - MARGIN
    y = MARGIN if top else H - MARGIN
    anchor_x = 'l' if left else 'r'
    anchor_y = 't' if top else 'b'
    draw.text((x, y), TEXT, font=font, fill=(255, 255, 255),
              stroke_width=STROKE, stroke_fill=(0, 0, 0),
              anchor=anchor_x + anchor_y)


def region_mean(img, box):
    crop = img.crop(box).convert('L')
    pixels = list(crop.getdata())
    return sum(pixels) / len(pixels)


def main():
    base = Image.new('RGB', (W, H), (255, 255, 255))
    marked = base.copy()
    draw_watermark(marked)

    box = 60
    regions = {
        'tl': (0, 0, box, box),
        'tr': (W - box, 0, W, box),
        'bl': (0, H - box, box, H),
        'br': (W - box, H - box, W, H),
    }
    means = {name: region_mean(marked, b) for name, b in regions.items()}
    others = [v for k, v in means.items() if k != POSITION]
    other_mean = sum(others) / len(others)
    drop = other_mean - means[POSITION]

    print('watermark pixels (200x200, white bg, text=%r, pos=%s, size=%s)' %
          (TEXT, POSITION, SIZE))
    print('  margin=%d font=%d stroke=%d anchor=(%d,%d)' %
          (MARGIN, FONT_SIZE, STROKE, W - MARGIN, H - MARGIN))
    for name in ('tl', 'tr', 'bl', 'br'):
        print('  region %s mean = %7.2f' % (name, means[name]))
    print('  other-region mean = %.2f, br drop = %.2f (%.1f%%)' %
          (other_mean, drop, 100.0 * drop / other_mean))
    print('  br min pixel = %d' % min(marked.crop(regions['br']).convert('L').getdata()))

    out = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                       'watermark_200x200_br.png')
    marked.save(out)
    print('  sample saved: %s' % out)

    # 右下角必须显著更暗：至少比其它三个角平均低 3 个灰阶，且出现纯黑描边像素。
    if drop < 3.0:
        print('FAIL: br drop %.2f < 3.0' % drop)
        return 1
    if min(marked.crop(regions['br']).convert('L').getdata()) > 10:
        print('FAIL: no black stroke pixels in br region')
        return 1
    print('PASS')
    return 0


if __name__ == '__main__':
    sys.exit(main())
