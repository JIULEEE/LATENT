#!/usr/bin/env bash
# 做什么：M6 / FR-20「16bit TIFF 输入解码器」的宿主侧验收（不需要设备、不需要 OHOS NDK）。
#   ① 自造 4 个样本（无压缩多 strip / Deflate+predictor2 / LZW / Gray8），断言解码逐点相等（误差 0）；
#   ② 反解 libtiff（经 Pillow）压出来的 fixture——外部真值，钉死 LZW 提前换宽与 deflate 两种封装；
#   ③ 6 个非法样本断言 reason 原文逐字命中。
# 为什么宿主就能验：解码器只依赖 <cstdint>/<cstdio>/<zlib.h>，没有 OHOS 头文件；数值是否正确
#   和设备无关，真机只需要验「这条路在 ArkTS 里被走通」，不该让「设备掉线」挡住算术验证。
# 用法：  bash engine-ohos/tests/tiff16_reader/run.sh
# 退出码：0 = 全过；1 = 有 FAIL（FAIL 行就是失败项）
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
OUT="${ROOT}/engine-ohos/build-verify/host-tests"
APP_CPP="${ROOT}/app/entry/src/main/cpp"
FIXTURES="${ROOT}/engine-ohos/tests/tiff16_reader/fixtures"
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

# 与 di_encode_kernel/run.sh 同一条经验：gcc 的中间文件落在 %TEMP%\ 会静默失败
# （现象是 g++ 直接返回 1、一个字都不打），TMP/TMPDIR/TEMP 三个都钉到仓库内。
export TMPDIR="${OUT}/tmp"
export TMP="${TMPDIR}"
export TEMP="${TMPDIR}"
mkdir -p "${TMPDIR}"
case "${CXX}" in
  *mingw*|*msys*) PATH="$(cd "$(dirname "${CXX}")" && pwd):${PATH}"; export PATH ;;
esac

echo "==> 编译（解码器 ${APP_CPP}/tiff16_reader.cpp + 单测 ${ROOT}/engine-ohos/tests/tiff16_reader/main.cpp）"
if ! "${CXX}" -std=c++17 -O2 -Wall -Wextra \
      -I "${APP_CPP}" \
      "${ROOT}/engine-ohos/tests/tiff16_reader/main.cpp" \
      "${APP_CPP}/tiff16_reader.cpp" \
      -lz -o "${OUT}/tiff16_reader_test.exe"; then
  echo "ERROR: 编译失败。Deflate 档需要 zlib（mingw: pacman -S mingw-w64-x86_64-zlib）" >&2
  exit 1
fi

echo "==> 运行"
"${OUT}/tiff16_reader_test.exe" "${OUT}" "${FIXTURES}"
