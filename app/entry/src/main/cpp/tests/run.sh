#!/usr/bin/env bash
# 做什么：FR-20b / M7 `raw_source` 的宿主侧验收（不需要设备、不需要 OHOS NDK）。
#   ① 失败路径：不存在的路径 / 非 RAW 字节 / 截断的 CR2 / 截断的 RAF → 必须是一句人话，不能崩；
#   ② 合成 CFA：4 种 Bayer 布局各走一遍 unpack→dcraw_process→16bit→float，并验线性性（输入×2→输出×2）；
#   ③ 真样张 sample-raw.dng：尺寸/位深/CFA/通道次序/码值级数逐项断言。
# 为什么要先编 LibRaw：单测刻意不 mock 它（mock 过的去马赛克证明不了参数集配错）。
#   75 个 .cpp 串行 -O1 约 40s，改动后重跑会命中缓存（libraw_host.a 比所有源码新就跳过）。
# 用法：  bash app/entry/src/main/cpp/tests/run.sh [--force]
# 退出码：0 = 全过；1 = 有 FAIL 或编译失败
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../../.." && pwd)"
APP_CPP="${ROOT}/app/entry/src/main/cpp"
LIBRAW="${APP_CPP}/third_party/libraw"
OUT="${ROOT}/engine-ohos/build-verify/host-tests"
OBJ="${OUT}/libraw-obj"
ARCHIVE="${OUT}/libraw_host.a"
FIXTURES="${ROOT}/engine-ohos/tests/fixtures"
mkdir -p "${OUT}" "${OBJ}"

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
CXX_DIR="$(cd "$(dirname "${CXX}")" && pwd)"
case "${CXX}" in
  *mingw*|*msys*) PATH="${CXX_DIR}:${PATH}"; export PATH ;;
esac
AR="${CXX_DIR}/ar.exe"
[[ -x "${AR}" ]] || AR="ar"

# 与 tiff16_reader/run.sh 同一条经验：gcc 的中间文件落在 %TEMP%\ 会静默失败
# （现象是编译器直接返回 1、一个字都不打），三个变量都钉到仓库内。
export TMPDIR="${OUT}/tmp"
export TMP="${TMPDIR}"
export TEMP="${TMPDIR}"
mkdir -p "${TMPDIR}"

if [[ "${1:-}" == "--force" || ! -f "${ARCHIVE}" ]] || \
   [[ -n "$(find "${LIBRAW}/src" -name '*.cpp' -newer "${ARCHIVE}" -print -quit)" ]]; then
  echo "==> 编译 LibRaw（0.22.2，NODEPS + USE_ZLIB，与 NDK 侧同一组宏）"
  rm -f "${OBJ}"/*.o
  ( cd "${OBJ}" && find "${LIBRAW}/src" -name '*.cpp' ! -name '*_ph.cpp' -print0 \
      | xargs -0 "${CXX}" -std=c++11 -O1 -w -DNODEPS -DUSE_ZLIB -DLIBRAW_NODLL -D_GNU_SOURCE \
          -I"${LIBRAW}" -c )
  rm -f "${ARCHIVE}"
  "${AR}" rcs "${ARCHIVE}" "${OBJ}"/*.o
else
  echo "==> LibRaw 缓存命中（${ARCHIVE}）；要重编加 --force"
fi

echo "==> 编译单测（raw_source.cpp + tests/raw_source_test.cpp）"
# -lpsapi 只有 Windows 需要（GetProcessMemoryInfo，FR-103 的峰值 RSS 断言用它）。
PEP_LIBS="-lz -lws2_32"
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) PEP_LIBS="${PEP_LIBS} -lpsapi" ;;
esac
if ! "${CXX}" -std=c++17 -O2 -Wall -Wextra \
      -I "${APP_CPP}" -I "${LIBRAW}" \
      "${APP_CPP}/tests/raw_source_test.cpp" \
      "${APP_CPP}/raw_source.cpp" \
      "${ARCHIVE}" ${PEP_LIBS} -o "${OUT}/raw_source_test.exe"; then
  echo "ERROR: 编译失败。需要 zlib（mingw: pacman -S mingw-w64-x86_64-zlib）、ws2_32（htonl）" >&2
  exit 1
fi

# FR-103 / M1：峰值 RSS 必须一档一个进程（进程级高水位只会涨不会降）。子进程由 bash 起，
# 而不是测试里 system()：MSYS 的 `/d/...` 路径在 cmd.exe 里是非法语法。
echo "==> 峰值内存子进程（FR-103：全解 vs 半尺寸，各一进程）"
for mode in synth-full synth-auto sample-full sample-auto; do
  "${OUT}/raw_source_test.exe" --rss "${mode}" "${FIXTURES}" > "${OUT}/rss_${mode}.txt" 2>&1 || true
  printf '    '; cat "${OUT}/rss_${mode}.txt"
done

echo "==> 运行"
"${OUT}/raw_source_test.exe" "${OUT}" "${FIXTURES}"
