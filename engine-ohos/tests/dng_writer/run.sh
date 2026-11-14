#!/usr/bin/env bash
# 做什么：G7「线性 DNG」的宿主验收（不需要设备、不需要 OHOS NDK）。
#   ① 编译并运行 dng_writer_test：写 linear.dng / code.dng / ref.tiff，跑失败路径；
#   ② 用独立 Python 解析器读回全部必需 tag，并与同帧 16bit TIFF 逐像素对照；
#   ③ 打印写盘器自报的 `dng: rows=64 peak_mb=…`（流式写的内存证据）。
# 用法： bash engine-ohos/tests/dng_writer/run.sh
# 退出码：0 = 全过；1 = 有 FAIL。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
OUT="${ROOT}/engine-ohos/build-verify/host-tests/dng_writer"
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

# 与 tiff16_reader/run.sh 同一条经验：gcc 中间文件落在 %TEMP%\ 会静默失败。
export TMPDIR="${OUT}/tmp"
export TMP="${TMPDIR}"
export TEMP="${TMPDIR}"
mkdir -p "${TMPDIR}"
case "${CXX}" in
  *mingw*|*msys*) PATH="$(cd "$(dirname "${CXX}")" && pwd):${PATH}"; export PATH ;;
esac

echo "==> 编译（dng_writer.h + di_writer.h + 单测）"
if ! "${CXX}" -std=c++17 -O2 -Wall -Wextra \
      -I "${APP_CPP}" \
      "${ROOT}/engine-ohos/tests/dng_writer/main.cpp" \
      -o "${OUT}/dng_writer_test.exe"; then
  echo "ERROR: 编译失败" >&2
  exit 1
fi

echo "==> 写样本"
"${OUT}/dng_writer_test.exe" "${OUT}" | tee "${OUT}/writer.log"

echo "==> Python 独立解析器校验"
python "${ROOT}/engine-ohos/tests/dng_writer/check_dng.py" "${OUT}" | tee "${OUT}/parser.log"

echo "==> 流式写内存证据（写盘器自报）"
grep -E "dng: rows=" "${OUT}/writer.log" || { echo "FAIL: 缺少 dng: rows= 峰值日志" >&2; exit 1; }

if python -c "import tifffile" >/dev/null 2>&1; then
  echo "==> 第三方 tifffile 二次校验（独立实现）"
  python "${ROOT}/engine-ohos/tests/dng_writer/check_dng_tifffile.py" "${OUT}" | tee "${OUT}/tifffile.log"
else
  echo "==> 跳过 tifffile（未安装；自写解析器已覆盖同一份 tag/像素断言）"
fi

echo "==> 24 MP（6000x4000）流式写：峰值只随条带走，不随整帧走"
"${OUT}/dng_writer_test.exe" "${OUT}" --large | tee "${OUT}/large.log"
grep -E "dng: rows=64" "${OUT}/large.log"

# 条带缓冲 6000*64*6 = 2.3 MB；引擎的 rgba16 帧(24 MP = 192 MB)已经存在，写盘器不再复制整帧。
LARGE_PEAK=$(grep -o "peak_mb=[0-9.]*" "${OUT}/large.log" | head -1 | cut -d= -f2)
python - "${LARGE_PEAK}" <<'PY'
import sys
peak = float(sys.argv[1])
assert peak <= 3.0, f"24MP strip buffer {peak} MB > 3 MB"
print(f"PASS PY  24MP writer peak strip buffer = {peak} MB (frame stays in engine memory)")
PY

grep -q "RESULT PASS" "${OUT}/large.log"
echo "RESULT PASS"
