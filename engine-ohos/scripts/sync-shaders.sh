#!/usr/bin/env bash
# 把构建产物里的 SPIR-V（build-verify/<abi>/engine/resources/vulkan/*.spv）
# 同步进 rawfile 的 spk/vulkan/，并逐文件校验内容一致。
#
# 为什么需要它：`build-hap.sh --app` 以前只数 rawfile 里 .spv 的个数（44 == 44
# 永远成立），从不比对内容，导致 v0.22–v0.28 的 HAP 一直打的是 2026-11-02 的
# 旧 kernel + 新编译的 liblatent.so。旧 `spk_sep_fir_acc` 把 `accumulate` 当布尔，
# 遇到 S1 引入的 `accumulate==2`（不分配累加器平面）就去读未初始化的池 buffer，
# 胶片模糊平面被写成垃圾，成片整体暗红（详见 测试报告）。
#
# 用法:
#   sync-shaders.sh --raw <rawfile>/spk --spv <build-verify>/<abi>/engine/resources/vulkan
#   sync-shaders.sh --check ...     # 只校验，不一致时退出码 1（CI/诊断用）
set -euo pipefail

RAW=""
SPV=""
CHECK=0

usage() {
    cat <<'EOF'
用法: sync-shaders.sh --raw DIR --spv DIR [--check]
  --raw DIR      rawfile 的 spk 目录（含 vulkan/ 子目录）
  --spv DIR      构建产物 vulkan 目录（*.spv 的权威来源）
  --check        只校验不写；不一致退出 1
  -h, --help
EOF
}

die() { echo "ERROR: $*" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --raw)   RAW="${2:?--raw 需要参数}"; shift 2 ;;
        --spv)   SPV="${2:?--spv 需要参数}"; shift 2 ;;
        --check) CHECK=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) die "未知参数: $1" ;;
    esac
done

[[ -n "$RAW" ]] || die "缺少 --raw"
[[ -n "$SPV" ]] || die "缺少 --spv"
[[ -d "$SPV" ]] || die "找不到构建产物目录: $SPV"
[[ -d "${RAW}/vulkan" ]] || die "找不到 rawfile SPIR-V 目录: ${RAW}/vulkan"

short_hash() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | cut -c1-12
    else
        cksum "$1" | cut -d' ' -f1
    fi
}

expected=0
fixed=0
mismatch=0
missing=0
for src in "$SPV"/*.spv; do
    [[ -f "$src" ]] || continue
    expected=$((expected + 1))
    base="$(basename "$src")"
    dst="${RAW}/vulkan/${base}"
    if [[ -f "$dst" ]] && cmp -s "$src" "$dst"; then
        continue
    fi
    if [[ ! -f "$dst" ]]; then
        missing=$((missing + 1))
        echo "  缺少 ${base}（构建产物 $(short_hash "$src")）"
    else
        mismatch=$((mismatch + 1))
        echo "  内容不一致 ${base}: rawfile $(short_hash "$dst") / 构建产物 $(short_hash "$src")"
    fi
    if [[ "$CHECK" == 1 ]]; then
        continue
    fi
    cp -f "$src" "$dst"
    cmp -s "$src" "$dst" || die "同步 ${base} 后仍然不一致"
    fixed=$((fixed + 1))
done

# rawfile 里多出来的 .spv 也要报：说明 kernel 已改名/删除，打包会带上一堆死文件。
extra=0
for dst in "${RAW}/vulkan"/*.spv; do
    [[ -f "$dst" ]] || continue
    [[ -f "${SPV}/$(basename "$dst")" ]] && continue
    extra=$((extra + 1))
    echo "  多余 ${dst}（构建产物里没有对应 kernel）"
done

actual=0
for dst in "${RAW}/vulkan"/*.spv; do
    [[ -f "$dst" ]] && actual=$((actual + 1))
done

echo "  SPIR-V: rawfile ${actual} / 构建产物 ${expected}，本次同步 ${fixed}，不一致 ${mismatch}，缺失 ${missing}，多余 ${extra}"
[[ "$actual" == "$expected" ]] || die "rawfile SPIR-V 数量 ${actual} != 构建产物 ${expected}"
[[ "$extra" == 0 ]] || die "rawfile 存在构建产物里没有的 SPIR-V"
if [[ "$CHECK" == 1 ]]; then
    [[ $((mismatch + missing)) == 0 ]] || die "rawfile SPIR-V 与构建产物不一致（${mismatch} 个不同、${missing} 个缺失）；跑一次不带 --check 的同步"
fi
