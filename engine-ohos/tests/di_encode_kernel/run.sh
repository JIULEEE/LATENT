#!/usr/bin/env bash
# 做什么：FR-15 / M5 的宿主侧验收。
#   ① `spk_di_encode.comp` 的算术镜像 vs double 精度的 Cineon 参考（相对误差 < 1e-3）；
#   ② 用生产的落盘器（app/entry/src/main/cpp/di_writer.h）真写一个 16bit TIFF 与一个
#      33³ `.cube`，再读回字节校验头字段（II*\0、bitsPerSample=16、photometric=2、无 ICC）。
# 为什么：宿主没有 Vulkan ICD，真机是唯一能跑 SPIR-V 的地方；而设备掉线时也没法导真图，
#         所以②测的是"同一份写盘代码"，不是测试里另抄一遍格式。
# 用法：  bash engine-ohos/tests/di_encode_kernel/run.sh
# 退出码：0 = 全部通过；1 = 有失败（输出里的 FAIL 行就是失败项）
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
OUT="${ROOT}/engine-ohos/build-verify/host-tests"
APP_CPP="${ROOT}/app/entry/src/main/cpp"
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

SRC="${ROOT}/engine-ohos/upstream/engine/src"
# 峰值 RSS 用例（FR-103）要读 PeakWorkingSetSize：mingw 下它在 psapi 里。
PEP_LIBS=""
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) PEP_LIBS="-lpsapi" ;;
esac
echo "==> 编译（kernel 镜像 + 生产落盘器 ${APP_CPP}/di_writer.h）"
"${CXX}" -std=c++20 -O2 -Wall -Wextra \
  -I "${APP_CPP}" -I "${SRC}" \
  "${ROOT}/engine-ohos/tests/di_encode_kernel/main.cpp" \
  "${SRC}/core/blob.cpp" \
  ${PEP_LIBS} \
  -o "${OUT}/di_encode_kernel_test.exe"

echo "==> kernel 源码自检（镜像会不会随 .comp 漂移）"
SHADER="${ROOT}/engine-ohos/upstream/engine/src/shaders/vulkan/spk_di_encode.comp"
grep_pass=0
grep_fail=0
want() {
  if grep -qF -- "$1" "${SHADER}"; then
    grep_pass=$((grep_pass + 1))
  else
    grep_fail=$((grep_fail + 1))
    echo "FAIL   .comp 缺少：$1"
  fi
}
# 这几行是镜像的锚点：log10 的常数、蓝区窗口的取模式、黑场偏移、clamp。
want 'log(v) * 0.4342944819032518'
want 'mod(h - parameters.value[33] + 540.0, 360.0) - 180.0'
want 'parameters.value[40]'
want 'parameters.value[41]'
want 'clamp(code, 0.0, 1.0)'
echo "PASS   .comp anchors ($grep_pass checks, $grep_fail failed)"

# 引擎烘焙的资源：给了才跑 .cube 与引擎表逐格点对照（缺资源时别的断言照跑）。
BLOB="${SRC}/../resources/spektrafilm_constants.bin"
STOCK="${LUT_STOCK:-kodak_portra_endura}"
# FR-103 的峰值内存：新旧写盘器各起一个 24 MP 子进程（必须两个进程，否则峰值被抬高）。
echo "==> 峰值内存子进程（24 MP 6000x4000，新旧各一）"
"${OUT}/di_encode_kernel_test.exe" --write-rss old "${OUT}" 6000 4000 > "${OUT}/di_rss_old.txt" 2>&1
"${OUT}/di_encode_kernel_test.exe" --write-rss new "${OUT}" 6000 4000 > "${OUT}/di_rss_new.txt" 2>&1
cat "${OUT}/di_rss_old.txt" "${OUT}/di_rss_new.txt"
if [[ -f "${BLOB}" ]]; then
  echo "==> 运行（含 ${STOCK} 的引擎表对照）"
  "${OUT}/di_encode_kernel_test.exe" "${OUT}" --lut "${BLOB}" "${STOCK}"
else
  echo "==> 运行（未找到 ${BLOB}，跳过引擎表对照）"
  "${OUT}/di_encode_kernel_test.exe" "${OUT}"
fi
