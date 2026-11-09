#!/usr/bin/env bash
# 做什么：把 M7 Stage C/F 的覆盖率光栅器（`overscan_host.cpp` 的真实源码，不是副本）
#         在宿主上编出来跑一组断言：解析面积精度 / 确定性 / 边缘单调 / 全分辨率条带耗时 / 文字度量。
# 为什么：真机上的 stage 11/12 需要 Vulkan 设备，宿主机没有 ICD；但光栅器是纯 CPU 代码，
#         任何一次改它都必须先在宿主上跑通，否则就是在拿真机当编译器的调试器。
# 用法：  bash engine-ohos/tests/overscan_raster/run.sh [--fonts <dir>]
# 退出码：0 = 全部通过；1 = 有失败（输出里 FAIL 行就是失败项）
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SRC="${ROOT}/engine-ohos/upstream/engine/src/pipeline"
OUT="${ROOT}/engine-ohos/build-verify/host-tests"
mkdir -p "${OUT}"

pick_cxx() {
  if [[ -n "${CXX:-}" ]]; then echo "${CXX}"; return; fi
  local c
  for c in g++ clang++ /c/msys64/mingw64/bin/g++.exe /mingw64/bin/g++.exe; do
    if command -v "$c" >/dev/null 2>&1; then echo "$c"; return; fi
  done
  echo ""
}
CXX="$(pick_cxx)"
if [[ -z "${CXX}" ]]; then
  echo "ERROR: 找不到 C++ 编译器（Windows：装 mingw 或设 CXX=/c/msys64/mingw64/bin/g++.exe）" >&2
  exit 1
fi

# gcc 的中间文件默认落在 %TEMP%\，这台机器上 cc1plus 在那种目录里会静默失败（exit 1，零输出）。
# 钉一个仓库内的 TMPDIR，顺带让构建产物可以整体删除。
# 注意：mingw 的 gcc 认 `TMP`/`TEMP`，不认 `TMPDIR` —— 三个都要设。
export TMPDIR="${OUT}/tmp"
export TMP="${TMPDIR}"
export TEMP="${TMPDIR}"
mkdir -p "${TMPDIR}"

# 字体目录：默认指向仓库里随包发的那 5 个 Nimbus
FONTS_DIR="${ROOT}/engine-ohos/third_party/fonts"
if [[ "${1:-}" == "--fonts" ]]; then FONTS_DIR="$2"; fi
export OVS_FONT_DIR="${FONTS_DIR}"

# mingw 的 cc1plus/as/ld 依赖同目录的 DLL；PATH 里没有 mingw64/bin 时它们会静默退出（exit 1，零输出）。
# 把编译器所在目录塞进 PATH 就恢复正常。
case "${CXX}" in
  *mingw*|*msys*) PATH="$(cd "$(dirname "${CXX}")" && pwd):${PATH}"; export PATH ;;
esac

echo "==> 编译（真实源码 ${SRC}/overscan_host.cpp）"
"${CXX}" -std=c++20 -O2 -Wall -Wextra \
  -I "${SRC}" -I "${ROOT}/engine-ohos/upstream/engine/src" \
  -I "${ROOT}/engine-ohos/upstream/engine/src/core" \
  "${ROOT}/engine-ohos/tests/overscan_raster/main.cpp" \
  "${SRC}/overscan_host.cpp" \
  -o "${OUT}/overscan_raster_test.exe"

echo "==> 运行"
"${OUT}/overscan_raster_test.exe"
