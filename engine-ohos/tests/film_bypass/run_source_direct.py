#!/usr/bin/env python3
"""Host-GPU acceptance for `io.source_direct` (v0.59.0).

The app decides, from its own state, whether every visible control is at the
default value; when it is, it sends `source_direct=true` and the engine returns
the source frame with only geometry applied. This script drives the same host
binary the app's engine is built from and checks that:

  * the direct frame matches the JPEG (long edge 1600) within
    channel-mean <= 2 DN, total std <= 2, p99 <= 3 and RMSE <= 6;
  * geometry still applies in direct mode (a crop shrinks the canvas);
  * leaving the default state (`source_direct=false` + a print parameter)
    restores the print chain, and its mean moves with `print_exposure`;
  * "measure latitude" on a direct session returns exactly the same medium as
    the same session with the switch off -- the probe must not read the
    bypass's untouched +/-12 EV ramp (which used to read ~23.7 stops);
  * the raw 16-bit DI matches a host built from git HEAD, and the two legacy
    `prepare_lut` entry points export the same file from either session kind.

Frames and stats go to `qa_tmp/source_direct/`; no Markdown report is written.
"""
import json
import hashlib
import os
import sys

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

from run_host_bypass import (  # noqa: E402  (path has to be set first)
    HOST, INPUT, RESOURCES, ROOT, Host, decode_png, rmse, save_png, stats)

OUTDIR = os.path.join(ROOT, "qa_tmp", "source_direct")
# Frames captured with the host binary *before* the direct feature, i.e. the
# 0.58.2 behaviour. 0.59.0 must leave both non-direct chains byte-identical.
BASELINE = os.path.join(OUTDIR, "baseline_pre_ae")
LONG_EDGE = 1600
FILM = "kodak_portra_400"
PRINT = "kodak_portra_endura"

# The host decodes every raster into linear ProPhoto RGB (image_io.cpp), so
# that is the space the engine's input actually is; the output is sRGB, which
# is what the app asks for. The direct path therefore has to do the one
# conversion the normal chain's tail does, then encode.
BASE = {
    "input_color_space": "ProPhoto RGB",
    "output_color_space": "sRGB",
    "film_stock": FILM,
    "print_stock": PRINT,
    "film_bypass": True,
    "preview_long_edge": LONG_EDGE,
}

ENGINE_SRC = os.path.join(ROOT, "engine-ohos", "upstream", "engine", "src")


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def engine_src_sha256():
    """Content hash of the engine sources, path-sorted so it is stable.

    The baseline records the tree the baseline frames were built from. The
    check below only asks that the current tree differs -- it is a guard
    against comparing a binary with itself, not a build fingerprint.
    """
    files = []
    for dirpath, dirnames, filenames in os.walk(ENGINE_SRC):
        dirnames.sort()
        for name in sorted(filenames):
            files.append(os.path.relpath(os.path.join(dirpath, name), ENGINE_SRC))
    h = hashlib.sha256()
    for rel in sorted(files):
        h.update(rel.replace(os.sep, "/").encode("utf-8"))
        h.update(b"\0")
        with open(os.path.join(ENGINE_SRC, rel), "rb") as f:
            h.update(f.read())
        h.update(b"\0")
    return h.hexdigest(), len(files)


def json_numeric_diff(a, b, path="", out=None):
    """Largest |a-b| over two JSON trees; also returns structural mismatches."""
    if out is None:
        out = {"max": 0.0, "structural": []}
    if isinstance(a, dict) and isinstance(b, dict):
        if set(a) != set(b):
            out["structural"].append("%s: keys %r" % (path, sorted(set(a) ^ set(b))))
        for key in a.keys() & b.keys():
            json_numeric_diff(a[key], b[key], path + "." + key, out)
    elif isinstance(a, list) and isinstance(b, list):
        if len(a) != len(b):
            out["structural"].append("%s: len %d != %d" % (path, len(a), len(b)))
        for i, (x, y) in enumerate(zip(a, b)):
            json_numeric_diff(x, y, path + "[%d]" % i, out)
    elif (isinstance(a, (int, float)) and not isinstance(a, bool)
          and isinstance(b, (int, float)) and not isinstance(b, bool)):
        out["max"] = max(out["max"], abs(float(a) - float(b)))
    elif a != b:
        out["structural"].append("%s: %r != %r" % (path, a, b))
    return out


def reference_image():
    im = Image.open(INPUT).convert("RGB")
    scale = LONG_EDGE / max(im.size)
    if scale < 1:
        im = im.resize((max(1, round(im.width * scale)), max(1, round(im.height * scale))),
                       Image.LANCZOS)
    return np.asarray(im, dtype=np.uint8)


def decode_rgba16(body, width, height):
    return np.frombuffer(body, dtype="<u2").reshape(height, width, 4)[:, :, :3]


def main():
    os.makedirs(OUTDIR, exist_ok=True)
    log_path = os.path.join(OUTDIR, "host-run.log")
    host = Host(HOST, RESOURCES, log_path)
    try:
        hello, _ = host.call("hello")
        print("backend:", hello["backend"].get("device_name"))

        # Baseline provenance: the frames in `baseline_pre_ae/` were produced
        # by a host binary built from the pre-change tree. If either hash is
        # still equal to the one recorded there, this run would be comparing
        # the binary with itself and the parity checks below prove nothing.
        host_sha = sha256_file(HOST)
        src_sha, src_files = engine_src_sha256()
        meta = {}
        meta_path = os.path.join(BASELINE, "meta.json")
        if os.path.isfile(meta_path):
            with open(meta_path, encoding="utf-8") as f:
                meta = json.load(f)

        params = dict(BASE)
        params["source_direct"] = True
        opened, _ = host.call("open", {"path": INPUT, "params": params})
        session = opened["session"]
        print("open:", opened["width"], "x", opened["height"])

        # --- the medium probe must not see the direct bypass ----------------
        # The app's default state is `source_direct=true`, and "measure
        # latitude" runs *before* it flips `scene_latitude_active`. If the
        # probe leaves the switch on, `run_film`/`run_print` early-exit and the
        # +/-12 EV ramp comes back as-is: a ~23.7-stop "medium" with
        # `fit.valid=true`. Measured here on the real path -- a direct session
        # and a non-direct one with every other parameter equal -- and the
        # whole reply must agree.
        lat_direct, _ = host.call("scene_latitude", {"session": session, "request": {}})
        ctl_params = dict(BASE)
        ctl_params["source_direct"] = False
        lat_open, _ = host.call("open", {"path": INPUT, "params": ctl_params})
        lat_ctl = lat_open["session"]
        try:
            lat_non_direct, _ = host.call("scene_latitude",
                                          {"session": lat_ctl, "request": {}})
        finally:
            host.call("close", {"session": lat_ctl})
        lat_diff = json_numeric_diff(lat_direct, lat_non_direct)
        lat_d_stops = float(lat_direct["medium"]["latitude_stops"])
        lat_n_stops = float(lat_non_direct["medium"]["latitude_stops"])
        print("latitude direct: stops=%.9f valid=%s" %
              (lat_d_stops, lat_direct["fit"]["valid"]))
        print("latitude control: stops=%.9f valid=%s" %
              (lat_n_stops, lat_non_direct["fit"]["valid"]))
        print("latitude max numeric diff:", lat_diff["max"],
              "structural:", lat_diff["structural"])

        rows = {}

        def set_params(delta):
            res, _ = host.call("set_params", {"session": session, "delta": delta})
            host.log.write("[request] set_params %s\n" % json.dumps(delta, sort_keys=True))
            host.log.flush()
            return res

        def render(name):
            res, body = host.call("render", {"session": session, "tier": "full",
                                             "format": "rgba8", "display": "srgb"})
            rgb = decode_png(body, res["image"]["width"], res["image"]["height"])
            save_png(rgb, os.path.join(OUTDIR, name + ".png"))
            rows[name] = stats(rgb)
            print(name, res["image"]["width"], "x", res["image"]["height"],
                  "mean=%.2f" % rows[name]["mean_all"])
            return rgb

        def render_di(name, sess):
            # Raw 16-bit DI codes (no display transform): what the DNG writer
            # receives before its Cineon decode.
            res, body = host.call("render_di", {"session": sess, "format": "rgba16"})
            img = res["image"]
            codes = decode_rgba16(body, img["width"], img["height"])
            preview = (codes.astype(np.float64) / 257.0).clip(0, 255).astype(np.uint8)
            save_png(preview, os.path.join(OUTDIR, name + ".png"))
            print(name, img["width"], "x", img["height"],
                  "mean_norm=%.4f" % float(codes.mean() / 65535.0),
                  "negative_was_cached=%d" % int(res.get("negative_was_cached", False)))
            return codes, res

        def render_nokey(name, extra):
            # A request from a 0.58.2 client: no `source_direct` key at all.
            # `film_bypass=true` is the old no-film chain; `false` is real film.
            params = dict(BASE)
            params.update(extra)
            opened, _ = host.call("open", {"path": INPUT, "params": params})
            sess = opened["session"]
            try:
                res, body = host.call("render", {"session": sess, "tier": "full",
                                                 "format": "rgba8", "display": "srgb"})
                rgb = decode_png(body, res["image"]["width"], res["image"]["height"])
                save_png(rgb, os.path.join(OUTDIR, name + ".png"))
                progress, _ = host.call("progress", {"session": sess})
                rows[name] = stats(rgb)
                print(name, res["image"]["width"], "x", res["image"]["height"],
                      "mean=%.2f" % rows[name]["mean_all"],
                      "ev=%s" % progress.get("auto_exposure_ev"))
                return rgb, progress.get("auto_exposure_ev")
            finally:
                host.call("close", {"session": sess})

        direct = render("direct_default")

        # Geometry must survive the direct path: a centred 80% crop plus one
        # quarter turn gives a visibly different canvas.
        set_params({"geometry_crop_x": 0.1, "geometry_crop_y": 0.05,
                    "geometry_crop_w": 0.8, "geometry_crop_h": 0.8,
                    "geometry_quarter_turns": 1})
        direct_geo = render("direct_geometry")
        set_params({"geometry_crop_x": 0.0, "geometry_crop_y": 0.0,
                    "geometry_crop_w": 1.0, "geometry_crop_h": 1.0,
                    "geometry_quarter_turns": 0})

        # Any non-default control turns the switch off, and the print chain is
        # back: print_exposure must move the mean.
        set_params({"source_direct": False, "print_exposure": 1.0})
        bypass_pe10 = render("bypass_print_exposure_1.0")
        set_params({"print_exposure": 1.5})
        bypass_pe15 = render("bypass_print_exposure_1.5")

        # And back to the default state: the switch is honoured on a live delta.
        set_params({"source_direct": True, "print_exposure": 1.0})
        direct_back = render("direct_again")

        # --- DNG / DI export from a direct canvas ---------------------------
        # `exportDngLinear` and `exportDiTiff` both go through
        # `spk_render_digital_intermediate`. A direct session's cached negative
        # is the encoded source, so the export pipeline must force
        # `source_direct=false` and render a real Cineon negative; otherwise the
        # DNG writer's `decode_cineon=true` decodes an sRGB frame twice.
        # The direct-session export must equal the no-direct-session export.
        di_direct, di_direct_res = render_di("export_di_from_direct_session", session)
        ctl_params = dict(BASE)
        ctl_params["source_direct"] = False
        ctl_open, _ = host.call("open", {"path": INPUT, "params": ctl_params})
        ctl = ctl_open["session"]
        try:
            di_control, di_control_res = render_di("export_di_from_default_session", ctl)
        finally:
            host.call("close", {"session": ctl})

        # The legacy `spk_export_di` also goes through `prepare_lut`, which used
        # to hand it the direct session's encoded source as a "negative". A
        # direct and a non-direct session must now export the same file.
        legacy_direct_path = os.path.join(OUTDIR, "legacy_export_di_direct.tif")
        legacy_control_path = os.path.join(OUTDIR, "legacy_export_di_control.tif")
        host.call("export_di", {"session": session, "path": legacy_direct_path,
                                "overwrite": True})
        legacy_open, _ = host.call("open", {"path": INPUT, "params": ctl_params})
        legacy_ctl = legacy_open["session"]
        try:
            host.call("export_di", {"session": legacy_ctl, "path": legacy_control_path,
                                    "overwrite": True})
        finally:
            host.call("close", {"session": legacy_ctl})

        # --- old-client (no `source_direct` key) comparison -----------------
        # 0.59.0 must leave both non-direct chains byte-identical to 0.58.2:
        # `film_bypass=true` is the no-film chain (metering gain included, as
        # before) and `false` is real film. `auto_exposure=false` is rendered
        # for the record only; its difference is the meter's own gain.
        nokey_nofilm, nokey_ev = render_nokey("nofilm_no_key", {})
        nokey_nofilm_off, _ = render_nokey("nofilm_auto_exposure_off", {"auto_exposure": False})
        nokey_film, film_ev = render_nokey("film_no_key", {"film_bypass": False})

        # --- pre-change DI baseline -----------------------------------------
        # Captured from a host built out of `git archive HEAD` (no
        # `source_direct` field exists there), with the same input and the same
        # params minus the key. 0.59.0's non-direct DI must equal it exactly.
        nokey_open, _ = host.call("open", {"path": INPUT, "params": dict(BASE)})
        nokey_di_session = nokey_open["session"]
        try:
            nokey_di, nokey_di_res = render_di("di_nofilm_no_key", nokey_di_session)
        finally:
            host.call("close", {"session": nokey_di_session})
    finally:
        host.close()

    inp = reference_image()
    save_png(inp, os.path.join(OUTDIR, "input.png"))
    rows["input"] = stats(inp)

    shape_ok = inp.shape == direct.shape
    mean_delta = [round(float(rows["direct_default"]["mean"][c] - rows["input"]["mean"][c]), 3)
                  for c in range(3)]
    std_delta = round(float(rows["direct_default"]["std_all"] - rows["input"]["std_all"]), 3)
    p99_delta = round(float(rows["direct_default"]["p99"] - rows["input"]["p99"]), 3)
    rmse_to_input = rmse(inp, direct) if shape_ok else None
    direct_back_rmse = rmse(direct, direct_back)
    # DI export: identical raw 16-bit codes whether the session was direct or
    # not, and different from the canvas (it is a negative, not the source).
    di_equal = (di_direct.shape == di_control.shape and np.array_equal(di_direct, di_control))
    di_rmse_to_canvas = round(float(np.sqrt(np.mean(
        (di_direct.astype(np.float64) / 65535.0 - direct.astype(np.float64) / 255.0) ** 2))), 5)
    di_direct_cached = bool(di_direct_res.get("negative_was_cached", True))
    di_control_cached = bool(di_control_res.get("negative_was_cached", False))
    di_encoding = str(di_direct_res.get("di", {}).get("encoding", ""))

    # Old-client comparisons. The baselines were rendered by the host binary
    # from before the direct feature, same input and params. 0.59.0 must leave
    # every non-direct no-film render byte-identical to them.
    base_nofilm = None
    base_nofilm_off = None
    base_film = None
    if os.path.isfile(os.path.join(BASELINE, "nofilm_no_key.png")):
        base_nofilm = np.asarray(
            Image.open(os.path.join(BASELINE, "nofilm_no_key.png")).convert("RGB"),
            dtype=np.uint8)
        base_film = np.asarray(
            Image.open(os.path.join(BASELINE, "film_no_key.png")).convert("RGB"),
            dtype=np.uint8)
        if os.path.isfile(os.path.join(BASELINE, "nofilm_auto_exposure_off.png")):
            base_nofilm_off = np.asarray(
                Image.open(os.path.join(BASELINE, "nofilm_auto_exposure_off.png")).convert("RGB"),
                dtype=np.uint8)
    nofilm_unchanged = (base_nofilm is not None and np.array_equal(nokey_nofilm, base_nofilm))
    nofilm_off_unchanged = (base_nofilm_off is not None
                            and np.array_equal(nokey_nofilm_off, base_nofilm_off))
    film_unchanged = (base_film is not None and np.array_equal(nokey_film, base_film))
    nofilm_shift = (round(float(nokey_nofilm.mean() - base_nofilm.mean()), 3)
                    if base_nofilm is not None else None)
    direct_vs_nofilm_rmse = rmse(direct, nokey_nofilm)
    direct_vs_nofilm_mean = round(float(nokey_nofilm.mean() - direct.mean()), 3)

    # Pre-change DI baseline: raw 16-bit codes from a host built out of
    # `git archive HEAD`, same input and params without the key.
    legacy_direct_sha = (sha256_file(legacy_direct_path)
                         if os.path.isfile(legacy_direct_path) else None)
    legacy_control_sha = (sha256_file(legacy_control_path)
                          if os.path.isfile(legacy_control_path) else None)
    legacy_di_equal = (legacy_direct_sha is not None
                       and legacy_direct_sha == legacy_control_sha)
    base_di = None
    base_di_sha = None
    di_npz = os.path.join(BASELINE, "di_nondirect_rgba16.npz")
    if os.path.isfile(di_npz):
        with np.load(di_npz) as z:
            base_di = z["codes"]
            sha_value = z["sha256"].item()
            base_di_sha = sha_value.decode() if isinstance(sha_value, bytes) else str(sha_value)
    nokey_di_sha = hashlib.sha256(nokey_di.tobytes()).hexdigest()
    nokey_di_equal = (base_di is not None and base_di.shape == nokey_di.shape
                      and np.array_equal(base_di, nokey_di))
    nokey_di_maxabs = (int(np.abs(base_di.astype(np.int32) - nokey_di.astype(np.int32)).max())
                       if base_di is not None and base_di.shape == nokey_di.shape else None)

    checks = {
        "shape_matches_input": shape_ok,
        "channel_mean_abs_max_le_2": max(abs(v) for v in mean_delta) <= 2.0,
        "std_abs_diff_le_2": abs(std_delta) <= 2.0,
        "p99_abs_diff_le_3": abs(p99_delta) <= 3.0,
        "rmse_le_6": rmse_to_input is not None and rmse_to_input <= 6.0,
        "geometry_crop_applied": direct_geo.shape != direct.shape,
        "geometry_smaller_canvas": (
            direct_geo.shape[1] * direct_geo.shape[0]
            < direct.shape[1] * direct.shape[0]),
        "print_chain_mean_moves_with_exposure": (
            abs(rows["bypass_print_exposure_1.5"]["mean_all"]
                - rows["bypass_print_exposure_1.0"]["mean_all"]) >= 1.0),
        "direct_again_matches_first": direct_back_rmse <= 2.0,
        "di_same_with_and_without_direct_session": di_equal,
        "di_direct_session_negative_not_cached": not di_direct_cached,
        "di_default_session_negative_cached": di_control_cached,
        "di_encoding_cineon": di_encoding == "cineon",
        "di_differs_from_canvas": di_rmse_to_canvas > 0.02,
        # The app measures latitude from its default (direct) state, before it
        # turns `scene_latitude_active` on. A direct and a non-direct session
        # with every other parameter equal must measure the same medium.
        "scene_latitude_direct_equals_non_direct": (
            not lat_diff["structural"] and lat_diff["max"] <= 1e-9),
        # A regression that leaves the bypass on returns the +/-12 EV ramp
        # unchanged, i.e. a ~23.7-stop medium (measured pre-fix). Real media do
        # not span the probe's whole domain.
        "scene_latitude_not_passthrough_ramp": abs(lat_d_stops) < 20.0,
        # The baselines must not be compared with the binary that made them.
        "baseline_host_sha256_recorded": bool(meta.get("host_sha256")),
        "host_binary_differs_from_baseline": (
            bool(meta.get("host_sha256")) and host_sha != meta["host_sha256"]),
        "engine_source_differs_from_baseline": (
            bool(meta.get("engine_src_sha256")) and src_sha != meta["engine_src_sha256"]),
        # 0.59.0 must not change any non-direct no-film render.
        "nofilm_byte_identical_to_0582": nofilm_unchanged,
        "nofilm_ae_off_byte_identical_to_0582": nofilm_off_unchanged,
        "real_film_byte_identical_to_0582": film_unchanged,
        # And the raw 16-bit DI must equal a host built from git HEAD.
        "di_baseline_sha_recorded": base_di_sha is not None,
        # Recording the field is not enough: the baseline sha must equal the
        # non-direct DI rendered by this run. Both sides are full SHA-256
        # hexdigests over the same uint16 `codes` buffer (the npz writer hashes
        # `codes.tobytes()`), so there is no prefix/truncation mismatch.
        "di_baseline_sha_matches_current": (base_di_sha is not None
                                            and base_di_sha == nokey_di_sha),
        "di_nofilm_byte_identical_to_head": nokey_di_equal,
        # Whole-file TIFF byte comparison. Valid only because the TIFF
        # metadata has no volatile timestamp; if the writer ever stamps one,
        # compare only the pixel payload instead of the whole file.
        "legacy_export_di_same_with_and_without_direct": legacy_di_equal,
    }

    # Recording only, not an acceptance budget: the direct frame and the print
    # chain are two different tone curves, so a non-default print control makes
    # the picture shift tone (FR-206 known gap; direct vs the old no-film chain
    # was already RMSE 41.8 with its mean within 0.01 DN). The curve
    # calibration is a separate round.
    advisory = {
        "direct_vs_nofilm_rmse": direct_vs_nofilm_rmse,
        "direct_vs_nofilm_mean_delta_dn": direct_vs_nofilm_mean,
        "note": "print-tail tone curve vs direct; known FR-206 gap, not a budget",
    }

    out = {
        "backend": hello["backend"],
        "frames": rows,
        "direct_vs_input": {
            "shape_match": shape_ok,
            "channel_mean_delta": mean_delta,
            "std_delta": std_delta,
            "p99_delta": p99_delta,
            "rmse": rmse_to_input,
        },
        "geometry": {"direct_size": direct.shape[::-1],
                     "direct_geometry_size": direct_geo.shape[::-1]},
        "bypass_print_exposure": {
            "mean_1.0": rows["bypass_print_exposure_1.0"]["mean_all"],
            "mean_1.5": rows["bypass_print_exposure_1.5"]["mean_all"],
            "delta": round(rows["bypass_print_exposure_1.5"]["mean_all"]
                           - rows["bypass_print_exposure_1.0"]["mean_all"], 3),
            "rmse_to_direct": rmse(direct, bypass_pe10),
        },
        "direct_again_rmse_to_first": direct_back_rmse,
        "scene_latitude": {
            "direct": {
                "latitude_stops": lat_d_stops,
                "shadow_ev": lat_direct["medium"]["shadow_ev"],
                "highlight_ev": lat_direct["medium"]["highlight_ev"],
                "y_black": lat_direct["medium"]["y_black"],
                "y_white": lat_direct["medium"]["y_white"],
                "fit_valid": lat_direct["fit"]["valid"],
            },
            "non_direct": {
                "latitude_stops": lat_n_stops,
                "shadow_ev": lat_non_direct["medium"]["shadow_ev"],
                "highlight_ev": lat_non_direct["medium"]["highlight_ev"],
                "y_black": lat_non_direct["medium"]["y_black"],
                "y_white": lat_non_direct["medium"]["y_white"],
                "fit_valid": lat_non_direct["fit"]["valid"],
            },
            "max_numeric_diff": lat_diff["max"],
            "structural_mismatches": lat_diff["structural"],
            "tolerance": 1e-9,
        },
        "baseline_provenance": {
            "host_sha256_current": host_sha,
            "host_sha256_baseline": meta.get("host_sha256"),
            "engine_src_sha256_current": src_sha,
            "engine_src_sha256_baseline": meta.get("engine_src_sha256"),
            "engine_src_files": src_files,
        },
        "export_di_pre_change_baseline": {
            "sha256_head": base_di_sha,
            "sha256_current": nokey_di_sha,
            "byte_identical": nokey_di_equal,
            "max_abs_diff": nokey_di_maxabs,
            "shape": list(nokey_di.shape),
        },
        "legacy_export_di": {
            "direct_sha256": legacy_direct_sha,
            "control_sha256": legacy_control_sha,
            "byte_identical": legacy_di_equal,
        },
        "no_film_parity": {
            "metered_ev_no_film": nokey_ev,
            "metered_ev_film": film_ev,
            "mean_0_58_2": (round(float(base_nofilm.mean()), 3)
                            if base_nofilm is not None else None),
            "mean_0_59_0": round(float(nokey_nofilm.mean()), 3),
            "delta_dn": nofilm_shift,
            "byte_identical_to_0_58_2": nofilm_unchanged,
            "ae_off_byte_identical_to_0_58_2": nofilm_off_unchanged,
            "real_film_byte_identical_to_0_58_2": film_unchanged,
            "auto_exposure_off_mean_informational": round(float(nokey_nofilm_off.mean()), 3),
            "reconciliation": "qa_tmp/source_direct/recon/probe_ae.json",
        },
        "export_di": {
            "direct_session_negative_was_cached": di_direct_cached,
            "default_session_negative_was_cached": di_control_cached,
            "encoding": di_encoding,
            "frames_identical": di_equal,
            "rmse_to_canvas_normalised": di_rmse_to_canvas,
            "canvas": list(direct.shape[::-1]),
            "di": list(di_direct.shape[::-1]),
        },
        "checks": checks,
        "advisory": advisory,
        "all_pass": all(checks.values()),
    }
    with open(os.path.join(OUTDIR, "stats.json"), "w", encoding="utf-8") as f:
        json.dump(out, f, indent=2)
    print(json.dumps(out, indent=2))
    print("ALL PASS" if out["all_pass"] else "FAIL")
    return 0 if out["all_pass"] else 1


if __name__ == "__main__":
    sys.exit(main())
