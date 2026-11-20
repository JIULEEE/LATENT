#!/usr/bin/env python3
"""G7 的第二把尺子：用第三方 tifffile 读同一个 DNG（可选，装不上就跳过）。

为什么还要这一层：`check_dng.py` 与写盘器出自同一个仓库，可能共享同一个误解；
tifffile 是独立实现，它能读出 PhotometricInterpretation=LinearRaw、29 个 tag、
uint16 三通道，并且逐像素等于解码公式，才说明文件不是「只对自写解析器合法」。
另断言 BaselineExposure 读回为 4.0 EV（否则读图器会把数据当欠曝 4 档）。
用法： python check_dng_tifffile.py <dir>
"""
import math
import sys

import tifffile


def main():
    d = sys.argv[1] if len(sys.argv) > 1 else "."
    fails = 0

    def check(ok, what, detail=""):
        nonlocal fails
        print(f"{'PASS' if ok else 'FAIL'} TIFFFILE {what}{'' if ok else '  -> ' + str(detail)}")
        if not ok:
            fails += 1

    with tifffile.TiffFile(f"{d}/linear.dng") as t:
        pg = t.pages[0]
        tags = {x.name: x.value for x in pg.tags.values()}
        lin = pg.asarray()
    with tifffile.TiffFile(f"{d}/code.dng") as t:
        coded = t.pages[0].asarray()
    with tifffile.TiffFile(f"{d}/ref.tiff") as t:
        code = t.pages[0].asarray()

    check(str(tags.get("PhotometricInterpretation")) == "PHOTOMETRIC.LINEAR_RAW",
          f"PhotometricInterpretation = {tags.get('PhotometricInterpretation')}")
    check(tags.get("DNGVersion") == b"\x01\x04\x00\x00", f"DNGVersion = {tags.get('DNGVersion')!r}")
    check(tags.get("BitsPerSample") == (16, 16, 16), f"BitsPerSample = {tags.get('BitsPerSample')}")
    check(tags.get("SamplesPerPixel") == 3, f"SamplesPerPixel = {tags.get('SamplesPerPixel')}")
    check(tags.get("RowsPerStrip") == 64, f"RowsPerStrip = {tags.get('RowsPerStrip')}")
    check(tags.get("Compression") == 1, f"Compression = {tags.get('Compression')}")
    check(tags.get("CalibrationIlluminant1") == 21,
          f"CalibrationIlluminant1 = {tags.get('CalibrationIlluminant1')}")
    check(tags.get("WhiteLevel") == 65535, f"WhiteLevel = {tags.get('WhiteLevel')}")
    be = tags.get("BaselineExposure")
    # tifffile 对本文件的 SRATIONAL count=1 返回 (num, den) 元组；其它版本可能给 Fraction。
    if isinstance(be, tuple):
        be_ev = float(be[0]) / float(be[1]) if len(be) == 2 else float(be[0])
    else:
        be_ev = float(be) if be is not None else None
    check(be is not None and be_ev == 4.0, f"BaselineExposure = {be!r} -> {be_ev} EV")
    check(lin.shape == code.shape and lin.dtype == "uint16",
          f"array shape/dtype = {lin.shape}/{lin.dtype}",
          f"reference {code.shape}")

    check((coded == code).all(), "code-domain DNG == TIFF (tifffile)")

    b = 10.0 ** ((95.0 - 685.0) / 300.0)

    def decode(v):
        lin_v = (10.0 ** (((v / 65535.0) * 1023.0 - 685.0) / 300.0) - b) / (1.0 - b)
        return min(65535, max(0, int(math.floor(lin_v * 65535.0 / 16.0 + 0.5))))

    bad = 0
    for a, c in zip(lin.ravel(), code.ravel()):
        if int(a) != decode(int(c)):
            bad += 1
    check(bad == 0, "linear DNG == decode(TIFF) (tifffile)", f"{bad} mismatches")

    print(f"RESULT {'PASS' if fails == 0 else 'FAIL'} tifffile={tifffile.__version__}")
    return 0 if fails == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
