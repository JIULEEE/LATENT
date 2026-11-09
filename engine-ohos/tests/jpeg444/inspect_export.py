#!/usr/bin/env python3
"""独立解析导出 JPEG：段链、SOF0 采样因子、EXIF（PIL）、ICC、文件大小。

刻意不用仓库里的 ArkTS/C++ 解析器 —— 报告的 §3/§4 要的是"第三方能读出同样结论"。

用法：
  python engine-ohos/tests/jpeg444/inspect_export.py a.jpg [b.jpg ...]
  python engine-ohos/tests/jpeg444/inspect_export.py --inject out.jpg  # 见下

`--inject` 会把一份合成 EXIF 写进 out.jpg 的副本（证明"注入前后"字段变化），
用的是 PIL ≥ 6 的 `Image.Exif`，不依赖 exiftool。
"""
from __future__ import annotations

import io
import os
import struct
import sys

SOF_MARKERS = {i: "SOF%d" % i for i in range(0, 16)}
SOF_NAMES = {
    0xC0: "SOF0(baseline)", 0xC1: "SOF1(extended)", 0xC2: "SOF2(progressive)",
    0xC3: "SOF3(lossless)", 0xC5: "SOF5", 0xC6: "SOF6", 0xC7: "SOF7",
    0xC9: "SOF9", 0xCA: "SOF10", 0xCB: "SOF11", 0xCD: "SOF13", 0xCE: "SOF14",
    0xCF: "SOF15",
}


def sampling_label(h: int, v: int) -> str:
    return {(1, 1): "4:4:4", (2, 2): "4:2:0", (2, 1): "4:2:2", (1, 2): "4:4:0"}.get(
        (h, v), "%dx%d" % (h, v)
    )


def walk(data: bytes):
    """返回 (segments, sof) —— segments 是 [(marker, name, body_len, app_id)]。"""
    assert data[0] == 0xFF and data[1] == 0xD8, "不是 JPEG（缺 SOI）"
    at = 2
    segs = []
    sof = None
    while at + 4 <= len(data):
        if data[at] != 0xFF:
            break
        marker = data[at + 1]
        if marker in (0xD8, 0xD9, 0xDA):
            break
        if marker == 0x01 or 0xD0 <= marker <= 0xD7:
            at += 2
            continue
        seg_len = (data[at + 2] << 8) | data[at + 3]
        body = data[at + 4: at + 2 + seg_len]
        tag = ""
        if marker == 0xE0 and body[:5] == b"JFIF\x00":
            tag = "JFIF"
        elif marker == 0xE1 and body[:6] == b"Exif\x00\x00":
            tag = "Exif"
        elif marker == 0xE2 and body[:12] == b"ICC_PROFILE\x00":
            tag = "ICC_PROFILE(#%d/%d)" % (body[12], body[13])
        segs.append((marker, SOF_NAMES.get(marker, "APP%d" % (marker - 0xE0) if 0xE0 <= marker <= 0xEF else hex(marker)), len(body), tag))
        if marker in SOF_NAMES and marker not in (0xC4, 0xC8, 0xCC):
            prec = body[0]
            height = (body[1] << 8) | body[2]
            width = (body[3] << 8) | body[4]
            nf = body[5]
            comps = []
            for i in range(nf):
                cid, hv, tq = body[6 + i * 3], body[7 + i * 3], body[8 + i * 3]
                comps.append((cid, hv >> 4, hv & 0x0F, tq))
            sof = (SOF_NAMES[marker], prec, width, height, comps)
        at += 2 + seg_len
    return segs, sof


def exif_fields(path: str):
    try:
        from PIL import Image
    except Exception as exc:  # noqa: BLE001
        return None, "PIL 不可用: %s" % exc
    try:
        with Image.open(path) as im:
            ex = im.getexif()
            rows = []
            for tag, val in sorted(ex.items()):
                rows.append(("%#06x" % tag, Image.ExifTags.TAGS.get(tag, "?"), repr(val)))
            ifd = ex.get_ifd(0x8769) if hasattr(ex, "get_ifd") else {}
            for tag, val in sorted(ifd.items()):
                rows.append(("exif:%#06x" % tag, Image.ExifTags.TAGS.get(tag, "?"), repr(val)))
            return rows, None
    except Exception as exc:  # noqa: BLE001
        return None, "PIL 读失败: %s" % exc


def report(path: str) -> int:
    size = os.path.getsize(path)
    with open(path, "rb") as f:
        data = f.read()
    segs, sof = walk(data)
    print("== %s (%d B)" % (path, size))
    chain = " → ".join("%s%s" % (name, "[%s]" % tag if tag else "")
                       for _, name, _, tag in segs)
    print("   段链: SOI → %s → SOS" % chain)
    if sof is None:
        print("   SOF: 没找到")
    else:
        name, prec, w, h, comps = sof
        print("   %s %dx%d %dbit 分量=%d" % (name, w, h, prec, len(comps)))
        for cid, ch, cv, tq in comps:
            print("     分量 id=%d  h=%d v=%d (Tq=%d)" % (cid, ch, cv, tq))
        if comps:
            label = sampling_label(max(c[1] for c in comps), max(c[2] for c in comps))
            all11 = all(c[1] == 1 and c[2] == 1 for c in comps)
            print("   子采样: %s%s" % (label, "（三通道全 1x1，OK）" if all11 else ""))
    rows, err = exif_fields(path)
    if err:
        print("   EXIF: %s" % err)
    elif not rows:
        print("   EXIF: 无（PIL getexif() 空）")
    else:
        print("   EXIF（PIL getexif()，%d 项）:" % len(rows))
        for tag, name, val in rows:
            print("     %-12s %-22s %s" % (tag, name, val))
    return 0


def inject(src: str, dst: str) -> int:
    """把最小 EXIF 写进 src 的副本 dst（PIL 写 APP1），用于"注入前后"对照。"""
    from PIL import Image

    with Image.open(src) as im:
        ex = im.getexif()
        ex[0x010F] = "LATENT"
        ex[0x0110] = "Pixel 7"
        ex[0x0131] = "潜影 v0.33.0"
        ex[0x010E] = "胶片: Kodak Ektar 100 × 相纸: Kodak Endura Premier · 画幅: 135"
        ex[0x0112] = 1
        ex[0x011A] = 72.0
        ex[0x011B] = 72.0
        ex[0x0128] = 2
        ex.get_ifd(0x8769)[0x9003] = "2026:11:06 09:30:00"
        ex.get_ifd(0x8769)[0xA001] = 1
        im.save(dst, "JPEG", quality=95, subsampling=0, exif=ex.tobytes())
    print("wrote %s (%d B)" % (dst, os.path.getsize(dst)))
    return 0


def main(argv) -> int:
    if len(argv) >= 2 and argv[0] == "--inject":
        return inject(argv[1], argv[2])
    if not argv:
        print(__doc__)
        return 2
    for p in argv:
        report(p)
        print()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
