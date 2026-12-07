#!/usr/bin/env python3
"""Black and white: the product's films (Tri-X 400, T-Max 100, Neopan 100 Acros II,
HP5 Plus) on Multigrade IV RC, and the lens's colour filter.
Needs only `build.sh dylib`.

    python3 engine/tests/bw_checks.py [--dylib path]

The profiles are the product's (`engine/resources_product/`) and nothing
installs them, so this overlays them on `engine/resources/` in a scratch
directory and points the engine there. Grain, glare and halation are off:
what is compared is the tone path. Against an engine from before
`camera_filter` the filter checks fail (`unknown parameter`).
"""
import argparse, json, os, sys, tempfile
from pathlib import Path
import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import spk_ctypes as spk  # noqa: E402

ENGINE = Path(__file__).resolve().parents[1]
PAPER = "ilford_multigrade_iv_rc"
# stock -> the host's edge text
FILMS = {"kodak_tri_x_400": "KODAK 400TX", "kodak_tmax_100": "KODAK 100TMX",
         "fujifilm_neopan_acros_100_ii": "FUJI 100 ACROS II", "ilford_hp5_plus_400": "ILFORD HP5 PLUS"}
QUIET = {"grain_active": False, "glare_active": False, "halation_active": False, "dir_couplers_active": False,
         "auto_exposure": False, "input_cctf_decoding": False, "input_color_space": "sRGB",
         "output_color_space": "sRGB", "output_cctf_encoding": True}
# linear sRGB patches: 18 % grey, a red, a green, a sky blue, a deep blue
PATCHES = {"grey": (.184, .184, .184), "red": (.45, .04, .03), "green": (.08, .25, .06), "sky": (.15, .28, .55),
           "blue": (.03, .05, .35)}
P = 64


def overlay(tmp, shaders=None):
    """engine/resources with the product's profiles laid over it, by symlink.

    Off Apple the engine renders through Vulkan and reads its SPIR-V from a
    `vulkan` directory beside the built library, which the source tree does
    not contain, so that directory is linked in when it exists.
    """
    res = Path(tmp) / "resources"
    (res / "profiles").mkdir(parents=True)
    for f in (ENGINE / "resources").iterdir():
        if f.name != "profiles":
            os.symlink(f, res / f.name)
    for d in (ENGINE / "resources" / "profiles", ENGINE / "resources_product" / "profiles"):
        for f in d.glob("*.json"):
            os.symlink(f, res / "profiles" / f.name)
    if shaders is not None and Path(shaders).is_dir():
        os.symlink(shaders, res / "vulkan")
    return res


def chart():
    img = np.zeros((P, P * len(PATCHES), 3), np.float32)
    for i, v in enumerate(PATCHES.values()):
        img[:, i * P:(i + 1) * P] = v
    return img


def ramp(stops):
    row = np.repeat(0.184 * 2.0 ** np.asarray(stops, float), P)
    return np.tile(row[None, :, None], (P, 1, 3)).astype(np.float32)


def render(e, img, extra):
    s = e.open(img, {**QUIET, "print_stock": PAPER, **extra})
    try:
        rgba, _ = s.render("full")
    finally:
        s.close()
    return rgba[..., :3].astype(np.float64) / 65535.0


def cells(v, n):
    return np.array([v[8:-8, i * P + 8:(i + 1) * P - 8].mean((0, 1)) for i in range(n)])


def density(enc):
    """Reflection density of an sRGB-encoded grey."""
    lin = np.where(enc <= 0.04045, enc / 12.92, ((enc + 0.055) / 1.055) ** 2.4)
    return -np.log10(np.maximum(lin, 1e-6))


def filter_density_checks(e, check, pack, film="kodak_tri_x_400"):
    """The lens filter's dye density: 0 is no filter, 1 is the nominal
    transmittance (the default), half sits between on a real patch.

    The density scales the filter's transmittance by optical density (`t^s`),
    so 0 must leave the light untouched and reproduce the no-filter frame,
    while 1 must reproduce a request that omits the parameter. Both ends are
    compared within a tolerance: on the host's software Vulkan (lavapipe) the
    measured difference is 0.000000, but a real device may differ across
    drivers, so the bound is 1e-4 rather than exact equality. The middle is
    held to moving the frame and to a monotonic order on the patch and channel
    it moves most.
    """
    names = list(PATCHES)
    none = render(e, chart(), {**pack("2", film), "camera_filter": ""})
    for f in ("w25", "w8"):
        base = {**pack("2", film), "camera_filter": f}
        r0 = render(e, chart(), {**base, "camera_filter_density": 0.0})
        r05 = render(e, chart(), {**base, "camera_filter_density": 0.5})
        r1 = render(e, chart(), {**base, "camera_filter_density": 1.0})
        rdef = render(e, chart(), base)

        d0 = np.abs(r0 - none).max()
        check(d0 <= 1e-4, f"{film}: {f} at density 0 is no filter", f"max abs diff {d0:.6f}")
        d1 = np.abs(r1 - rdef).max()
        check(d1 <= 1e-4, f"{film}: {f} at density 1 is the omitted default", f"max abs diff {d1:.6f}")

        lo = np.abs(r05 - r0)
        hi = np.abs(r05 - r1)
        check(lo.max() > 0 and hi.max() > 0, f"{film}: {f} at density 0.5 moves the frame",
              f"vs 0 mean {lo.mean():.5f} max {lo.max():.5f}; vs 1 mean {hi.mean():.5f} max {hi.max():.5f}")

        # The density must order the three renders on the patch/channel it
        # moves most; the direction is the measured one, not assumed.
        c0, c05, c1 = (cells(r, len(names)) for r in (r0, r05, r1))
        i, ch = np.unravel_index(np.abs(c1 - c0).argmax(), c0.shape)
        v = [float(c[i, ch]) for c in (c0, c05, c1)]
        ordered = v[0] < v[1] < v[2] or v[0] > v[1] > v[2]
        check(ordered, f"{film}: {f} density is monotonic from 0 through 0.5 to 1",
              f"{names[i]} ch{ch} {v[0]:.4f} -> {v[1]:.4f} -> {v[2]:.4f}")

    # Out of range and non-numeric values are refused by the delta schema.
    for value, token in ((2, "outside"), ("0.5", "expects")):
        try:
            render(e, chart(), {**pack("2", film), "camera_filter": "w25", "camera_filter_density": value})
            check(False, f"camera_filter_density {value!r} is refused", "no error")
        except spk.EngineError as ex:
            text = str(ex)
            check("camera_filter_density" in text and token in text,
                  f"camera_filter_density {value!r} is refused", text[:100])


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dylib", type=Path, default=None)
    a = ap.parse_args()
    grades = json.loads((ENGINE / "resources_product" / "paper_grades.json").read_text())["grades"]
    pack = lambda g, film: {"film_stock": film, "c_filter_neutral": 0.0, **grades[g]}
    # A colour negative has no Multigrade grades: it prints on a colour paper,
    # so the grade argument is ignored to keep the signature the same.
    color_pack = lambda g, film: {"film_stock": film, "print_stock": "kodak_portra_endura", "c_filter_neutral": 0.0}
    fails = 0

    def check(ok, what, detail=""):
        nonlocal fails
        print(("PASS " if ok else "FAIL ") + what + (" -- " + detail if detail else ""))
        fails += 0 if ok else 1

    library = spk.resolve_library(a.dylib)
    shaders = Path(library).parent / "resources" / "vulkan"
    with tempfile.TemporaryDirectory() as tmp, spk.Engine(
            library=library, resources=overlay(tmp, shaders)) as e:
        for film in FILMS:
            names = list(PATCHES)
            base = cells(render(e, chart(), pack("2", film)), len(names))
            g = dict(zip(names, base[:, 1]))

            # 1. the print is a silver print: no colour anywhere on the chart
            spread = np.abs(base - base[:, 1:2]).max()
            check(spread < 2e-3, f"{film}: a print on Multigrade is neutral", f"largest channel spread {spread:.5f}")

            # 2. filter 2 lands mid-grey without tuning. The output stage lifts the
            #    paper's white, so the displayed density of the sheet's mid-grey is
            #    a band, not a point.
            d_mid = density(g["grey"])
            check(0.55 < d_mid < 0.95, f"{film}: filter 2 prints 18 % grey as a mid-grey", f"displayed density {d_mid:.3f}")

            # 3. grade is contrast: the same seven-stop ramp spans more print
            #    density through a harder filter, and the grades come out in order.
            spans = {}
            for k in ("00", "2", "5"):
                r = cells(render(e, ramp(np.arange(-3, 3.01, 1.0)), pack(k, film)), 7)[:, 1]
                spans[k] = float(density(r[0]) - density(r[-1]))
            check(spans["00"] < spans["2"] < spans["5"] and spans["5"] > 1.3 * spans["00"],
                  f"{film}: a harder Multigrade filter prints more contrast", str({k: round(v, 3) for k, v in spans.items()}))

            # 4. the lens's filter: the factor is given, and colours move the way
            #    the glass says.
            red = dict(zip(names, cells(render(e, chart(), {**pack("2", film), "camera_filter": "w25"}), len(names))[:, 1]))
            blue = dict(zip(names, cells(render(e, chart(), {**pack("2", film), "camera_filter": "w47"}), len(names))[:, 1]))
            check(abs(red["grey"] - g["grey"]) < 0.01 and abs(blue["grey"] - g["grey"]) < 0.01,
                  f"{film}: a filter leaves 18 % grey where it was", f"none {g['grey']:.4f}, w25 {red['grey']:.4f}, w47 {blue['grey']:.4f}")
            check(red["red"] > g["red"] + 0.05 and red["sky"] < g["sky"] - 0.05 and red["blue"] < g["blue"] - 0.05,
                  f"{film}: a red filter lightens red and darkens sky and blue",
                  f"red {g['red']:.3f}->{red['red']:.3f}, sky {g['sky']:.3f}->{red['sky']:.3f}, blue {g['blue']:.3f}->{red['blue']:.3f}")
            check(blue["blue"] > g["blue"] + 0.05 and blue["red"] < g["red"] - 0.05,
                  f"{film}: a blue filter lightens blue and darkens red",
                  f"blue {g['blue']:.3f}->{blue['blue']:.3f}, red {g['red']:.3f}->{blue['red']:.3f}")
            # 5. the film's edge never passes the lens, carries no DX bars, and is
            #    grey: a 135 negative scan with and without the red filter.
            rng = np.random.default_rng(1)
            y, x = np.mgrid[0:400, 0:600]
            pic = (0.05 + 0.5 * (x / 600)[..., None] * np.array([1.0, 0.6, 0.2]) + 0.2 * (y / 400)[..., None]).astype(np.float32)
            edge = {"film_stock": film, "scan_film": True, "overscan_active": True, "overscan_format": "135", "overscan_edge_text": FILMS[film],
                    "overscan_frame_number": 15, "overscan_camera_seed": 3, "overscan_frame_seed": 5}
            a0 = render(e, pic, edge)
            a1 = render(e, pic, {**edge, "camera_filter": "w25"})
            d = np.abs(a0 - a1).max(2)
            h = d.shape[0]
            band = max(4, int(h * 0.045))               # the rebates run along the top and bottom of a landscape frame
            rebate = max(d[:band].max(), d[-band:].max())
            middle = d[h // 3:2 * h // 3, d.shape[1] // 3:2 * d.shape[1] // 3].mean()
            # the band must be rebate with the edge print in it, or the check proves nothing
            inked = float(min(a0[:band, :, 1].std(), a0[-band:, :, 1].std()))
            check(rebate < 0.01 and middle > 0.02 and inked > 0.02, f"{film}: the filter shapes the picture and not the film's edge",
                  f"rebate max {rebate:.4f}, picture mean {middle:.4f}, edge print std {inked:.3f}")
            check(np.abs(a0 - a0[..., 1:2]).max() < 0.01, f"{film}: the negative and its rebate are grey",
                  f"largest channel spread {np.abs(a0 - a0[..., 1:2]).max():.4f}")
        try:
            render(e, chart(), {**pack("2", "kodak_tri_x_400"), "camera_filter": "w99"})
            check(False, "an unknown filter is refused")
        except spk.EngineError as ex:
            check("camera_filter" in str(ex), "an unknown filter is refused", str(ex)[:60])


        # 6. the lens filter's dye density: 0 is no filter, 1 is the default,
        #    and half scales the transmittance in optical density. It applies to
        #    the tone path, so a black-and-white film on Multigrade and a colour
        #    negative on colour paper are both exercised.
        filter_density_checks(e, check, pack)
        filter_density_checks(e, check, color_pack, "kodak_portra_400")

        # 7. HP5 Plus carries a DX code, turned half a turn against Kodak's: it
        #    reads back with the print turned, and not as it lies. Tri-X prints none.
        from overscan_checks import decode_dx, frame
        img, px = frame(1200, 800), 36.25 / 1200

        def edge_print(film):
            s = e.open(img, {"film_stock": film, "print_stock": PAPER, **pack("2", film), "grain_active": False,
                             "glare_active": False, "auto_exposure": False, "overscan_active": True,
                             "overscan_format": "135", "overscan_edge_text": FILMS[film], "overscan_frame_number": 12})
            try:
                return s.render("live")[0]
            finally:
                s.close()
        hp = edge_print("ilford_hp5_plus_400")
        dx = decode_dx(hp[::-1, ::-1], px)
        check(dx is not None and dx[0] == 1753 and dx[3] and dx[1] in (11, 12, 13),
              "HP5 Plus's DX code reads back turned (1753 = 109/9, this frame's number, good parity)", str(dx))
        check(decode_dx(hp, px) is None, "and not the way Kodak's lies")
        check(decode_dx(edge_print("kodak_tri_x_400"), px) is None and decode_dx(edge_print("kodak_tmax_100"), px) is None,
              "Tri-X and T-Max print no DX bars")

    print(f"{fails} failure(s)")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
