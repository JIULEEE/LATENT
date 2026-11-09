#!/usr/bin/env python3
"""独立测量 4:4:4 自编码 vs 4:2:0（PIL/libjpeg 代理），并回读 ICC / EXIF。

刻意不经过仓库里的 C++/ArkTS 解析器：报告的数值要能被第三方复现。
PIL 的 `subsampling=2` 就是 libjpeg 的 4:2:0，和系统 ImagePacker 的行为同档；
真机 ImagePacker 的精确体积/PSNR 另需真机测（见报告"遗留"）。
"""
from __future__ import annotations

import io
import json
import sys

import numpy as np
from PIL import Image, ImageCms

SOF_NAMES = {0xC0: "SOF0", 0xC1: "SOF1", 0xC2: "SOF2"}


def walk(data: bytes):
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
        segs.append((marker, body))
        if marker in SOF_NAMES:
            nf = body[5]
            comps = [body[6 + i * 3 + 1] for i in range(nf)]
            sof = (body[3] << 8 | body[4], body[1] << 8 | body[2], comps)
        at += 2 + seg_len
    return segs, sof


def ycbcr(rgb: np.ndarray) -> np.ndarray:
    r = rgb[..., 0].astype(np.float64)
    g = rgb[..., 1].astype(np.float64)
    b = rgb[..., 2].astype(np.float64)
    y = 0.299 * r + 0.587 * g + 0.114 * b
    cb = -0.168736 * r - 0.331264 * g + 0.5 * b + 128.0
    cr = 0.5 * r - 0.418688 * g - 0.081312 * b + 128.0
    return np.stack([y, cb, cr], axis=-1)


def psnr(a: np.ndarray, b: np.ndarray, mask: np.ndarray | None = None) -> float:
    d = (a.astype(np.float64) - b.astype(np.float64)) ** 2
    if mask is not None:
        d = d[mask]
    mse = float(d.mean())
    return 99.0 if mse == 0 else 10.0 * np.log10(255.0 * 255.0 / mse)


def chroma_mask(rgb: np.ndarray, percentile: float = 75.0) -> np.ndarray:
    """颗粒/彩边区域：CbCr 空间梯度大的像素（原图的 25% 高频区）。"""
    cbcr = ycbcr(rgb)[..., 1:]
    gx = np.abs(np.diff(cbcr, axis=1, prepend=cbcr[:, :1]))
    gy = np.abs(np.diff(cbcr, axis=0, prepend=cbcr[:1]))
    mag = gx.max(axis=2) + gy.max(axis=2)
    return mag >= np.percentile(mag, percentile)


def measure(path: str, orig_rgb: np.ndarray, mask: np.ndarray) -> dict:
    with Image.open(path) as im:
        dec = np.asarray(im.convert("RGB"), dtype=np.uint8)
    oy = ycbcr(orig_rgb)
    dy = ycbcr(dec)
    return {
        "path": path,
        "bytes": len(open(path, "rb").read()),
        "psnr_rgb": round(psnr(orig_rgb, dec), 3),
        "psnr_cbcr": round(psnr(oy[..., 1:], dy[..., 1:]), 3),
        "psnr_cbcr_grain": round(psnr(oy[..., 1:], dy[..., 1:], mask), 3),
    }


def main() -> int:
    out_dir = sys.argv[1]
    srgb_path = sys.argv[2]
    p3_path = sys.argv[3]
    w, h = 640, 480
    rgba = np.fromfile(f"{out_dir}/q92-orig.rgba", dtype=np.uint8).reshape(h, w, 4)
    orig = rgba[..., :3].copy()
    mask = chroma_mask(orig)

    # PIL 4:2:0 代理（libjpeg，质量同 q92）
    pil = Image.fromarray(orig, "RGB")
    p420 = f"{out_dir}/pil-420-q92.jpg"
    pil.save(p420, quality=92, subsampling=2)
    # PIL 4:4:4 参考（libjpeg 同质量，证明我们没比成熟实现差一截）
    p444 = f"{out_dir}/pil-444-q92.jpg"
    pil.save(p444, quality=92, subsampling=0)

    ours92 = measure(f"{out_dir}/q92.jpg", orig, mask)
    ours60 = measure(f"{out_dir}/q60.jpg", orig, mask)
    ref420 = measure(p420, orig, mask)
    ref444 = measure(p444, orig, mask)

    problems = []

    # 段结构 / 采样因子
    data = open(f"{out_dir}/q92.jpg", "rb").read()
    segs, sof = walk(data)
    app2 = [b for m, b in segs if m == 0xE2 and b[:12] == b"ICC_PROFILE\x00"]
    app1 = [b for m, b in segs if m == 0xE1 and b[:6] == b"Exif\x00\x00"]
    icc = open(srgb_path, "rb").read()
    p3 = open(p3_path, "rb").read()
    if sof is None or sof[2] != [0x11, 0x11, 0x11]:
        problems.append(f"SOF0 采样因子不是三个 0x11: {sof}")
    if len(app2) != 1 or app2[0][14:] != icc:
        problems.append("APP2 ICC 字节与源文件不一致")
    if app2 and app2[0][14:][36:40] != b"acsp":
        problems.append("APP2 载荷不是合法 ICC（偏移 36 不是 acsp）")
    if len(app1) != 1 or app1[0][6:8] != b"II":
        problems.append("APP1 EXIF 段缺失或不是小端 TIFF")

    # P3 段
    p3data = open(f"{out_dir}/q92-p3.jpg", "rb").read()
    p3segs, _ = walk(p3data)
    p3app2 = [b for m, b in p3segs if m == 0xE2 and b[:12] == b"ICC_PROFILE\x00"]
    if len(p3app2) != 1 or p3app2[0][14:] != p3:
        problems.append("Display P3 APP2 字节与源文件不一致")

    srgb_desc = ImageCms.getProfileDescription(
        ImageCms.ImageCmsProfile(io.BytesIO(icc))).strip()
    p3_desc = ImageCms.getProfileDescription(
        ImageCms.ImageCmsProfile(io.BytesIO(p3))).strip()
    with Image.open(f"{out_dir}/q92.jpg") as im:
        embedded = im.info.get("icc_profile", b"")
        exif = im.getexif()
    if embedded != icc:
        problems.append("PIL 从成片读出的 ICC 与源文件不一致")
    if "p3" not in p3_desc.lower():
        problems.append(f"P3 profile 描述不含 P3: {p3_desc!r}")
    make = exif.get(271)
    model = exif.get(272)
    iso = exif.get_ifd(0x8769).get(34855)
    if make != "HUAWEI" or model != "LATENT-JPEG444" or iso != 640:
        problems.append(f"EXIF 读回不符: make={make!r} model={model!r} iso={iso!r}")

    # 阈值：q92 RGB PSNR ≥ 42；CbCr 4:4:4 明显好于 4:2:0
    if ours92["psnr_rgb"] < 42.0:
        problems.append(f"q92 RGB PSNR < 42 dB: {ours92['psnr_rgb']}")
    if ours92["psnr_cbcr_grain"] <= ref420["psnr_cbcr_grain"]:
        problems.append(
            f"颗粒区 CbCr PSNR 未优于 4:2:0: {ours92['psnr_cbcr_grain']} vs {ref420['psnr_cbcr_grain']}")
    if not (ours92["bytes"] > ours60["bytes"]):
        problems.append("体积不单调：q92 不大于 q60")

    result = {
        "sizes": {"q92": ours92["bytes"], "q60": ours60["bytes"],
                  "pil420_q92": ref420["bytes"], "pil444_q92": ref444["bytes"]},
        "measurements": {"ours_444_q92": ours92, "ours_444_q60": ours60,
                         "libjpeg_420_q92": ref420, "libjpeg_444_q92": ref444},
        "sof": {"size": sof[:2] if sof else None,
                "sampling": "4:4:4" if sof and sof[2] == [0x11, 0x11, 0x11] else str(sof[2])},
        "icc": {"srgb_desc": srgb_desc, "p3_desc": p3_desc,
                "app2_bytes": len(icc), "p3_app2_bytes": len(p3),
                "pil_roundtrip_match": embedded == icc,
                "acsp_offset36": app2[0][14:][36:40].decode("latin1") if app2 else None},
        "exif": {"make": make, "model": model, "iso": iso,
                 "app1_bytes": len(app1[0]) if app1 else 0},
        "problems": problems,
    }
    print(json.dumps(result, ensure_ascii=False, indent=2))
    print("\n| 编码 | 体积(B) | RGB PSNR | CbCr PSNR | 颗粒区 CbCr PSNR |")
    print("|---|---|---|---|---|")
    for name, m in [("自编码 4:4:4 q92", ours92), ("自编码 4:4:4 q60", ours60),
                    ("libjpeg 4:2:0 q92", ref420), ("libjpeg 4:4:4 q92", ref444)]:
        print(f"| {name} | {m['bytes']} | {m['psnr_rgb']} | {m['psnr_cbcr']} | {m['psnr_cbcr_grain']} |")
    if problems:
        print("\nFAIL:")
        for p in problems:
            print(" -", p)
        return 1
    print("\nPASS: 段结构 / ICC / EXIF / PSNR / 体积单调 全部通过")
    return 0


if __name__ == "__main__":
    sys.exit(main())
