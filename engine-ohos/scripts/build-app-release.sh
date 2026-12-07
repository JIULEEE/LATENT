#!/usr/bin/env bash
# 做什么：出「可提审」的正式包 —— AGC 发布证书 + release profile → hvigor(product=release) → verify --submit。
#         与 build-hap.sh --app 的区别：那个是 DevEco 调试签名（只能装白名单真机，审核必拒）。
# 前置：app/signing/ 里有 latent-release.{p12,cer,p7b}（缺什么脚本会告诉你缺哪一步）。
# 产物：engine-ohos/dist/LATENT-v<versionName>-arm64-sign.hap（真机安装用）
#       engine-ohos/dist/LATENT-v<versionName>.app             （AGC 提审用，市场只收 .app）
# 用法： bash engine-ohos/scripts/build-app-release.sh [--no-verify]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=env.sh
source "${SCRIPT_DIR}/env.sh"

ROOT="$SPEKTRALAB_ROOT"
APP_DIR="$(cd "${ROOT}/.." && pwd)/app"
SIGN_DIR="${APP_DIR}/signing"
DIST="${ROOT}/dist"
APP_JSON="${APP_DIR}/AppScope/app.json5"
JAVA="${JAVA_HOME:-}/bin/java"
SIGN_TOOL="${OHOS_SDK_HOME}/toolchains/lib/hap-sign-tool.jar"
HVIGOR_JS="${DEVECO_HOME}/tools/hvigor/bin/hvigorw.js"
VERIFY=1
[[ "${1:-}" == "--no-verify" ]] && VERIFY=0

log()  { printf '\n==> %s\n' "$*"; }
die()  { echo "ERROR: $*" >&2; exit 1; }
note() { printf '    %s\n' "$*"; }

# ---- 0. 环境 ---------------------------------------------------------------
[[ -f "${DEVECO_SDK_HOME}/default/sdk-pkg.json" ]] || \
    die "DEVECO_SDK_HOME 无效: ${DEVECO_SDK_HOME}（应包含 default/sdk-pkg.json）"
[[ -x "${JAVA}" ]] || die "找不到 java: ${JAVA}（hvigor 与 hap-sign-tool 需要 JDK 17）"
[[ -f "${SIGN_TOOL}" ]] || die "找不到 hap-sign-tool.jar: ${SIGN_TOOL}"
[[ -f "${HVIGOR_JS}" ]] || die "找不到 hvigorw.js: ${HVIGOR_JS}"

APP_VER=$(python - "${APP_JSON}" <<'PY'
import re, sys
s = open(sys.argv[1], encoding='utf-8').read()
m = re.search(r'"versionName"\s*:\s*"([^"]+)"', s)
print(m.group(1) if m else '')
PY
)
APP_CODE=$(python - "${APP_JSON}" <<'PY'
import re, sys
s = open(sys.argv[1], encoding='utf-8').read()
m = re.search(r'"versionCode"\s*:\s*(\d+)', s)
print(m.group(1) if m else '')
PY
)
[[ -n "${APP_VER}" && -n "${APP_CODE}" ]] || die "读不到 ${APP_JSON} 的 versionName/versionCode"

# ---- 1. 签名材料 -----------------------------------------------------------
missing=()
for f in latent-release.p12 latent-release.cer latent-release.p7b; do
    [[ -f "${SIGN_DIR}/${f}" ]] || missing+=("${f}")
done
if [[ ${#missing[@]} -gt 0 ]]; then
    cat >&2 <<EOF
ERROR: 还缺 ${#missing[@]} 个发布签名材料：${missing[*]}
       目录：${SIGN_DIR}/

  已有：latent-release.p12（本机生成，keyAlias=latent_release，SHA256withECDSA）
        latent-release.csr（上传给 AGC 用）

  还差两步（都要 AGC 账号，见 设计文档）：
    1) AGC → 证书、APP ID 和 Profile → 证书管理 → 新增证书 → 上传 latent-release.csr → 下载为
       ${SIGN_DIR}/latent-release.cer
    2) 同页 APP ID 管理确认 com.latentfilm.app 已建；Profile 管理 → 新增（类型 Release）→
       选上面证书 + APP ID → 下载为 ${SIGN_DIR}/latent-release.p7b

  文件名固定（build-profile.json5 已按这三个名字引用，改成别的要同步改配置）。
EOF
    exit 2
fi

# ---- 2. profile 预检：release 类型 / 包名 / 零 ACL --------------------------
#        先查 profile 再编译：省得编译 15 s 后才发现 profile type 写成 debug。
log "预检 release profile"
PROFILE_JSON="$(mktemp -t spk-profile.XXXXXX.json)"
trap 'rm -f "${PROFILE_JSON}"' EXIT
"${JAVA}" -jar "${SIGN_TOOL}" verify-profile \
    -inFile "$(cygpath -w "${SIGN_DIR}/latent-release.p7b" 2>/dev/null || echo "${SIGN_DIR}/latent-release.p7b")" \
    -outFile "$(cygpath -w "${PROFILE_JSON}" 2>/dev/null || echo "${PROFILE_JSON}")" >/dev/null 2>&1 \
    || die "profile 验签失败（latent-release.p7b 不是 AGC 签发或已损坏）"

read -r P_TYPE P_BUNDLE P_ACLS <<< "$(python - "${PROFILE_JSON}" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding='utf-8'))
c = d.get('content') or {}
bi = c.get('bundle-info') or {}
acls = c.get('acls') or bi.get('acls') or {}
allowed = acls.get('allowed-acls') if isinstance(acls, dict) else acls
print(c.get('type', '?'), bi.get('bundle-name', '?'), len(allowed or []))
PY
)"
note "type=${P_TYPE}  bundle=${P_BUNDLE}  acls=${P_ACLS} 项"
[[ "${P_TYPE}" == "release" ]] || die "profile 类型是 ${P_TYPE}，提审必须是 release（AGC 新建 profile 时选 Type=Release）"
[[ "${P_BUNDLE}" == "com.latentfilm.app" ]] || die "profile 绑定的包名是 ${P_BUNDLE}，应与 app.json5 的 com.latentfilm.app 一致"
[[ "${P_ACLS}" == "0" ]] || die "profile 声明了 ${P_ACLS} 条 ACL；本应用零权限，不应有（见 设计文档）"

# ---- 2b. 构建互斥 + 引擎/Shader 过期防呆 -----------------------------------
log "等待其他构建任务结束（互斥锁）"
bash "${SCRIPT_DIR}/wait-no-build.sh"

ENGINE_LIB="${ROOT}/build-verify/arm64/engine/libspektralab_engine.a"
SPV_DIR="${ROOT}/build-verify/arm64/engine/resources/vulkan"
RAW_SPK="${APP_DIR}/entry/src/main/resources/rawfile/spk"
NEED_ENGINE_REBUILD=0
REBUILD_REASON=""

if [[ ! -f "${ENGINE_LIB}" ]]; then
    NEED_ENGINE_REBUILD=1
    REBUILD_REASON="缺少引擎静态库 ${ENGINE_LIB#"${ROOT}"/}"
elif [[ ! -d "${SPV_DIR}" ]] || ! compgen -G "${SPV_DIR}/*.spv" >/dev/null; then
    NEED_ENGINE_REBUILD=1
    REBUILD_REASON="缺少编译产出的 SPIR-V（${SPV_DIR#"${ROOT}"/}）"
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
        if [[ -n "${newest_cpp}" ]]; then
            cpp_sec="${newest_cpp%% *}"
            cpp_sec="${cpp_sec%%.*}"
            cpp_file="${newest_cpp#* }"
            eng_lib_sec="$(stat -c %Y "${ENGINE_LIB}" 2>/dev/null || echo 0)"
            if [[ "${cpp_sec}" -gt "${eng_lib_sec}" ]]; then
                NEED_ENGINE_REBUILD=1
                REBUILD_REASON="C++ 源码 ${cpp_file#"${ROOT}"/}（$(date -d "@${cpp_sec}" '+%Y-%m-%d %H:%M:%S')）新于 ${ENGINE_LIB#"${ROOT}"/}（$(date -d "@${eng_lib_sec}" '+%Y-%m-%d %H:%M:%S')）"
            fi
        fi
    fi

    # 2) Shader 源码（src/shaders / resources/shaders）最新 mtime vs SPV_DIR 中最新 .spv
    if [[ "${NEED_ENGINE_REBUILD}" == "0" ]]; then
        shader_src_roots=()
        for d in "${ROOT}/upstream/engine/src/shaders" \
                 "${ROOT}/upstream/engine/resources/shaders"; do
            [[ -d "$d" ]] && shader_src_roots+=("$d")
        done
        if (( ${#shader_src_roots[@]} > 0 )); then
            newest_shader=$(find "${shader_src_roots[@]}" -type f \
                \( -name '*.comp' -o -name '*.vert' -o -name '*.frag' -o -name '*.glsl' -o -name '*.inc' \) \
                -printf '%T@ %p\n' 2>/dev/null | sort -rn | head -1 || true)
            if [[ -n "${newest_shader}" ]]; then
                sh_sec="${newest_shader%% *}"
                sh_sec="${sh_sec%%.*}"
                sh_file="${newest_shader#* }"
                newest_spv=$(find "${SPV_DIR}" -maxdepth 1 -name '*.spv' -printf '%T@ %p\n' 2>/dev/null | sort -rn | head -1 || true)
                spv_sec="${newest_spv%% *}"
                spv_sec="${spv_sec%%.*}"
                spv_sec="${spv_sec:-0}"
                spv_file="${newest_spv#* }"
                if [[ "${sh_sec}" -gt "${spv_sec}" ]]; then
                    NEED_ENGINE_REBUILD=1
                    REBUILD_REASON="Shader 源码 ${sh_file#"${ROOT}"/}（$(date -d "@${sh_sec}" '+%Y-%m-%d %H:%M:%S')）新于 ${spv_file#"${ROOT}"/}（$(date -d "@${spv_sec}" '+%Y-%m-%d %H:%M:%S')）"
                fi
            fi
        fi
    fi
fi

if [[ "${NEED_ENGINE_REBUILD}" == "1" ]]; then
    log "自动增量重建引擎（${REBUILD_REASON}）"
    bash "${SCRIPT_DIR}/build-engine.sh" --abi arm64 --build-type Release
else
    note "引擎静态库与 SPIR-V 均为最新，跳过引擎重编"
fi

log "同步并校验 SPIR-V（sync-shaders.sh）"
bash "${SCRIPT_DIR}/sync-shaders.sh" --raw "${RAW_SPK}" --spv "${SPV_DIR}"

# ---- 3. 出包（hvigor 产出未签名 hap）--------------------------------------
log "hvigor release 构建（product=release, buildMode=release）"
# MSYS 路径转换开关只在本子 shell 内生效：泄漏给 verify-release.sh 会让 python/unzip 收到 /d/... 这种
# MSYS 路径而直接报 ENOENT（2026-11-05 踩过，19 条假 FAIL）。
(
    export MSYS2_ARG_CONV_EXCL="*" MSYS_NO_PATHCONV=1
    cd "${APP_DIR}"
    node "$(cygpath -w "${HVIGOR_JS}" 2>/dev/null || echo "${HVIGOR_JS}")" \
        --mode module -p product=release -p buildMode=release assembleHap
) || die "hvigor 构建失败（往上翻 ERROR）"

UNSIGNED=$(ls -t "${APP_DIR}"/entry/build/release/outputs/*/*-unsigned.hap 2>/dev/null | head -1)
if [[ -z "${UNSIGNED}" ]]; then
    # 兜底：万一有人把 signingConfig 接回了 build-profile，产物就是已签名的
    SIGNED_BAK=$(ls -t "${APP_DIR}"/entry/build/release/outputs/*/*-signed.hap 2>/dev/null | head -1)
    [[ -n "${SIGNED_BAK}" ]] || die "没找到 hap：${APP_DIR}/entry/build/release/outputs/*/*.hap"
    note "hvigor 已自行签名（build-profile 里接了 signingConfig），直接用 ${SIGNED_BAK##*/}"
    mkdir -p "${DIST}"
    OUT="${DIST}/LATENT-v${APP_VER}-arm64-sign.hap"
    cp -f "${SIGNED_BAK}" "${OUT}"
else
    # ---- 4. 签名 ---------------------------------------------------------
    # hvigor 的 SignHap 只认 DevEco 加密口令（00303116），所以用 hap-sign-tool 本地签。
    KEY_PASS="${LATENT_KEY_PASS:-$(head -1 "${SIGN_DIR}/keystore.pass" 2>/dev/null || true)}"
    KEY_PASS="${KEY_PASS%$'\r'}"
    [[ -n "${KEY_PASS}" ]] || die "缺密钥库口令：写入 ${SIGN_DIR}/keystore.pass（600 权限，已被 .gitignore 排除）或设 LATENT_KEY_PASS"

    log "签名（hap-sign-tool localSign）"
    mkdir -p "${DIST}"
    OUT="${DIST}/LATENT-v${APP_VER}-arm64-sign.hap"
    w() { cygpath -w "$1" 2>/dev/null || echo "$1"; }
    "${JAVA}" -jar "${SIGN_TOOL}" sign-app \
        -mode localSign \
        -keyAlias latent_release \
        -signAlg SHA256withECDSA \
        -appCertFile "$(w "${SIGN_DIR}/latent-release.cer")" \
        -profileFile "$(w "${SIGN_DIR}/latent-release.p7b")" \
        -inFile "$(w "${UNSIGNED}")" \
        -outFile "$(w "${OUT}")" \
        -keystoreFile "$(w "${SIGN_DIR}/latent-release.p12")" \
        -keystorePwd "${KEY_PASS}" \
        -keyPwd "${KEY_PASS}" >/dev/null \
        || die "hap-sign-tool 签名失败（往上翻；00303107 多为证书/别名/口令不匹配）"
fi

log "产物 ${OUT}"
note "$(du -h "${OUT}" | cut -f1)  sha256 $(sha256sum "${OUT}" | cut -d' ' -f1)"

# ---- 4b. 打 App Pack（.app）：AGC 只收 .app，不收 .hap ----------------------
#  .app 是一个 zip：pac.json + pack.info + 各模块 hap。里层 hap 也要签，所以直接把第 4 步签好的
#  hap 塞回去，最后再对整包签一次（只签外层的话里层 hap 仍是 unsigned，verify-app 会报
#  "No Hap Signing Block before ZIP Central Directory"）。
log "打 App Pack（assembleApp）"
(
    export MSYS2_ARG_CONV_EXCL="*" MSYS_NO_PATHCONV=1
    cd "${APP_DIR}"
    node "$(cygpath -w "${HVIGOR_JS}" 2>/dev/null || echo "${HVIGOR_JS}")"         --mode project -p product=release -p buildMode=release assembleApp
) || die "hvigor assembleApp 失败（往上翻 ERROR）"

UNSIGNED_APP=$(ls -t "${APP_DIR}"/build/outputs/release/*-unsigned.app 2>/dev/null | head -1)
[[ -n "${UNSIGNED_APP}" ]] || die "没找到 .app：${APP_DIR}/build/outputs/release/*.app"

WORK=$(mktemp -d -t spk-app.XXXXXX)
trap 'rm -rf "${WORK}" "${PROFILE_JSON}"' EXIT
python - "${UNSIGNED_APP}" "${WORK}" "${OUT}" <<'PY'
import sys, zipfile, os
src, work, signed_hap = sys.argv[1], sys.argv[2], sys.argv[3]
z = zipfile.ZipFile(src)
names = z.namelist()
hap_names = [n for n in names if n.endswith('.hap')]
if len(hap_names) != 1:
    raise SystemExit('ERROR: .app 里应该正好有 1 个 hap，实际 %r' % (hap_names,))
hap = hap_names[0]
data = {n: z.read(n) for n in names}
data[hap] = open(signed_hap, 'rb').read()          # 用已签名的 hap 覆盖
out = os.path.join(work, 'packed.app')
with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED) as o:
    for n in names:
        o.writestr(n, data[n])
print('    inner hap: %s (%.1f MB)  条目 %d 个' % (hap, os.path.getsize(signed_hap)/1048576.0, len(names)))
PY

APP_OUT="${DIST}/LATENT-v${APP_VER}.app"
log "签整包（hap-sign-tool sign-app）"
w() { cygpath -w "$1" 2>/dev/null || echo "$1"; }
KP="${KEY_PASS:-${LATENT_KEY_PASS:-$(head -1 "${SIGN_DIR}/keystore.pass" 2>/dev/null || true)}}"
KP="${KP%$''}"
"${JAVA}" -jar "${SIGN_TOOL}" sign-app     -mode localSign -keyAlias latent_release -signAlg SHA256withECDSA     -appCertFile "$(w "${SIGN_DIR}/latent-release.cer")"     -profileFile "$(w "${SIGN_DIR}/latent-release.p7b")"     -inFile "$(w "${WORK}/packed.app")"     -outFile "$(w "${APP_OUT}")"     -keystoreFile "$(w "${SIGN_DIR}/latent-release.p12")"     -keystorePwd "${KP}" -keyPwd "${KP}" >/dev/null     || die "整包签名失败"

"${JAVA}" -jar "${SIGN_TOOL}" verify-app -inFile "$(w "${APP_OUT}")"     -outCertChain "$(w "${WORK}/chain.cer")" -outProfile "$(w "${WORK}/prof.p7b")" >/dev/null 2>&1     || die "verify-app 校验 .app 失败"
log "产物 ${APP_OUT}"
note "$(du -h "${APP_OUT}" | cut -f1)  sha256 $(sha256sum "${APP_OUT}" | cut -d' ' -f1)"

# ---- 5. 版本号只能增不能减 -------------------------------------------------
PREV=$(ls -t "${DIST}"/LATENT-v*-arm64-sign.hap 2>/dev/null | grep -v "v${APP_VER}-" | head -1 || true)
if [[ -n "${PREV}" ]]; then
    PREV_CODE=$(python - "${PREV}" <<'PY' 2>/dev/null || echo 0
import sys, zipfile, json
with zipfile.ZipFile(sys.argv[1]) as z:
    print(json.loads(z.read('module.json'))['app']['versionCode'])
PY
)
    if [[ "${PREV_CODE:-0}" -ge "${APP_CODE}" ]]; then
        echo "WARN: versionCode ${APP_CODE} 不大于上一个包 ${PREV##*/} 的 ${PREV_CODE}，市场会拒收" >&2
    else
        note "versionCode ${PREV_CODE} -> ${APP_CODE}（递增，OK）"
    fi
fi

# ---- 6. 提审前自检 ---------------------------------------------------------
if [[ "${VERIFY}" == "1" ]]; then
    log "verify-release --submit"
    bash "${SCRIPT_DIR}/verify-release.sh" "${OUT}" --submit
fi
