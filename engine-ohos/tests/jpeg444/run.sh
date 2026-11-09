#!/usr/bin/env bash
# 做什么：JPEG 4:4:4 自写编码器的宿主侧验收。
#   ① 质量 92/60 都必须是 4:4:4，质量不被抬高（4:4:4 是编码器属性，不是质量阈值）；
#   ② 体积随质量单调；③ APP2(sRGB / Display P3) 与 APP1(EXIF) 段可回读；
#   ④ PSNR（RGB / CbCr / 颗粒区 CbCr）与 libjpeg 4:2:0 代理对照；
#   ⑤ 失败路径必须明确报错。
# 为什么用 PIL 的 4:2:0 当"系统编码器"代理：宿主没有 OHOS ImagePacker，
# libjpeg 的 subsampling=2 与系统 4:2:0 同档；真机数值在报告"遗留"里标注。
# 用法：bash engine-ohos/tests/jpeg444/run.sh
# 退出码：0 = 全部通过；1 = 有失败
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
OUT="${ROOT}/engine-ohos/build-verify/host-tests"
APP_CPP="${ROOT}/app/entry/src/main/cpp"
ICC_DIR="${ROOT}/app/entry/src/main/resources/rawfile/spk/io"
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

pick_py() {
  if [[ -n "${PY:-}" ]]; then echo "${PY}"; return; fi
  local p
  for p in python python3 py; do
    if command -v "$p" >/dev/null 2>&1; then echo "$p"; return; fi
  done
  echo ""
}
PY="$(pick_py)"
if [[ -z "${PY}" ]]; then
  echo "ERROR: 找不到 Python（需要 PIL + numpy）" >&2
  exit 1
fi

export TMPDIR="${OUT}/tmp"
export TMP="${TMPDIR}"
export TEMP="${TMPDIR}"
mkdir -p "${TMPDIR}"
case "${CXX}" in
  *mingw*|*msys*) PATH="$(cd "$(dirname "${CXX}")" && pwd):${PATH}"; export PATH ;;
esac

echo "==> 编译（生产编码器 ${APP_CPP}/jpeg_writer.cpp，不依赖 stb）"
"${CXX}" -std=c++17 -O2 -Wall -Wextra \
  -I "${APP_CPP}" \
  "${ROOT}/engine-ohos/tests/jpeg444/main.cpp" \
  "${APP_CPP}/jpeg_writer.cpp" \
  -o "${OUT}/jpeg444_test.exe"

echo "==> 运行（编码 + 段结构自查）"
"${OUT}/jpeg444_test.exe" "${OUT}" "${ICC_DIR}/sRGB.icc" "${ICC_DIR}/DisplayP3.icc"

echo "==> Python 独立测量（PSNR / ICC / EXIF / 体积）"
"${PY}" "${ROOT}/engine-ohos/tests/jpeg444/measure.py" \
  "${OUT}" "${ICC_DIR}/sRGB.icc" "${ICC_DIR}/DisplayP3.icc"
