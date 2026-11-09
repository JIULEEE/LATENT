#!/usr/bin/env bash
# LATENT · 潜影 - OHOS 构建环境初始化（可 source，也可直接执行做检查）
# 设计为幂等：重复 source / 执行不会重复追加 PATH，也不会覆盖已显式设置的值。
#
# 用法：
#   source engine-ohos/scripts/env.sh
#   bash   engine-ohos/scripts/env.sh          # 只打印环境检查结果

# 注意：本文件会被 build-engine.sh / build-hap.sh source，调用方通常已 set -u。
# 这里不要 set -e，避免 source 后改变调用方的错误处理策略。

_spk_script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SPEKTRALAB_ROOT="$(cd "${_spk_script_dir}/.." && pwd)"
export SPEKTRALAB_ROOT

# ---- 可覆盖的安装位置 -------------------------------------------------------
export DEVECO_HOME="${DEVECO_HOME:-D:/Software/DevEco Studio}"
export DEVECO_SDK_HOME="${DEVECO_SDK_HOME:-${DEVECO_HOME}/sdk}"
export OHOS_SDK_HOME="${OHOS_SDK_HOME:-${DEVECO_SDK_HOME}/default/openharmony}"
export OHOS_NDK="${OHOS_NDK:-${OHOS_SDK_HOME}/native}"

if [[ -z "${OHOS_GLSLANG:-}" ]]; then
    OHOS_GLSLANG="${OHOS_SDK_HOME}/toolchains/glslang_validator.exe"
    [[ -x "$OHOS_GLSLANG" ]] || OHOS_GLSLANG="${OHOS_SDK_HOME}/toolchains/glslang_validator"
fi
export OHOS_GLSLANG

export OHOS_CMAKE="${OHOS_CMAKE:-${OHOS_NDK}/build-tools/cmake/bin/cmake.exe}"
[[ -x "$OHOS_CMAKE" ]] || OHOS_CMAKE="${OHOS_NDK}/build-tools/cmake/bin/cmake"
export OHOS_CMAKE

if [[ -z "${OHOS_NINJA:-}" ]]; then
    if [[ -x "D:/Software/Python/Python38/Scripts/ninja.exe" ]]; then
        OHOS_NINJA="D:/Software/Python/Python38/Scripts/ninja.exe"
    else
        OHOS_NINJA="$(command -v ninja 2>/dev/null || true)"
    fi
fi
export OHOS_NINJA

# hvigor 需要 JDK；优先保留调用方已设置且可用的 JAVA_HOME。
if [[ -z "${JAVA_HOME:-}" || ! -x "${JAVA_HOME}/bin/java" ]]; then
    if [[ -x "D:/Software/Java/jdk-17/bin/java" ]]; then
        export JAVA_HOME="D:/Software/Java/jdk-17"
    fi
fi

export HVIGORW="${HVIGORW:-${DEVECO_HOME}/tools/hvigor/bin/hvigorw}"
export OHPM_HOME="${OHPM_HOME:-${DEVECO_HOME}/tools/ohpm/bin}"
export DEVECO_NODE_HOME="${DEVECO_NODE_HOME:-${DEVECO_HOME}/tools/node}"

# ---- PATH 追加（去重，幂等） ------------------------------------------------
_spk_path_prepend() {
    local p="$1"
    [[ -n "$p" ]] || return 0
    # Windows 盘符路径（D:/...）直接拼进 MSYS 的 PATH 会在冒号处被拆开，
    # 必须先转成 /d/... 形式。
    if command -v cygpath >/dev/null 2>&1; then
        local up
        up="$(cygpath -u "$p" 2>/dev/null)" && p="$up"
    fi
    [[ -d "$p" ]] || return 0
    case ":${PATH}:" in
        *":${p}:"*) ;;
        *) PATH="${p}:${PATH}" ;;
    esac
}

_spk_path_prepend "${OHOS_SDK_HOME}/toolchains"
_spk_path_prepend "${DEVECO_HOME}/tools/hvigor/bin"
_spk_path_prepend "${OHPM_HOME}"
_spk_path_prepend "${DEVECO_NODE_HOME}/bin"
_spk_path_prepend "${DEVECO_NODE_HOME}"
[[ -n "${JAVA_HOME:-}" ]] && _spk_path_prepend "${JAVA_HOME}/bin"
export PATH

unset _spk_script_dir

# ---- 检查函数 ---------------------------------------------------------------
spk_read_version() {
    # $1 = 可执行文件, 其余 = 参数
    local exe="$1"; shift
    [[ -x "$exe" ]] || { echo "NOT FOUND"; return 1; }
    "$exe" "$@" 2>&1 | head -n 1
}

spk_env_check() {
    local ok=0
    echo "== LATENT OHOS 构建环境 =="
    echo "SPEKTRALAB_ROOT   : ${SPEKTRALAB_ROOT}"
    echo "DEVECO_HOME       : ${DEVECO_HOME}"
    echo "DEVECO_SDK_HOME   : ${DEVECO_SDK_HOME}"
    echo "OHOS_SDK_HOME     : ${OHOS_SDK_HOME}"
    echo "OHOS_NDK          : ${OHOS_NDK}"
    echo "OHOS_CMAKE        : ${OHOS_CMAKE}"
    echo "OHOS_NINJA        : ${OHOS_NINJA}"
    echo "OHOS_GLSLANG      : ${OHOS_GLSLANG}"
    echo "JAVA_HOME         : ${JAVA_HOME:-<unset>}"
    echo "HVIGORW           : ${HVIGORW}"
    echo
    printf '%-18s %-8s %s\n' "组件" "状态" "版本/路径"

    _row() { # name, path, version-cmd...
        local name="$1" path="$2"; shift 2
        if [[ -x "$path" ]]; then
            printf '%-18s %-8s %s\n' "$name" "OK" "$("$@" 2>&1 | head -n 1)"
        else
            printf '%-18s %-8s %s\n' "$name" "MISSING" "$path"
            ok=1
        fi
    }

    _row "cmake" "$OHOS_CMAKE" "$OHOS_CMAKE" --version
    _row "ninja" "$OHOS_NINJA" "$OHOS_NINJA" --version
    local clangxx="${OHOS_NDK}/llvm/bin/clang++.exe"
    [[ -x "$clangxx" ]] || clangxx="${OHOS_NDK}/llvm/bin/clang++"
    _row "clang++" "$clangxx" "$clangxx" --version
    _row "glslang" "$OHOS_GLSLANG" "$OHOS_GLSLANG" --version
    if [[ -x "${OHOS_SDK_HOME}/toolchains/hdc.exe" ]]; then
        _row "hdc" "${OHOS_SDK_HOME}/toolchains/hdc.exe" "${OHOS_SDK_HOME}/toolchains/hdc.exe" -v
    else
        _row "hdc" "${OHOS_SDK_HOME}/toolchains/hdc" "${OHOS_SDK_HOME}/toolchains/hdc" -v
    fi
    _row "java" "${JAVA_HOME:-}/bin/java" "${JAVA_HOME:-}/bin/java" -version
    _row "hvigorw" "$HVIGORW" "$HVIGORW" --version

    echo
    if [[ -f "$DEVECO_SDK_HOME/default/sdk-pkg.json" ]]; then
        echo "SDK 包信息:"
        grep -E '"(apiVersion|version|displayName)"' \
            "$DEVECO_SDK_HOME/default/sdk-pkg.json" | head -n 8
    else
        echo "MISSING: $DEVECO_SDK_HOME/default/sdk-pkg.json"
        ok=1
    fi
    return "$ok"
}

# 直接执行时打印检查；被 source 时保持安静。
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    spk_env_check
fi
