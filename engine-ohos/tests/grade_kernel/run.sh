#!/usr/bin/env bash
# 做什么：跑调色核的宿主侧断言（`app/entry/src/main/cpp/grade_kernel.h`）——
#         锚点 A1（中性逐字节相同）、6 支滑杆的方向、A2 的耗时参考。
# 为什么：真机上「零调色是否与基线逐字节相同」只能靠 `cmp` 运气对上，而核是纯逐像素
#         函数；在宿主上把 v0.34.x 的量化循环照抄一份做对照，3 秒就能钉死。
# 用法：  bash engine-ohos/tests/grade_kernel/run.sh
# 退出码：0 = 全过；1 = 有 FAIL
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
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

# gcc 的中间文件落在 %TEMP%\ 时会静默失败，三个变量都钉到仓库内。
export TMPDIR="${OUT}/tmp"
export TMP="${TMPDIR}"
export TEMP="${TMPDIR}"
mkdir -p "${TMPDIR}"

case "${CXX}" in
  *mingw*|*msys*) PATH="$(cd "$(dirname "${CXX}")" && pwd):${PATH}"; export PATH ;;
esac

echo "==> 编译（头文件 ${ROOT}/app/entry/src/main/cpp/grade_kernel.h）"
"${CXX}" -std=c++20 -O2 -Wall -Wextra \
  -I "${ROOT}/app/entry/src/main/cpp" \
  "${ROOT}/engine-ohos/tests/grade_kernel/main.cpp" \
  -o "${OUT}/grade_kernel_test.exe"

echo "==> 运行"
"${OUT}/grade_kernel_test.exe"
