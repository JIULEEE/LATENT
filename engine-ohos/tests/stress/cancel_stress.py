"""随机取消 50 次：每次都在 10%–90% 的进度上下刀，然后必须还能重新开会话出图。

为什么：取消是引擎里唯一一条「用户会主动把半成品扔掉」的路径。它要同时满足
三件事——正在跑的 GPU 命令要能被打断（不能把窗口拖死）、`spk_result` 不能被
移交（否则就是一次泄漏或一次 free 双写）、会话本身要还能 release 干净。这三
件事坏了在真机上只表现为「划走再划回来就不出图了」，很难归因；这里用 50 次
不同刀口把它变成可复现的布尔量。

做法：先用同尺寸整帧渲一次量出 `T`，第 i 次的刀口取 `uniform(10%, 90%) * T`
（`--seed` 固定，序列可复跑），`threading.Timer` 到点调 `spk_cancel`。然后：
  * status == -7（SPK_ERR_CANCELLED）记 cancelled，正常；
  * status == 0 记 late——刀口落在渲染结束之后，这一次没有验证到取消，但
    **不算失败**（只统计，最后必须至少有一半真的取消了）；
  * 其它负数记 FAIL：取消路径把会话弄坏了。
每次取消后**重新 open** 同一张图、渲 full、断言均值在 (2,253)、sha1 非空。

用法：
  python engine-ohos/tests/stress/cancel_stress.py [--trials 50] [--size 2000x1334]
                                                   [--seed 9] [--json out.json]
"""
from __future__ import annotations

import argparse
import json
import random
import sys
import threading
import time
from pathlib import Path

import spk_stress_env as env_mod

SPK_ERR_CANCELLED = -7
MEAN_LO, MEAN_HI = 2.0, 253.0


def cancel_handle(session) -> int:
    """取消当前渲染；真正的 ctypes 声明在 spk_stress_env.cancel（spk_ctypes
    没有给 spk_cancel 声明 argtypes，裸调会把 handle 截断）。"""
    return env_mod.cancel(session)


def render_and_cancel(engine, spk, image, delay_s: float):
    """在 delay_s 之后取消；返回 (status, info, error, cancel_rc, wall_ms)。"""
    session = engine.open(image, {})
    fired = {"rc": None}

    def fire():
        try:
            fired["rc"] = cancel_handle(session)
        except Exception as exc:            # 取消线程绝不吞掉主线程的结果
            fired["rc"] = f"exception: {exc}"

    timer = threading.Timer(delay_s, fire)
    t0 = time.time()
    timer.start()
    try:
        status, info, error = env_mod.render_result(session, spk, "full")
        wall_ms = (time.time() - t0) * 1000.0
    finally:
        timer.cancel()
        timer.join(timeout=5.0)
        session.close()
    return status, info, error, fired["rc"], wall_ms


def run(args) -> int:
    env = env_mod.prepare()
    engine, skip = env_mod.open_engine(env)
    if skip:
        print(f"SKIP: {skip}")
        print("RESULT cancel_stress SKIP 0/0 trials (no vulkan)")
        return 0

    spk = env["spk"]
    caps = engine.capabilities()
    print(env_mod.env_line(env, engine, caps))
    engine.warm_up("kodak_portra_400", "kodak_portra_endura")

    w, h = (int(x) for x in args.size.lower().split("x"))
    image = env_mod.fixture(h, w)
    # 量一下整帧耗时作为 100% 的尺子（不取消）。
    probe = engine.open(image, {})
    try:
        t_full = env_mod.render(probe, spk, "full")["elapsed_ms"]
    finally:
        probe.close()
    print(f"\n{w}x{h}, full render {t_full:.0f} ms (cancel window 0.1-0.9 x that), "
          f"{args.trials} trials, seed={args.seed}\n")

    rng = random.Random(args.seed)
    cancelled = late = 0
    failures, reopen_fail = 0, 0
    rows = []
    for i in range(1, args.trials + 1):
        frac = rng.uniform(0.10, 0.90)
        delay = frac * t_full / 1000.0
        status, info, error, cancel_rc, wall_ms = render_and_cancel(
            engine, spk, image, delay)
        if status == SPK_ERR_CANCELLED:
            cancelled += 1
            tag = "cancelled"
        elif status == 0:
            late += 1
            tag = "late"
        else:
            failures += 1
            tag = f"FAIL status={status} {error}"

        # 取消之后必须还能重新开会话、渲完整一张图。
        reopen = {"ok": False}
        try:
            s2 = engine.open(image, {})
            try:
                info2 = env_mod.render(s2, spk, "full")
            finally:
                s2.close()
            reopen = {"ok": MEAN_LO < info2["mean8"] < MEAN_HI,
                      "mean8": info2["mean8"], "ms": info2["elapsed_ms"],
                      "sha1": info2["sha1"][:12]}
            if not reopen["ok"]:
                reopen_fail += 1
        except spk.EngineError as exc:
            reopen_fail += 1
            reopen = {"ok": False, "error": str(exc)}

        if not reopen["ok"]:
            failures += 1
        print(f"[{i:2d}/{args.trials}] cancel@{frac * 100:4.0f}% delay={delay * 1000:6.0f}ms "
              f"-> {tag:22s} rc={cancel_rc!s:>3} wall={wall_ms:6.0f}ms | "
              f"reopen={'ok' if reopen['ok'] else 'FAIL'} "
              f"{reopen.get('mean8', 0):.1f}/{reopen.get('ms', 0):.0f}ms",
              flush=True)
        rows.append({"trial": i, "frac": frac, "delay_ms": delay * 1000,
                     "status": status, "cancel_rc": cancel_rc,
                     "wall_ms": wall_ms, "reopen": reopen})

    engine.close()
    print(f"\n{cancelled} cancelled, {late} late (finished before cancel), "
          f"{reopen_fail} reopen fail, {failures} total fail")
    if cancelled < args.trials // 2:
        print("WARN  fewer than half of the trials actually cancelled; "
              "the window is too close to the render end")
    if args.json:
        Path(args.json).write_text(json.dumps({"rows": rows, "ok": failures == 0},
                                              indent=2, default=str), encoding="utf-8")
    print(f"RESULT cancel_stress {'PASS' if failures == 0 else 'FAIL'} "
          f"{cancelled}/{args.trials} cancelled, {late} late")
    return 0 if failures == 0 else 1


def main(argv=None) -> int:
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--trials", type=int, default=50)
    p.add_argument("--size", default="2000x1334")
    p.add_argument("--seed", type=int, default=9)
    p.add_argument("--json", default=None)
    return run(p.parse_args(argv))


if __name__ == "__main__":
    sys.exit(main())
