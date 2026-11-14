#!/usr/bin/env bash
# 做什么：跑 `scanner_lens_blur` 分辨率缩放的宿主断言（engine src/pipeline/scanner_blur.hpp），
#         并读 pipeline.cpp 源码确认节点与 blur demand 都走同一个函数。
# 为什么：v0.55.0 前扫描虚化是各档原始像素，1600 画布与 3400 导出的相对模糊差 2.1 倍。
# 用法：  bash engine-ohos/tests/scanner_blur/run.sh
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
[[ -n "${CXX}" ]] || { echo "ERROR: 找不到 C++ 编译器" >&2; exit 1; }

export TMPDIR="${OUT}/tmp"; export TMP="${TMPDIR}"; export TEMP="${TMPDIR}"
mkdir -p "${TMPDIR}"
case "${CXX}" in
  *mingw*|*msys*) PATH="$(cd "$(dirname "${CXX}")" && pwd):${PATH}"; export PATH ;;
esac

SRC="${ROOT}/engine-ohos/upstream/engine/src/pipeline"
"${CXX}" -std=c++20 -O2 -Wall -Wextra -I "${SRC}" \
  "${ROOT}/engine-ohos/tests/scanner_blur/main.cpp" -o "${OUT}/scanner_blur_test.exe"
"${OUT}/scanner_blur_test.exe" "${SRC}/pipeline.cpp"
