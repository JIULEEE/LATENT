#!/usr/bin/env bash
# R9 压测总入口：一次跑完四组，末尾打一张 PASS/FAIL 汇总表。
#
#   bash engine-ohos/tests/stress/run_all.sh              # 全量（默认）
#   bash engine-ohos/tests/stress/run_all.sh --quick      # 冒烟（几十秒）
#   SPK_ENGINE_ROOT=/path/to/repo bash .../run_all.sh     # 显式引擎根
#
# 约定：
#   * `SPK_ENGINE_ROOT` 定位引擎根（可以给仓库根，也可以给 engine-ohos/）；
#     不给就按本脚本的位置推回 engine-ohos/。
#   * 每个脚本自报一行 `RESULT <name> PASS|FAIL|SKIP ...`，这张表只聚合那一行；
#     没有 RESULT 行但有非零退出码也算 FAIL（崩在打印之前）。
#   * 无 Vulkan 的宿主：每个脚本打 `SKIP: no-vulkan ...`，汇总里记 SKIP，
#     整体退出码 0——「这台机器没有 GPU」不是引擎的错。
#   * 日志落在 tests/stress/logs/<script>.log，失败时先看那里。
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENGINE_ROOT="${SPK_ENGINE_ROOT:-$(cd "$HERE/../.." && pwd)}"
LOGS="$HERE/logs"
mkdir -p "$LOGS"

QUICK=0
for arg in "$@"; do
    case "$arg" in
        --quick) QUICK=1 ;;
        -h|--help) sed -n '2,18p' "${BASH_SOURCE[0]}"; exit 0 ;;
        *) echo "unknown argument: $arg" >&2; exit 2 ;;
    esac
done

# numpy 必须在。python3 常常是「有解释器没 numpy」，所以逐个试到能 import 为止。
PY=""
for cand in "${PYTHON:-}" python python3 py; do
    [ -n "$cand" ] || continue
    if "$cand" -c 'import numpy' >/dev/null 2>&1; then PY="$cand"; break; fi
done
if [ -z "$PY" ]; then
    echo "FAIL: 找不到带 numpy 的 python（试过 python/python3/py；可用 PYTHON=... 指定）" >&2
    exit 1
fi

export SPK_ENGINE_ROOT="$ENGINE_ROOT"
export PYTHONIOENCODING=utf-8
echo "engine_root=$ENGINE_ROOT"
echo "python=$PY ($("$PY" -c 'import sys,numpy;print(sys.version.split()[0], "numpy", numpy.__version__)'))"
echo "mode=$([ "$QUICK" = 1 ] && echo quick || echo full)"
echo

names=(); results=(); details=(); secs=()

run_one() {
    local name="$1"; shift
    local log="$LOGS/$name.log"
    echo "=== $name ==="
    local t0 ts
    t0=$(date +%s)
    "$PY" "$HERE/$name.py" "$@" 2>&1 | tee "$log"
    local rc=${PIPESTATUS[0]}
    ts=$(( $(date +%s) - t0 ))

    local line detail result
    line=$(grep -E '^RESULT ' "$log" | tail -1)
    if [ -n "$line" ]; then
        detail="${line#RESULT $name }"
        result="${detail%% *}"
        detail="${detail#* }"
    elif grep -q '^SKIP: no-vulkan' "$log"; then
        result="SKIP"; detail="no-vulkan"
    elif [ "$rc" -eq 0 ]; then
        result="PASS"; detail="(no RESULT line)"
    else
        result="FAIL"; detail="exit=$rc, 无 RESULT 行（崩在汇总前？看日志尾部）"
    fi
    names+=("$name"); results+=("$result"); details+=("$detail"); secs+=("$ts")
    echo
}

if [ "$QUICK" = 1 ]; then
    run_one stress_sizes  --sizes 64x64,320x214,1200x800 --strips 0,512
    run_one stress_params --size 128x85 --only grain,crop
    run_one leak_check    --cycles 8 --probe 5 --size 320x214
    run_one cancel_stress --trials 8 --size 1200x800
else
    run_one stress_sizes
    run_one stress_params
    run_one leak_check    --cycles 30 --probe 5 --size 1200x800
    run_one cancel_stress --trials 50 --size 2000x1334
fi

echo "=========================== SUMMARY ==========================="
printf '%-14s %-5s %8s  %s\n' "script" "res" "sec" "detail"
fail=0; skip=0
for i in "${!names[@]}"; do
    printf '%-14s %-5s %8s  %s\n' "${names[$i]}" "${results[$i]}" "${secs[$i]}s" "${details[$i]}"
    [ "${results[$i]}" = "FAIL" ] && fail=$((fail + 1))
    [ "${results[$i]}" = "SKIP" ] && skip=$((skip + 1))
done
total=${#names[@]}
echo "---------------------------------------------------------------"
if [ "$fail" -gt 0 ]; then
    echo "OVERALL FAIL  $((total - fail - skip))/$total pass, $fail fail, $skip skip"
    echo "logs: $LOGS"
    exit 1
fi
echo "OVERALL PASS  $((total - skip))/$total pass, $skip skip"
echo "logs: $LOGS"
exit 0
