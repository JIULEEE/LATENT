"""RFC-020 §4 step 4's executor: what it plans, what it runs, and what it leaves.

Step 4 stripes no node, so with every node whole-frame the arithmetic cannot
notice a badly built plan -- "the hashes match" is satisfied by an executor
that reads the strip height, ignores it, and runs today's graph. Two things
make the step falsifiable instead:

1. **The plan partitions the plane.** Every segment reports `(y0, rows)` per
   strip; this asserts the list is a partition of `[0, plane_h)`: first `y0` is
   0, each `y0` is the previous `y0 + rows`, the rows sum to the plane, every
   row count is positive, and the count is what the height asked for. That
   geometry is what steps 5 and 6 are built on, and step 4 is the only step
   where it can be checked in isolation -- nothing reads it yet, so nothing
   goes visibly wrong if it is off by a row.
2. **The loop actually ran what it planned.** A strip pass happens once per
   strip per *band-able run*, so `passes == len(plan) x band_runs` exactly, and
   the band-able runs are where the chain says they are -- the classes are
   pinned, because a stage wrongly marked band-able is a picture bug (an F/R
   stage truncated at a band edge) and this is where the classification is
   visible.

Plus §6's hash gate, against the **un-striped** render as the reference rather
than against the axis's own `n = 1`: that the mode degenerates is one claim,
and that it agrees with what ships is the other.

Non-dividing heights are the interesting ones (7 rows into 300 leaves a 6-row
last strip) and one row per strip is the extreme. The frame is kept under the
live tier's 1600 px so no tier downscales: the plane the strips cut is then the
frame's own height, which is what makes the partition assertable against a
number this probe knows rather than one it reads back.
"""
from __future__ import annotations

import argparse
import ctypes
import hashlib
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import spk_ctypes  # noqa: E402
from pool_invariants import frame  # noqa: E402


# The table's classes, pinned. A stage whose class moves is a code change, and
# it has to move here with it -- this is the pin the resolved value cannot give.
WANT_CLASS = {
    # `film_overscan` is RFC-032's (f32aae2), whole-frame because it builds the
    # canvas; it was not pinned here when it landed, so this failed from then on.
    # v0.19.0 (FR-19 S2) moved `film_grain` and `print_glare` to Neighbourhood:
    # their RNG kernels take the band's first pixel as a base index, so a band
    # draws the field the whole frame would have drawn.
    "film": {"film_scale_and_expose": "pointwise", "film_boost": "whole", "film_overscan": "whole",
             "film_blurs": "neighbourhood", "film_log_and_curves": "pointwise",
             "film_couplers": "neighbourhood", "film_grain": "neighbourhood"},
    "print": {"print_spectral": "pointwise", "print_glare": "neighbourhood",
              "print_linear": "pointwise", "print_scan_finish": "neighbourhood",
              "print_output": "pointwise"},
}
# And what those classes resolve to at the shipped settings on the default
# frame. `film_couplers` is the interesting one, and it is why this set has a
# derivation under it rather than a list of names.
#
# Its diffusion tail's widest surrogate sigma is 2.7684 x 200 um over the pitch;
# this probe's 400 px frame puts the pitch at 87.5 um, so the tail is 6.33 px.
# That crosses the 3 px FIR cutoff, so the tail is an IIR -- and since v0.21.0
# (FR-19 S4) an IIR does not mean "swept": it means a **warm-up** halo of the
# rows the recurrence needs to forget its seed. For a sigma of s px that is
# ~13.5 s rows (measured: 80 rows at 5.9 px, and `Blur::iir_warmup` derives it
# from the `yvv_coeffs` poles rather than a guess), so 6.33 px asks for 94 rows
# against the 512-row cap `Blur::kIirWarmupMaxRows` allows -- the stage bands.
# Only a sigma that would want more than the cap is swept, which on this frame
# means the DIR tail at a pitch below ~5 um (a long edge past 7000 px).
# `film_grain` and `print_glare` resolve band-able here because the grain blur
# is 0.65 px and the glare field's is 0.5 x tier_ratio, both FIR; at a cutoff
# that reaches 3 px the demand answers `carried` and the stage leaves this set.
WANT_BAND = {
    "film": {"film_scale_and_expose", "film_blurs", "film_log_and_curves",
             "film_couplers", "film_grain"},
    "print": {"print_spectral", "print_glare", "print_linear", "print_scan_finish", "print_output"},
}


def segments(engine, session) -> list[dict]:
    out = ctypes.c_char_p()
    if engine._lib.spk_progress(session._handle, None, ctypes.byref(out)) != spk_ctypes.SPK_OK:
        raise spk_ctypes.EngineError(engine._last_error())
    return engine._take_json(out).get("strip_segments", [])


def pass_count(seg: dict, plan: list[dict], plan_after: list[dict] | None = None,
               after_index: int = -1) -> int:
    """How many band passes the report says it ran, derived from its own runs.

    A pass is one strip per band *run*, and a run is a maximal group of
    adjacent band-able stages -- so the count is `spans x runs` only while
    every run sees the same plan. FR-19 S3 breaks that: a whole stage that
    changes the plane's height (`film_overscan`) re-plans the runs after it, so
    each run is counted against the plan that was live when it started. That
    is the arithmetic the report has to satisfy, and writing it down here is
    what keeps `passes` a witness instead of a number nobody checks.
    """
    runs = [st["band_able"] for st in seg["stages"]]
    total = 0
    for i, band_able in enumerate(runs):
        if not band_able or (i and runs[i - 1]):
            continue
        live = plan_after if (plan_after is not None and i > after_index) else plan
        total += len(live)
    return total


def check_partition(plan: list[dict], plane_h: int, expected_count: int) -> str:
    """The empty string if the plan partitions `[0, plane_h)`, else why not."""
    if len(plan) != expected_count:
        return f"{len(plan)} strips for a height of {plane_h} at this size, expected {expected_count}"
    want_y = 0
    for i, span in enumerate(plan):
        if span["rows"] <= 0:
            return f"strip {i} has {span['rows']} rows"
        if span["y0"] != want_y:
            return f"strip {i} starts at {span['y0']}, expected {want_y}"
        want_y += span["rows"]
    if want_y != plane_h:
        return f"the strips cover {want_y} rows of {plane_h}"
    return ""


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--dylib", type=Path, default=None)
    parser.add_argument("--height", type=int, default=300, help="the frame's height")
    args = parser.parse_args()

    h, w = args.height, args.height + 100
    img = frame(h, w)
    print(f"engine: {args.dylib or spk_ctypes.ENGINE / 'build' / 'libspektrafilm_engine.dylib'}")
    print(f"frame {w}x{h}: the live tier is 1600 px, so no tier downscales and the "
          f"strips cut the frame's own rows\n")

    failures = 0

    def check(ok: bool, what: str, detail: str = "") -> None:
        nonlocal failures
        print(f"{'ok  ' if ok else 'FAIL'}  {what}{('  -- ' + detail) if detail else ''}")
        if not ok:
            failures += 1

    with spk_ctypes.Engine(dylib=args.dylib) as engine:
        print(f"build:  {engine.build_info}\n")
        for rows in (0, h, 150, 100, 40, 7, 1):
            expected = 1 if rows == 0 else (h + rows - 1) // rows
            with engine.open(img, {"product_defaults": True, "striped": True,
                                   "strip_rows": rows}) as session:
                rgba_full, _ = session.render("full")
                segs = segments(engine, session)
                full_digest = hashlib.sha1(rgba_full.tobytes()).hexdigest()[:16]
                rgba_re, _ = session.render("full", reprint=True)
                re_digest = hashlib.sha1(rgba_re.tobytes()).hexdigest()[:16]

            label = f"strip_rows={rows if rows else 'policy'}"
            problems = []
            if len(segs) != 2:
                problems.append(f"{len(segs)} segments, expected film and print")
            for seg in segs:
                why = check_partition(seg["plan"], h, expected)
                if why:
                    problems.append(f"{seg['stage']}: {why}")
                    continue
                # One pass per strip per band-able *run*: the runs are maximal
                # groups of adjacent band-able stages, and the expected class
                # sets are pinned below.
                runs = [st["band_able"] for st in seg["stages"]]
                band_runs = sum(1 for i, b in enumerate(runs) if b and not (i and runs[i - 1]))
                if seg["passes"] != band_runs * len(seg["plan"]):
                    problems.append(f"{seg['stage']}: {seg['passes']} passes for "
                                    f"{len(seg['plan'])} strips x {band_runs} band runs")
                if seg["passes"] != pass_count(seg, seg["plan"]):
                    problems.append(f"{seg['stage']}: {seg['passes']} passes, the runs say "
                                    f"{pass_count(seg, seg['plan'])}")
            check(not problems, f"{label}: the plan partitions [0, {h}) and ran",
                  "; ".join(problems) if problems else
                  f"{expected} strips, " + ", ".join(
                      f"{g['stage']} {g['passes']} passes" for g in segs))

            # **Two facts, two pins**, and step 6 is why. `class` is the
            # table's entry -- a property of the code, the same on every run --
            # and `band_able` is what this run resolved to. A stage wrongly
            # marked in the table would otherwise hide behind a run whose
            # parameters happened to agree with the mistake: at the shipped
            # settings `film_couplers` resolves `carried` (its diffusion tail
            # crosses the IIR sigma), which is indistinguishable in the report
            # from a stage the table forgot to mark band-able at all.
            got_class = {g["stage"]: {st["name"]: st["class"] for st in g["stages"]} for g in segs}
            check(got_class == WANT_CLASS, f"{label}: the static classes are pinned",
                  f"{got_class}" if got_class != WANT_CLASS else
                  "film and print as the table says")

            # The resolution, pinned for this probe's frame. It is a function of
            # the frame's pitch (the sigmas are micrometres over a pitch), so a
            # `--height` other than the default moves it and this pin has to be
            # re-derived rather than trusted.
            got_band = {g["stage"]: {st["name"] for st in g["stages"] if st["band_able"]} for g in segs}
            check(got_band == WANT_BAND, f"{label}: and resolve as the demand says",
                  f"{got_band}" if got_band != WANT_BAND else
                  "every stage band-able (S4 warms the IIRs); halos "
                  + ", ".join(f"{st['name']}={st['halo']}" for st in segs[0]["stages"] if st["halo"]))

            # **The crossing count, pinned, because it has slipped four times
            # under a loose definition.** A crossing is one place a plane and a
            # band meet: one slice into a band run and one assembly out of it,
            # so `2 x runs`, and a run has both ends in a plane even when it
            # starts at the segment's input or ends at its output. At the
            # shipped settings film has two runs (`scale_and_expose` alone, then
            # `blurs -> log_and_curves -> couplers -> grain`, all four band-able
            # since v0.21.0's FR-19 S4 warmed the IIRs) and print has one
            # (`spectral -> glare -> linear -> scan_finish -> output`, all five
            # band-able since v0.19.0's FR-19 S2): 4 and 2. In step 5's table
            # print had three runs, so the same arithmetic gave 4 + 6 = 10 -- F
            # becoming band-able merged two runs there and took two crossings
            # out, which is the saving this pin now protects. S4 took two more
            # out of film: `couplers` was the stage that broke the run, so
            # film went 3 runs / 6 crossings to 2 / 4.
            #
            # `passes` is the other axis and moves with the plan; `crossings`
            # does not, and confusing the two is how the number kept moving.
            want_runs = {"film": 2, "print": 1}
            got_runs = {g["stage"]: g["runs"] for g in segs}
            want_cross = {"film": 4, "print": 2}
            got_cross = {g["stage"]: g["crossings"] for g in segs}
            check(got_runs == want_runs and got_cross == want_cross,
                  f"{label}: the runs and crossings are pinned",
                  f"runs {got_runs}, crossings {got_cross} (2 x runs = "
                  f"{sum(got_cross.values())} in total)")

            # **A `Swept` stage's own account of what it did**, step 6-R. The
            # stage sweeps the plane where it lies, so what it reports is one
            # span covering the whole plane *per blur call it made* -- several
            # for a mixture, one for a single gaussian -- and the launches that
            # cost.
            #
            # **This assertion is weak and says so.** A swept stage has no
            # bands, so there is no row-level slip for it to catch: the strong
            # witness for this class is the hash (`iir_bitexact.py` against the
            # previous build, byte for byte). What is checked here is only that
            # the reported spans cover the plane, so a stage that reported
            # nothing, or half of it, fails instead of passing quietly.
            # Since v0.21.0 there is no swept stage at these settings -- S4
            # warmed the last one (`film_couplers`) -- so this loop is empty on
            # every line above and the assertion below says so rather than
            # passing as if it had checked something. The escape hatch is still
            # reachable (a sigma past the cap), and `iir_band.py`'s §1b is where
            # it is witnessed: a 3200 px-wide frame puts the DIR tail at 50 px,
            # past the cap, and that case asserts the swept spans.
            #
            # **v0.22.0 / S5 changed what a swept couplers stage is.** The
            # resolution is still `swept` -- the stage is not band-able, and the
            # executor still hands it a whole plane either way -- but inside it
            # the diffusion no longer takes whole-plane sweeps: two passes over
            # `strip_plan`, the forward one writing per-strip state and the
            # reverse one reading it (`blur.cpp` `carry_*`, `node_dir_couplers_
            # carried`). `launches` therefore stays a count of what the stage
            # *did* (168 on the 45 MP frame at strip 512 = 4 components x 2
            # sweeps x 21 strips, minus the seeds that no strip above provides)
            # while `swept` stays one span per plane, because that is what the
            # stage reports through `note_whole_plane`. Keeping both honest is
            # why `note_whole_plane` takes the launch count rather than letting
            # the carried path push its strips into `swept`: a `swept` list with
            # strip rows in it would make this probe's row check fail, and
            # rightly -- the spans it checks are whole-plane blurs, and the
            # carried path is not one.
            swept = [st for g in segs for st in g["stages"] if st["resolution"] == "swept"]
            problems = []
            for st in swept:
                if not st.get("swept") or not st.get("launches"):
                    problems.append(f"{st['name']} resolved swept and reported nothing")
                    continue
                covered = sum(b["rows"] for b in st["swept"])
                want_rows = len(st["swept"]) * h
                if covered != want_rows or any(b["y0"] != 0 for b in st["swept"]):
                    problems.append(f"{st['name']}: {st['swept']} is not {len(st['swept'])} x "
                                    f"[0, {h})")
            check(not problems, f"{label}: the swept stages cover the plane",
                  "; ".join(problems) if problems else
                  ((", ".join(f"{st['name']} {len(st['swept'])} spans, {st['launches']} launches"
                              for st in swept) + "  [weak: the hash is the strong witness]")
                   if swept else
                   "none: every IIR here is warmed, so the escape hatch is not "
                   "witnessed on this frame (iir_band.py §1b is where it is)"))

            # S5's own invariant, and the reason the block above is worth
            # reading twice: on a frame where the couplers stage *is* swept, its
            # launch count must be the carried plan's, not the 8 of a whole-plane
            # mixture (4 components x 2 launches x 1 plane). A carried path that
            # silently fell back to the swept body would pass every hash in the
            # suite and this is the cheapest place to notice it: the fallback
            # leaves `carried` at its swept count, which on any frame with more
            # than one strip is a different number.
            for g in segs:
                for st in g["stages"]:
                    if st["name"] != "film_couplers" or st["resolution"] != "swept":
                        continue
                    if st["launches"] in (8, 6, 4, 2) and len(g.get("plan", [])) > 1:
                        problems.append(f"{st['name']}: {st['launches']} launches with a "
                                        f"{len(g.get('plan', []))}-strip plan -- the carried "
                                        "path did not run")
            check(not problems, f"{label}: a swept couplers stage ran the carried plan",
                  "; ".join(problems))

            # §6's gate in this probe's own terms: the striped picture is the
            # un-striped one -- **each against its own kind**. A render and a
            # reprint of the same frame are not the same picture and never
            # were: `spk_render` re-runs the film side and draws a new grain
            # realisation, while a reprint re-enters at `run_print` with the
            # cached negative. Comparing them to each other is a probe bug, and
            # it is the shape that would have made this line fail on a
            # perfectly good executor.
            with engine.open(img, {"product_defaults": True}) as plain:
                ref_full, _ = plain.render("full")
                ref_re, _ = plain.render("full", reprint=True)
            same_full = hashlib.sha1(ref_full.tobytes()).hexdigest()[:16] == full_digest
            same_re = hashlib.sha1(ref_re.tobytes()).hexdigest()[:16] == re_digest
            check(same_full and same_re,
                  f"{label}: and the picture is the un-striped one, render and reprint",
                  f"render {full_digest} against {hashlib.sha1(ref_full.tobytes()).hexdigest()[:16]}, "
                  f"reprint {re_digest} against {hashlib.sha1(ref_re.tobytes()).hexdigest()[:16]}")

        # --- FR-19 S3: a whole stage that changes the plane's height ----------------
        #
        # `film_overscan` is still `whole` (the table's pin above): it builds the
        # canvas, so it cannot be banded *itself*. What S3 added is the two things
        # that make the stages after it run on the canvas in strips:
        #
        # 1. the executor re-plans after the whole stage, because the plan it made
        #    for the frame (800 rows here) partitions the wrong plane (the canvas,
        #    ~1160 rows) -- a plan is a partition of a height, not a constant;
        # 2. each side that reads the canvas takes the band's first canvas row, so
        #    the layout's phase (perforations, scan rotation, leak seeds) is the
        #    whole canvas's, not the band's.
        #
        # Both are checked here rather than felt for. The report now carries the
        # re-plan (`replans`), so the *plan it used* is assertable against the
        # canvas' own height, which the render's shape gives independently of the
        # engine's account of itself; and the picture is compared against the
        # un-striped render of the same frame, band seams included.
        S135 = {"product_defaults": True, "overscan_active": True, "overscan_format": "135",
                "overscan_edge_text": "KODAK PORTRA 400"}
        # 1200 x 800 is the 135 gate's shape (36.25 x 24.3, 1.5% of a 3:2 frame) and
        # under the live tier's 1600 px, so neither tier downscales: the frame the
        # plan partitions is the frame this probe drew.
        oimg = frame(800, 1200)
        digests = {}
        for rows in (0, 1024):
            with engine.open(oimg, dict(S135, striped=True, strip_rows=rows)) as session:
                rgba, _ = session.render("full")
                segs = segments(engine, session)
            canvas_h, canvas_w = rgba.shape[:2]
            label = f"overscan strip_rows={rows if rows else 'policy'}"
            problems = []
            if [g["stage"] for g in segs] != ["film", "print"]:
                problems.append(f"{len(segs)} segments, expected film and print")
            film = segs[0]
            # The film segment's own plan is the *frame's* partition -- the plane it
            # was handed. The canvas' plan is in `replans`, and the print segment
            # is handed the canvas, so its plan is already the canvas' one.
            if len(film.get("replans") or []) != 1:
                problems.append(f"{len(film.get('replans') or [])} re-plans, expected one")
            else:
                re = film["replans"][0]
                if re["after_stage"] != "film_overscan":
                    problems.append(f"re-planned after {re['after_stage']}")
                if re["plane_h"] != canvas_h:
                    problems.append(f"re-planned for {re['plane_h']} rows, the canvas is {canvas_h}")
                want = 1 if rows == 0 else (canvas_h + rows - 1) // rows
                why = check_partition(re["plan"], canvas_h, want)
                if why:
                    problems.append("canvas: " + why)
                want_print = 1 if rows == 0 else (canvas_h + rows - 1) // rows
                why = check_partition(segs[1]["plan"], canvas_h, want_print)
                if why:
                    problems.append("print: " + why)
                if segs[1]["plan"] != re["plan"]:
                    problems.append("the print and the film cut the canvas differently")
                for seg in (film, segs[1]):
                    # The frame-side runs use the frame plan, the canvas-side runs
                    # the re-plan; `pass_count` is told where the boundary is.
                    cut = -1
                    if seg is film:
                        cut = next(i for i, st in enumerate(film["stages"])
                                   if st["name"] == "film_overscan")
                    want = pass_count(seg, seg["plan"], re["plan"], cut)
                    if seg["passes"] != want:
                        problems.append(f"{seg['stage']}: {seg['passes']} passes against "
                                        f"{want} from the plan it ran")
            why = check_partition(film["plan"], oimg.shape[0],
                                  1 if rows == 0 else (oimg.shape[0] + rows - 1) // rows)
            if why:
                problems.append("frame: " + why)
            digests[rows] = hashlib.sha1(rgba.tobytes()).hexdigest()[:16]
            check(not problems,
                  f"{label}: the canvas is re-planned and partitioned [{canvas_w}x{canvas_h}]",
                  "; ".join(problems) if problems else
                  f"frame plan {len(film['plan'])}, canvas plan {len(film['replans'][0]['plan'])}, "
                  f"{film['passes']}+{segs[1]['passes']} passes")

        check(digests[0] == digests[1024],
              "and the banded canvas is the whole canvas",
              f"{digests[0]} against {digests[1024]}")

    print(f"\n{failures} failed")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
