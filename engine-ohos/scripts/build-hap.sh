#!/usr/bin/env bash
# 打包并签名 LATENT HAP：同步资源 -> hvigor assembleHap -> sign-app -> verify-app。
# 依赖 build-verify/arm64 中的 36 个 .spv；缺失时自动调用 build-engine.sh。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=env.sh
source "${SCRIPT_DIR}/env.sh"

ROOT="$SPEKTRALAB_ROOT"
APP_DIR="$(cd "${ROOT}/.." && pwd)/app"
HAP_DIR="${ROOT}/hap"
DIST="${ROOT}/dist"
BUILD_LABEL="arm64"
NAME="latent-probe-arm64"
CLEAN=0
NO_SIGN=0
REBUILD_ENGINE=0
STRICT_VERSION=0
APP=0
ABI="arm64"
MODULE="entry"
JOBS=""

usage() {
    cat <<'EOF'
用法: build-hap.sh [选项]
  --app                打包正式 app/（bundle com.latentfilm.app）
  --name NAME          产物名（默认 latent-probe-arm64（需要版本号请用 --name）；--app 默认 LATENT-v<versionName>-arm64）
  --abi ABI            目标 ABI：arm64（默认）| x86_64。x86_64 只用于模拟器联调，
                       打包期间临时改写 app/entry/build-profile.json5 的 abiFilters，结束即还原
  --probe              打包探针 HAP（默认 latent-probe-v10-arm64）
  --clean              hvigor clean 后全量打包
  --rebuild-engine     先重新构建 build-verify/arm64
  --dev                日常调试模式（默认）：源码新于 app.json5 时仅打印 [WARN] 不阻断
  --strict-version     严格版本门禁：源码新于 app.json5 时直接失败（收口/发版用）
  --release            等价于 --strict-version
  --no-sign            只出 unsigned HAP，不签名/验证
  --jobs N             传给 build-engine.sh
  -h, --help
EOF
}

die() { echo "ERROR: $*" >&2; exit 1; }
log() { printf '\n==> %s\n' "$*"; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --app)                      APP=1; HAP_DIR="$APP_DIR"; NAME=""; MODULE="latent"; shift ;;
        --probe)                    APP=0; NAME="latent-probe-arm64"; MODULE="entry"; shift ;;
        --name)                     NAME="${2:?--name 需要参数}"; HAS_NAME=1; shift 2 ;;
        --abi)                      ABI="${2:?--abi 需要参数}"; shift 2 ;;
        --clean)                    CLEAN=1; shift ;;
        --rebuild-engine)           REBUILD_ENGINE=1; shift ;;
        --dev)                      STRICT_VERSION=0; shift ;;
        --strict-version|--release) STRICT_VERSION=1; shift ;;
        --no-sign)                  NO_SIGN=1; shift ;;
        --jobs)                     JOBS="${2:?--jobs 需要参数}"; shift 2 ;;
        -h|--help)                  usage; exit 0 ;;
        *)                          die "未知参数: $1" ;;
    esac
done
# `APP_JSON` 在 `--app` 时**无条件**赋值：它既是产物命名的输入，也是下面版本一致性
# 门禁的输入。早先只在「`--app` 且没给 `--name`」的分支里赋值，于是
# `build-hap.sh --app --name LATENT-v0.59.9-arm64` 会让门禁整块跳过 —— 而手工指定
# 版本号产物名恰恰是版本号最容易与代码错位的场景。`--name` 现在只覆盖 `NAME`。
APP_JSON=""
if [[ "$APP" == "1" ]]; then
    APP_JSON="$(cd "${ROOT}/.." && pwd)/app/AppScope/app.json5"
    [[ -f "$APP_JSON" ]] || die "找不到 ${APP_JSON}"
fi
if [[ "$APP" == "1" && -z "${HAS_NAME:-}" ]]; then
    APP_VER=$(awk -F'"' '/"versionName"/{print $4; exit}' "$APP_JSON")
    [[ -n "$APP_VER" ]] || die "读不到 ${APP_JSON} 的 versionName"
    NAME="LATENT-v${APP_VER}-arm64"
fi
NAME="${NAME%.hap}"
[[ "$ABI" == "arm64" || "$ABI" == "x86_64" ]] || die "--abi 只支持 arm64 | x86_64，收到: ${ABI}"
BUILD_LABEL="$ABI"
[[ "$ABI" == "x86_64" ]] && NAME="${NAME/arm64/x86_64}"

# P-02 added spk_mask_reduce + spk_mask_epilogue (34 -> 36); M7 Stage B added
# spk_overscan_canvas (36 -> 37) and spk_overscan_add_mask (37 -> 38); M7 Stage D
# added spk_overscan_film_present + spk_overscan_light (38 -> 40). M7 Stage F
# added the five Nimbus .ttf under spk/fonts/ (39 -> 44 non-SPV files). The app/
# rawfile set must match exactly.
# rawfile set must match exactly. v0.16.1 / M4 added spk_scene_latitude (41 -> 42);
# v0.17.0 / M5 added spk_di_encode (42 -> 43).
# v0.22.0 / M7 S5 added spk_iir_df_carry (43 -> 44).
# 数量只是兜底：rawfile 里 .spv 的内容由 sync-shaders.sh 逐文件同步/校验，
# 否则「新 C++ + 旧 SPIR-V」能悄悄打包（v0.22–v0.28 的暗红回归）。
EXPECTED_SPV=45
# 44 = 上游 resources（profiles 34 + 5 TTF + 若干 json/icc 之类）。app 另加 44 张材料封面
# （28 胶片（含「无」）+ 7 相纸 + 10 边框），探针没有封面目录——所以两者的期望值不同。
# 90 = 89 + `spk/io/DisplayP3.icc`（iccService 引用的随包 P3 profile）。
RES_BASE=44
[[ "$APP" == 1 ]] && RES_BASE=90
EXPECTED_RAW=$((RES_BASE + EXPECTED_SPV))

[[ -x "$HVIGORW" ]] || die "找不到 hvigorw: $HVIGORW
  期望: <DevEco>/tools/hvigor/bin/hvigorw
  修复: 设置 DEVECO_HOME 或 HVIGORW"
[[ -f "$DEVECO_SDK_HOME/default/sdk-pkg.json" ]] || die "DEVECO_SDK_HOME 无效: $DEVECO_SDK_HOME
  期望包含 default/sdk-pkg.json；设置 DEVECO_SDK_HOME=D:/Software/DevEco Studio/sdk"
JAVA="${JAVA_HOME:-}/bin/java"
[[ -x "$JAVA" ]] || die "找不到 java: $JAVA（hvigor 与 hap-sign-tool 都需要 JDK 17）"

SOURCE_RES="${ROOT}/upstream/engine/resources"
# SpektraLab 自有的 6 支材料（Tri-X / T-Max / Acros II / HP5 / Multigrade / CineStill 别名）
# 在 resources_product 里，上游 resources 没有。两者 profiles 文件名不冲突，直接并进去。
SOURCE_RES_PRODUCT="${ROOT}/upstream/engine/resources_product"
SPV_DIR="${ROOT}/build-verify/${BUILD_LABEL}/engine/resources/vulkan"
# M7 Stage F: the five substitute TTFs are not in upstream's resources; the
# probe HAP gets them from here, the app HAP has its own committed copy.
FONT_DIR="${ROOT}/third_party/fonts"
if [[ "$APP" == 1 ]]; then
    RAW="${HAP_DIR}/entry/src/main/resources/rawfile/spk"
else
    RAW="${HAP_DIR}/entry/src/main/resources/rawfile/resources"
fi

# ---- 构建互斥：启动 cmake / hvigor 前等其它构建完成 -------------------------
log "等待其他构建任务结束（互斥锁）"
bash "${SCRIPT_DIR}/wait-no-build.sh"

ENGINE_READY="${ROOT}/build-verify/${BUILD_LABEL}/libentry.so"
[[ "$APP" == 1 ]] && ENGINE_READY="${ROOT}/build-verify/${BUILD_LABEL}/engine/libspektralab_engine.a"

# ---- 增量防呆：--app 未显式 --rebuild-engine 时，分两条独立对比 C++ / Shader ----
if [[ "$APP" == 1 && "$REBUILD_ENGINE" == 0 && -f "$ENGINE_READY" ]]; then
    if [[ ! -d "$SPV_DIR" ]] || ! compgen -G "${SPV_DIR}/*.spv" >/dev/null; then
        log "增量防呆：缺少编译产出的 SPIR-V（${SPV_DIR#"$ROOT"/}），自动触发引擎增量重建"
        REBUILD_ENGINE=1
    else
        # 1) C++ 源码（src / include / CMakeLists.txt）最新 mtime vs libspektralab_engine.a
        cpp_src_roots=()
        for d in "${ROOT}/upstream/engine/src" \
                 "${ROOT}/upstream/engine/include" \
                 "${ROOT}/upstream/engine/CMakeLists.txt"; do
            [[ -e "$d" ]] && cpp_src_roots+=("$d")
        done
        if (( ${#cpp_src_roots[@]} > 0 )); then
            newest_cpp=$(find "${cpp_src_roots[@]}" -type f \
                \( -name '*.c' -o -name '*.cc' -o -name '*.cpp' -o -name '*.cxx' \
                   -o -name '*.h' -o -name '*.hh' -o -name '*.hpp' \
                   -o -name 'CMakeLists.txt' \) \
                -printf '%T@ %p\n' 2>/dev/null | sort -rn | head -1 || true)
            if [[ -n "$newest_cpp" ]]; then
                cpp_sec="${newest_cpp%% *}"
                cpp_sec="${cpp_sec%%.*}"
                cpp_file="${newest_cpp#* }"
                eng_lib_sec="$(stat -c %Y "$ENGINE_READY" 2>/dev/null || echo 0)"
                if [[ "$cpp_sec" -gt "$eng_lib_sec" ]]; then
                    log "增量防呆：检测到引擎 C++ 源码更新，自动触发增量重建"
                    echo "  最新 C++ : ${cpp_file#"$ROOT"/} ($(date -d "@${cpp_sec}" '+%Y-%m-%d %H:%M:%S'))"
                    echo "  静态库   : ${ENGINE_READY#"$ROOT"/} ($(date -d "@${eng_lib_sec}" '+%Y-%m-%d %H:%M:%S'))"
                    REBUILD_ENGINE=1
                fi
            fi
        fi

        # 2) Shader 源码（src/shaders / resources/shaders）最新 mtime vs SPV_DIR 中最新 .spv
        if [[ "$REBUILD_ENGINE" == 0 ]]; then
            shader_src_roots=()
            for d in "${ROOT}/upstream/engine/src/shaders" \
                     "${ROOT}/upstream/engine/resources/shaders"; do
                [[ -d "$d" ]] && shader_src_roots+=("$d")
            done
            if (( ${#shader_src_roots[@]} > 0 )); then
                newest_shader=$(find "${shader_src_roots[@]}" -type f \
                    \( -name '*.comp' -o -name '*.vert' -o -name '*.frag' -o -name '*.glsl' -o -name '*.inc' \) \
                    -printf '%T@ %p\n' 2>/dev/null | sort -rn | head -1 || true)
                if [[ -n "$newest_shader" ]]; then
                    sh_sec="${newest_shader%% *}"
                    sh_sec="${sh_sec%%.*}"
                    sh_file="${newest_shader#* }"
                    newest_spv=$(find "$SPV_DIR" -maxdepth 1 -name '*.spv' -printf '%T@ %p\n' 2>/dev/null | sort -rn | head -1 || true)
                    spv_sec="${newest_spv%% *}"
                    spv_sec="${spv_sec%%.*}"
                    spv_sec="${spv_sec:-0}"
                    spv_file="${newest_spv#* }"
                    if [[ "$sh_sec" -gt "$spv_sec" ]]; then
                        log "增量防呆：检测到 Shader 源码更新，自动触发增量重建与 shader 同步"
                        echo "  最新 Shader : ${sh_file#"$ROOT"/} ($(date -d "@${sh_sec}" '+%Y-%m-%d %H:%M:%S'))"
                        echo "  最新 SPIR-V : ${spv_file#"$ROOT"/} ($(date -d "@${spv_sec}" '+%Y-%m-%d %H:%M:%S'))"
                        REBUILD_ENGINE=1
                    fi
                fi
            fi
        fi
    fi
fi

if [[ "$REBUILD_ENGINE" == 1 || ! -f "$ENGINE_READY" ]]; then
    log "构建引擎（${BUILD_LABEL}）"
    args=(--abi "${BUILD_LABEL}" --build-type Release)
    [[ -n "$JOBS" ]] && args+=(--jobs "$JOBS")
    bash "${SCRIPT_DIR}/build-engine.sh" "${args[@]}"
fi

spv_count="$(find "$SPV_DIR" -maxdepth 1 -name '*.spv' 2>/dev/null | wc -l | tr -d ' ')"
[[ "$spv_count" == "$EXPECTED_SPV" ]] || die "SPIR-V 数量应为 ${EXPECTED_SPV}，实际 ${spv_count}: ${SPV_DIR}"
[[ -d "$SOURCE_RES" ]] || die "缺少上游资源目录: $SOURCE_RES"
SIGNING="${ROOT}/hap/signing"
[[ -f "${SIGNING}/debug-profile.p7b" ]] || \
    echo "WARN: 缺少 signing/debug-profile.p7b，签名会失败（见手册第 4 节重建）"

# ---- rawfile：hap 由脚本同步；app 侧 .spv 也由 sync-shaders.sh 同步+校验 -----
if [[ "$APP" == 1 ]]; then
    log "校验 app rawfile/spk"
    [[ -d "$RAW" ]] || die "缺少 app 资源目录: $RAW"
    # 数量断言（下面的 raw_spv == EXPECTED_SPV）挡不住内容过期：
    # v0.22–v0.28 的 HAP 一直带着 2026-11-02 的 spk_sep_fir_acc，
    # 它不认识 accumulate==2，读未初始化的累加器平面 → 成片整体暗红。
    # 详见 测试报告。
    bash "${SCRIPT_DIR}/sync-shaders.sh" --raw "$RAW" --spv "$SPV_DIR"
    raw_count="$(find "$RAW" -type f | wc -l | tr -d ' ')"
    raw_spv="$(find "$RAW/vulkan" -name '*.spv' | wc -l | tr -d ' ')"
    [[ "$raw_spv" == "$EXPECTED_SPV" ]] || die "rawfile 中 SPIR-V 数量异常: ${raw_spv}"
    raw_profiles="$(find "$RAW/profiles" -name '*.json' | wc -l | tr -d ' ')"
    [[ "$raw_count" == "$EXPECTED_RAW" ]] || die "rawfile 文件数量异常: ${raw_count}（期望 ${EXPECTED_RAW} = 44 资源 + ${EXPECTED_SPV} SPIR-V）"
    [[ "$raw_profiles" == "34" ]] || die "rawfile 中 profile 数量异常: ${raw_profiles}（期望 34 = 上游 28 + 自有 6）"
    if find "$RAW" | LC_ALL=C grep -q '[^ -~]'; then
        die "rawfile 路径含非 ASCII 字符（引擎无法打开）"
    fi
    echo "  ${RAW#"$ROOT"/}: ${raw_count} files ($(du -sh "$RAW" | cut -f1)), ${raw_spv} spv"
else
    log "同步 rawfile 资源"
    tmp="${RAW}.tmp.$$"
    trap 'rm -rf "$tmp"' EXIT
    rm -rf "$tmp"
    mkdir -p "$tmp/vulkan"
    cp -R "${SOURCE_RES}/." "$tmp/"
    [[ -d "${SOURCE_RES_PRODUCT}/profiles" ]] || die "缺少自有材料目录: ${SOURCE_RES_PRODUCT}/profiles"
    for f in "${SOURCE_RES_PRODUCT}"/profiles/*.json; do
        base="$(basename "$f")"
        [[ -e "$tmp/profiles/$base" ]] && die "profile 重名: ${base}（上游与自有同时存在）"
        cp "$f" "$tmp/profiles/$base"
    done
    rm -rf "$tmp/vulkan"
    mkdir -p "$tmp/vulkan"
    cp "${SPV_DIR}"/*.spv "$tmp/vulkan/"
    mkdir -p "$tmp/fonts"
    cp "${FONT_DIR}"/*.ttf "$tmp/fonts/" || die "缺少字体文件: ${FONT_DIR}"
    raw_count="$(find "$tmp" -type f | wc -l | tr -d ' ')"
    raw_spv="$(find "$tmp/vulkan" -name '*.spv' | wc -l | tr -d ' ')"
    [[ "$raw_spv" == "$EXPECTED_SPV" ]] || die "rawfile 中 SPIR-V 数量异常: ${raw_spv}"
    [[ "$raw_count" -ge "$EXPECTED_RAW" ]] || die "rawfile 文件数量异常: ${raw_count}（期望 ${EXPECTED_RAW} = 44 资源 + ${EXPECTED_SPV} SPIR-V）"
    rm -rf "$RAW"
    mv "$tmp" "$RAW"
    trap - EXIT
    echo "  ${RAW#"$ROOT"/}: ${raw_count} files ($(du -sh "$RAW" | cut -f1)), ${raw_spv} spv"
fi

# ---- hvigor 打包 ------------------------------------------------------------
# x86_64 只为模拟器联调：hvigor 的 abiFilters 写死在模块级 build-profile.json5，
# 这里临时替换并在脚本退出（含失败）时还原，避免把 x86_64 留在正式工程里。
PROFILE="${HAP_DIR}/entry/build-profile.json5"
if [[ "$ABI" != "arm64" ]]; then
    [[ -f "$PROFILE" ]] || die "找不到 ${PROFILE}"
    cp -f "$PROFILE" "${PROFILE}.bak"
    trap '[[ -f "${PROFILE}.bak" ]] && mv -f "${PROFILE}.bak" "$PROFILE"' EXIT
    sed -i "s/arm64-v8a/${ABI}/" "$PROFILE"
    echo "  abiFilters -> ${ABI}（打包后还原）"
fi

log "hvigor 打包"
(
    cd "$HAP_DIR"
    if [[ "$CLEAN" == 1 ]]; then
        "$HVIGORW" clean --no-daemon
    fi
    "$HVIGORW" assembleHap --no-daemon
)

# hvigor 一结束就还原 abiFilters：签名阶段的 trap 会覆盖上面的 EXIT 兜底。
if [[ -f "${PROFILE}.bak" ]]; then
    mv -f "${PROFILE}.bak" "$PROFILE"
    echo "  abiFilters 已还原 -> arm64-v8a"
    trap - EXIT
fi

if [[ "$APP" == 1 ]]; then
    UNSIGNED="${HAP_DIR}/entry/build/default/outputs/default/latent-default-unsigned.hap"
    SIGNED="${HAP_DIR}/entry/build/default/outputs/default/latent-default-signed.hap"
else
    UNSIGNED="${HAP_DIR}/entry/build/default/outputs/default/entry-default-unsigned.hap"
    SIGNED="${HAP_DIR}/entry/build/default/outputs/default/entry-signed.hap"
fi
[[ -f "$UNSIGNED" ]] || die "没有找到 unsigned HAP: $UNSIGNED"

# ---- 版本一致性校验（2026-11-16 事故后新增）-------------------------------
# 事故：0.59.7 的 unsigned 包在 20:56 被构建，当时 `pages/*.ets` 已经是 0.59.8 的代码，
# 而 `app/AppScope/app.json5` 到 21:00 才改成 5908 —— 包里 `module.json` 写着 0.59.7，
# `modules.abc` 里却是 0.59.8 的符号。从包内版本号完全看不出来，被当成 0.59.7 发布依据。
#
# ★ 注意：比对「app.json5 的 versionName」与「包内 module.json 的 versionName」**抓不住这个事故**
#   —— hvigor 会用 app.json5 重新生成 module.json，两边永远相等（2026-11-16 实测验证：
#   把 app.json5 改成 0.59.9 后构建，包内也是 0.59.9，校验照样通过）。
#   真正要抓的是「代码已经改了，但版本号没跟着改」，判据必须是**代码是否比版本号新**。
#
# 判据：随包发布的**源码**（.ets + 原生 .cpp/.h/.hpp + shader 源）里最新一个的 mtime
#       若晚于 app.json5 的 mtime，说明改了代码却没动版本号 —— 这必然产出
#       「版本号旧、代码新」的包。
#       放行方式：改 app.json5（哪怕只 bump 第三位），mtime 自然更新到代码之后。
# ★ v0.59.10 扩展：原先只扫 `app/entry/src/main/ets`。引擎 `pipeline.cpp` / App
#   `grade_kernel.h` 这类原生改动同样会进包（`liblatent.so` / libentry），只扫 .ets
#   意味着「改引擎、不 bump 版本号」可以完整绕过门禁 —— 与 0.59.7 事故同型。
#   范围只含**进包的源码**：测试（`engine-ohos/tests`、`upstream/engine/tests`）不在内，
#   改测试不应强迫升版本号。
#
# ★ 位置：必须在 `cp` 到 dist **之前**。门禁的价值在于「坏包不落盘」；放在 cp 之后，
#   红了也只是在已经覆盖掉的 `dist/LATENT-v<旧版本>-...hap` 上多打一行 ERROR ——
#   那正是 0.59.7 事故的形态（旧版本名的文件被新代码覆盖）。`die()` 是纯 exit 1，
#   没有回滚 trap，所以唯一可靠的做法是根本不写。
if [[ "$APP" == 1 && -n "${APP_JSON:-}" && -f "$APP_JSON" ]]; then
    log "版本一致性"
    src_roots=()
    for d in "${ROOT}/../app/entry/src/main/ets" \
             "${ROOT}/../app/entry/src/main/cpp" \
             "${ROOT}/upstream/engine/src" \
             "${ROOT}/upstream/engine/include"; do
        [[ -d "$d" ]] && src_roots+=("$d")
    done
    if (( ${#src_roots[@]} > 0 )); then
        newest_src=$(find "${src_roots[@]}" -type f \
            \( -name '*.ets' -o -name '*.cpp' -o -name '*.h' -o -name '*.hpp' \
               -o -name '*.comp' -o -name '*.vert' -o -name '*.frag' -o -name '*.glsl' \) \
            -printf '%T@ %p\n' 2>/dev/null | sort -rn | head -1)
        if [[ -n "$newest_src" ]]; then
            src_mtime="${newest_src%% *}"
            src_file="${newest_src#* }"
            json_mtime=$(stat -c %Y "$APP_JSON" 2>/dev/null || echo 0)
            # 用整数秒比较：mtime 有小数，shell 比不了
            src_sec="${src_mtime%%.*}"
            if [[ "$src_sec" -gt "$json_mtime" ]]; then
                echo "  最新源码    : ${src_file}"
                echo "  源码 mtime  : $(date -d "@${src_sec}" '+%H:%M:%S')"
                echo "  app.json5   : ${APP_JSON#${ROOT}/../} ($(date -d "@${json_mtime}" '+%H:%M:%S'))"
                if [[ "$STRICT_VERSION" == 1 ]]; then
                    die "改了代码但没改版本号：${src_file##*/} 比 app.json5 新，会产出「版本号旧、代码新」的包（历史事故：0.59.7 包混进 0.59.8 代码）。先 bump app.json5 的 versionName/versionCode 再构建。"
                else
                    echo "  [WARN] 改了代码但没改版本号：${src_file##*/} 比 app.json5 新（日常调试模式仅告警不阻断；遵守 AGENTS.md §0.4 不私改 app.json5，收口/发版请传 --strict-version 或 --release）。"
                fi
            else
                echo "  app.json5 不比源码（.ets / .cpp / .h / shader）旧（版本号已跟上代码）"
            fi
        fi
    fi
fi

mkdir -p "$DIST"
cp -f "$UNSIGNED" "${DIST}/${NAME}-unsigned.hap"

if [[ "$NO_SIGN" == 1 ]]; then
    log "已跳过签名（--no-sign）"
    OUT="${DIST}/${NAME}-unsigned.hap"
else
    log "签名 HAP"
    if [[ "$APP" == 1 ]]; then
        # App 必须用 DevEco 自动签名（`app/build-profile.json5` 的 signingConfigs），
        # **不能**用 `hap/signing/` 里的自建链：那份 profile 的 device-ids 只有模拟器 UDID，
        # 零售机会报 `9568257 fail to verify pkcs7 file`（2026-11-03 真机实测）。
        [[ -f "$SIGNED" ]] || die "hvigor 没有产出已签名 HAP：检查 app/build-profile.json5 的 signingConfigs"
        log "使用 hvigor 产物（DevEco 自动签名的 profile）: $(basename "$SIGNED")"
    else
        (
            cd "$HAP_DIR"
            bash ./sign.sh
        )
    fi
    [[ -f "$SIGNED" ]] || die "签名脚本未产出: $SIGNED"

    log "verify-app"
    TOOL="${DEVECO_SDK_HOME}/default/openharmony/toolchains/lib/hap-sign-tool.jar"
    verify_tmp="$(mktemp -d)"
    trap 'rm -rf "$verify_tmp"' EXIT
    verify_out="$("$JAVA" -jar "$TOOL" verify-app \
        -inFile "$SIGNED" \
        -outCertChain "${verify_tmp}/cert.cer" \
        -outProfile "${verify_tmp}/profile.p7b" 2>&1)" || {
            echo "$verify_out"
            die "verify-app 失败"
        }
    echo "$verify_out" | grep -E 'Digest verify result|Verify success|verify-app success' || true
    echo "$verify_out" | grep -q 'Verify success' || die "verify-app 未输出 Verify success"
    rm -rf "$verify_tmp"
    trap - EXIT

    # 连了真机就核对 profile 是否白名单了它：`9568257 fail to verify pkcs7` 九成是这条。
    if [[ "$APP" == 1 ]]; then
        hdc_bin="${HDC:-}"
        [[ -x "$hdc_bin" ]] || hdc_bin="${DEVECO_SDK_HOME}/default/openharmony/toolchains/hdc.exe"
        [[ -x "$hdc_bin" ]] || hdc_bin="$(command -v hdc || true)"
        if [[ -n "$hdc_bin" && -x "$hdc_bin" ]]; then
            # 注意 `|| true`：pipefail 下"没有真机"时 grep 会返回 1，
            # 直接赋值会被 `set -e` 当成致命错误把整个打包脚本掐掉（2026-11-03 踩过）。
            target_list="$("$hdc_bin" list targets 2>/dev/null | grep -v "127\.0\.0\.1" | grep -v "\[Empty\]" | grep -v "^$" | head -1 || true)"
            if [[ -n "$target_list" ]]; then
                # 直接从输出里抠 48–64 位十六进制串：不要用 tr/sed 处理 CRLF，MSYS 会破坏它们。
                udid="$("$hdc_bin" -t "$target_list" shell bm get --udid 2>/dev/null | grep -oE "[0-9A-F]{48,64}" | head -1)"
                if [[ -n "$udid" ]]; then
                    if grep -qa "$udid" "$SIGNED"; then
                        echo "  profile 白名单包含当前设备 ${udid:0:16}…"
                    else
                        echo "  WARN: 当前设备 ${udid:0:16}… 不在 HAP 的 profile 白名单里，装机会报 9568257。"
                        echo "        解法：DevEco → Project Structure → Signing Configs 勾自动签名（会带上当前设备），再重打包。"
                    fi
                fi
            fi
        fi
    fi

    cp -f "$SIGNED" "${DIST}/${NAME}-sign.hap"
    OUT="${DIST}/${NAME}-sign.hap"
fi

# ---- 产物报告 ---------------------------------------------------------------
log "产物"
printf '  %-52s %10s  %-8s %s\n' "文件" "大小(B)" "sha256" "备注"
for f in "${DIST}/${NAME}-unsigned.hap" "${DIST}/${NAME}-sign.hap"; do
    [[ -f "$f" ]] || continue
    printf '  %-52s %10s  %-8s %s\n' \
        "${f#"$ROOT"/}" "$(stat -c%s "$f")" \
        "$(sha256sum "$f" | cut -c1-8)" \
        "$(du -h "$f" | cut -f1)"
done

if command -v unzip >/dev/null 2>&1; then
    zip_spv="$(unzip -l "$OUT" 2>/dev/null | grep -c '\.spv$' || true)"
    echo "  HAP 内 .spv: ${zip_spv}（期望 ${EXPECTED_SPV}）"
    if [[ "$APP" == 1 ]]; then
        unzip -l "$OUT" | grep -E 'libs/(arm64-v8a|x86_64)/liblatent\.so' || true
    else
        unzip -l "$OUT" | grep -E 'libs/(arm64-v8a|x86_64)/libentry\.so' || true
    fi
fi

echo
echo "安装: hdc install -r \"${OUT}\""
