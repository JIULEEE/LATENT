#!/usr/bin/env python3
"""FR-206 re-measurement on the current tree: the three chains, side by side.

Renders, on the same host GPU binary the App's engine is built from, and on
`rawfile/sample/default_scene.jpg` at long edge 1600 / full tier:

  1. no film, auto exposure on   -- `film_bypass=true` (engine default AE)
  2. no film, auto exposure off  -- `film_bypass=true`, `auto_exposure=false`
  3. default-state direct        -- `source_direct=true` (0.59.0/FR-219)

and reports, for each pair, the numbers FR-206 is now judged on: per-channel
mean/median, RMSE, and the 8-bin luminance-banded delta table.

Two input configurations are measured because the host harness is *not* the
App's configuration (memory: `latent-host-harness-not-app-config`):

  * `host`  -- `input_color_space="ProPhoto RGB"` on the JPEG. The host decodes
               every raster into linear ProPhoto (`image_io.cpp`), so this is
               the only string that describes the 8-bit JPEG it hands over.
  * `app`   -- `input_color_space="sRGB"`, matching `napi_init.cpp:847`'s
               hard-coded open. The engine's input in the App is **linear
               sRGB float** (`napi_init.cpp:865` runs the sRGB EOTF before
               `spk_open`), so the host is fed the same numbers as a 32-bit
               float TIFF: `raster_space` treats an untagged float TIFF as
               linear ProPhoto and `encoded_to_linear_prophoto` is then the
               identity (`inv(PP)·PP`), i.e. the floats pass through
               untouched. A pre-warped 8-bit PNG was tried first and rejected:
               re-labelling sRGB codes as ProPhoto puts 35 % of this scene's
               pixels outside the sRGB gamut, so it cannot represent the App's
               input at all.

Outputs: PNG frames + `stats.json` under `qa_tmp/fr206-<date>/`. No Markdown.

Usage:  python engine-ohos/tests/film_bypass/probe_fr206_three.py [--only app|host]
"""
import json
import os
import sys
import time

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

from run_host_bypass import (  # noqa: E402  (path has to be set first)
    HOST, INPUT, ROOT, Host, app_linear_srgb_input, decode_png, rmse, save_png,
    stats, write_linear_srgb_tiff)

LONG_EDGE = 1600
FILM = "kodak_portra_400"
PRINT = "kodak_portra_endura"
DATE = time.strftime("%Y%m%d")
OUTDIR = os.path.join(ROOT, "qa_tmp", "fr206-" + DATE)

# `image_io.cpp:186-217` -- the host's linear-ProPhoto colorants. Only used to
# document why the float TIFF passes through unchanged; the harness does not
# warp pixels through these matrices.
PROPHOTO_TO_XYZ_D50 = np.array([
    [0.7976749, 0.1351917, 0.0313534],
    [0.2880402, 0.7118741, 0.0000857],
    [0.0, 0.0, 0.8252100]], dtype=np.float64)

BASE = {
    "film_stock": FILM,
    "print_stock": PRINT,
    "preview_long_edge": LONG_EDGE,
    # The App's own neutral SHOOT layer (`shootParams.ets#NEUTRAL_SHOOT`).
    # Under `film_bypass` these nodes are skipped anyway; they are here so the
    # session is the App's session, not the engine's defaults.
    "grain_active": False,
    "halation_active": False,
    "dir_couplers_active": False,
    "scene_latitude_active": False,
    "exposure_compensation_ev": 0.0,
    "lens_blur_um": 0.0,
    "density_curve_gamma": 1.0,
    "extended_dynamic_range": False,
    # `EditorVM.params()` sends this; the engine default is 1.0.
    "filter_shift_scale": 40.0,
}


def lumin(rgb):
    f = rgb.astype(np.float64)
    return 0.2126 * f[:, :, 0] + 0.7152 * f[:, :, 1] + 0.0722 * f[:, :, 2]


def binned_delta(a, b, nbin=8):
    """Per-bin (b - a) channel means; bins from `a`'s luminance (FR-206's table)."""
    la = lumin(a)
    idx = np.clip((la / (256.0 / nbin)).astype(np.int32), 0, nbin - 1)
    af = a.astype(np.float64)
    bf = b.astype(np.float64)
    rows, counts = [], []
    for k in range(nbin):
        m = idx == k
        counts.append(int(m.sum()))
        rows.append([round(float(bf[:, :, c][m].mean() - af[:, :, c][m].mean()), 3)
                     if m.any() else None for c in range(3)])
    vals = [abs(v) for row in rows for v in row if v is not None]
    return {"bins": rows, "counts": counts, "max_abs": round(max(vals), 3) if vals else None}


def channel_median(rgb):
    f = rgb.astype(np.float64)
    return [round(float(np.median(f[:, :, c])), 3) for c in range(3)]


def pair(a, b):
    if a.shape != b.shape:
        return {"shape_mismatch": [list(a.shape), list(b.shape)]}
    d = b.astype(np.float64) - a.astype(np.float64)
    return {
        "rmse": rmse(a, b),
        "mean_delta_dn": round(float(d.mean()), 3),
        "channel_mean_delta": [round(float(d[:, :, c].mean()), 3) for c in range(3)],
        "channel_median_delta": [
            round(float(np.median(b[:, :, c].astype(np.float64))
                        - np.median(a[:, :, c].astype(np.float64))), 3) for c in range(3)],
        "binned": binned_delta(a, b),
    }


def render(host, params, name, path, save=True):
    opened, _ = host.call("open", {"path": path, "params": params})
    sess = opened["session"]
    try:
        res, body = host.call("render", {"session": sess, "tier": "full",
                                         "format": "rgba8", "display": "srgb"})
        rgb = decode_png(body, res["image"]["width"], res["image"]["height"])
        prog, _ = host.call("progress", {"session": sess})
    finally:
        host.call("close", {"session": sess})
    if save:
        save_png(rgb, os.path.join(OUTDIR, name + ".png"))
    row = stats(rgb)
    row["channel_median"] = channel_median(rgb)
    row["auto_exposure_ev"] = prog.get("auto_exposure_ev")
    row["params"] = params
    return rgb, row


def run_config(host, label, input_space, path):
    base = dict(BASE)
    base["input_color_space"] = input_space
    base["output_color_space"] = "sRGB"

    p_direct = dict(base)
    p_direct["source_direct"] = True
    p_direct["film_bypass"] = True
    direct, st_direct = render(host, p_direct, label + "_direct", path)

    p_on = dict(base)
    p_on["source_direct"] = False
    p_on["film_bypass"] = True
    nofilm_on, st_on = render(host, p_on, label + "_nofilm_ae_on", path)

    p_off = dict(p_on)
    p_off["auto_exposure"] = False
    nofilm_off, st_off = render(host, p_off, label + "_nofilm_ae_off", path)

    # The reference frame: the JPEG's own sRGB codes at the same size. For the
    # `app` config the direct frame must reproduce these (that is the 0.59.0
    # acceptance); for `host` it will differ by the ProPhoto round trip.
    ref = np.asarray(Image.open(INPUT).convert("RGB").resize(
        (direct.shape[1], direct.shape[0]), Image.LANCZOS), dtype=np.uint8)
    if label == "app":
        save_png(ref, os.path.join(OUTDIR, "input.png"))
    st_ref = stats(ref)
    st_ref["channel_median"] = channel_median(ref)

    return {
        "input_space": input_space,
        "frames": {"direct": st_direct, "nofilm_ae_on": st_on,
                   "nofilm_ae_off": st_off, "input": st_ref},
        "comparisons": {
            "direct_vs_input": pair(ref, direct),
            "nofilm_ae_on_vs_direct": pair(direct, nofilm_on),
            "nofilm_ae_off_vs_direct": pair(direct, nofilm_off),
            "nofilm_ae_off_vs_ae_on": pair(nofilm_on, nofilm_off),
        },
    }


def main():
    only = None
    if "--only" in sys.argv:
        only = sys.argv[sys.argv.index("--only") + 1]
    os.makedirs(OUTDIR, exist_ok=True)
    log_path = os.path.join(OUTDIR, "host-run.log")
    started = time.time()
    host = Host(HOST, os.path.join(ROOT, "engine-ohos", "build", "host-film", "resources"),
                log_path)
    out = {"outdir": OUTDIR, "host": HOST}
    try:
        hello, _ = host.call("hello")
        out["backend"] = hello["backend"].get("device_name")
        print("backend:", out["backend"])

        lin = app_linear_srgb_input(INPUT, LONG_EDGE)
        app_path = os.path.join(OUTDIR, "app_input_linear_srgb_f32.tif")
        write_linear_srgb_tiff(lin, app_path)

        if only in (None, "host"):
            t0 = time.time()
            out["host"] = run_config(host, "host", "ProPhoto RGB", INPUT)
            out["host"]["seconds"] = round(time.time() - t0, 2)
        if only in (None, "app"):
            t0 = time.time()
            out["app"] = run_config(host, "app", "sRGB", app_path)
            out["app"]["seconds"] = round(time.time() - t0, 2)
    finally:
        host.close()
    out["seconds_total"] = round(time.time() - started, 2)

    with open(os.path.join(OUTDIR, "stats.json"), "w", encoding="utf-8") as f:
        json.dump(out, f, indent=2)

    for cfg in ("host", "app"):
        if cfg not in out:
            continue
        c = out[cfg]
        print("\n=== %s (input_color_space=%s, %.1fs) ===" % (
            cfg, c["input_space"], c["seconds"]))
        for k in ("direct", "nofilm_ae_on", "nofilm_ae_off", "input"):
            s = c["frames"][k]
            print("%-14s mean=%7.3f (%6.2f/%6.2f/%6.2f) med=%6.1f/%6.1f/%6.1f "
                  "std=%6.2f p99=%5.1f ev=%s" % (
                      k, s["mean_all"], s["mean"][0], s["mean"][1], s["mean"][2],
                      s["channel_median"][0], s["channel_median"][1], s["channel_median"][2],
                      s["std_all"], s["p99"], s.get("auto_exposure_ev")))
        for k, v in c["comparisons"].items():
            if "rmse" not in v:
                continue
            print("%-24s rmse=%7.3f mean=%+7.3f ch=%s med=%s bins_max=%s" % (
                k, v["rmse"], v["mean_delta_dn"], v["channel_mean_delta"],
                v["channel_median_delta"], v["binned"]["max_abs"]))
    print("\nstats:", os.path.join(OUTDIR, "stats.json"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
