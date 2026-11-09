#!/usr/bin/env bash
# 做什么：跑局部调整掩码核（`spk_local_mask_apply`）的宿主断言 —— 线性
#         shape 0/1 的 sha256 回归锚点、径向 shape 2 的圆心/边缘/羽化单调、
#         ev=0 与未知 shape 的逐字节恒等。
# 为什么：shape 分支写错时 UI 只表现为"拖了没反应"或"整幅变亮"，宿主上一组
#         像素断言就能定位到具体哪条分支。
# 用法：  bash engine-ohos/tests/local_mask_kernel/run.sh
# 依赖：  已配置好的宿主构建目录 engine-ohos/build/host-tests（含 Vulkan）
# 退出码：0 = 全过；1 = 有 FAIL
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
BUILD="${ROOT}/engine-ohos/build/host-tests"
CMAKE="${OHOS_CMAKE:-D:/Software/DevEco Studio/sdk/default/openharmony/native/build-tools/cmake/bin/cmake.exe}"

if [[ ! -f "${BUILD}/CMakeCache.txt" ]]; then
  echo "ERROR: 缺少宿主构建目录 ${BUILD}/CMakeCache.txt" >&2
  echo "  先按 engine-ohos/upstream/engine/build-windows.ps1 配置一次。" >&2
  exit 1
fi

echo "==> 构建 spk_vulkan_local_adjust"
PATH="/c/msys64/mingw64/bin:${PATH}" "${CMAKE}" --build "${BUILD}" \
  --target spk_vulkan_local_adjust -j 8

echo "==> 运行"
PATH="/c/msys64/mingw64/bin:${PATH}" "${BUILD}/spk_vulkan_local_adjust.exe" "${BUILD}/resources"
