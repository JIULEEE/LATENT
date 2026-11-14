#!/usr/bin/env bash
# Host test for the A2 keystone geometry (`core/keystone.hpp`) and the
# CPU mirror of the warp. Self-contained: no Vulkan, no engine build.
#
#   bash engine-ohos/tests/keystone_geometry/run.sh
#
# Writes the PPMs the end-to-end case renders into
# `engine-ohos/build-verify/host-tests/keystone_geometry/` and reports them.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${HERE}/../../.." && pwd)"
SRC="${ROOT}/engine-ohos/upstream/engine/src"
OUT="${ROOT}/engine-ohos/build-verify/host-tests/keystone_geometry"
mkdir -p "${OUT}/tmp"
export TMPDIR="${OUT}/tmp" TMP="${OUT}/tmp" TEMP="${OUT}/tmp"

CXX_BIN="${CXX:-}"
if [[ -z "${CXX_BIN}" ]]; then
    for cand in g++ clang++ /c/msys64/mingw64/bin/g++.exe /mingw64/bin/g++.exe; do
        if command -v "${cand}" >/dev/null 2>&1; then CXX_BIN="${cand}"; break; fi
    done
fi
[[ -n "${CXX_BIN}" ]] || { echo "ERROR: no C++ compiler found" >&2; exit 1; }
case "${CXX_BIN}" in
    /*mingw64/bin/*) export PATH="$(dirname "${CXX_BIN}"):${PATH}" ;;
esac

EXE="${OUT}/keystone_geometry.exe"
"${CXX_BIN}" -std=c++20 -O2 -Wall -Wextra \
    -I "${SRC}/core" \
    "${HERE}/main.cpp" -o "${EXE}"

"${EXE}" "${OUT}"
echo "artifacts: ${OUT}"
