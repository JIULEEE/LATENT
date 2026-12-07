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

# ---- 可覆盖的安装位置（优先级：环境变量 > PATH/常见路径探测 > 原默认路径） ----
_spk_norm_path() {
    local p="$1"
    if [[ -n "$p" ]] && command -v cygpath >/dev/null 2>&1; then
        local mp
        mp="$(cygpath -m "$p" 2>/dev/null)" && p="$mp"
    fi
    printf '%s\n' "$p"
}

_spk_first_dir() {
    local d
    for d in "$@"; do
        [[ -n "$d" && -d "$d" ]] && { _spk_norm_path "$d"; return 0; }
    done
    return 1
}

_spk_first_exec() {
    local f
    for f in "$@"; do
        if [[ -n "$f" && -x "$f" && ! -d "$f" ]]; then
            # MSYS 下 command -v 可能省略 .exe 后缀，补齐以确保原生 Windows cmake/hvigor 识别
            [[ -x "${f}.exe" && "$f" != *.exe ]] && f="${f}.exe"
            _spk_norm_path "$f"
            return 0
        fi
    done
    return 1
}

if [[ -z "${DEVECO_HOME:-}" ]]; then
    _spk_hv_in_path="$(command -v hvigorw 2>/dev/null || true)"
    _spk_deveco_from_path=""
    if [[ -n "$_spk_hv_in_path" ]]; then
        _spk_cand="$(cd "$(dirname "$_spk_hv_in_path")/../../.." 2>/dev/null && pwd || true)"
        [[ -n "$_spk_cand" && -d "${_spk_cand}/sdk" ]] && _spk_deveco_from_path="$_spk_cand"
    fi
    DEVECO_HOME="$(_spk_first_dir \
        "$_spk_deveco_from_path" \
        "D:/Software/DevEco Studio" \
        "C:/Program Files/Huawei/DevEco Studio" \
        "C:/Program Files/DevEco Studio" \
        "/Applications/DevEco-Studio.app/Contents" \
        "${HOME:-}/DevEco Studio" \
        "${LOCALAPPDATA:-}/Huawei/DevEco Studio" \
        || echo "D:/Software/DevEco Studio")"
    unset _spk_hv_in_path _spk_deveco_from_path _spk_cand
fi
export DEVECO_HOME

# 支持 OHOS_SDK_ROOT 覆盖：既可指向 <DevEco>/sdk，也可直接指向 .../default/openharmony
if [[ -z "${DEVECO_SDK_HOME:-}" ]]; then
    if [[ -n "${OHOS_SDK_ROOT:-}" ]]; then
        if [[ -d "${OHOS_SDK_ROOT}/default/openharmony" ]]; then
            DEVECO_SDK_HOME="${OHOS_SDK_ROOT}"
        elif [[ -d "${OHOS_SDK_ROOT}/native" ]]; then
            OHOS_SDK_HOME="${OHOS_SDK_HOME:-${OHOS_SDK_ROOT}}"
            DEVECO_SDK_HOME="${OHOS_SDK_ROOT%/default/openharmony}"
        else
            DEVECO_SDK_HOME="${OHOS_SDK_ROOT}"
        fi
    else
        DEVECO_SDK_HOME="${DEVECO_HOME}/sdk"
    fi
fi
export DEVECO_SDK_HOME
export OHOS_SDK_HOME="${OHOS_SDK_HOME:-${DEVECO_SDK_HOME}/default/openharmony}"
export OHOS_NDK="${OHOS_NDK:-${OHOS_SDK_HOME}/native}"

if [[ -z "${OHOS_GLSLANG:-}" ]]; then
    OHOS_GLSLANG="$(_spk_first_exec \
        "${OHOS_SDK_HOME}/toolchains/glslang_validator.exe" \
        "${OHOS_SDK_HOME}/toolchains/glslang_validator" \
        "$(command -v glslang_validator 2>/dev/null || true)" \
        "$(command -v glslangValidator 2>/dev/null || true)" \
        || echo "${OHOS_SDK_HOME}/toolchains/glslang_validator.exe")"
fi
export OHOS_GLSLANG

if [[ -z "${OHOS_CMAKE:-}" ]]; then
    OHOS_CMAKE="$(_spk_first_exec \
        "${OHOS_NDK}/build-tools/cmake/bin/cmake.exe" \
        "${OHOS_NDK}/build-tools/cmake/bin/cmake" \
        "$(command -v cmake 2>/dev/null || true)" \
        || echo "${OHOS_NDK}/build-tools/cmake/bin/cmake.exe")"
fi
export OHOS_CMAKE

# 支持 NINJA_BIN 与 OHOS_NINJA 两种覆盖名
if [[ -z "${OHOS_NINJA:-}" ]]; then
    if [[ -n "${NINJA_BIN:-}" ]]; then
        OHOS_NINJA="${NINJA_BIN}"
    else
        OHOS_NINJA="$(_spk_first_exec \
            "$(command -v ninja 2>/dev/null || true)" \
            "${OHOS_NDK}/build-tools/cmake/bin/ninja.exe" \
            "${OHOS_NDK}/build-tools/cmake/bin/ninja" \
            "D:/Software/Python/Python38/Scripts/ninja.exe" \
            "C:/Program Files/Ninja/ninja.exe" \
            || echo "D:/Software/Python/Python38/Scripts/ninja.exe")"
    fi
fi
export OHOS_NINJA
export NINJA_BIN="${NINJA_BIN:-${OHOS_NINJA}}"

# hvigor 与 hap-sign-tool 需要 JDK 17；优先保留调用方已设置且可用的 JAVA_HOME。
if [[ -z "${JAVA_HOME:-}" || ! -x "${JAVA_HOME}/bin/java" ]]; then
    _spk_java_bin="$(command -v java 2>/dev/null || true)"
    _spk_java_from_path=""
    if [[ -n "$_spk_java_bin" ]]; then
        _spk_jcand="$(cd "$(dirname "$_spk_java_bin")/.." 2>/dev/null && pwd || true)"
        [[ -n "$_spk_jcand" && -x "${_spk_jcand}/bin/java" ]] && _spk_java_from_path="$_spk_jcand"
    fi
    _spk_java_found=""
    for _spk_jdir in \
        "$_spk_java_from_path" \
        "${DEVECO_HOME}/jbr" \
        "D:/Software/Java/jdk-17" \
        "C:/Program Files/Java/jdk-17" \
        "/usr/lib/jvm/java-17-openjdk-amd64" \
        "/usr/lib/jvm/java-17"; do
        if [[ -n "$_spk_jdir" && -x "${_spk_jdir}/bin/java" ]]; then
            _spk_java_found="$_spk_jdir"
            break
        fi
    done
    if [[ -n "$_spk_java_found" ]]; then
        export JAVA_HOME="$_spk_java_found"
    fi
    unset _spk_java_bin _spk_java_from_path _spk_jcand _spk_java_found _spk_jdir
fi

if [[ -z "${HVIGORW:-}" ]]; then
    HVIGORW="$(_spk_first_exec \
        "${DEVECO_HOME}/tools/hvigor/bin/hvigorw" \
        "$(command -v hvigorw 2>/dev/null || true)" \
        || echo "${DEVECO_HOME}/tools/hvigor/bin/hvigorw")"
fi
export HVIGORW
export OHPM_HOME="${OHPM_HOME:-${DEVECO_HOME}/tools/ohpm/bin}"
export DEVECO_NODE_HOME="${DEVECO_NODE_HOME:-${DEVECO_HOME}/tools/node}"

unset -f _spk_norm_path _spk_first_dir _spk_first_exec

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

    _row() { # name, path, hint, version-cmd...
        local name="$1" path="$2" hint="$3"; shift 3
        if [[ -n "$path" && -x "$path" && ! -d "$path" ]]; then
            printf '%-18s %-8s %s\n' "$name" "OK" "$("$@" 2>&1 | head -n 1)"
        else
            printf '%-18s %-8s %s\n' "$name" "MISSING" "${path:-<unset>}"
            printf '  -> 修复: 设置环境变量 %s\n' "$hint"
            ok=1
        fi
    }

    _row "cmake" "$OHOS_CMAKE" "OHOS_CMAKE 或 OHOS_NDK / OHOS_SDK_ROOT" "$OHOS_CMAKE" --version
    _row "ninja" "$OHOS_NINJA" "OHOS_NINJA 或 NINJA_BIN（或将 ninja 加入 PATH）" "$OHOS_NINJA" --version
    local clangxx="${OHOS_NDK}/llvm/bin/clang++.exe"
    [[ -x "$clangxx" ]] || clangxx="${OHOS_NDK}/llvm/bin/clang++"
    _row "clang++" "$clangxx" "OHOS_NDK 或 DEVECO_HOME / OHOS_SDK_ROOT" "$clangxx" --version
    _row "glslang" "$OHOS_GLSLANG" "OHOS_GLSLANG 或 OHOS_SDK_HOME / OHOS_SDK_ROOT" "$OHOS_GLSLANG" --version
    if [[ -x "${OHOS_SDK_HOME}/toolchains/hdc.exe" ]]; then
        _row "hdc" "${OHOS_SDK_HOME}/toolchains/hdc.exe" "OHOS_SDK_HOME 或 DEVECO_HOME / OHOS_SDK_ROOT" "${OHOS_SDK_HOME}/toolchains/hdc.exe" -v
    else
        _row "hdc" "${OHOS_SDK_HOME}/toolchains/hdc" "OHOS_SDK_HOME 或 DEVECO_HOME / OHOS_SDK_ROOT" "${OHOS_SDK_HOME}/toolchains/hdc" -v
    fi
    _row "java" "${JAVA_HOME:-}/bin/java" "JAVA_HOME（指向 JDK 17 目录）" "${JAVA_HOME:-}/bin/java" -version
    _row "hvigorw" "$HVIGORW" "HVIGORW 或 DEVECO_HOME" "$HVIGORW" --version

    echo
    if [[ -f "$DEVECO_SDK_HOME/default/sdk-pkg.json" ]]; then
        echo "SDK 包信息:"
        grep -E '"(apiVersion|version|displayName)"' \
            "$DEVECO_SDK_HOME/default/sdk-pkg.json" | head -n 8
    else
        echo "MISSING: $DEVECO_SDK_HOME/default/sdk-pkg.json"
        echo "  -> 修复: 设置 DEVECO_HOME（DevEco 安装目录）或 DEVECO_SDK_HOME / OHOS_SDK_ROOT（指向 sdk 目录）"
        ok=1
    fi
    return "$ok"
}

# 直接执行时打印检查；被 source 时保持安静。
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    spk_env_check
fi
