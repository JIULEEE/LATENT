#!/usr/bin/env python3
"""0.59.3 acceptance: border / date back rendered *inside* the direct path.

0.59.0's `io.source_direct` returned the source frame with only geometry. Any
border or date-back switch flipped the App off the direct path and the print
chain replaced the subject's tone (FR-206). 0.59.3 calls `node_overscan` from
`run_source_direct` (in the linear scene-exposure domain, before the direct
matrix) so the same switch now keeps the source and adds the film around it.

This probe drives the same host binary the App's engine is built from and
measures, on `rawfile/sample/default_scene.jpg` at long edge 1600 / full tier:

  * default (border off) direct vs the pre-change `qa_tmp/fr206/direct.png`
    (must be byte-identical);
  * the three no-`source_direct` chains (no-film AE-on, AE-off, real film) vs
    `qa_tmp/source_direct/baseline_pre_ae/` (must be byte-identical);
  * direct + the App's nineteen border keys (`format=135`, `holes=white`):
    canvas size, subject area vs the no-border direct frame, and the border
    band's base / hole / edge-print statistics against the print chain's
    `qa_tmp/fr206/nofilm_frame.png`;
  * direct + date back: mask bbox, ink delta, outside-mask difference, and the
    same date area from the print chain (`qa_tmp/fr206/nofilm_date.png`).

PNG frames go to `qa_tmp/fr206/`; the JSON summary is printed and written to
`qa_tmp/fr206/direct_overscan_0593.json`. No Markdown is written.

Usage:  python engine-ohos/tests/film_bypass/probe_direct_overscan_0593.py
"""
import json
import math
import os
import sys

import numpy as np
from PIL import Image, ImageDraw
from scipy.ndimage import binary_erosion, label

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

from run_host_bypass import (  # noqa: E402  (path has to be set first)
    HOST, INPUT, ROOT, Host, border_scan, decode_png, rmse, save_png, stats)
from probe_fr206 import (  # noqa: E402
    BASE, DATE_TEXT, FRAME_ON, LONG_EDGE, OUTDIR, prepare_resources)

BASELINE = os.path.join(ROOT, "qa_tmp", "source_direct", "baseline_pre_ae")
FR206 = os.path.join(ROOT, "qa_tmp", "fr206")


def load_png(path):
    return np.asarray(Image.open(path).convert("RGB"), dtype=np.uint8)


def diff(a, b):
    """maxabs / rmse / count over 1 DN, and equality."""
    if a.shape != b.shape:
        return {"shape_mismatch": [list(a.shape), list(b.shape)]}
    d = np.abs(a.astype(np.int32) - b.astype(np.int32))
    return {
        "max_abs": int(d.max()),
        "mean_abs": round(float(d.mean()), 6),
        "rmse": rmse(a, b),
        "pixels_gt_1": int((d > 1).sum()),
        "pixels_gt_2": int((d > 2).sum()),
        "byte_identical": bool(np.array_equal(a, b)),
    }


def stats_rgb(pixels):
    p = pixels.astype(np.float64)
    if p.size == 0:
        return None
    return {
        "count": int(p.shape[0]),
        "mean": [round(float(p[:, c].mean()), 3) for c in range(3)],
        "median": [round(float(np.median(p[:, c])), 3) for c in range(3)],
        "p01": [round(float(np.percentile(p[:, c], 1)), 3) for c in range(3)],
        "p99": [round(float(np.percentile(p[:, c], 99)), 3) for c in range(3)],
        "mean_all": round(float(p.mean()), 3),
        "median_all": round(float(np.median(p)), 3),
    }


def lum(rgb):
    f = rgb.astype(np.float64)
    return 0.2126 * f[:, :, 0] + 0.7152 * f[:, :, 1] + 0.0722 * f[:, :, 2]


def srgb_decode(code):
    c = np.clip(code / 255.0, 0.0, 1.0)
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def srgb_encode(lin):
    l = np.clip(lin, 0.0, 1.0)
    return np.where(l <= 0.0031308, l * 12.92,
                    1.055 * l ** (1.0 / 2.4) - 0.055) * 255.0


def aligned_subject(canvas, direct, quad, erode=2):
    """Compare the gate picture with the direct frame, geometry removed.

    The overscan layout registers the film with a small scan rotation, so the
    picture is resampled by the canvas kernel. A literal crop comparison would
    report that resample, not the tone. This warps the *linear* direct frame
    through the same gate quad (bilinear, then sRGB encode -- the canvas kernel
    resamples linear light too) and compares inside the eroded gate.
    """
    H, W = direct.shape[:2]
    CH, CW = canvas.shape[:2]
    p0, p1, p2, p3 = [np.asarray(q, dtype=np.float64) for q in quad]
    M = np.array([[p1[0] - p0[0], p3[0] - p0[0]],
                  [p1[1] - p0[1], p3[1] - p0[1]]])
    Mi = np.linalg.inv(M)
    a, b = Mi[0]
    d, e = Mi[1]
    coef = (a * W, b * W,
            W * (a * (0.5 - p0[0]) + b * (0.5 - p0[1])) - 0.5,
            d * H, e * H,
            H * (d * (0.5 - p0[0]) + e * (0.5 - p0[1])) - 0.5)
    lin = srgb_decode(direct.astype(np.float64))
    warped = np.stack([
        np.asarray(Image.fromarray(lin[:, :, c].astype(np.float32), mode="F").transform(
            (CW, CH), Image.AFFINE, coef, resample=Image.BILINEAR))
        for c in range(3)], axis=2)
    pred = srgb_encode(warped)
    mask = Image.new("L", (CW, CH), 0)
    ImageDraw.Draw(mask).polygon([tuple(q) for q in (p0, p1, p2, p3)], fill=255)
    mask = np.asarray(mask) > 0
    if erode:
        mask = binary_erosion(mask, iterations=erode)
    diff = np.abs(canvas.astype(np.float64) - pred)
    dmax = diff.max(axis=2)
    v = dmax[mask]
    angle = math.degrees(math.atan2(p1[1] - p0[1], p1[0] - p0[0]))
    return {
        "gate_top_edge_angle_deg": round(angle, 4),
        "gate_quad_px": [[round(float(x), 2) for x in q] for q in (p0, p1, p2, p3)],
        "erode_px": erode,
        "channel_mean_delta_dn": [round(float((canvas[:, :, c][mask] - pred[:, :, c][mask]).mean()), 4)
                                  for c in range(3)],
        "channel_median_abs_dn": [round(float(np.median(diff[:, :, c][mask])), 3) for c in range(3)],
        "max_abs": round(float(v.max()), 3),
        "p99": round(float(np.percentile(v, 99)), 3),
        "p99_9": round(float(np.percentile(v, 99.9)), 3),
        "rmse": round(float(np.sqrt((v ** 2).mean())), 3),
        "fraction_gt_1dn": round(float((v > 1).mean()), 4),
        "fraction_gt_2dn": round(float((v > 2).mean()), 4),
    }


def gate_box(geo, w, h, fallback):
    if geo and geo.get("valid") and geo.get("gates"):
        pts = geo["gates"][0]
        xs = [pts[i] * w for i in range(0, len(pts), 2)]
        ys = [pts[i] * h for i in range(1, len(pts), 2)]
        return [int(np.floor(min(xs))), int(np.floor(min(ys))),
                int(np.ceil(max(xs))) - 1, int(np.ceil(max(ys))) - 1]
    return fallback


def main():
    os.makedirs(OUTDIR, exist_ok=True)
    resources = prepare_resources()
    log_path = os.path.join(OUTDIR, "direct_overscan_0593.log")
    host = Host(HOST, resources, log_path)

    def render(name, params, save=True):
        opened, _ = host.call("open", {"path": INPUT, "params": params})
        sess = opened["session"]
        geo = None
        try:
            res, body = host.call("render", {"session": sess, "tier": "full",
                                             "format": "rgba8", "display": "srgb"})
            rgb = decode_png(body, res["image"]["width"], res["image"]["height"])
            prog, _ = host.call("progress", {"session": sess})
            if params.get("overscan_active"):
                geo, _ = host.call("overscan_geometry", {"session": sess})
        finally:
            host.call("close", {"session": sess})
        if save:
            save_png(rgb, os.path.join(FR206, name + ".png"))
        print("%-16s %4d x %4d mean=%.2f ev=%s"
              % (name, rgb.shape[1], rgb.shape[0], rgb.astype(np.float64).mean(),
                 prog.get("auto_exposure_ev")))
        return rgb, geo

    try:
        hello, _ = host.call("hello")
        print("backend:", hello["backend"].get("device_name"))

        rows = {}
        geo = {}

        # --- default direct (border off): must equal the 0.59.x frame ------
        p_direct = dict(BASE)
        p_direct["source_direct"] = True
        direct, _ = render("direct_frame_0593_noborder", p_direct)
        rows["direct"] = stats(direct)

        # --- the three non-direct chains vs the 0.58.2 baselines ------------
        p_nofilm = dict(BASE)
        nofilm, _ = render("nofilm_0593", p_nofilm)
        p_nofilm_off = dict(BASE)
        p_nofilm_off["auto_exposure"] = False
        nofilm_off, _ = render("nofilm_ae_off_0593", p_nofilm_off)
        p_film = dict(BASE)
        p_film["film_bypass"] = False
        film, _ = render("film_0593", p_film)

        # --- direct + border (the App's 19 keys) ---------------------------
        p_frame = dict(BASE)
        p_frame["source_direct"] = True
        p_frame.update(FRAME_ON)
        frame, g = render("direct_frame_0593", p_frame)
        geo["direct_frame"] = g
        rows["frame"] = stats(frame)

        # --- direct + date back (overscan off) ----------------------------
        p_date = dict(BASE)
        p_date["source_direct"] = True
        p_date.update(FRAME_ON)
        p_date["overscan_active"] = False
        p_date["date_imprint_active"] = True
        p_date["date_imprint_text"] = DATE_TEXT
        date, _ = render("direct_date_0593", p_date)
        rows["date"] = stats(date)

        # Diagnostic: frame_seed 49 is the closest to a square registration in
        # the 1..79 sweep (gate top edge -0.0037 deg, vs -0.2098 for the App's
        # default seed 1). With almost no rotation the gate must be a copy, so
        # this isolates "the picture was re-encoded" from "the layout resampled
        # it by a fifth of a degree".
        p_frame49 = dict(p_frame)
        p_frame49["overscan_frame_seed"] = 49
        frame49, g49 = render("direct_frame_0593_seed49", p_frame49)
        geo["direct_frame_seed49"] = g49
        rows["frame_seed49"] = stats(frame49)

        # Reference layouts already on disk (print chain).
        nofilm_frame = load_png(os.path.join(FR206, "nofilm_frame.png"))
        nofilm_date = load_png(os.path.join(FR206, "nofilm_date.png"))
        nofilm_print = load_png(os.path.join(FR206, "nofilm.png"))
    finally:
        host.close()

    # --- 1. default direct + non-direct parity ------------------------------
    pre_direct = load_png(os.path.join(FR206, "direct.png"))
    parity = {
        "direct_border_off_vs_0_59_x": diff(direct, pre_direct),
    }
    for name, base_name in [
        ("nofilm", "nofilm_no_key.png"),
        ("nofilm_ae_off", "nofilm_auto_exposure_off.png"),
        ("film", "film_no_key.png"),
    ]:
        path = os.path.join(BASELINE, base_name)
        if os.path.isfile(path):
            parity[name + "_vs_baseline"] = diff(
                {"nofilm": nofilm, "nofilm_ae_off": nofilm_off, "film": film}[name],
                load_png(path))
        else:
            parity[name + "_vs_baseline"] = {"missing": path}

    # --- 2. direct + border ------------------------------------------------
    g = geo.get("direct_frame") or {}
    box_scan = border_scan(frame, direct)["content_box"] if frame.shape == direct.shape else None
    box = gate_box(g, frame.shape[1], frame.shape[0], box_scan)
    x0, y0, x1, y1 = box
    subject_cmp = {"gate_box": box,
                   "direct_size": [int(direct.shape[1]), int(direct.shape[0])],
                   "note": "aligned: the direct frame is warped through the gate quad "
                           "in linear light; a literal crop would measure the scan rotation"}
    if g.get("valid") and g.get("gates"):
        gw, gh = frame.shape[1], frame.shape[0]
        quad = [(g["gates"][0][i] * gw, g["gates"][0][i + 1] * gh)
                for i in range(0, len(g["gates"][0]), 2)]
        subject_cmp.update(aligned_subject(frame, direct, quad, erode=2))
        subject_cmp["mm_per_px"] = g.get("mm_per_px")
    g49 = geo.get("direct_frame_seed49") or {}
    if g49.get("valid") and g49.get("gates"):
        gw, gh = frame49.shape[1], frame49.shape[0]
        quad49 = [(g49["gates"][0][i] * gw, g49["gates"][0][i + 1] * gh)
                  for i in range(0, len(g49["gates"][0]), 2)]
        seed49_cmp = aligned_subject(frame49, direct, quad49, erode=2)
        seed49_cmp["mm_per_px"] = g49.get("mm_per_px")
    else:
        seed49_cmp = None

    # Border statistics: same mask on the direct frame and the print chain.
    hF, wF = frame.shape[:2]
    mask = np.ones((hF, wF), dtype=bool)
    mask[y0:y1 + 1, x0:x1 + 1] = False
    border_frame = frame[mask]

    # Perforation bands: 2.0-4.8 mm from each long edge, using the layout's px.
    px = (g.get("mm_per_px") if g.get("valid") else None) or 36.0 / max(hF, wF)
    hole0, hole1 = int(round(2.0 / px)), int(round(4.8 / px))
    band_mask = np.zeros((hF, wF), dtype=bool)
    band_mask[hole0:min(hole1, y0), :] = True
    band_mask[max(0, hF - hole1):max(0, hF - hole0), :] = True
    def border_stats(img):
        b = img[mask]
        l = lum(img)[mask]
        band_i = img[band_mask]
        band_li = lum(img)[band_mask]
        return {
            "all": stats_rgb(b),
            "rebate_level_lum": round(float(np.median(l)), 3),
            # `holes = white`: a sprocket hole is the full light (255 after the
            # encode); anything below is film base / fog / edge print.
            "holes": stats_rgb(band_i[band_li >= 128]) if band_i.size else None,
            "base_below_128": stats_rgb(b[l < 128]),
            "band_dark_below_30": stats_rgb(band_i[band_li < 30]) if band_i.size else None,
            "hole_count_runs": (border_scan(img, direct)["sprocket_holes"]
                                if img.shape == direct.shape else None),
            "rebate_scan": (border_scan(img, direct)["rebate_level"]
                            if img.shape == direct.shape else None),
        }

    def edge_code(img):
        """The frame number's compact bright blob in the perforation band.

        Sprocket holes are ~87 x 124 px components; the default frame number
        is a set of digits a few px wide, so components between 200 and 5000
        px inside the band are the edge code (the maker's text is empty in the
        App's 19-key default, so the number is all there is).
        """
        bright = (lum(img) >= 200) & band_mask
        lab, n = label(bright)
        keep = []
        for k in range(1, n + 1):
            ys, xs = np.nonzero(lab == k)
            if 200 <= len(ys) <= 5000:
                keep.append((ys, xs))
        if not keep:
            return None
        ys = np.concatenate([k[0] for k in keep])
        xs = np.concatenate([k[1] for k in keep])
        box = [int(xs.min()), int(ys.min()), int(xs.max()), int(ys.max())]
        px_ = img[box[1]:box[3] + 1, box[0]:box[2] + 1].reshape(-1, 3)
        return {"components": len(keep), "bbox_xyxy": box,
                "ink": stats_rgb(px_)}

    border = {
        "mask_pixels": int(mask.sum()),
        "mask_fraction": round(float(mask.mean()), 4),
        "direct": border_stats(frame),
        "print_chain": border_stats(nofilm_frame) if nofilm_frame.shape == frame.shape else None,
        "edge_code_direct": edge_code(frame),
        "edge_code_print_chain": edge_code(nofilm_frame),
        "hole_band_rows": [hole0, hole1],
        "px_mm": round(float(px), 6),
        "print_chain_canvas": list(nofilm_frame.shape[:2][::-1]),
        "direct_canvas": [int(frame.shape[1]), int(frame.shape[0])],
    }
    if border["direct"] and border["print_chain"]:
        border["mean_delta_dn"] = [
            round(float(np.mean(border_frame[:, c].astype(np.float64)) -
                        np.mean(nofilm_frame[mask][:, c].astype(np.float64))), 3)
            for c in range(3)
        ]
        border["median_delta_dn"] = [
            round(float(np.median(border_frame[:, c].astype(np.float64)) -
                        np.median(nofilm_frame[mask][:, c].astype(np.float64))), 3)
            for c in range(3)
        ]

    # --- 3. direct + date back --------------------------------------------
    d = np.abs(date.astype(np.int32) - direct.astype(np.int32)).max(axis=2)
    m = d > 2
    date_out = {"shape_match": date.shape == direct.shape}
    if m.any():
        yi, xi = np.nonzero(m)
        date_out.update({
            "ink_pixels_gt_2dn": int(m.sum()),
            "bbox_xyxy": [int(xi.min()), int(yi.min()), int(xi.max()), int(yi.max())],
            "max_delta": int(d.max()),
            "mean_delta_on_mask": round(float(d[m].mean()), 3),
            "outside_mask_max_abs": int(d[~m].max()),
            "outside_mask_pixels_gt_1": int((d[~m] > 1).sum()),
            "pixels_diff_2_outside": int((d[~m] == 2).sum()),
            "ink_mean_direct": [round(float(date[m][:, c].mean()), 3) for c in range(3)],
        })
        m1 = d > 1
        date_out["mask_gt_1"] = {
            "pixels": int(m1.sum()),
            "outside_max_abs": int(d[~m1].max()),
            "bbox_xyxy": None,
        }
        if m1.any():
            yi, xi = np.nonzero(m1)
            date_out["mask_gt_1"]["bbox_xyxy"] = [int(xi.min()), int(yi.min()),
                                                  int(xi.max()), int(yi.max())]
    # The print chain's own date region: nofilm_date vs nofilm on the same canvas.
    if nofilm_date.shape == nofilm_print.shape:
        dp = np.abs(nofilm_date.astype(np.int32) - nofilm_print.astype(np.int32)).max(axis=2)
        mp = dp > 2
        pd = {"ink_pixels_gt_2dn": int(mp.sum())}
        if mp.any():
            yi, xi = np.nonzero(mp)
            pd.update({
                "bbox_xyxy": [int(xi.min()), int(yi.min()), int(xi.max()), int(yi.max())],
                "max_delta": int(dp.max()),
                "mean_delta_on_mask": round(float(dp[mp].mean()), 3),
                "ink_mean_print": [round(float(nofilm_date[mp][:, c].mean()), 3)
                                   for c in range(3)],
            })
        date_out["print_chain"] = pd
        if m.any() and "bbox_xyxy" in pd:
            date_out["bbox_delta_px"] = [date_out["bbox_xyxy"][i] - pd["bbox_xyxy"][i]
                                         for i in range(4)]

    out = {
        "backend": hello["backend"],
        "input": {"long_edge": LONG_EDGE, "size": list(direct.shape[:2][::-1])},
        "frames": rows,
        "parity": parity,
        "direct_border": {
            "canvas": [int(frame.shape[1]), int(frame.shape[0])],
            "gate_box": box,
            "subject": subject_cmp,
            "subject_seed49_no_scan_rotation": seed49_cmp,
            "border": border,
        },
        "direct_date": date_out,
    }
    with open(os.path.join(FR206, "direct_overscan_0593.json"), "w", encoding="utf-8") as f:
        json.dump(out, f, indent=2)
    print(json.dumps(out, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
