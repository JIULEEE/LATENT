"""30 次 open→render→release 的泄漏曲线：第 5 次与第 30 次的驻留必须一样。

为什么是这两个数：第一次会付掉惰性初始化（shader、表、第一块 pool），第 5 次
时曲线已经平，之后每多一次会话都应该落回同一条线上；第 30 次还比第 5 次高
1 MiB 以上，说明每次 open 都往池子或 persistent 里漏了一点——真机上表现为
「来回翻 40 张片子之后被系统杀掉」，而单次渲染永远是绿的。

看三个量：
  * `pool.total_bytes`（release 之后）——池子自己留了多少；
  * `pool.frame_high_water_bytes`（render 之后、release 之前）——这一帧对
    池子的最高要求。会话泄漏会让两者一起漂；只有 high water 漂则是「每帧
    比上一帧多要一块」；
  * 进程 RSS——引擎自己的账看不到驱动/CRT 那层，30 次开关之后 RSS 还在涨
    才是真泄漏（阈值放得宽：驱动缓存本来会涨，WARN > 16 MiB / FAIL > 64 MiB）。

判据：池子两个量增量 > 1 MiB 记 WARN、> 8 MiB 记 FAIL（退出码 1）。

用法：
  python engine-ohos/tests/stress/leak_check.py [--cycles 30] [--probe 5]
                                               [--size 1200x800] [--json out.json]
"""
from __future__ import annotations

import argparse
import json
import sys
import time
from pathlib import Path

import spk_stress_env as env_mod

WARN_BYTES = 1 << 20          # 1 MiB
FAIL_BYTES = 8 << 20          # 8 MiB
RSS_WARN_BYTES = 16 << 20     # 16 MiB
RSS_FAIL_BYTES = 64 << 20     # 64 MiB


def run(args) -> int:
    env = env_mod.prepare()
    engine, skip = env_mod.open_engine(env)
    if skip:
        print(f"SKIP: {skip}")
        print("RESULT leak_check SKIP 0/0 cycles (no vulkan)")
        return 0

    spk = env["spk"]
    caps = engine.capabilities()
    print(env_mod.env_line(env, engine, caps))
    engine.warm_up("kodak_portra_400", "kodak_portra_endura")

    w, h = (int(x) for x in args.size.lower().split("x"))
    image = env_mod.fixture(h, w)
    print(f"\n{w}x{h}, {args.cycles} cycles, probe={args.probe}\n")
    print(f"{'cycle':>5} {'poolMB':>8} {'fhwMB':>8} {'persistMB':>9} {'totalMB':>8} "
          f"{'rssMB':>8} {'renderMs':>9}")

    curve, failures = [], 0
    for i in range(1, args.cycles + 1):
        session = engine.open(image, {})
        try:
            info = env_mod.render(session, spk, "full")
            after_render = env_mod.pool_bytes(env_mod.memory(engine))
        finally:
            session.close()
        after_release = env_mod.pool_bytes(env_mod.memory(engine))
        rss = env_mod.rss_bytes()
        snap = {"cycle": i, "after_render": after_render, "after_release": after_release,
                "rss": rss, "render_ms": info["elapsed_ms"]}
        curve.append(snap)
        if i <= 3 or i % 5 == 0 or i == args.cycles:
            print(f"{i:5d} {env_mod.mb(after_release['pool_total']):8.1f} "
                  f"{env_mod.mb(after_render['frame_high_water']):8.1f} "
                  f"{env_mod.mb(after_release['persistent']):9.1f} "
                  f"{env_mod.mb(after_release['total']):8.1f} "
                  f"{env_mod.mb(rss):8.1f} {info['elapsed_ms']:9.0f}")

    def at(cycle: int) -> dict:
        return curve[cycle - 1]

    def verdict(what: str, before: int, after: int, warn=WARN_BYTES,
                fail=FAIL_BYTES) -> int:
        delta = after - before
        tag = "PASS"
        nonlocal failures
        if delta > fail:
            tag = "FAIL"
            failures += 1
        elif delta > warn:
            tag = "WARN"
        print(f"{tag:4}  {what}: {env_mod.mb(before):.2f} MB -> {env_mod.mb(after):.2f} MB "
              f"(delta {delta / 1024:+.0f} KiB)")
        return delta

    probe = args.probe
    print(f"\nbaseline cycle {probe} vs cycle {args.cycles}:")
    verdict("pool.total_bytes (after release)",
            at(probe)["after_release"]["pool_total"],
            at(args.cycles)["after_release"]["pool_total"])
    verdict("pool.frame_high_water_bytes (after render)",
            at(probe)["after_render"]["frame_high_water"],
            at(args.cycles)["after_render"]["frame_high_water"])
    verdict("persistent.bytes (after release)",
            at(probe)["after_release"]["persistent"],
            at(args.cycles)["after_release"]["persistent"])
    verdict("total_bytes (after release)",
            at(probe)["after_release"]["total"],
            at(args.cycles)["after_release"]["total"])
    verdict("process RSS", at(probe)["rss"], at(args.cycles)["rss"],
            warn=RSS_WARN_BYTES, fail=RSS_FAIL_BYTES)

    # 边界不变量：release 之后不该还有 live/pending 的池块被这个会话占着。
    tail = at(args.cycles)["after_release"]
    if tail["pool_live"] != 0 or tail["pool_pending"] != 0:
        print(f"WARN  after release: pool live={tail['pool_live']} pending={tail['pool_pending']}")

    engine.close()
    print(f"\n30-cycle curve: cycle 5 pool={env_mod.mb(at(probe)['after_release']['pool_total']):.1f} MB, "
          f"cycle {args.cycles} pool={env_mod.mb(at(args.cycles)['after_release']['pool_total']):.1f} MB; "
          f"high water {env_mod.mb(at(probe)['after_render']['frame_high_water']):.1f} -> "
          f"{env_mod.mb(at(args.cycles)['after_render']['frame_high_water']):.1f} MB")
    if args.json:
        Path(args.json).write_text(json.dumps({"curve": curve, "ok": failures == 0}, indent=2),
                                   encoding="utf-8")
    print(f"RESULT leak_check {'PASS' if failures == 0 else 'FAIL'} "
          f"{args.cycles - failures}/{args.cycles} cycles")
    return 0 if failures == 0 else 1


def main(argv=None) -> int:
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--cycles", type=int, default=30)
    p.add_argument("--probe", type=int, default=5, help="基准轮次（默认第 5 次）")
    p.add_argument("--size", default="1200x800")
    p.add_argument("--json", default=None)
    return run(p.parse_args(argv))


if __name__ == "__main__":
    sys.exit(main())
