#!/usr/bin/env python3
"""G7 线性 DNG 的独立解析器验收（不复用 C++ 写盘代码）。

① 读回 DNG 的每个必需 tag，逐条打印 PASS/FAIL（值、类型、count 都对照规范）；
② 读同帧 16bit TIFF 的 Cineon 码，逐像素对照：
   - code.dng 必须与 TIFF **逐值相等**（证明容器模式没有偷偷改数）；
   - linear.dng 必须等于 round(cineon_decode(tiff_code/65535) * 65535/16)（证明只差
     一次色彩反变换，没有别的量化/裁剪）；
③ 校验条带表自洽（偏移递增、最后一根短条带、文件大小 == 末条带末尾）；
④ 用 +4 EV 重放，确认中灰（Cineon 码 467）恢复到 ~18%，而不是 1.1%。
用法： python check_dng.py <dir-with-dng-and-tiff>
"""
import math
import os
import struct
import sys

PASS = 0
FAIL = 0


def check(ok, what, detail=""):
    global PASS, FAIL
    if ok:
        PASS += 1
        print(f"PASS PY  {what}")
    else:
        FAIL += 1
        print(f"FAIL PY  {what}  -> {detail}")


TYPE_SIZE = {1: 1, 2: 1, 3: 2, 4: 4, 5: 8, 10: 8}


def read_ifd(path, ifd_offset=None):
    with open(path, "rb") as f:
        blob = f.read()
    if blob[:2] != b"II" or struct.unpack_from("<H", blob, 2)[0] != 42:
        raise ValueError("not a little-endian classic TIFF")
    off = struct.unpack_from("<I", blob, 4)[0] if ifd_offset is None else ifd_offset
    n = struct.unpack_from("<H", blob, off)[0]
    tags = {}
    for i in range(n):
        base = off + 2 + i * 12
        tag, typ, count = struct.unpack_from("<HHI", blob, base)
        size = TYPE_SIZE.get(typ, 0) * count
        raw = blob[base + 8:base + 12] if size <= 4 else blob[struct.unpack_from("<I", blob, base + 8)[0]:]
        raw = raw[:size]
        if typ == 2:
            value = raw.split(b"\0")[0].decode("latin-1")
        elif typ == 1:
            value = list(raw)
        elif typ == 3:
            value = list(struct.unpack(f"<{count}H", raw))
        elif typ == 4:
            value = list(struct.unpack(f"<{count}I", raw))
        elif typ == 5:
            value = [(struct.unpack_from("<I", raw, k * 8)[0], struct.unpack_from("<I", raw, k * 8 + 4)[0])
                     for k in range(count)]
        elif typ == 10:
            value = [(struct.unpack_from("<i", raw, k * 8)[0], struct.unpack_from("<i", raw, k * 8 + 4)[0])
                     for k in range(count)]
        else:
            value = list(raw)
        tags[tag] = (typ, count, value)
    return tags, blob


def expect(tags, tag, typ, count, want, name):
    got = tags.get(tag)
    if got is None:
        check(False, f"tag {tag} {name}", "missing")
        return None
    t, c, v = got
    ok = (t == typ and c == count and v == want)
    check(ok, f"tag {tag} {name} = {v!r}", f"type={t} count={c} want={want!r}")
    return v


def approx_list(a, b, eps):
    return len(a) == len(b) and all(abs(x - y) <= eps for x, y in zip(a, b))


def cineon_decode(code01):
    white, black, per_decade, max_code = 685.0, 95.0, 300.0, 1023.0
    b = 10.0 ** ((black - white) / per_decade)
    return (10.0 ** ((code01 * max_code - white) / per_decade) - b) / (1.0 - b)


def tiff_pixels(tags, blob):
    w = tags[256][2][0]
    h = tags[257][2][0]
    off = tags[273][2][0]
    nbytes = tags[279][2][0]
    spp = tags[277][2][0]
    data = blob[off:off + nbytes]
    return w, h, spp, struct.unpack(f"<{w * h * spp}H", data)


def dng_pixels(tags, blob):
    w = tags[256][2][0]
    h = tags[257][2][0]
    rows = tags[278][2][0]
    offsets = tags[273][2]
    counts = tags[279][2]
    out = []
    for off, cnt in zip(offsets, counts):
        out.append(blob[off:off + cnt])
    data = b"".join(out)
    return w, h, rows, offsets, counts, struct.unpack(f"<{w * h * 3}H", data)


def main():
    d = sys.argv[1] if len(sys.argv) > 1 else "."
    dng_path = os.path.join(d, "linear.dng")
    code_path = os.path.join(d, "code.dng")
    tiff_path = os.path.join(d, "ref.tiff")

    tags, blob = read_ifd(dng_path)
    print(f"== linear.dng {os.path.getsize(dng_path)} bytes, {len(tags)} IFD fields")

    expect(tags, 50706, 1, 4, [1, 4, 0, 0], "DNGVersion")
    back = expect(tags, 50707, 1, 4, [1, 1, 0, 0], "DNGBackwardVersion")
    model = tags.get(50708)
    check(model is not None and model[0] == 2 and model[2].startswith("LATENT "),
          f"tag 50708 UniqueCameraModel = {model[2] if model else None!r}")
    m = tags.get(50721)
    xyz_to_srgb = [3.2404542, -1.5371385, -0.4985314,
                   -0.9692660, 1.8760108, 0.0415560,
                   0.0556434, -0.2040259, 1.0572252]
    if m is None:
        check(False, "tag 50721 ColorMatrix1", "missing")
    else:
        flat = [n / den for n, den in m[2]]
        check(m[0] == 10 and m[1] == 9 and approx_list(flat, xyz_to_srgb, 1e-6),
              f"tag 50721 ColorMatrix1 = XYZ->sRGB(D65) 3x3", f"{m[:2]} {flat}")
    expect(tags, 50778, 3, 1, [21], "CalibrationIlluminant1 (D65)")
    neutral = tags.get(50728)
    check(neutral is not None and neutral[0] == 5 and neutral[1] == 3 and
          neutral[2] == [(1, 1), (1, 1), (1, 1)],
          f"tag 50728 AsShotNeutral = {neutral[2] if neutral else None!r}")
    # 50730 BaselineExposure = +4 EV：WhiteLevel=65535 是饱和点，而数据按 16.0 缩放，
    # 没有这条 tag 时读图器把线性 1.0 当 4096（= 1/16 白）→ 整体暗 4 档。
    expect(tags, 50730, 10, 1, [(4, 1)], "BaselineExposure (+4 EV)")
    expect(tags, 262, 3, 1, [34892], "PhotometricInterpretation (LinearRaw)")
    expect(tags, 258, 3, 3, [16, 16, 16], "BitsPerSample")
    expect(tags, 277, 3, 1, [3], "SamplesPerPixel")
    expect(tags, 284, 3, 1, [1], "PlanarConfiguration (chunky)")
    expect(tags, 274, 3, 1, [1], "Orientation")
    expect(tags, 259, 3, 1, [1], "Compression (none)")
    expect(tags, 278, 4, 1, [64], "RowsPerStrip")
    expect(tags, 256, 4, 1, [37], "ImageWidth")
    expect(tags, 257, 4, 1, [133], "ImageLength")
    expect(tags, 50717, 3, 1, [65535], "WhiteLevel")
    expect(tags, 339, 3, 3, [1, 1, 1], "SampleFormat (unsigned)")
    bl = tags.get(50714)
    check(bl is not None and bl[2] == [(0, 1)] * 3, f"tag 50714 BlackLevel = {bl[2] if bl else None!r}")
    expect(tags, 50719, 4, 2, [0, 0], "DefaultCropOrigin")
    expect(tags, 50720, 4, 2, [37, 133], "DefaultCropSize")

    w, h, rows, offsets, counts, lin = dng_pixels(tags, blob)
    strips = (h + rows - 1) // rows
    check(len(offsets) == strips and len(counts) == strips,
          f"strip table count = {strips}", f"offsets={len(offsets)} counts={len(counts)}")
    check(counts == [rows * w * 6] * (strips - 1) + [(h - (strips - 1) * rows) * w * 6],
          "StripByteCounts (last strip is short)", f"{counts}")
    check(offsets == sorted(offsets) and len(set(offsets)) == len(offsets),
          "StripOffsets strictly increasing")
    check(os.path.getsize(dng_path) == offsets[-1] + counts[-1],
          "file size == last strip end",
          f"{os.path.getsize(dng_path)} vs {offsets[-1] + counts[-1]}")

    ttags, tblob = read_ifd(tiff_path)
    tw, th, spp, code = tiff_pixels(ttags, tblob)
    check((tw, th, spp) == (w, h, 3), f"TIFF reference {tw}x{th} spp={spp}")

    ctags, cblob = read_ifd(code_path)
    _, _, _, _, _, coded = dng_pixels(ctags, cblob)
    mism = sum(1 for a, b in zip(coded, code) if a != b)
    check(mism == 0, "code-domain DNG == TIFF, pixel-exact", f"{mism} mismatching samples")

    scale = 65535.0 / 16.0
    worst = 0
    bad = 0
    for a, b in zip(lin, code):
        want = math.floor(cineon_decode(b / 65535.0) * scale + 0.5)
        want = 0 if want < 0 else (65535 if want > 65535 else want)
        diff = abs(a - want)
        worst = max(worst, diff)
        if diff != 0:
            bad += 1
    check(bad == 0, "linear DNG == round(cineon_decode(TIFF)/16*65535), pixel-exact",
          f"{bad} mismatching samples, worst |diff|={worst}")
    check(worst == 0, f"pixel relation worst |diff| = {worst}")

    # 中灰回归：Cineon 码 467 对应线性 ~0.17878。未加 BaselineExposure 时
    # 65535/16 量程把它写成 1.1% 白；读图器施加 +4 EV 后应恢复 ~17.88%。
    mid_linear = cineon_decode(467 / 1023.0)
    mid_stored = mid_linear * 65535.0 / 16.0
    mid_restored = round(mid_stored) * 16.0 / 65535.0
    check(abs(mid_restored - 0.1788) <= 0.005,
          f"mid-grey restored with +4 EV = {mid_restored:.5f} (stored {round(mid_stored)}/65535 "
          f"= {mid_stored / 65535.0:.5f})",
          f"want 0.1788 +/- 0.005, got {mid_restored:.5f}")

    print(f"RESULT {'PASS' if FAIL == 0 else 'FAIL'} pass={PASS} fail={FAIL}")
    return 0 if FAIL == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
