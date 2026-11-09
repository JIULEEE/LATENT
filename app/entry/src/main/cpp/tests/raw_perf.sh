#!/usr/bin/env bash
# 做什么：跑 FR-20b 的 RAW 性能/内存实测（宿主，不需要设备）。
#   sample = 真样张（8 MP，走 decode()：open_file + unpack + dcraw_process + 转 float）
#   mp12/24/45 = 合成 CFA（走 decode_bayer()：unpack_bayer + dcraw_process + 转 float）
# 为什么每个档位单独起一个进程：峰值 RSS 是进程高水位，同进程连跑会把小档位的峰值吞掉。
# 前置：`bash app/entry/src/main/cpp/tests/run.sh` 已经编过 libraw_host.a（它会命中缓存）。
# 用法：bash app/entry/src/main/cpp/tests/raw_perf.sh [--log out.txt]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../../.." && pwd)"
APP_CPP="${ROOT}/app/entry/src/main/cpp"
LIBRAW="${APP_CPP}/third_party/libraw"
OUT="${ROOT}/engine-ohos/build-verify/host-tests"
ARCHIVE="${OUT}/libraw_host.a"
FIXTURES="${ROOT}/engine-ohos/tests/fixtures"
LOG=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --log) LOG="${2:?--log 需要参数}"; shift 2 ;;
    *) echo "未知参数: $1" >&2; exit 2 ;;
  esac
done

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
CXX_DIR="$(cd "$(dirname "${CXX}")" && pwd)"
case "${CXX}" in *mingw*|*msys*) PATH="${CXX_DIR}:${PATH}"; export PATH ;; esac

[[ -f "${ARCHIVE}" ]] || {
  echo "ERROR: 缺 ${ARCHIVE}；先跑 bash app/entry/src/main/cpp/tests/run.sh" >&2
  exit 1
}

export TMPDIR="${OUT}/tmp"; export TMP="${TMPDIR}"; export TEMP="${TMPDIR}"
mkdir -p "${TMPDIR}"

echo "==> 编译 raw_perf"
"${CXX}" -std=c++17 -O2 -Wall -Wextra \
  -I "${APP_CPP}" -I "${LIBRAW}" \
  "${APP_CPP}/tests/raw_perf.cpp" \
  "${APP_CPP}/raw_source.cpp" \
  "${ARCHIVE}" -lz -lws2_32 -lpsapi -o "${OUT}/raw_perf.exe"

run_one() {
  # 每档单独进程：脚本自己扛不住 SIGSEGV 就让它自然失败，不要 set -e 之外的兜底。
  "${OUT}/raw_perf.exe" "$1" "${FIXTURES}"
}

if [[ -n "${LOG}" ]]; then
  {
    echo "# host=$(uname -s) $(uname -m)  date=$(date -Iseconds)"
    run_one sample
    run_one mp12
    run_one mp24
    run_one mp45
    run_one mp45half
  } | tee "${LOG}"
else
  echo "# host=$(uname -s) $(uname -m)  date=$(date -Iseconds)"
  run_one sample
  run_one mp12
  run_one mp24
  run_one mp45
  run_one mp45half
fi
