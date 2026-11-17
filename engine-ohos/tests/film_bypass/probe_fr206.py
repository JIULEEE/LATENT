#!/usr/bin/env python3
"""FR-206 measurement: what the user sees when they open the border.

0.59.0's default-state direct output (`io.source_direct`) is the source frame.
Any non-default control, the most common being the film border, turns it off and
the print chain takes over. This probe measures that jump on the host GPU with
the same binary the app uses, and then checks whether either repair is viable:

  * how far the print chain's tone is from the direct frame (whole frame,
    picture area and border pixels reported separately);
  * a neutral grey ramp through the no-film print chain, fitted into a 1-D
    per-channel curve, applied to the direct frame -- residual and 8-bin
    per-channel deltas;
  * the date back's own effect (needs fonts under <resources>/fonts).

Outputs go to `qa_tmp/fr206/` (PNG frames, stats.json, host log). No Markdown is
written. Nothing under `app/`, `engine-ohos/upstream/` or `doc/` is touched.

Usage:  python engine-ohos/tests/film_bypass/probe_fr206.py
"""
import json
import os
import shutil
import sys

import numpy as np
from PIL import Image
from scipy.interpolate import PchipInterpolator

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

from run_host_bypass import (  # noqa: E402  (path has to be set first)
    HOST, INPUT, ROOT, Host, border_scan, decode_png, rmse, save_png, stats)

OUTDIR = os.path.join(ROOT, "qa_tmp", "fr206")
RESOURCES_SRC = os.path.join(ROOT, "engine-ohos", "build", "host-film", "resources")
FONTS_SRC = os.path.join(ROOT, "app", "entry", "src", "main", "resources",
                         "rawfile", "spk", "fonts")
LONG_EDGE = 1600
FILM = "kodak_portra_400"
PRINT = "kodak_portra_endura"

# Engine defaults (params.hpp) for every key the App does not expose. The app's
# `frameJson()` sends the full nineteen SHOOT-layer keys, so these are the
# values that ride along when the user taps "border on".
FRAME_ON = {
    "overscan_active": True,
    "overscan_format": "135",
    "overscan_pair": False,
    "overscan_holes": "white",
    "overscan_leaks": 0.0,
    "overscan_fog": 1.0,
    "overscan_edge_text": "",
    "overscan_frame_number": 0,
    "overscan_camera_seed": 1,
    "overscan_frame_seed": 1,
    "date_imprint_active": False,
    "date_imprint_text": "",
    "date_imprint_style": "lcd",
    "date_imprint_corner": "br",
    "date_imprint_ev": 3.5,
    "date_imprint_size": 1.0,
    "date_imprint_placement": "frame",
    "date_imprint_inset_x": 3.0,
    "date_imprint_inset_y": 2.4,
}
# The App fills this in when the date-back switch is turned on while the text
# is empty (pages/<editor>.ets `DEFAULT_DATE_TEXT`).
DATE_TEXT = "'26 9 28"

BASE = {
    "input_color_space": "ProPhoto RGB",
    "output_color_space": "sRGB",
    "film_stock": FILM,
    "print_stock": PRINT,
    "film_bypass": True,
    "preview_long_edge": LONG_EDGE,
}


def prepare_resources():
    """host-film/resources plus the fonts the date back needs.

    The host build's resource copy has no `fonts/` (the date-only path refuses
    to draw without one), while the device app ships them under
    `rawfile/spk/fonts`. A merged copy under qa_tmp keeps the build tree clean
    and the shader/profiles set exactly the one the current binary was built
    against (host-gpu's copy has two stale shader files).
    """
    dst = os.path.join(OUTDIR, "resources")
    if not os.path.isdir(dst):
        shutil.copytree(RESOURCES_SRC, dst)
    fonts = os.path.join(dst, "fonts")
    if not os.path.isdir(fonts):
        shutil.copytree(FONTS_SRC, fonts)
    return dst


def make_ramp(path):
    """256 flat grey blocks, 1600 px long, in sRGB code space.

    Constant per block, so neither the host decode nor the engine's geometry
    resamples; the direct frame then tells us the output code of each source
    level. Four pixels per block at 1600/256 keeps every block's centre clean.
    """
    h, n = 64, 256
    img = np.zeros((h, LONG_EDGE, 3), dtype=np.uint8)
    for i in range(n):
        x0 = (i * LONG_EDGE) // n
        x1 = ((i + 1) * LONG_EDGE) // n
        img[:, x0:x1, :] = i
    save_png(img[:, :, :], path)
    return img


def ramp_blocks(rgb):
    """Mean of the central half of each block, per channel."""
    n = 256
    out = np.zeros((n, 3), dtype=np.float64)
    for i in range(n):
        x0 = (i * LONG_EDGE) // n
        x1 = ((i + 1) * LONG_EDGE) // n
        a = x0 + max(1, (x1 - x0) // 4)
        b = x1 - max(1, (x1 - x0) // 4)
        out[i] = rgb[:, a:b, :].reshape(-1, 3).mean(axis=0)
    return out


def lumin(rgb):
    f = rgb.astype(np.float64)
    return 0.2126 * f[:, :, 0] + 0.7152 * f[:, :, 1] + 0.0722 * f[:, :, 2]


def binned_delta(a, b, nbin=8):
    """Per-bin (a-b) channel means; bins from `a`'s luminance.

    Returns the table, the max |delta| over bins and channels, and the counts.
    """
    la = lumin(a)
    idx = np.clip((la / (256.0 / nbin)).astype(np.int32), 0, nbin - 1)
    af = a.astype(np.float64)
    bf = b.astype(np.float64)
    rows = []
    counts = []
    for k in range(nbin):
        m = idx == k
        cnt = int(m.sum())
        counts.append(cnt)
        if cnt == 0:
            rows.append([None, None, None])
        else:
            rows.append([round(float(bf[:, :, c][m].mean() - af[:, :, c][m].mean()), 3)
                         for c in range(3)])
    vals = [abs(v) for row in rows for v in row if v is not None]
    return {
        "bins": rows,
        "counts": counts,
        "max_abs": round(max(vals), 3) if vals else None,
    }


def srgb_decode(code):
    c = np.clip(code, 0.0, 1.0)
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def srgb_encode(lin):
    l = np.clip(lin, 0.0, 1.0)
    return np.where(l <= 0.0031308, l * 12.92, 1.055 * l ** (1.0 / 2.4) - 0.055) * 255.0


def shift_code(x, ev):
    """Apply +ev stops in linear light to an sRGB code value."""
    return srgb_encode(srgb_decode(x / 255.0) * (2.0 ** ev))


def fit_curve(x, y):
    """Monotone piecewise-cubic (PCHIP) x->y over the ramp anchors.

    Duplicate x values (the ramp round-trip can coincide) are averaged, the
    anchors are forced non-decreasing, and endpoints are clamped.
    """
    order = np.argsort(x, kind="stable")
    xs = x[order]
    ys = y[order]
    ux, inv = np.unique(np.round(xs, 6), return_inverse=True)
    uy = np.array([ys[inv == i].mean() for i in range(len(ux))])
    # PCHIP needs strictly increasing x; enforce it by a tiny cumulative nudge.
    for i in range(1, len(ux)):
        if ux[i] <= ux[i - 1]:
            ux[i] = ux[i - 1] + 1e-4
    uy = np.maximum.accumulate(uy)
    f = PchipInterpolator(ux, uy, extrapolate=False)

    def ev(v):
        out = np.asarray(f(np.clip(v, ux[0], ux[-1])), dtype=np.float64)
        out = np.nan_to_num(out, nan=float(uy[-1]))
        return np.clip(out, 0.0, 255.0)
    return ev, {"x": ux, "y": uy}


def apply_curve(rgb, funcs):
    out = np.empty_like(rgb, dtype=np.float64)
    for c in range(3):
        out[:, :, c] = funcs[c](rgb[:, :, c].astype(np.float64))
    return np.clip(np.rint(out), 0, 255).astype(np.uint8)


def crop_frac(rgb, box):
    x0, y0, x1, y1 = box
    return rgb[y0:y1 + 1, x0:x1 + 1]


def resize_like(rgb, width, height):
    return np.asarray(Image.fromarray(rgb, "RGB").resize((width, height), Image.LANCZOS),
                      dtype=np.uint8)


def main():
    os.makedirs(OUTDIR, exist_ok=True)
    resources = prepare_resources()
    ramp_path = os.path.join(OUTDIR, "grey_ramp_256.png")
    make_ramp(ramp_path)

    log_path = os.path.join(OUTDIR, "host-run.log")
    host = Host(HOST, resources, log_path)
    rows = {}
    extra = {}
    geo = {}
    try:
        hello, _ = host.call("hello")
        print("backend:", hello["backend"].get("device_name"))
        extra["backend"] = hello["backend"]

        def render_case(name, params, path=INPUT, save=True):
            opened, _ = host.call("open", {"path": path, "params": params})
            sess = opened["session"]
            try:
                res, body = host.call("render", {"session": sess, "tier": "full",
                                                 "format": "rgba8", "display": "srgb"})
                rgb = decode_png(body, res["image"]["width"], res["image"]["height"])
                prog, _ = host.call("progress", {"session": sess})
                if params.get("overscan_active"):
                    # The exact gate rectangle in canvas coordinates. The
                    # picture-area comparison must not rely on rebate colour
                    # thresholds: the print's bottom edge is nearly as dark as
                    # the rebate and border_scan cuts ~60 rows off it.
                    g, _ = host.call("overscan_geometry", {"session": sess})
                    geo[name] = g
            finally:
                host.call("close", {"session": sess})
            if save:
                save_png(rgb, os.path.join(OUTDIR, name + ".png"))
            rows[name] = stats(rgb)
            rows[name]["auto_exposure_ev"] = prog.get("auto_exposure_ev")
            print(name, res["image"]["width"], "x", res["image"]["height"],
                  "mean=%.2f" % rows[name]["mean_all"],
                  "ev=%s" % prog.get("auto_exposure_ev"))
            return rgb

        # --- the six requested frames ------------------------------------
        inp = reference_image()
        save_png(inp, os.path.join(OUTDIR, "input.png"))
        rows["input"] = stats(inp)

        p_direct = dict(BASE)
        p_direct["source_direct"] = True
        direct = render_case("direct", p_direct)

        p_nofilm = dict(BASE)
        p_nofilm["source_direct"] = False
        nofilm = render_case("nofilm", p_nofilm)

        p_frame = dict(p_nofilm)
        p_frame.update(FRAME_ON)
        frame = render_case("nofilm_frame", p_frame)

        p_date = dict(p_nofilm)
        p_date.update(FRAME_ON)
        p_date["overscan_active"] = False
        p_date["date_imprint_active"] = True
        p_date["date_imprint_text"] = DATE_TEXT
        date = render_case("nofilm_date", p_date)

        # --- the neutral ramp, printed and direct ------------------------
        p_ramp_direct = dict(BASE)
        p_ramp_direct["source_direct"] = True
        p_ramp_direct["auto_exposure"] = False
        ramp_direct = render_case("ramp_direct", p_ramp_direct, ramp_path)

        p_ramp_print = dict(BASE)
        p_ramp_print["source_direct"] = False
        p_ramp_print["auto_exposure"] = False
        ramp_print = render_case("ramp_nofilm", p_ramp_print, ramp_path)
    finally:
        host.close()

    # --- whole-frame comparisons ----------------------------------------
    def pair(a, b):
        if a.shape != b.shape:
            return {"shape_mismatch": [list(a.shape), list(b.shape)]}
        return {
            "rmse": rmse(a, b),
            "mean_delta_dn": round(float(b.astype(np.float64).mean()
                                         - a.astype(np.float64).mean()), 3),
            "channel_mean_delta": [
                round(float(b[:, :, c].astype(np.float64).mean()
                            - a[:, :, c].astype(np.float64).mean()), 3)
                for c in range(3)],
            "binned": binned_delta(a, b),
        }

    comparisons = {
        "direct_vs_input": pair(inp, direct),
        "nofilm_vs_direct": pair(direct, nofilm),
        "nofilm_frame_vs_direct": pair(direct, frame) if frame.shape == direct.shape
        else {"shape_mismatch": [list(direct.shape), list(frame.shape)]},
        "nofilm_date_vs_direct": pair(direct, date),
        "nofilm_date_vs_nofilm": pair(nofilm, date),
    }

    # --- border / picture split ------------------------------------------
    border = border_scan(frame, nofilm)
    fh, fw = frame.shape[:2]
    g = geo.get("nofilm_frame") or {}
    box_source = "border_scan"
    box = border["content_box"]
    if g.get("valid") and g.get("gates"):
        pts = g["gates"][0]
        xs = [pts[i] * fw for i in range(0, len(pts), 2)]
        ys = [pts[i] * fh for i in range(1, len(pts), 2)]
        box = [int(np.floor(min(xs))), int(np.floor(min(ys))),
               int(np.ceil(max(xs))) - 1, int(np.ceil(max(ys))) - 1]
        box_source = "overscan_geometry"
    content = crop_frac(frame, box)
    content_up = resize_like(content, direct.shape[1], direct.shape[0])
    border_region = {
        "box_source": box_source,
        "content_box": box,
        "content_size": [box[2] - box[0] + 1, box[3] - box[1] + 1],
        "canvas": border["canvas"],
        "border_px_from_scan": border["border_px"],
        "rebate_level": border["rebate_level"],
        "sprocket_holes": border["sprocket_holes"],
        "overscan_geometry": g,
        "subject_frame_vs_direct": pair(direct, content_up),
        # Controls that separate tone from resampling: the same picture area
        # taken from the no-border print, resized identically, vs direct; and
        # frame vs that control (the border canvas' own resampling error).
        "subject_nofilm_resized_vs_direct": pair(
            direct, resize_like(resize_like(nofilm, content.shape[1], content.shape[0]),
                                direct.shape[1], direct.shape[0])),
        "subject_frame_vs_nofilm_resized": pair(
            resize_like(nofilm, content.shape[1], content.shape[0]), content),
        "frame_subject_mean": [round(float(v), 3) for v in
                               content.reshape(-1, 3).mean(axis=0)],
        "frame_subject_stats": stats(content),
    }
    x0, y0, x1, y1 = box
    h, w = frame.shape[:2]
    mask = np.ones((h, w), dtype=bool)
    mask[y0:y1 + 1, x0:x1 + 1] = False
    bpx = frame[mask].astype(np.float64)
    border_region["border_pixels"] = {
        "count": int(mask.sum()),
        "fraction": round(float(mask.mean()), 4),
        "mean_rgb": [round(float(v), 3) for v in bpx.mean(axis=0)],
        "std_rgb": [round(float(v), 3) for v in bpx.std(axis=0)],
        "p01_p99": [[round(float(np.percentile(bpx[:, c], 1)), 3),
                     round(float(np.percentile(bpx[:, c], 99)), 3)] for c in range(3)],
    }
    # The border exists only on the frame canvas; the no-film frame has no
    # border to compare against, so the rebate band is reported on its own.

    # --- date back: where the ink lands ---------------------------------
    if nofilm.shape == date.shape:
        d = np.abs(date.astype(np.int16) - nofilm.astype(np.int16)).max(axis=2)
        m = d > 2
        yi, xi = np.nonzero(m)
        date_region = {
            "ink_pixels_gt_2dn": int(m.sum()),
            "bbox_xyxy": ([int(xi.min()), int(yi.min()), int(xi.max()), int(yi.max())]
                          if m.any() else None),
            "max_delta": int(d.max()),
            "mean_delta_on_mask": round(float(d[m].mean()), 3) if m.any() else 0.0,
        }
    else:
        date_region = {"shape_mismatch": [list(nofilm.shape), list(date.shape)]}

    # --- Plan B: one-dimensional per-channel curve -----------------------
    rd = ramp_blocks(ramp_direct)
    rp = ramp_blocks(ramp_print)
    funcs0 = []
    anchors = []
    for c in range(3):
        ev, anchor = fit_curve(rd[:, c], rp[:, c])
        funcs0.append(ev)
        anchors.append({
            "x_first_last": [round(float(anchor["x"][0]), 3),
                             round(float(anchor["x"][-1]), 3)],
            "y_first_last": [round(float(anchor["y"][0]), 3),
                             round(float(anchor["y"][-1]), 3)],
            "n": int(len(anchor["x"])),
        })

    ev_scene = float(rows["nofilm"].get("auto_exposure_ev") or 0.0)

    def funcs_for_scene():
        fs = []
        for c in range(3):
            base = funcs0[c]

            def ev(v, base=base):
                return base(shift_code(np.asarray(v), ev_scene))
            fs.append(ev)
        return fs

    f_scene = funcs_for_scene()
    calibrated = apply_curve(direct, f_scene)
    save_png(calibrated, os.path.join(OUTDIR, "calibrated_direct.png"))
    plan_b = {
        "ramp_exposure_ev_scene": ev_scene,
        "anchors": anchors,
        "forward_f_direct_to_print": pair(nofilm, calibrated),
        "model_gain_on_direct": pair(direct, calibrated),
        "note": ("f is the neutral-ramp no-film print chain (auto_exposure off) "
                 "shifted by this scene's metered EV; applied per channel to the "
                 "direct frame."),
    }
    # Inverse: fit y->x on the same anchors and apply to the print frame.
    inv_funcs = []
    for c in range(3):
        inv, _ = fit_curve(rp[:, c], rd[:, c])
        inv_funcs.append(inv)

    def inv_for_scene():
        fs = []
        for c in range(3):
            base = inv_funcs[c]

            def ev(v, base=base):
                # y -> the unshifted ramp's x, then undo the scene EV (a -EV
                # gain in linear light) to land on the direct frame's code.
                x0 = base(np.asarray(v))
                return srgb_encode(srgb_decode(x0 / 255.0) / (2.0 ** ev_scene))
            fs.append(ev)
        return fs

    back = apply_curve(nofilm, inv_for_scene())
    plan_b["inverse_print_to_direct"] = pair(direct, back)
    # How far the calibration moves an existing no-film print if the print
    # chain itself were calibrated to the direct frame (Plan B's compatibility
    # cost): nofilm -> direct is the change.
    plan_b["existing_nofilm_change_if_print_calibrated"] = pair(nofilm, direct)
    # Maximum monotonic step of the curve: a sanity check that it is a tone
    # curve rather than a fold.
    steps = []
    for c in range(3):
        y = np.asarray([funcs0[c](float(v)) for v in np.arange(0, 256)], dtype=np.float64)
        steps.append(round(float(np.max(np.abs(np.diff(y)))), 3))
    plan_b["max_step_per_code"] = steps

    # Is 1-D per channel even capable of the target? Two optimistic bounds on
    # this scene: (a) the in-sample conditional mean E[print|direct] per
    # channel (the least-MSE 1-D per-channel map possible), and (b) one curve
    # on luminance applied to all channels. Both are fitted on the frames
    # they are scored on, so neither can be beaten by a better 1-D fit.
    N = direct.size
    best = 0.0
    for c in range(3):
        x = direct[:, :, c].astype(np.int32).ravel()
        y = nofilm[:, :, c].ravel()
        cnt = np.bincount(x, minlength=256)
        mean = np.divide(np.bincount(x, weights=y, minlength=256), cnt,
                         where=cnt > 0)
        best += float(((mean[x] - y) ** 2).sum())
    lum_d = lumin(direct).ravel()
    lum_p = lumin(nofilm).ravel()
    xl = np.clip(lum_d.astype(np.int32), 0, 255)
    cnt = np.bincount(xl, minlength=256)
    mean = np.divide(np.bincount(xl, weights=lum_p, minlength=256), cnt,
                     where=cnt > 0)
    lum_rmse = float(np.sqrt(((mean[xl] - lum_p) ** 2).mean()))
    plan_b["best_1d_per_channel_rmse"] = round(float(np.sqrt(best / N)), 3)
    plan_b["single_luminance_curve_rmse"] = round(lum_rmse, 3)
    sat = direct.max(axis=2).astype(np.int32) - direct.min(axis=2).astype(np.int32)
    res2 = (calibrated.astype(np.float64) - nofilm.astype(np.float64)) ** 2
    split = {}
    for name, m in (("sat_le_8", sat <= 8), ("sat_9_32", (sat > 8) & (sat <= 32)),
                    ("sat_gt_32", sat > 32)):
        split[name] = {
            "pixels": int(m.sum()),
            "rmse": round(float(np.sqrt(res2[m].mean())), 3),
        }
    plan_b["ramp_model_rmse_by_saturation"] = split

    # Per-bin residual after calibration is the acceptance number.
    out = {
        "backend": extra.get("backend"),
        "frames": rows,
        "comparisons": comparisons,
        "border": border_region,
        "date_back": date_region,
        "plan_b_1d_curve": plan_b,
        "params": {
            "base": BASE,
            "frame_on": FRAME_ON,
            "date_text": DATE_TEXT,
            "ramp": "256 flat sRGB grey blocks, 1600x64",
        },
    }
    with open(os.path.join(OUTDIR, "stats.json"), "w", encoding="utf-8") as f:
        json.dump(out, f, indent=2)

    print("\n=== summary ===")
    for k in ("direct_vs_input", "nofilm_vs_direct",
              "nofilm_frame_vs_direct", "nofilm_date_vs_direct",
              "nofilm_date_vs_nofilm"):
        v = comparisons[k]
        if "rmse" in v:
            print("%-32s rmse=%7.3f mean=%+8.3f bins=%s" %
                  (k, v["rmse"], v["mean_delta_dn"], v["binned"]["max_abs"]))
    print("subject (frame content vs direct): rmse=%s bins=%s" % (
        border_region["subject_frame_vs_direct"].get("rmse"),
        border_region["subject_frame_vs_direct"].get("binned", {}).get("max_abs")))
    print("subject controls: nofilm-resized-vs-direct rmse=%s | frame-vs-nofilm %s" % (
        border_region["subject_nofilm_resized_vs_direct"].get("rmse"),
        border_region["subject_frame_vs_nofilm_resized"].get("rmse")))
    print("border pixels:", border_region["border_pixels"]["mean_rgb"],
          "fraction", border_region["border_pixels"]["fraction"])
    print("date ink:", date_region)
    print("plan B forward:", plan_b["forward_f_direct_to_print"].get("rmse"),
          "bins", plan_b["forward_f_direct_to_print"].get("binned", {}).get("max_abs"),
          "| inverse:", plan_b["inverse_print_to_direct"].get("rmse"),
          "bins", plan_b["inverse_print_to_direct"].get("binned", {}).get("max_abs"))
    print("plan B bounds: best 1-D per-channel rmse=%s, single luminance rmse=%s" % (
        plan_b["best_1d_per_channel_rmse"], plan_b["single_luminance_curve_rmse"]))
    print("plan B saturation split:", plan_b["ramp_model_rmse_by_saturation"])
    print("stats:", os.path.join(OUTDIR, "stats.json"))
    return 0


def reference_image():
    im = Image.open(INPUT).convert("RGB")
    scale = LONG_EDGE / max(im.size)
    if scale < 1:
        im = im.resize((max(1, round(im.width * scale)), max(1, round(im.height * scale))),
                       Image.LANCZOS)
    return np.asarray(im, dtype=np.uint8)


if __name__ == "__main__":
    sys.exit(main())
