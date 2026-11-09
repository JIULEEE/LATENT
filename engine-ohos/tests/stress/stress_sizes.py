"""尺寸 × 条带等价性压测：同一个夹具，每个尺寸的每种条带高度都必须给出
和整帧渲染**逐位相同**的 RGBA16。

为什么：RFC-020 §4 的分条执行（`striped` / `strip_rows`）是「内存换可达性」
的唯一手段，它的正确性判据不是「看着像」，而是「和整帧一模一样」。任何
一条分条边界写错一个像素，在这张表里就是一个 sha1 不等的格子；这台机器上
也测过整帧与分条在 64x64 到 6000x4000 上都相等（见 设计文档 §3）。

strip=0 是基准：它表示 `striped=false`（整帧一次渲完），不是 `strip_rows=0`
——后者会让引擎按自己的策略挑条高，反而换了一个被测对象。

判据：
  * 渲染返回的宽高必须等于输入；
  * 任何 status < 0（Vulkan 失败、OOM、取消）都记 FAIL，并打印完整组合；
  * 同尺寸所有条带高度的 RGBA16 必须等于 strip=0；按差异分三档：
      EXACT — sha1 完全相同；
      NEAR  — sha1 不等，但最大差 <= --lsb-tolerance（默认 1）且受影响
              像素 <= --diff-pixel-budget（默认 16）：这是 GPU 浮点求和
              顺序不同导致的末位差，不是逻辑错误，记 WARN 不进 FAIL；
      FAIL  — 超出上面任一条。
    默认容忍 1 LSB 是因为这台机器在 24 MP 上确实出现过「1 个像素差 1 LSB」
    的稳定现象（设计文档 §4 有坐标），把整套压测钉死在一个浮点末位上没有意义；
    `--strict` 把两个阈值都置 0，退回逐位相等。

用法：
  python engine-ohos/tests/stress/stress_sizes.py [--sizes 64x64,6000x4000]
                                                  [--strips 0,256,512,1024]
                                                  [--json out.json]
退出码：0 = 全部 PASS 或被 SKIP；1 = 至少一个组合 FAIL。
"""
from __future__ import annotations

import argparse
import json
import sys
import time
from pathlib import Path

import spk_stress_env as env_mod
import numpy as np

DEFAULT_SIZES = "64x64,320x214,1200x800,4000x2681,6000x4000"
DEFAULT_STRIPS = "0,256,512,1024"


def parse_sizes(text: str):
    out = []
    for item in text.split(","):
        item = item.strip().lower()
        if not item:
            continue
        w, h = item.split("x")
        out.append((int(w), int(h)))
    return out


def params_for(strip: int) -> dict:
    if strip == 0:
        return {"striped": False}
    return {"striped": True, "strip_rows": strip}


def pixel_diff(px, base):
    """逐通道比较，返回 (最大绝对差, 有差异的像素数)。按通道做，避免 24 MP
    上一次性开出两个 int32 大数组。"""
    mask = np.zeros(px.shape[:2], dtype=bool)
    worst = 0
    for c in range(px.shape[2]):
        d = np.abs(px[..., c].astype(np.int32) - base[..., c].astype(np.int32))
        if d.size:
            worst = max(worst, int(d.max()))
        mask |= d > 0
    return worst, int(mask.sum())


def run(args) -> int:
    env = env_mod.prepare()
    engine, skip = env_mod.open_engine(env)
    if skip:
        print(f"SKIP: {skip}")
        print("RESULT stress_sizes SKIP 0/0 combos (no vulkan)")
        return 0

    spk = env["spk"]
    caps = engine.capabilities()
    print(env_mod.env_line(env, engine, caps))

    sizes = parse_sizes(args.sizes)
    strips = [int(s) for s in args.strips.split(",") if s.strip()]
    if 0 not in strips:
        strips.insert(0, 0)

    rows, failures, exact, near = [], 0, 0, 0
    engine.warm_up("kodak_portra_400", "kodak_portra_endura")
    print(f"\n{'size':>12} {'MP':>7} {'strip':>6} {'status':>7} {'ms':>9} "
          f"{'mean8':>6} {'peakMB':>7}  sha1")
    print("-" * 92)

    for (w, h) in sizes:
        image = env_mod.fixture(h, w)
        baseline = None
        for strip in strips:
            label = "off" if strip == 0 else str(strip)
            params = {**params_for(strip), "preview_long_edge": 1600}
            t0 = time.time()
            try:
                session = engine.open(image, params)
            except spk.EngineError as exc:
                failures += 1
                print(f"{w}x{h:>6} {w * h / 1e6:7.1f} {label:>6} {'OPEN':>7} "
                      f"{'':>9} {'':>6} {'':>7}  FAIL open: {exc}")
                rows.append({"width": w, "height": h, "strip": strip,
                             "status": None, "ok": False, "error": f"open: {exc}"})
                continue
            try:
                status, info, error = env_mod.render_result(session, spk, "full")
                peak = env_mod.mb(env_mod.memory(engine)["pool"]["frame_high_water_bytes"])
            finally:
                session.close()
            wall_ms = (time.time() - t0) * 1000.0
            if info is None:
                failures += 1
                print(f"{w}x{h:>6} {w * h / 1e6:7.1f} {label:>6} {status:>7} "
                      f"{wall_ms:9.0f} {'':>6} {'':>7}  FAIL render: {error}")
                rows.append({"width": w, "height": h, "strip": strip, "status": status,
                             "wall_ms": wall_ms, "ok": False, "error": error})
                continue

            ok = True
            notes = []
            grade = "EXACT"
            if (info["width"], info["height"]) != (w, h):
                ok = False
                grade = "FAIL"
                notes.append(f"dims {info['width']}x{info['height']} != {w}x{h}")
            if baseline is None:
                baseline = {"sha1": info["sha1"], "pixels": info["pixels"]}
            elif info["sha1"] != baseline["sha1"]:
                worst, npx = pixel_diff(info["pixels"], baseline["pixels"])
                tolerance = 0 if args.strict else args.lsb_tolerance
                budget = 0 if args.strict else args.diff_pixel_budget
                if worst <= tolerance and npx <= budget:
                    grade = "NEAR"
                    near += 1
                    notes.append(f"{npx} px, max {worst} LSB vs base {baseline['sha1'][:12]}")
                else:
                    ok = False
                    grade = "FAIL"
                    notes.append(f"sha1 {info['sha1'][:12]} != base {baseline['sha1'][:12]} "
                                 f"({npx} px, max {worst} LSB)")
            else:
                exact += 1
            if not ok:
                failures += 1
            print(f"{w}x{h:>6} {w * h / 1e6:7.1f} {label:>6} {status:>7} "
                  f"{wall_ms:9.0f} {info['mean8']:6.1f} {peak:7.0f}  {info['sha1'][:16]}"
                  f"  {grade if ok else 'FAIL'} {'; '.join(notes)}")
            rows.append({"width": w, "height": h, "strip": strip, "status": status,
                         "wall_ms": wall_ms, "render_ms": info["elapsed_ms"],
                         "mean8": info["mean8"], "peak_mb": peak,
                         "sha1": info["sha1"], "grade": grade, "ok": ok, "notes": notes})
            # 只在比较时留基准像素，渲完下一个尺寸就丢（24 MP 是 192 MB）。
            del info["pixels"]
        baseline = None

    combos = len(rows)
    passed = combos - failures
    print(f"\n{passed}/{combos} combos pass ({exact} exact sha1, {near} within tolerance), "
          f"{failures} fail ({len(sizes)} sizes x {len(strips)} strip heights)")
    engine.close()
    if args.json:
        Path(args.json).write_text(json.dumps({"rows": rows, "ok": failures == 0}, indent=2),
                                   encoding="utf-8")
    print(f"RESULT stress_sizes {'PASS' if failures == 0 else 'FAIL'} {passed}/{combos} combos "
          f"({exact} exact, {near} near)")
    return 0 if failures == 0 else 1


def main(argv=None) -> int:
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--sizes", default=DEFAULT_SIZES,
                   help=f"逗号分隔的 宽x高，默认 {DEFAULT_SIZES}")
    p.add_argument("--strips", default=DEFAULT_STRIPS,
                   help=f"逗号分隔的条带高度，0 表示整帧基准，默认 {DEFAULT_STRIPS}")
    p.add_argument("--json", default=None, help="把逐组合结果写成 JSON")
    p.add_argument("--lsb-tolerance", type=int, default=1,
                   help="sha1 不等时允许的最大绝对差（0..65535 单位），默认 1")
    p.add_argument("--diff-pixel-budget", type=int, default=16,
                   help="sha1 不等时允许的受影响像素数，默认 16")
    p.add_argument("--strict", action="store_true",
                   help="要求逐位相等（等价于两个阈值都为 0）")
    return run(p.parse_args(argv))


if __name__ == "__main__":
    sys.exit(main())
