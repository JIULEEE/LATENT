#!/usr/bin/env bash
# 从零构建 LATENT 引擎（libspektralab_engine.a / libspektralab_core.a / libspk_volk.a + 45 个 Vulkan SPIR-V）。
# 幂等：重复执行会复用 build-verify/<arch>；--clean 才会删除重建。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=env.sh
source "${SCRIPT_DIR}/env.sh"

ROOT="$SPEKTRALAB_ROOT"
BUILD_ROOT="${ROOT}/build-verify"
ABI="arm64"
BUILD_TYPE="Release"
JOBS=""
CLEAN=0

usage() {
    cat <<'EOF'
用法: build-engine.sh [选项]
  --abi arm64|x86_64|all   目标 ABI（默认 arm64）
  --build-type Debug|Release
  --clean                  删除 build-verify/<arch> 后从零配置
  --jobs N                 并行编译任务数（默认 CPU 核数）
  -h, --help
环境变量: DEVECO_HOME / DEVECO_SDK_HOME / OHOS_NDK / OHOS_GLSLANG / OHOS_CMAKE / OHOS_NINJA
EOF
}

die() { echo "ERROR: $*" >&2; exit 1; }
log() { printf '\n==> %s\n' "$*"; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --abi)        ABI="${2:?--abi 需要参数}"; shift 2 ;;
        --build-type) BUILD_TYPE="${2:?--build-type 需要参数}"; shift 2 ;;
        --clean)      CLEAN=1; shift ;;
        --jobs)       JOBS="${2:?--jobs 需要参数}"; shift 2 ;;
        -h|--help)    usage; exit 0 ;;
        *)            die "未知参数: $1（用 --help 查看）" ;;
    esac
done

case "$ABI" in
    arm64)  ABIS=("arm64:aarch64") ;;
    x86_64) ABIS=("x86_64:x86_64") ;;
    all)    ABIS=("arm64:aarch64" "x86_64:x86_64") ;;
    *)      die "--abi 只能是 arm64|x86_64|all，收到: $ABI" ;;
esac

case "${BUILD_TYPE,,}" in
    debug)   BUILD_TYPE="Debug" ;;
    release) BUILD_TYPE="Release" ;;
    *)       die "--build-type 只能是 Debug|Release，收到: $BUILD_TYPE" ;;
esac

[[ -n "$JOBS" ]] || JOBS="$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)"
[[ "$JOBS" =~ ^[1-9][0-9]*$ ]] || die "--jobs 必须是正整数，收到: $JOBS"

# ---- 工具存在性检查（报错时打印期望路径） -----------------------------------
[[ -x "$OHOS_CMAKE" ]] || die "找不到 cmake: $OHOS_CMAKE
  期望: <NDK>/build-tools/cmake/bin/cmake.exe
  修复: 设置 OHOS_CMAKE 或检查 DEVECO_SDK_HOME"
[[ -x "$OHOS_NINJA" ]] || die "找不到 ninja: $OHOS_NINJA
  期望: D:/Software/Python/Python38/Scripts/ninja.exe 或 PATH 中的 ninja
  修复: 设置 OHOS_NINJA"
[[ -x "$OHOS_GLSLANG" ]] || die "找不到 glslangValidator: $OHOS_GLSLANG
  期望: <SDK>/default/openharmony/toolchains/glslang_validator.exe
  修复: 设置 OHOS_GLSLANG"
[[ -f "$OHOS_NDK/sysroot/usr/include/vulkan/vulkan.h" ]] || die "NDK 中缺 Vulkan 头文件: $OHOS_NDK/sysroot/usr/include/vulkan/vulkan.h
  修复: 设置 OHOS_NDK 指向 .../sdk/default/openharmony/native"
[[ -f "$OHOS_NDK/sysroot/usr/lib/aarch64-linux-ohos/libvulkan.so" || \
   -f "$OHOS_NDK/sysroot/usr/lib/aarch64-linux-ohos/libvulkan.so.1" ]] || \
    echo "WARN: 未找到 sysroot 中的 libvulkan.so（x86_64 构建可忽略）"

NM="${OHOS_NDK}/llvm/bin/llvm-nm.exe"
READELF="${OHOS_NDK}/llvm/bin/llvm-readelf.exe"
[[ -x "$NM" ]] || NM="$(command -v llvm-nm 2>/dev/null || true)"
[[ -x "$READELF" ]] || READELF="$(command -v llvm-readelf 2>/dev/null || true)"

now_ms() {
    local ns
    ns="$(date +%s%N 2>/dev/null || true)"
    if [[ "$ns" =~ ^[0-9]+$ ]]; then
        echo $((ns / 1000000))
    else
        echo $(($(date +%s) * 1000))
    fi
}
fmt_sec() { awk -v ms="$1" 'BEGIN { printf "%.1f s", ms/1000 }'; }

artifact_line() {
    local f="$1" rel size sha
    [[ -f "$f" ]] || return 0
    rel="${f#"$ROOT"/}"
    size="$(stat -c%s "$f" 2>/dev/null || stat -f%z "$f")"
    sha="$(sha256sum "$f" | cut -c1-8)"
    printf '  %-56s %10s B  %s\n' "$rel" "$size" "$sha"
}

build_one() {
    local label="$1" arch="$2"
    local bld="${BUILD_ROOT}/${label}"
    local engine_bld="${bld}/engine"
    local engine_lib="${engine_bld}/libspektralab_engine.a"
    local core_lib="${engine_bld}/libspektralab_core.a"
    local volk_lib="${engine_bld}/libspk_volk.a"

    log "配置 ${label} (${BUILD_TYPE}) -> ${engine_bld#"$ROOT"/}"
    [[ "$CLEAN" == 1 ]] && rm -rf "$bld"
    mkdir -p "$engine_bld"

    local t0 t1
    t0="$(now_ms)"
    "$OHOS_CMAKE" \
        -Wno-dev \
        -S "${ROOT}/upstream/engine" \
        -B "$engine_bld" \
        -G Ninja \
        -DCMAKE_MAKE_PROGRAM="$OHOS_NINJA" \
        -DCMAKE_TOOLCHAIN_FILE="${ROOT}/toolchain-ohos.cmake" \
        -DOHOS_ARCH="$arch" \
        -DOHOS_NDK="$OHOS_NDK" \
        -DCMAKE_BUILD_TYPE="$BUILD_TYPE" \
        -DCMAKE_CXX_STANDARD=20 \
        -DCMAKE_CXX_STANDARD_REQUIRED=ON \
        -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
        -DSPEKTRALAB_VULKAN_HEADERS="${OHOS_NDK}/sysroot/usr/include" \
        -DSPEKTRALAB_GLSLANG="$OHOS_GLSLANG" \
        -DSPEKTRALAB_REQUIRE_VULKAN=ON \
        -DSPEKTRALAB_BUILD_TEST_DLL=OFF \
        -DSPEKTRALAB_BUILD_HOST=OFF \
        -DBUILD_TESTING=OFF
    t1="$(now_ms)"
    printf '    configure: %s\n' "$(fmt_sec $((t1 - t0)))"

    log "编译 ${label} (-j ${JOBS})"
    t0="$(now_ms)"
    "$OHOS_CMAKE" --build "$engine_bld" -j "$JOBS"
    t1="$(now_ms)"
    printf '    build: %s\n' "$(fmt_sec $((t1 - t0)))"

    # ---- 产物校验：绝对不能静默产出 CPU-only 库 -----------------------------
    local lib
    for lib in "$engine_lib" "$core_lib" "$volk_lib"; do
        [[ -f "$lib" ]] || die "构建结束但缺少静态库产物: $lib"
    done
    if [[ -n "$NM" ]]; then
        # `nm "$engine_lib" | grep -q` is a SIGPIPE race, not a check: grep exits at
        # the match, llvm-nm then dies of "IO failure on output stream", and
        # `pipefail` above turns that into a failed gate even though the symbol
        # is present. Write the table out and grep the file -- same check, no early
        # close, and the message still names the CPU-only build.
        local syms="${engine_bld}/.symbols.txt"
        "$NM" "$engine_lib" > "$syms" 2>/dev/null || true
        grep -q ' T spk_engine_create' "$syms" || die \
            "$engine_lib 中找不到 spk_engine_create：这是 CPU-only 构建（Vulkan 未生效）"
        rm -f "$syms"
    fi
    if [[ -n "$READELF" ]]; then
        local hdrs="${engine_bld}/.readelf.txt"
        "$READELF" -h "$engine_lib" > "$hdrs" 2>/dev/null || true
        grep -q 'Machine:.*AArch64\|Machine:.*X86-64' "$hdrs" || {
            rm -f "$hdrs"
            die "$engine_lib 架构不符合预期"
        }
        rm -f "$hdrs"
    fi

    local spv_dir="${engine_bld}/resources/vulkan"
    local spv_count
    spv_count="$(find "$spv_dir" -maxdepth 1 -name '*.spv' 2>/dev/null | wc -l | tr -d ' ')"
    [[ "$spv_count" == "45" ]] || die "SPIR-V 数量应为 45，实际 ${spv_count}（${spv_dir}）"

    local res_dir="${engine_bld}/resources"
    local res_count
    res_count="$(find "$res_dir" -type f | wc -l | tr -d ' ')"
    [[ "$res_count" -ge 67 ]] || die "资源文件数量异常: ${res_count}（期望 >= 67）"

    log "产物清单 ${label}"
    artifact_line "$engine_lib"
    artifact_line "$core_lib"
    artifact_line "$volk_lib"
    local f
    for f in "$spv_dir"/*.spv; do
        artifact_line "$f"
    done
    printf '  %-56s %10s   %s files\n' \
        "build-verify/${label}/engine/resources/ (dir)" "$(du -sh "$res_dir" | cut -f1)" "$res_count"
    echo "  SPIR-V: ${spv_count} 个，位于 ${spv_dir#"$ROOT"/}/"
}

log "工具链"
echo "  cmake   : $OHOS_CMAKE"
echo "  ninja   : $OHOS_NINJA"
echo "  clang   : $OHOS_NDK/llvm/bin"
echo "  glslang : $OHOS_GLSLANG"
echo "  build   : $BUILD_ROOT"

for pair in "${ABIS[@]}"; do
    build_one "${pair%%:*}" "${pair##*:}"
done

log "完成"
