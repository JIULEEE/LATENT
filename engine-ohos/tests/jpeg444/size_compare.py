#!/usr/bin/env python3
"""同一张图、同一编码器（PIL/libjpeg-turbo）、同一质量，只改色度子采样 —— 大小差。

这是报告 §4 的主证据：色度子采样是**唯一变量**，所以差出来的百分比就是
4:4:4 的代价（也可读作"4:2:0 省下的体积是拿颗粒和染料云换的"）。

用法：
  python engine-ohos/tests/jpeg444/size_compare.py <src.jpg|png> [输出目录]
"""
from __future__ import annotations

import io
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from inspect_export import report, walk, sampling_label  # noqa: E402


def main(argv) -> int:
    if not argv:
        print(__doc__)
        return 2
    src = argv[0]
    out_dir = argv[1] if len(argv) > 1 else "."
    try:
        from PIL import Image, features
    except Exception as exc:  # noqa: BLE001
        print("PIL 不可用: %s" % exc)
        return 1
    os.makedirs(out_dir, exist_ok=True)
    with open(src, "rb") as f:
        head = f.read(2)
    if head == b"\xff\xd8":
        # 源图本身也是 JPEG：先读出它的真实采样因子，报告里说明"原图是什么"
        with open(src, "rb") as f:
            segs, sof = walk(f.read())
        if sof:
            comps = sof[4]
            print("源图 %s 自身采样 = %s（%d B）" % (
                os.path.basename(src),
                sampling_label(max(c[1] for c in comps), max(c[2] for c in comps)),
                os.path.getsize(src)))
    im = Image.open(src).convert("RGB")
    print("内容 %dx%d，PIL %s / jpeglib %s" % (
        im.width, im.height, Image.__version__,
        getattr(Image.core, "jpeglib_version", "?")))

    rows = []
    for label, sub in (("4:4:4", 0), ("4:2:0", 2)):
        buf = io.BytesIO()
        im.save(buf, "JPEG", quality=95, subsampling=sub)
        data = buf.getvalue()
        path = os.path.join(out_dir, "q95-sub%d.jpg" % sub)
        with open(path, "wb") as f:
            f.write(data)
        segs, sof = walk(data)
        comps = sof[4]
        got = sampling_label(max(c[1] for c in comps), max(c[2] for c in comps))
        rows.append((label, len(data), got, path))
        print("  q95 %s → %d B，SOF0 实测 %s → %s" % (label, len(data), got, path))

    base = rows[0][1]
    low = rows[1][1]
    print("差异: 4:4:4 = %d B, 4:2:0 = %d B → %+.1f%%（4:4:4 比 4:2:0 大）"
          % (base, low, 100.0 * (base - low) / low))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
