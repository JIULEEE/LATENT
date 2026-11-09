#!/usr/bin/env bash
# 做什么：把 FR-14 / M4 的 Vulkan kernel（`spk_scene_latitude.comp` 的算术镜像）
#         和 CPU 参考 `slm::delta()` 放在一起跑数值对照：相对误差必须 < 1e-3。
# 为什么：宿主没有 Vulkan ICD，真机是唯一能跑 SPIR-V 的地方；但 kernel 是纯逐像素函数，
#         把它逐行镜像成 C++ 就能在宿主上钉住，改 `.comp` 不用拿真机当编译器。
# 用法：  bash engine-ohos/tests/scene_latitude_kernel/run.sh
# 退出码：0 = 全部通过；1 = 有失败（输出里 FAIL 行就是失败项）
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
CORE="${ROOT}/engine-ohos/upstream/engine/src/core"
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

# 与 overscan_raster/run.sh 同一条经验：gcc 的中间文件落在 %TEMP%\ 时会静默失败，
# mingw 认 TMP/TEMP 不认 TMPDIR，三个都钉到仓库内。
export TMPDIR="${OUT}/tmp"
export TMP="${TMPDIR}"
export TEMP="${TMPDIR}"
mkdir -p "${TMPDIR}"

case "${CXX}" in
  *mingw*|*msys*) PATH="$(cd "$(dirname "${CXX}")" && pwd):${PATH}"; export PATH ;;
esac

echo "==> 编译（真实源码 ${CORE}/latitude_fit.cpp）"
"${CXX}" -std=c++20 -O2 -Wall -Wextra \
  -I "${ROOT}/engine-ohos/upstream/engine/src" \
  -I "${CORE}" \
  "${ROOT}/engine-ohos/tests/scene_latitude_kernel/main.cpp" \
  "${CORE}/latitude_fit.cpp" \
  -o "${OUT}/scene_latitude_kernel_test.exe"

echo "==> 运行"
"${OUT}/scene_latitude_kernel_test.exe"
