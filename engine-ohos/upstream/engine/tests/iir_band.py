"""RFC-020 §9 step 6, the R half: the IIR is banded by **warming** it (S4).

The F half (`strip_fir.py`) proved that a FIR stage can be cut, because a FIR
kernel reaches exactly `R` rows. The recurrence in `spk_iir_df_acc.comp` reaches
every row: `v[i] = B x[i] + B1 v[i-1] + B2 v[i-2] + B3 v[i-3]`. Two ways to cut
that were on the table:

  * **carry the state** across the boundary -- a plane of `w x 3 x 4` floats per
    boundary, and a kernel that accepts an initial state;
  * **warm the filter up** -- hand the band `W` rows of context either side,
    let its own first and last rows clamp to that context (which is what the
    kernel already does to the whole plane's edges), and compute only the
    band's rows.

This probe exists to show the second is enough and the first is not needed,
because that is a claim about *where the error is* and not about effort:

    the forward recurrence runs top-down and reads rows already computed, so a
    band with no context above is wrong in its first rows; the backward
    recurrence runs bottom-up and reads rows the band does not have at all, so
    it is wrong in its last rows. **Carrying the forward state fixes the first
    and nothing else** -- the backward pass's clamp is the binding error, and it
    is exactly as wrong with a carried forward state as without one. Measured:
    the two builds' errors are identical to the last digit at every warm-up the
    model was asked for (`s4_proto.py`, kept out of the repo; the numbers are in
    `测试报告` §2). So the second column of that table is the
    whole justification for not shipping a carry plane.

What is left is the number: **how many rows is enough**. `Blur::iir_warmup`
derives it from the homogeneous recurrence, and this probe checks that
derivation two other ways -- the dominant root of the characteristic cubic, and
the engine's own reported `warmup` -- and then measures what the rows buy.

Two facts make the measurement possible rather than decorative:

  * `render()` hands back the **16-bit** plane, so the difference between a
    whole render and a striped one is visible *before* the 8-bit quantiser can
    hide it. The acceptance is 8-bit equality; the 16-bit number is what says
    how much margin there is.
  * the sigmas are reachable from the wire on the print side
    (`scanner_lens_blur`, in pixels) and through `lens_blur_um` on the film
    side, so each run is *made* to take the IIR branch rather than hoped to.
    At the shipped settings on a small frame every sigma is a fraction of a
    pixel, and a gate that runs there tests the plumbing and none of the
    arithmetic -- the mistake that let `boost` be striped for a whole step.
"""
from __future__ import annotations

import argparse
import ctypes
import hashlib
import math
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import spk_ctypes  # noqa: E402
import iir_warmup_route as route  # noqa: E402
from pool_invariants import frame  # noqa: E402
from strip_fir import HALATION, DIR_COUPLERS, SURROGATE, TRUNCATE, ripple_frame  # noqa: E402,F401

KSMALL = 3.0          # `numeric.hpp`'s `kSmallSigmaMax`
EPS = 1e-6            # `Blur::kIirWarmupEps`
CAP = 512             # `Blur::kIirWarmupMaxRows`
UNSHARP_SIGMA_PX = 0.7
NEUTRAL = {"grain_active": False, "glare_active": False, "auto_exposure": False}


def fir_radius(sigma: float) -> float:
    """`gaussian_kernel_1d`'s radius: 0 for a sigma that is not FIR."""
    if not 0.0 < sigma < KSMALL:
        return 0
    return int(TRUNCATE * sigma + 0.5)


def demand_flat(sigmas: list[float]) -> dict:
    """`Blur::demand` over one blur's channels, as a mixture's components.

    A mixture's components are *alternatives* -- `G1 + G2 + ...` of one input --
    so `Blur::merge` takes the widest halo and the widest warm-up separately,
    and the two need not come from the same component: a FIR component can be
    the widest in rows while an IIR component is the one that needs warming. That
    is exactly the halation bounce list, where `k = 1` is FIR at 9 rows and
    `k = 3` is IIR needing 69 -- and taking the max of the *sigmas* first, as the
    first version of this file did, reports 0 rows of halo for the bounce blur
    and is wrong by the whole thing.
    """
    halo = 0
    warm = 0
    want = 0          # the widest warm-up any component asked for, carried or not
    carried = False
    for sigma in sigmas:
        if not sigma > 0.0:
            continue
        if sigma < KSMALL:
            halo = max(halo, int(fir_radius(sigma)))
            continue
        w = route.warmup(sigma, EPS, CAP)
        want = max(want, w)
        if w >= CAP:
            carried = True
            continue
        halo = max(halo, w)
        warm = max(warm, w)
    return {"halo": halo, "warm": warm, "want": want, "carried": carried}


def add(a: dict, b: dict) -> dict:
    """Sequence: `G_b(G_a(x))` reads both halos and both warm-ups."""
    return {"halo": a["halo"] + b["halo"], "warm": a["warm"] + b["warm"],
            "want": a.get("want", a["warm"]) + b.get("want", b["warm"]),
            "carried": a["carried"] or b["carried"]}


def film_demands(long_edge: int, lens_blur_um: float) -> dict:
    """`film_blurs`, `film_couplers` and `print_scan_finish`, from parameters.

    Mirrors `halation_blurs()` / `dir_coupler_diffusion()`: each blur is the flat
    list of every component's channel sigmas, and the three halation blurs are
    summed because `node_halation` runs them in sequence.
    """
    pitch = 35.0 * 1000.0 / long_edge
    lens = [lens_blur_um / pitch] * 3
    scatter = [c / pitch for c in HALATION["scatter_core_um"]] +               [t / pitch * ratio for t in HALATION["scatter_tail_um"] for ratio in SURROGATE]
    bounces = [HALATION["halation_first_sigma_um"][c] / pitch * k ** 0.5
               for k in range(1, HALATION["halation_n_bounces"] + 1) for c in range(3)]
    couplers = [DIR_COUPLERS["diffusion_size_um"] / pitch] * 3 +                [DIR_COUPLERS["diffusion_tail_um"] / pitch * ratio for ratio in SURROGATE] * 3
    blurs = add(add(demand_flat(lens), demand_flat(scatter)), demand_flat(bounces))
    return {"film_blurs": blurs, "film_couplers": demand_flat(couplers),
            "print_scan_finish": add(demand_flat([UNSHARP_SIGMA_PX]), demand_flat([UNSHARP_SIGMA_PX])),
            "pitch": pitch, "lens_px": lens_blur_um / pitch}


def expect_stage(reported: dict, want: dict) -> tuple[bool, str]:
    """One stage's halo/warm-up/resolution against the hand's, carried included."""
    if want["carried"]:
        ok = (not reported["band_able"] and reported["resolution"] == "swept"
              and reported["halo"] == 0)
        return ok, f"carried: engine {reported['resolution']} {reported['halo']}"
    ok = (reported["band_able"] and reported["resolution"] == "banded"
          and reported["halo"] == want["halo"] and reported["warmup"] == want["warm"])
    return ok, (f"engine {reported['halo']}/{reported['warmup']} "
                f"{reported['resolution']}, hand {want['halo']}/{want['warm']}")


def expect_pair(blurs: dict, couplers: dict) -> dict:
    """What the two film stages must *report*, which is the run's number.

    `run_stages_striped` composes a run's halo and warm-up as the **sum** over
    its band-able stages (`halo += halos[j]`), and every stage in the run is
    handed that same buffer -- so `film_blurs` and `film_couplers` report one
    number, not two, and a probe that checks each against its own demand is
    checking something the executor never claims. A **carried** stage is where
    the run breaks: it is swept alone, and the banded stages on either side of
    it form runs of their own.
    """
    if blurs["carried"] or couplers["carried"]:
        return {"film_blurs": blurs if not blurs["carried"] else
                {"halo": 0, "warm": 0, "want": 0, "carried": True},
                "film_couplers": couplers if not couplers["carried"] else
                {"halo": 0, "warm": 0, "carried": True}}
    total = add(blurs, couplers)
    return {"film_blurs": total, "film_couplers": total}


def segments(engine, session) -> list[dict]:
    out = ctypes.c_char_p()
    if engine._lib.spk_progress(session._handle, None, ctypes.byref(out)) != spk_ctypes.SPK_OK:
        raise spk_ctypes.EngineError(engine._last_error())
    return engine._take_json(out).get("strip_segments", [])


def q8(rgba: np.ndarray) -> np.ndarray:
    """The 8-bit plane the acceptance criterion is stated on."""
    return (rgba >> 8).astype(np.uint8)


def digest(rgba: np.ndarray) -> str:
    return hashlib.sha1(q8(rgba).tobytes()).hexdigest()[:16]


def compare(whole: np.ndarray, striped: np.ndarray) -> tuple[int, int, str]:
    """(max |Δ| in 16-bit units, differing pixels, 8-bit digest of the striped one)."""
    d = np.abs(whole.astype(np.int32) - striped.astype(np.int32))
    return int(d.max()), int((d > 0).sum()), digest(striped)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--dylib", type=Path, default=None)
    parser.add_argument("--width", type=int, default=1600)
    parser.add_argument("--height", type=int, default=1200)
    parser.add_argument("--case", default="all",
                        help="warmup | carried | frame | canvas | all")
    args = parser.parse_args()

    w, h = args.width, args.height
    img = ripple_frame(h, w)
    failures = 0

    def check(ok: bool, what: str, detail: str = "") -> None:
        nonlocal failures
        print(f"{'ok  ' if ok else 'FAIL'}  {what}{('  -- ' + detail) if detail else ''}")
        if not ok:
            failures += 1

    with spk_ctypes.Engine(dylib=args.dylib) as engine:
        print(f"build:  {engine.build_info}")
        print(f"frame {w}x{h}, warm-up eps {EPS:g}, cap {CAP} rows, "
              f"FIR below sigma {KSMALL:g}")

        # ------------------------------------------------------------------
        # 1. The warm-up table: three sigmas past the crossover, and the
        #    derivation checked against the engine's own answer.
        # ------------------------------------------------------------------
        if args.case in ("warmup", "all"):
            print("\n1. warm-up rows vs sigma (print side: the sigma is in pixels)")
            print(f"   {'sigma':>6} {'rows':>5} {'root':>5} {'halo':>5} {'banded':>7} "
                  f"{'path':>6}")
            for sigma in (2.9, 3.5, 4.55, 5.9, 8.0):
                case = {**NEUTRAL, "product_defaults": True, "striped": True,
                        "scanner_lens_blur": sigma, "strip_rows": 512}
                with engine.open(img, case) as session:
                    session.render("full")
                    segs = segments(engine, session)
                st = {s["name"]: s for g in segs for s in g["stages"]}
                got = st["print_scan_finish"]
                want_rows = route.warmup(sigma, EPS, CAP) if sigma >= KSMALL else 0
                root_rows = route.warmup_by_roots(sigma, EPS) if sigma >= KSMALL else 0
                # Below the crossover the context is the FIR radius; above it,
                # the warm-up. Either way the node's own second blur (the
                # unsharp mask) adds its radius on top, which is the sequence
                # rule and the thing a demand that forgets a blur gets wrong.
                want_halo = int(fir_radius(sigma)) + int(fir_radius(UNSHARP_SIGMA_PX))                     if sigma < KSMALL else want_rows + int(fir_radius(UNSHARP_SIGMA_PX))
                print(f"   {sigma:6.2f} {got['warmup']:5d} {root_rows:5d} {got['halo']:5d} "
                      f"{str(got['band_able']):>7} {got['resolution']:>6}")
                # The engine's number and the loop in this file are the same
                # method and must agree exactly; the root route is a different
                # method and is allowed the constant the loop carries.
                check(got["warmup"] == want_rows,
                      f"sigma {sigma:g}: warm-up is {want_rows} rows, the loop's",
                      f"engine {got['warmup']}, loop {want_rows}")
                # The root route is a **lower bound** and is expected to be one:
                # it drops the constant in front of `rho^n` and the factor the
                # complex conjugate pair's oscillation adds, both of which are
                # largest where the roots are most nearly a complex pair -- which
                # is exactly why it is ~20% short and not 2 rows. What it does
                # prove is that the decay *rate* is the one the loop measures: a
                # loop that used the input impulse response instead of the state
                # would come out several times longer than this bound allows.
                check(root_rows <= want_rows <= 2 * root_rows + 2,
                      f"sigma {sigma:g}: the loop's {want_rows} sits between the root "
                      f"bound and twice it",
                      f"root {root_rows}, loop {want_rows}")
                check(got["halo"] == want_halo,
                      f"sigma {sigma:g}: halo is {want_halo} = unsharp's 2 + warm-up")
                check(got["band_able"] and got["resolution"] == "banded",
                      f"sigma {sigma:g}: the stage is banded, not swept",
                      f"{got['resolution']}")

        # ------------------------------------------------------------------
        # 1b. The escape hatch, still reachable and still witnessed.
        #
        # Warming every IIR means the executor's `swept` path has no witness at
        # the shipped settings any more, so it needs a frame that *is* past the
        # cap. The DIR coupler's tail is the sigma that gets there first: at
        # 3200 px the pitch is 10.9 um and the tail is 50.6 px, which wants
        # ~750 rows against `Blur::kIirWarmupMaxRows`'s 512. What has to hold
        # then is the run **breaking** -- the coupler sweeps alone and the
        # stages on either side keep their own halos -- and the picture staying
        # byte-identical, because a swept stage is exact by construction.
        # ------------------------------------------------------------------
        if args.case in ("carried", "all"):
            cimg = ripple_frame(300, 3200)
            pitch = 35.0 * 1000.0 / 3200
            lens_um = 5.9 * pitch
            case = {**NEUTRAL, "product_defaults": True, "lens_blur_um": lens_um,
                    "striped": True}
            expect = film_demands(3200, lens_um)
            print(f"\n1b. escape hatch: 3200x300, pitch {pitch:.2f} um, "
                  f"couplers tail {200.0 / pitch * SURROGATE[2]:.1f} px")
            for name in ("film_blurs", "film_couplers"):
                e = expect[name]
                print(f"   by hand: {name} {e['halo']}/{e['warm']}"
                      f"{'  CARRIED -> swept' if e['carried'] else ''}")
            with engine.open(cimg, {**case, "strip_rows": 0}) as session:
                whole, _ = session.render("full")
            with engine.open(cimg, {**case, "strip_rows": 128}) as session:
                stripped, _ = session.render("full")
                segs = segments(engine, session)
            st = {s["name"]: s for g in segs for s in g["stages"]}
            fc, fb = st["film_couplers"], st["film_blurs"]
            dmax, npx, _ = compare(whole, stripped)
            spans = sum(b["rows"] for b in (fc.get("swept") or []))
            print(f"   film_couplers: {fc['resolution']}, band_able {fc['band_able']}, "
                  f"{len(fc.get('swept') or [])} spans covering {spans} rows, "
                  f"{fc.get('launches')} launches | film_blurs {fb['resolution']} "
                  f"{fb['halo']}/{fb['warmup']} | max |Δ| {dmax} over {npx} px")
            check(expect["film_couplers"]["carried"],
                  "the hand says this frame's coupler is past the cap",
                  f"its widest component asks for at least {expect['film_couplers']['want']} rows "
                  f"against a cap of {CAP}")
            check(not fc["band_able"] and fc["resolution"] == "swept"
                  and spans == len(fc.get("swept") or []) * 300 and fc.get("launches"),
                  "and the engine sweeps it, with spans that cover the plane")
            check(fb["band_able"] and fb["resolution"] == "banded"
                  and fb["halo"] == expect["film_blurs"]["halo"]
                  and fb["warmup"] == expect["film_blurs"]["warm"],
                  "the stage before it keeps its own warmed halo",
                  f"engine {fb['halo']}/{fb['warmup']}, "
                  f"hand {expect['film_blurs']['halo']}/{expect['film_blurs']['warm']}")
            check(digest(stripped) == digest(whole) and dmax <= 1,
                  "and the picture is the whole frame's, swept stage and all",
                  f"max |Δ| {dmax} 16-bit units over {npx} px")

        # ------------------------------------------------------------------
        # 2. The gate: whole vs striped, 16-bit difference and 8-bit digest,
        #    at the frame's and the canvas' scale.
        # ------------------------------------------------------------------
        if args.case in ("frame", "all"):
            pitch = 35.0 * 1000.0 / w
            lens_um = 5.9 * pitch
            expect = film_demands(w, lens_um)
            print(f"\n2. frame scale: {w}x{h}, lens {lens_um:.1f} um = "
                  f"{expect['lens_px']:.2f} px (IIR)")
            for name in ("film_blurs", "film_couplers", "print_scan_finish"):
                e = expect[name]
                print(f"   by hand: {name} {e['halo']}/{e['warm']}"
                      f"{'  CARRIED -> swept' if e['carried'] else ''}")
            case = {**NEUTRAL, "product_defaults": True, "lens_blur_um": lens_um,
                    "striped": True}
            with engine.open(img, {**case, "strip_rows": 0}) as session:
                whole, _ = session.render("full")
            print(f"   whole: {digest(whole)}")
            for rows in (512, 384, 256):
                with engine.open(img, {**case, "strip_rows": rows}) as session:
                    stripped, _ = session.render("full")
                    segs = segments(engine, session)
                bands = math.ceil(h / rows)
                dmax, npx, _ = compare(whole, stripped)
                st = {s["name"]: s for g in segs for s in g["stages"]}
                fb, fc = st["film_blurs"], st["film_couplers"]
                print(f"   strip {rows:4d} ({bands} bands): film_blurs {fb['halo']}/"
                      f"{fb['warmup']} | film_couplers {fc['halo']}/{fc['warmup']} "
                      f"({fc['resolution']}) | max |Δ| {dmax} over {npx} px | "
                      f"8-bit {digest(stripped)}")
                # The acceptance is 8-bit equality. The 16-bit number is the
                # margin: a warm-up that lands inside one 16-bit unit of the
                # whole render is a rounding tie, not a seam, and it is what
                # says the row count is not merely just-enough on this fixture.
                check(digest(stripped) == digest(whole) and dmax <= 1,
                      f"strip {rows}: 8-bit output is byte-identical to the whole render",
                      f"max |Δ| {dmax} 16-bit units over {npx} px")
                want = expect_pair(expect["film_blurs"], expect["film_couplers"])
                for name in ("film_blurs", "film_couplers"):
                    ok, detail = expect_stage(st[name], want[name])
                    check(ok, f"strip {rows}: {name}'s demand is the run's", detail)

        if args.case in ("canvas", "all"):
            print("\n3. canvas scale: the same frame with overscan on")
            # The canvas is 1.53x the frame, so the pitch -- and the sigmas --
            # are the frame's: `film_blurs` runs on the canvas rows and the
            # warm-up is a row count either way. This is the case §6's memory
            # budget is about, and the one where a band's context is a canvas
            # width rather than a frame width.
            # The 135 gate is 36.25 x 24.3 mm, so the frame has to be 3:2 or
            # `film_overscan` refuses it -- a 4:3 frame is not that gate's
            # shape and the node says so rather than guessing a crop.
            oimg = ripple_frame(800, 1200)
            pitch = 35.0 * 1000.0 / 1200
            lens_um = 5.9 * pitch
            case = {**NEUTRAL, "product_defaults": True, "lens_blur_um": lens_um,
                    "striped": True, "overscan_active": True, "overscan_format": "135",
                    "overscan_edge_text": "KODAK PORTRA 400"}
            with engine.open(oimg, {**case, "strip_rows": 0}) as session:
                whole, _ = session.render("full")
            ch, cw = whole.shape[:2]
            print(f"   frame 1200x800, lens {lens_um:.1f} um = {lens_um / pitch:.2f} px")
            print(f"   canvas {cw}x{ch}; whole: {digest(whole)}")
            for rows in (512, 256):
                with engine.open(oimg, {**case, "strip_rows": rows}) as session:
                    stripped, _ = session.render("full")
                    segs = segments(engine, session)
                dmax, npx, _ = compare(whole, stripped)
                st = {s["name"]: s for g in segs for s in g["stages"]}
                fb = st["film_blurs"]
                print(f"   strip {rows:4d} ({math.ceil(ch / rows)} bands): film_blurs "
                      f"{fb['halo']}/{fb['warmup']} | max |Δ| {dmax} over {npx} px | "
                      f"8-bit {digest(stripped)}")
                check(digest(stripped) == digest(whole) and dmax <= 1,
                      f"canvas strip {rows}: byte-identical to the whole render",
                      f"max |Δ| {dmax} 16-bit units over {npx} px")

    print(f"\n{failures} failed")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
