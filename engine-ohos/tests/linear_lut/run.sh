#!/usr/bin/env bash
# 做什么：跑线性化提速（`app/entry/src/main/cpp/srgb_lut.h`）的宿主侧断言——
#         256 个 8bit 码值逐位相同、65536 个 16bit 码值逐位相同、4640×3472 随机图
#         新旧输出 memcmp/sha256 相同、旧实现 vs 新实现的耗时与倍率。
# 为什么：真机 `convert: RGBA8 -> linear f32 in 1651.3 ms` 是 48 M 次 std::pow；
#         提速必须逐位等价，否则下游所有影调断言全部失效。
# 用法：  bash engine-ohos/tests/linear_lut/run.sh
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

echo "==> 编译（头文件 ${ROOT}/app/entry/src/main/cpp/srgb_lut.h）"
"${CXX}" -std=c++20 -O2 -Wall -Wextra -pthread \
  -I "${ROOT}/app/entry/src/main/cpp" \
  "${ROOT}/engine-ohos/tests/linear_lut/main.cpp" \
  -o "${OUT}/linear_lut_test.exe"

echo "==> 运行"
"${OUT}/linear_lut_test.exe"
