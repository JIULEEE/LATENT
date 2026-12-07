#!/usr/bin/env python3
"""Render the official preset covers with the host engine, then apply the
app's exact grade kernel (grade_kernel.h) and write 320px JPEGs.

The host renders RGBA16 through the real film/print pipeline; `apply_grade`
then replays `grade_kernel.h` (the same code the ArkUI preview uses) so the
cover matches what the editor shows. Output goes to
`app/entry/src/main/resources/rawfile/presets/covers/<id>.jpg`.

Covers are committed to the repo, so a normal build never needs to run this.
"""
import argparse
import json
import os
import re
import struct
import subprocess
import sys

import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
DEFAULT_HOST = os.path.join(ROOT, "engine-ohos", "build", "host-film", "host", "spektralab-host.exe")
DEFAULT_RESOURCES = os.path.join(ROOT, "app", "entry", "src", "main", "resources", "rawfile", "spk")
FALLBACK_RESOURCES = os.path.join(ROOT, "qa_tmp", "hostres")
SAMPLE = os.path.join(ROOT, "app", "entry", "src", "main", "resources", "rawfile", "sample", "default_scene.jpg")
OUTDIR = os.path.join(ROOT, "app", "entry", "src", "main", "resources", "rawfile", "presets", "covers")
OFFICIAL = os.path.join(ROOT, "app", "entry", "src", "main", "resources", "rawfile", "presets", "official.json")
DEFAULT_GRADE = os.path.join(ROOT, "engine-ohos", "tmp", "preset-covers", "apply_grade.exe")
DEFAULT_TMP = os.path.join(ROOT, "engine-ohos", "tmp", "preset-covers")
FRAME_PARAMS = os.path.join(ROOT, "app", "entry", "src", "main", "ets", "model", "frameParams.ets")
SOURCE_EDGE = 320
PREVIEW_PARAM_LONG_EDGE = 800

# Fallback table from design/FRAME_FORMATS. The regex reader below wins when
# frameParams.ets is present (it also keeps up if a ratio is corrected).
FRAME_RATIO_TABLE = {
    "135": 1.492,
    "135_half": 0.75,
    "120_645": 1.349,
    "120_6x6": 1.0,
    "120_6x7": 1.241,
    "120_6x8": 1.357,
    "120_6x9": 1.5,
    "135_xpan": 2.708,
    "120_6x12": 2.0,
    "120_6x17": 3.0,
    "4x5": 1.25,
    "8x10": 1.25,
}
PAIR_LANDSCAPE_RATIO = 37.0 / 24.0


def parse_args():
    ap = argparse.ArgumentParser(description="Render official preset covers")
    ap.add_argument("--resources", default=None,
                    help="engine resources dir (default: rawfile/spk, then qa_tmp/hostres)")
    ap.add_argument("--host", default=DEFAULT_HOST, help="spektralab-host executable")
    ap.add_argument("--grade", default=DEFAULT_GRADE, help="apply_grade executable")
    ap.add_argument("--sample", default=SAMPLE, help="input sample image")
    ap.add_argument("--out", default=OUTDIR, help="cover output directory")
    ap.add_argument("--tmp", default=DEFAULT_TMP, help="scratch directory")
    ap.add_argument("--only", default=None,
                    help="comma-separated preset ids (default: all in official.json)")
    return ap.parse_args()


def load_frame_ratios():
    """Read id/ratio from FRAME_FORMATS in frameParams.ets when possible."""
    ratios = {}
    try:
        text = open(FRAME_PARAMS, encoding="utf-8").read()
    except OSError:
        return ratios
    pattern = re.compile(
        r"\{\s*id:\s*'([^']+)'[^}]*?acrossMm:\s*([\d.]+)[^}]*?"
        r"alongMm:\s*([\d.]+)[^}]*?ratio:\s*([\d.]+)", re.S)
    for m in pattern.finditer(text):
        fid, _across, _along, ratio = m.group(1), m.group(2), m.group(3), m.group(4)
        ratios[fid] = float(ratio)
    return ratios


def crop_ratio(frame_id, frame, parsed):
    """Width/height of the gate the engine will validate.

    135_half in pair mode is the whole 37 x 24 mm pair (PAIR_LANDSCAPE_RATIO); single
    half-frame is 24 x 18 = 0.75.
    """
    if frame_id == "135_half" and frame.get("overscan_pair"):
        return PAIR_LANDSCAPE_RATIO
    if frame_id in parsed:
        return parsed[frame_id]
    return FRAME_RATIO_TABLE.get(frame_id, 0.0)


class Host:
    def __init__(self, host, resources):
        self.resources = resources
        env = dict(os.environ)
        env["PATH"] = "C:/msys64/mingw64/bin;" + env.get("PATH", "")
        self.p = subprocess.Popen([host, "--resources", resources, "--log-level", "error"],
                                  stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=subprocess.DEVNULL, env=env)
        self.i = 1

    def call(self, m, params=None, payload=b""):
        rid = self.i
        self.i += 1
        h = json.dumps({"id": rid, "method": m, "params": params or {}}, separators=(",", ":")).encode()
        self.p.stdin.write(struct.pack("<II", len(h), len(payload)) + h + payload)
        self.p.stdin.flush()

        def rd(n):
            b = b""
            while len(b) < n:
                c = self.p.stdout.read(n - len(b))
                if not c:
                    raise RuntimeError("host closed")
                b += c
            return b

        hl, pl = struct.unpack("<II", rd(8))
        hd = json.loads(rd(hl))
        body = rd(pl) if pl else b""
        if not hd.get("ok"):
            raise RuntimeError(m + ": " + str(hd.get("error")))
        return hd["result"], body

    def close(self):
        try:
            self.call("shutdown")
        except Exception:
            pass
        try:
            self.p.wait(timeout=10)
        except Exception:
            self.p.kill()


def pick_host(args):
    """Start the host against resources candidates; prefer rawfile/spk.

    print_lut_catalog touches the resource tree, so a wrong/missing resources
    directory fails here instead of halfway through the render loop.
    """
    candidates = []
    if args.resources:
        candidates.append(args.resources)
    else:
        candidates.extend([DEFAULT_RESOURCES, FALLBACK_RESOURCES])
    errors = []
    for res in candidates:
        if not os.path.isdir(res):
            errors.append("%s (missing)" % res)
            continue
        try:
            host = Host(args.host, res)
            host.call("print_lut_catalog")
        except Exception as e:
            errors.append("%s (%s)" % (res, e))
            try:
                host.close()
            except Exception:
                pass
            continue
        print("resources:", res)
        return host
    raise SystemExit("host did not start with any resources dir: " + "; ".join(errors))


def profile_is_positive(resources, film_id):
    path = os.path.join(resources, "profiles", film_id + ".json")
    try:
        info = json.load(open(path, encoding="utf-8")).get("info") or {}
        return info.get("type") == "positive"
    except (OSError, ValueError):
        return False


def flatten(body):
    out = {}
    for k, v in body.items():
        if k in ("schema", "filmId", "paperId", "grade", "lgg", "curves", "hsl", "frame", "print", "shoot"):
            continue
        out[k] = v
    for sub in ("print", "shoot", "frame"):
        if isinstance(body.get(sub), dict):
            out.update(body[sub])
    return out


def csv(values):
    return ",".join(str(float(v)) for v in values)


def grade_arrays(body):
    g = body.get("grade") or {}
    gr = [g.get("temperature", 0), g.get("tint", 0), g.get("contrast", 0),
          g.get("brightness", 0), g.get("saturation", 0), g.get("vibrance", 0)]
    l = body.get("lgg") or {}
    lg = [l.get("liftR", 0), l.get("liftG", 0), l.get("liftB", 0),
          l.get("gammaR", 1), l.get("gammaG", 1), l.get("gammaB", 1),
          l.get("gainR", 1), l.get("gainG", 1), l.get("gainB", 1)]
    c = body.get("curves") or {}
    neutral = [0, 0.25, 0.5, 0.75, 1]
    cu = []
    for ch in ("rgb", "r", "g", "b"):
        arr = c.get(ch) or neutral
        cu.extend(arr[:5] if len(arr) >= 5 else neutral)
    hs = []
    bands = (body.get("hsl") or {}).get("bands") or []
    for i in range(8):
        b = bands[i] if i < len(bands) else {}
        hs.extend([b.get("hue", 0), b.get("sat", 0), b.get("lum", 0)])
    return gr, lg, cu, hs


def prepare_for_frame(preset, src_png, parsed):
    body = preset.get("body") or {}
    frame = body.get("frame") or {}
    if not frame.get("overscan_active"):
        return Image.open(src_png).convert("RGB")
    ratio = crop_ratio(frame.get("overscan_format", "135"), frame, parsed)
    if ratio <= 0:
        return Image.open(src_png).convert("RGB")
    img = Image.open(src_png).convert("RGB")
    w, h = img.size
    cw, ch = w, round(w / ratio)
    if ch > h:
        ch, cw = h, round(h * ratio)
    cw -= cw % 2
    ch -= ch % 2
    x0 = (w - cw) // 2
    y0 = (h - ch) // 2
    return img.crop((x0, y0, x0 + cw, y0 + ch))


def write_raw(path, rgba16, w, h, stride):
    with open(path, "wb") as f:
        f.write(struct.pack("<III", w, h, stride))
        f.write(rgba16.tobytes())


def main():
    args = parse_args()
    if not os.path.isdir(args.tmp):
        os.makedirs(args.tmp, exist_ok=True)
    if not os.path.isdir(args.out):
        os.makedirs(args.out, exist_ok=True)
    if not os.path.isfile(args.grade):
        raise SystemExit(
            "apply_grade not found: %s\ncompile it first (see README.md in this directory)" % args.grade)

    presets = json.load(open(OFFICIAL, encoding="utf-8"))
    if args.only:
        wanted = [s.strip() for s in args.only.split(",") if s.strip()]
        known = {p["id"] for p in presets}
        missing = [w for w in wanted if w not in known]
        if missing:
            raise SystemExit("unknown preset id(s): " + ", ".join(missing))
        presets = [p for p in presets if p["id"] in wanted]

    parsed = load_frame_ratios()
    if parsed:
        print("frame ratios from frameParams.ets:", len(parsed))

    # 320px source (the app downscales the sample before opening; engine min is 800).
    im = Image.open(args.sample).convert("RGB")
    scale = SOURCE_EDGE / max(im.size)
    if scale < 1:
        im = im.resize((max(1, round(im.width * scale)), max(1, round(im.height * scale))), Image.LANCZOS)
    src_png = os.path.join(args.tmp, "source.png")
    im.save(src_png)

    host = pick_host(args)
    results = []
    fallbacks = []
    try:
        for preset in presets:
            pid = preset["id"]
            body = preset["body"]
            prepared = prepare_for_frame(preset, src_png, parsed)
            inp = os.path.join(args.tmp, pid + "_in.png")
            prepared.save(inp)
            if body["filmId"] == "none":
                # 「无胶片」不是真实的 profile：引擎仍要求 film_stock 是一支真实卷，
                # 再用 film_bypass=true 旁路负片成像链（App 侧也是发 portra_400 +
                # film_bypass，见 presetPreviewService.ets）。scan_film 必须关。
                base = {"input_color_space": "sRGB", "output_color_space": "sRGB",
                        "film_stock": "kodak_portra_400", "print_stock": body["paperId"],
                        "preview_long_edge": PREVIEW_PARAM_LONG_EDGE,
                        "scan_film": False, "film_bypass": True}
            else:
                base = {"input_color_space": "sRGB", "output_color_space": "sRGB",
                        "film_stock": body["filmId"], "print_stock": body["paperId"],
                        "preview_long_edge": PREVIEW_PARAM_LONG_EDGE,
                        "scan_film": profile_is_positive(host.resources, body["filmId"])}
            try:
                opened, _ = host.call("open", {"path": inp, "params": base})
                sess = opened["session"]
                host.call("set_params", {"session": sess, "delta": flatten(body)})
                res, payload = host.call("render", {"session": sess, "tier": "live",
                                                    "format": "rgba16", "display": "srgb"})
                w, h = res["image"]["width"], res["image"]["height"]
                stride = res["image"]["row_bytes"] // 8
                rgba16 = np.frombuffer(payload, dtype=np.uint16).reshape(h, stride, 4)
                raw = os.path.join(args.tmp, pid + ".raw")
                write_raw(raw, rgba16, w, h, stride)
                gr, lg, cu, hs = grade_arrays(body)
                out = os.path.join(args.out, pid + ".jpg")
                subprocess.run([args.grade, raw, out, csv(gr), csv(lg), csv(cu), csv(hs)], check=True,
                               stdout=subprocess.DEVNULL)
                # guarantee long edge 320 and <=60KB
                im2 = Image.open(out).convert("RGB")
                s = SOURCE_EDGE / max(im2.size)
                if round(max(im2.size) * s) != max(im2.size):
                    im2 = im2.resize((max(1, round(im2.width * s)), max(1, round(im2.height * s))), Image.LANCZOS)
                q = 85
                while True:
                    im2.save(out, "JPEG", quality=q, optimize=True)
                    if os.path.getsize(out) <= 60 * 1024 or q <= 45:
                        break
                    q -= 5
                results.append((pid, "render", im2.width, im2.height, os.path.getsize(out)))
                host.call("close", {"session": sess})
            except Exception as e:
                print("FALLBACK", pid, e, file=sys.stderr)
                fallbacks.append(pid)
                out = os.path.join(args.out, pid + ".jpg")
                fallback = prepared.copy()
                s = SOURCE_EDGE / max(fallback.size)
                if round(max(fallback.size) * s) != max(fallback.size):
                    fallback = fallback.resize((max(1, round(fallback.width * s)), max(1, round(fallback.height * s))), Image.LANCZOS)
                fallback.save(out, "JPEG", quality=82, optimize=True)
                results.append((pid, "fallback", fallback.width, fallback.height, os.path.getsize(out)))
    finally:
        host.close()

    for r in results:
        print("%-32s %-8s %4dx%-4d %6d bytes" % r)
    if fallbacks:
        raise SystemExit("rendered with fallback: " + ", ".join(fallbacks))


if __name__ == "__main__":
    main()
