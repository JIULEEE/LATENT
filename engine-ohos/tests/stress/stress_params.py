"""参数边界轮换：`kFields` 的每一行都取 min / max / 默认，单键改一次、
渲一次，断言不崩、输出不是全黑或全白。

为什么：引擎的 99 个字段里有相当一部分只在真机上被 UI 摆到过中间值。滑块
的两端才是 `validate_delta`、kernel 边界、数值溢出的真正入口——`crop_w` 的
1e-4、`print_exposure` 的 20、`rotation_deg` 的 ±45 度都在这里。一次跑完全
部字段，比在真机上用拇指试要快，也比「用户没拖到底所以没炸」可靠。

判据（每个值）：
  * `set_params` 不抛异常；枚举字符串被引擎**拒绝**（SPK_ERR_USER）记
    rejected，不算 FAIL——那张表里本来就有只接受一个值的枚举；
  * `spk_render("full")` 的 status >= 0（负数即 Vulkan/OOM 失败，记 FAIL）；
  * 输出均值在 (2, 253)（0..255 尺度）：全黑和全白都是「没渲」的两种长相；
  * 记录耗时，最后打印最慢的五个字段值。

崩溃可定位：每个值开渲之前先 flush 一行 `[i/n] key=value`，进程若被
segfault 带走，run_all.sh 的日志末行就是凶手。faulthandler 另外打一份栈。

用法：
  python engine-ohos/tests/stress/stress_params.py [--size 256x171] [--only grain]
                                                   [--json out.json]
退出码：0 = 全部通过（rejected 不算失败）；1 = 至少一个值 FAIL。
"""
from __future__ import annotations

import argparse
import faulthandler
import json
import sys
import time
from pathlib import Path

import spk_stress_env as env_mod

# 字符串字段没有 min/max，用「默认 + 一个已知合法的替代值」近似两端。
# 只列在这张表里的字段会被换第二个值；表外的字符串字段只测默认值。
# 单值枚举（contrast_mask_scheme=gaussian、scene_latitude_norm=power）刻意
# 不列——它们没有另一端可去，硬造一个值只会得到 SPK_ERR_USER。
ALTERNATES = {
    "film_stock": "kodak_gold_200",
    "print_stock": "kodak_ektacolor_edge",
    "auto_exposure_method": "average",
    "input_color_space": "sRGB",
    "output_color_space": "sRGB",
    "overscan_format": "120_6x7",
    "overscan_mode": "filed",
    "overscan_holes": "black",
    "overscan_carrier": "open",
    "overscan_gate": "closed",
}

MEAN_LO, MEAN_HI = 2.0, 253.0


def values_for(field: dict):
    """一个字段的三个测试值（去重后可能只有两个）。"""
    kind, default = field["type"], field["default"]
    if kind == "bool":
        vals = [False, default, True]
    elif field.get("range"):
        lo, hi = field["range"]
        if kind == "int":
            lo, hi = int(lo), int(hi)
        vals = [lo, default, hi]
    else:
        vals = [default]
        alt = ALTERNATES.get(field["name"])
        if alt is not None and alt != default:
            vals.append(alt)
    seen, out = set(), []
    for v in vals:
        key = (type(v).__name__, v)
        if key not in seen:
            seen.add(key)
            out.append(v)
    return out


def run(args) -> int:
    env = env_mod.prepare()
    engine, skip = env_mod.open_engine(env)
    if skip:
        print(f"SKIP: {skip}")
        print("RESULT stress_params SKIP 0/0 values (no vulkan)")
        return 0

    spk = env["spk"]
    caps = engine.capabilities()
    print(env_mod.env_line(env, engine, caps))
    engine.warm_up("kodak_portra_400", "kodak_portra_endura")

    w, h = (int(x) for x in args.size.lower().split("x"))
    image = env_mod.fixture(h, w)
    fields = engine.params_schema()["fields"]
    if args.only:
        needles = [s for s in args.only.split(",") if s]
        fields = [f for f in fields if any(s in f["name"] for s in needles)]
    total_values = sum(len(values_for(f)) for f in fields)
    print(f"\nframe {w}x{h}, {len(fields)} fields, {total_values} values, tier=full\n")

    session = engine.open(image, {})
    results, failures, rejected = [], 0, 0
    i = 0
    try:
        for field in fields:
            name, default = field["name"], field["default"]
            for value in values_for(field):
                i += 1
                # 先 flush：进程若崩在这一行之后，日志末行就是凶手。
                print(f"[{i}/{total_values}] {name}={value!r}", flush=True)
                t0 = time.time()
                try:
                    session.set_params({name: value})
                except spk.EngineError as exc:
                    rejected += 1
                    print(f"    rejected: {exc}", flush=True)
                    results.append({"field": name, "value": value, "ok": None,
                                    "rejected": str(exc)})
                    continue
                status, info, error = env_mod.render_result(session, spk, "full")
                wall_ms = (time.time() - t0) * 1000.0
                if info is None:
                    failures += 1
                    print(f"    FAIL status={status} {error}", flush=True)
                    results.append({"field": name, "value": value, "ok": False,
                                    "status": status, "error": error})
                else:
                    ok = MEAN_LO < info["mean8"] < MEAN_HI
                    if not ok:
                        failures += 1
                    print(f"    mean8={info['mean8']:.2f} render={info['elapsed_ms']:.0f}ms "
                          f"wall={wall_ms:.0f}ms {'PASS' if ok else 'FAIL mean out of (2,253)'}",
                          flush=True)
                    results.append({"field": name, "value": value, "ok": ok,
                                    "mean8": info["mean8"],
                                    "render_ms": info["elapsed_ms"], "wall_ms": wall_ms,
                                    "sha1": info["sha1"], "size": f"{info['width']}x{info['height']}"})
            # 回到默认，保证下一个字段是「单键轮换」而不是累积状态。
            try:
                session.set_params({name: default})
            except spk.EngineError as exc:
                print(f"    WARN restore {name} failed: {exc}", flush=True)
    finally:
        session.close()
        engine.close()

    slow = sorted((r for r in results if r.get("ok") is not None),
                  key=lambda r: r.get("render_ms", 0.0), reverse=True)[:5]
    print("\nslowest values:")
    for r in slow:
        print(f"  {r['render_ms']:8.0f} ms  {r['field']}={r['value']!r}")

    tested = sum(1 for r in results if r.get("ok") is not None)
    passed = tested - failures
    print(f"\n{passed}/{tested} values pass, {failures} fail, {rejected} rejected by "
          f"validate_delta, {len(fields)} fields")
    if args.json:
        Path(args.json).write_text(json.dumps({"results": results, "ok": failures == 0},
                                              indent=2, default=str), encoding="utf-8")
    print(f"RESULT stress_params {'PASS' if failures == 0 else 'FAIL'} {passed}/{tested} values")
    return 0 if failures == 0 else 1


def main(argv=None) -> int:
    faulthandler.enable()
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--size", default="256x171", help="夹具尺寸 宽x高，默认 256x171")
    p.add_argument("--only", default=None, help="只跑名字含这些子串的字段（逗号分隔）")
    p.add_argument("--json", default=None, help="把逐值结果写成 JSON")
    return run(p.parse_args(argv))


if __name__ == "__main__":
    sys.exit(main())
