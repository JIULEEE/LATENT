#!/usr/bin/env python3
"""Host-protocol end-to-end check for the A2 keystone keys.

Renders through the real host engine (Vulkan path) and checks:
  * the eight keys at their identity defaults are a byte-exact no-op
    (`sha256` equal to the same session without the keys);
  * a corner dragged 10% inward changes the pixels but not the frame size;
  * wrapping that warp in an inset `geometry_crop_*` renders a smaller frame.

Run with the freshly built binary:

    python engine-ohos/tests/keystone_geometry/e2e_host.py

To compare against a pre-change build (the hard acceptance: "8 keys all 0 ->
output byte-identical to before"), point --exe/--resources at a preserved copy:

    python engine-ohos/tests/keystone_geometry/e2e_host.py \
        --exe <pre-change>/spektralab-host.exe --resources <pre-change>/resources \
        --baseline-sha <path/to/baseline.json>

The first run writes the baseline hashes to `--baseline-sha` (only with
`--write-baseline`), later runs compare against it.
"""
import argparse
import hashlib
import json
import os
import struct
import subprocess
import sys
import threading

import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
DEFAULT_EXE = os.path.join(ROOT, "engine-ohos", "build", "host-film", "host", "spektralab-host.exe")
DEFAULT_RESOURCES = os.path.join(ROOT, "engine-ohos", "build", "host-film", "resources")
DEFAULT_INPUT = os.path.join(ROOT, "app", "entry", "src", "main", "resources", "rawfile",
                             "sample", "default_scene.jpg")

IDENTITY = {
    "geometry_keystone_tl_x": 0.0, "geometry_keystone_tl_y": 0.0,
    "geometry_keystone_tr_x": 1.0, "geometry_keystone_tr_y": 0.0,
    "geometry_keystone_br_x": 1.0, "geometry_keystone_br_y": 1.0,
    "geometry_keystone_bl_x": 0.0, "geometry_keystone_bl_y": 1.0,
}


class Host:
    def __init__(self, exe, resources):
        self.proc = subprocess.Popen([exe, "--resources", resources, "--log-level", "error"],
                                     stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     stderr=subprocess.PIPE)
        self.next_id = 1
        self._err = []
        threading.Thread(target=self._drain, daemon=True).start()

    def _drain(self):
        for raw in self.proc.stderr:
            self._err.append(raw.decode("utf-8", "replace").rstrip())

    def _write(self, obj, payload=b""):
        head = json.dumps(obj, separators=(",", ":")).encode()
        self.proc.stdin.write(struct.pack("<II", len(head), len(payload)) + head + payload)
        self.proc.stdin.flush()

    def _read_exact(self, n):
        buf = b""
        while len(buf) < n:
            chunk = self.proc.stdout.read(n - len(buf))
            if not chunk:
                raise RuntimeError("host stdout closed: " + "\n".join(self._err[-5:]))
            buf += chunk
        return buf

    def call(self, method, params=None, payload=b""):
        rid = self.next_id
        self.next_id += 1
        self._write({"id": rid, "method": method, "params": params or {}}, payload)
        h, p = struct.unpack("<II", self._read_exact(8))
        header = json.loads(self._read_exact(h).decode())
        body = self._read_exact(p) if p else b""
        if not header.get("ok"):
            raise RuntimeError("%s failed: %s" % (method, header.get("error")))
        return header["result"], body

    def close(self):
        try:
            self.call("shutdown")
        except Exception:
            pass
        try:
            self.proc.wait(timeout=10)
        except Exception:
            self.proc.kill()


def render(host, path, delta, crop=None, outdir=None, name=None):
    params = {
        "input_color_space": "sRGB",
        "output_color_space": "sRGB",
        "film_bypass": True,
        "preview_long_edge": 1600,
    }
    if crop:
        params.update(crop)
    params.update(delta)
    opened, _ = host.call("open", {"path": path, "params": params})
    session = opened["session"]
    try:
        result, body = host.call("render", {"session": session, "tier": "full",
                                            "format": "rgba8", "display": "srgb"})
    finally:
        host.call("close", {"session": session})
    w, h = int(result["image"]["width"]), int(result["image"]["height"])
    expected = w * h * 4
    if len(body) != expected:
        raise RuntimeError("render body %d != %d bytes for %dx%d" % (len(body), expected, w, h))
    if outdir and name:
        rgba = np.frombuffer(body, dtype=np.uint8).reshape(h, w, 4)
        np.save(os.path.join(outdir, name + ".npy"), rgba)
    return w, h, hashlib.sha256(body).hexdigest()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--exe", default=DEFAULT_EXE)
    ap.add_argument("--resources", default=DEFAULT_RESOURCES)
    ap.add_argument("--input", default=DEFAULT_INPUT)
    ap.add_argument("--outdir", default=os.path.join(ROOT, "qa_tmp", "keystone_geometry"))
    ap.add_argument("--baseline", default=None, help="json with pre-change identity hashes")
    ap.add_argument("--write-baseline", action="store_true")
    args = ap.parse_args()

    os.makedirs(args.outdir, exist_ok=True)
    host = Host(args.exe, args.resources)
    hello, _ = host.call("hello")
    print("backend:", hello["backend"].get("device_name", hello["backend"]))

    rows = []
    try:
        base = render(host, args.input, {}, outdir=args.outdir, name="identity_base")
        explicit = render(host, args.input, IDENTITY, outdir=args.outdir, name="identity_explicit")
        corner = render(host, args.input, {"geometry_keystone_tr_x": 0.90},
                        outdir=args.outdir, name="corner_tr_inward")
        warped_crop = render(host, args.input, {"geometry_keystone_tr_x": 0.90},
                             crop={"geometry_crop_x": 0.1, "geometry_crop_y": 0.1,
                                   "geometry_crop_w": 0.8, "geometry_crop_h": 0.8},
                             outdir=args.outdir, name="corner_tr_crop")
    finally:
        host.close()

    rows.append(("identity (no keystone keys)", base))
    rows.append(("identity (8 keys at defaults)", explicit))
    rows.append(("tr_x = 0.90, full crop", corner))
    rows.append(("tr_x = 0.90, crop 0.1..0.9", warped_crop))

    failures = 0
    if explicit[2] != base[2]:
        print("FAIL: explicit identity defaults are not byte-identical to the baseline")
        failures += 1
    if (corner[0], corner[1]) != (base[0], base[1]):
        print("FAIL: keystone changed the output size")
        failures += 1
    if corner[2] == base[2]:
        print("FAIL: tr_x = 0.90 did not change the image")
        failures += 1
    if warped_crop[0] >= base[0] or warped_crop[1] >= base[1]:
        print("FAIL: inset crop did not shrink the frame")
        failures += 1

    if args.baseline:
        with open(args.baseline) as f:
            want = json.load(f)
        got = base[2]
        if got != want["identity_sha256"]:
            print("FAIL: identity sha256 %s != pre-change %s" % (got, want["identity_sha256"]))
            failures += 1
        else:
            print("OK: identity matches the pre-change baseline")
    if args.write_baseline:
        with open(os.path.join(args.outdir, "baseline.json"), "w") as f:
            json.dump({"identity_sha256": base[2], "width": base[0], "height": base[1],
                       "input": os.path.abspath(args.input)}, f, indent=2)

    print("%-32s %12s %10s" % ("case", "size", "sha256"))
    for name, (w, h, sha) in rows:
        print("%-32s %5dx%-6d %10s" % (name, w, h, sha[:16]))
    print("artifacts:", args.outdir)
    if failures:
        print("FAILED: %d check(s)" % failures)
        return 1
    print("OK: keystone end-to-end checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
