#!/usr/bin/env bash
# 做什么：对一个已构建的 HAP 做「发货前检查」——不装到设备也能确认它是对的。
#         检查项全部是本项目踩过的坑，不是通用体检。
# 用法：  bash engine-ohos/scripts/verify-release.sh engine-ohos/dist/LATENT-v0.7.2-arm64-sign.hap
#         bash engine-ohos/scripts/verify-release.sh <hap> --submit   # 提审模式：debug 签名直接 FAIL
# 退出码：0 = 全部通过；1 = 有 FAIL
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# 需要 JAVA_HOME / OHOS_SDK_HOME（验签要 hap-sign-tool.jar）
# shellcheck source=env.sh
source "${ROOT}/engine-ohos/scripts/env.sh"
HAP="${1:-}"
if [[ -z "${HAP}" || ! -f "${HAP}" ]]; then
  echo "用法: bash engine-ohos/scripts/verify-release.sh <hap> [--probe] [--submit]" >&2
  echo "      --probe：探针包（bundle 是 com.spektralab.spike），只查引擎侧（SPIR-V / blob / ABI / 符号 / 签名）" >&2
  echo "      --submit：提审模式，额外要求 profile 是 release 类型、零 ACL" >&2
  exit 2
fi
PROBE=0
[[ "${2:-}" == "--probe" ]] && PROBE=1
SUBMIT=0
for a in "${@:2}"; do [[ "$a" == "--submit" ]] && SUBMIT=1; done

fail=0
ok()   { printf '  ok   %s\n' "$1"; }
bad()  { printf '  FAIL %s\n' "$1"; fail=$((fail+1)); }
note() { printf '       %s\n' "$1"; }

echo "==> $HAP"
SIZE=$(stat -c %s "${HAP}")
note "大小 ${SIZE} B"

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

python - "${HAP}" "${WORK}" << 'PY'
import sys, zipfile, os, json
hap, out = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(hap) as z:
    names = z.namelist()
    for n in names:
        if n.endswith('module.json') or n.endswith('spektrafilm_constants.bin'):
            z.extract(n, out)
    open(os.path.join(out,'.namelist'),'w').write('\n'.join(names))
    with open(os.path.join(out,'.modpath'),'w') as f:
        f.write([n for n in names if n.endswith('module.json')][0])
PY

NAMES="${WORK}/.namelist"
MOD="${WORK}/$(cat "${WORK}/.modpath")"

# 1. SPIR-V 数量：少一个 = 运行期 "unknown kernel"，而且只在真机上才暴露
SPV=$(grep -c '\.spv$' "${NAMES}")
REQ_SPV=$(ls "${ROOT}/engine-ohos/build-verify/arm64/engine/resources/vulkan/"*.spv 2>/dev/null | wc -l)
if [[ "${SPV}" -eq "${REQ_SPV}" && "${SPV}" -gt 0 ]]; then ok "SPIR-V ${SPV} 个（与 build-verify 一致）"
else bad "SPIR-V ${SPV} 个，期望 ${REQ_SPV}"; fi

# 2. rawfile 资源：profiles 34 + 字体 5（探针包不检查 —— 它只为跑 kernel 而来）
if [[ "${PROBE}" -eq 0 ]]; then
  PROF=$(grep -c '/profiles/.*\.json$' "${NAMES}")
  [[ "${PROF}" -ge 34 ]] && ok "profiles ${PROF} 个（≥34）" || bad "profiles ${PROF} 个，期望 ≥34"
  FONTS=$(grep -c '\.ttf$' "${NAMES}")
  [[ "${FONTS}" -ge 5 ]] && ok "字体 ${FONTS} 个（≥5）" || bad "字体 ${FONTS} 个，期望 ≥5"
fi
BLOB=$(grep -c 'spektrafilm_constants.bin$' "${NAMES}")
if [[ "${BLOB}" -eq 1 ]]; then
  BLOB_PATH=$(grep 'spektrafilm_constants.bin$' "${NAMES}" | head -1)
  B=$(stat -c %s "${WORK}/${BLOB_PATH}" 2>/dev/null || echo 0)
  [[ "${B:-0}" -gt 9000000 ]] && ok "光谱 blob ${B} B" || bad "光谱 blob 只有 ${B:-0} B"
else bad "缺 spektrafilm_constants.bin（引擎会 mmap 失败）"; fi

# 3. 版本与包名必须与 app.json5 一致（发错包最常见的原因）
if [[ "${PROBE}" -eq 0 ]]; then
VNAME=$(python -c "import json,sys;d=json.load(open(sys.argv[1]));print(d['app']['versionName'])" "${MOD}" 2>/dev/null)
VCODE=$(python -c "import json,sys;d=json.load(open(sys.argv[1]));print(d['app']['versionCode'])" "${MOD}" 2>/dev/null)
BUNDLE=$(python -c "import json,sys;d=json.load(open(sys.argv[1]));print(d['app']['bundleName'])" "${MOD}" 2>/dev/null)
SRC_VNAME=$(awk -F'"' '/"versionName"/{print $4; exit}' "${ROOT}/app/AppScope/app.json5")
[[ "${VNAME}" == "${SRC_VNAME}" ]] && ok "versionName ${VNAME}（与 app.json5 一致）" \
  || bad "versionName ${VNAME}，app.json5 是 ${SRC_VNAME}"
[[ "${BUNDLE}" == "com.latentfilm.app" ]] && ok "bundleName ${BUNDLE}" || bad "bundleName ${BUNDLE}"
note "versionCode ${VCODE}"
fi

# 3.6.0 权限段解析器（单独成函数：下面的自检要直接喂假 module.json 给它）。
#       输出 TAP 分隔的行：
#         A\t<requestPermissions 项数>\t—— 数组读到了（成功标志行）
#         P\t<name>\t<reason>        —— 逐项
#         T\t<token>\t              —— 原文里出现过的权限字样（抓“写了但没声明”）
#       读不到 module 对象 / requestPermissions 不是数组 / JSON 损坏 → 非 0 退出（stderr 带原因）。
#       ★ 为什么必须非 0：失败绝不能落到「0 项 = 零权限」的 note 上放行（v0.34.0 M2 fail-open）。
perm_report() {
  PYTHONIOENCODING=utf-8 python - "$1" "${ROOT}" <<'PY'
import json, os, re, sys
mod_path, root = sys.argv[1], sys.argv[2]
d = json.load(open(mod_path, encoding='utf-8'))
mod = d.get('module')
if not isinstance(mod, dict):
    sys.exit('module.json 缺 module 对象')
perms = mod.get('requestPermissions', [])
if not isinstance(perms, list):
    sys.exit('module.json 的 requestPermissions 不是数组')

# reason 在 module.json5 里写的是 $string:xxx，把源码里的中文一起打出来，便于人工复核。
reasons = {}
sp = os.path.join(root, 'app', 'entry', 'src', 'main', 'resources', 'base', 'element', 'string.json')
if os.path.exists(sp):
    for e in json.load(open(sp, encoding='utf-8')).get('string', []):
        reasons[e.get('name')] = e.get('value')

print('A\t%d\t' % len(perms))
for p in perms:
    name = p.get('name', '?')
    reason = p.get('reason') or ''
    if reason.startswith('$string:'):
        key = reason.split(':', 1)[1]
        text = reasons.get(key)
        reason = '%s（%s）' % (reason, text) if text else '%s（源码里找不到该字符串资源）' % reason
    print('P\t%s\t%s' % (name, reason))

raw = open(mod_path, encoding='utf-8', errors='replace').read()
for tok in sorted(set(re.findall(r'ohos\.permission\.[A-Za-z_]+', raw))):
    print('T\t%s\t' % tok)
PY
}

# 自检：坏输入必须报错（非 0），空数组必须放行（成功）。
# 这一条就是 v0.34.0 fail-open 的回归锁 —— 解析器返回空/报错时，权限段只会 note 不会 FAIL。
perm_report_selftest() {
  local tmpd t
  tmpd="$(mktemp -d)"
  printf '{"app":{"bundleName":"x"}}' > "${tmpd}/no-module.json"
  printf '{"module":{"name":"entry","requestPermissions":"ohos.permission.VIBRATE"}}' > "${tmpd}/bad-array.json"
  printf '{"module":' > "${tmpd}/broken.json"
  printf '{"module":{"name":"entry","requestPermissions":[]}}' > "${tmpd}/empty.json"
  printf '{"module":{"name":"entry","requestPermissions":[{"name":"ohos.permission.VIBRATE","reason":"$string:x"}]}}' > "${tmpd}/one.json"
  t=0
  for f in no-module bad-array broken; do
    if perm_report "${tmpd}/${f}.json" >/dev/null 2>&1; then
      bad "权限解析自检：${f}.json 应当报错，却返回 0（fail-open）"
    else
      t=$((t+1))
    fi
  done
  for f in empty one; do
    if perm_report "${tmpd}/${f}.json" >/dev/null 2>&1; then t=$((t+1)); else bad "权限解析自检：${f}.json 应当解析成功"; fi
  done
  rm -rf "${tmpd}"
  [[ "${t}" -eq 5 ]] && ok "权限解析自检 5/5（坏输入 3 个报错 · 空数组/单项放行）" \
    || bad "权限解析自检 ${t}/5"
}
perm_report_selftest

PERM_OUT=$(perm_report "${MOD}")
PERM_RC=$?
PERM_LINES="${PERM_OUT}"
PERM_DECL=-1
PERM_N=0
if [[ "${PERM_RC}" -ne 0 || -z "${PERM_OUT}" ]]; then
  bad "权限段解析失败（rc=${PERM_RC}）：module.json 缺 module / requestPermissions 不是数组 / JSON 损坏"
  note "解析失败不得当成「零权限」放行——这是 9568289 的运行期表现与审核退回的源头"
else
while IFS=$'\t' read -r _kind _name _reason; do
  case "${_kind}" in
    A)
      PERM_DECL=${_name}
      ;;
    P)
      PERM_N=$((PERM_N+1))
      case "${_name}" in
        ohos.permission.VIBRATE)
          ok "权限 ${_name}：system_grant / normal（触感反馈，安装即授予，无弹窗）" ;;
        ohos.permission.DETECT_GESTURE)
          ok "权限 ${_name}：system_grant / normal（自动握持检测，安装即授予，无弹窗）" ;;
        *)
          bad "白名单之外的权限 ${_name}（见 设计文档）" ;;
      esac
      if [[ -n "${_reason}" ]]; then
        note "reason: ${_reason}"
      else
        bad "${_name} 缺 reason（module.json5 的 requestPermissions 必须写 \$string: 资源）"
      fi
      ;;
    T)
      case "${_name}" in
        ohos.permission.VIBRATE|ohos.permission.DETECT_GESTURE) ;;
        *) bad "module.json 出现白名单外的权限字样 ${_name}" ;;
      esac
      ;;
    *)
      bad "权限段出现无法识别的行：${_kind}"
      ;;
  esac
done <<< "${PERM_LINES}"
if [[ "${PERM_DECL}" -lt 0 ]]; then
  bad "权限段没有读出 requestPermissions 数组（缺少 A 行）"
fi
if [[ "${PERM_DECL}" -ge 0 && "${PERM_DECL}" -ne "${PERM_N}" ]]; then
  bad "权限段项数对不上：声明的数组 ${PERM_DECL} 项，实际解析出 ${PERM_N} 项"
fi
if [[ "${PERM_N}" -eq 0 ]]; then
  note "requestPermissions 0 项（白名单内没声明任何系统权限；上限 2 项）"
else
  note "requestPermissions ${PERM_N} 项（白名单上限 2 项，逐项见上）"
fi
fi

# 3.7 源码侧：不允许运行期申请权限（清单里没写就会 201 报错，而且审核会问）
APP_ETS="${ROOT}/app/entry/src/main/ets"
if [[ -d "${APP_ETS}" ]] && grep -rq 'requestPermissionsFromUser' "${APP_ETS}" 2>/dev/null; then
  bad "源码出现 requestPermissionsFromUser（运行期申请权限）"
else
  ok "源码无运行期权限申请"
fi

# 4. ABI：正式包只许 arm64；x86_64 只允许出现在联调包
ARMS=$(grep -c 'libs/arm64-v8a/' "${NAMES}")
X86=$(grep -c 'libs/x86_64/' "${NAMES}")
[[ "${ARMS}" -gt 0 ]] && ok "含 arm64-v8a" || bad "没有 arm64-v8a"
if [[ "${X86}" -gt 0 ]]; then note "含 x86_64（联调包，别发给用户）"; fi

# 5. 引擎符号：三个新特性各挑一个字符串，确认真的编进去了
#    正式包是 liblatent.so，探针包是 libentry.so —— 都可，取 arm64-v8a 下第一个 .so。
LIB_TMP="${WORK}/lib.so"
python - "${HAP}" "${LIB_TMP}" << 'PY'
import sys, zipfile
hap, out = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(hap) as z:
    cands = [n for n in z.namelist()
             if n.startswith('libs/arm64-v8a/') and n.endswith('.so') and 'c++_shared' not in n]
    if not cands:
        open(out,'wb').close(); sys.exit(0)
    cands.sort(key=lambda n: 0 if n.endswith('liblatent.so') else 1)
    open(out,'wb').write(z.read(cands[0]))
    print('       lib:', cands[0])
PY
for s in spk_overscan_canvas spk_overscan_light spk_mask_reduce spk_scene_latitude; do
  if grep -qa "${s}" "${LIB_TMP}"; then ok "符号 ${s}"; else bad "缺符号 ${s}"; fi
done

# 5.5 材料封面图：44 张，且 materials.ets 里每个 id 都有对应图
#     从 v0.8.1 起 UI 直接按 id 拼 rawfile 路径，缺一张就是运行期空白卡（编译期发现不了）。
if [[ "${PROBE}" != "1" ]]; then
  if PYTHONIOENCODING=utf-8 python "${ROOT}/engine-ohos/scripts/check-covers.py" "${ROOT}" "${HAP}"; then
    ok "材料封面图齐全"
  else
    bad "材料封面图缺失或多出"
  fi
fi

# 5.6 $rawfile 引用：代码里引用的 rawfile 必须在包里（模板串按通配）
if [[ "${PROBE}" != "1" ]]; then
  if PYTHONIOENCODING=utf-8 python "${ROOT}/engine-ohos/scripts/check-rawrefs.py" "${ROOT}" "${HAP}"; then
    ok "rawfile 引用齐全"
  else
    bad "rawfile 引用无匹配"
  fi
fi

# 5.7 不可见字符：软连字符/零宽空格/BOM 会让 grep 永远匹配不到
if PYTHONIOENCODING=utf-8 python "${ROOT}/engine-ohos/scripts/check-invisibles.py" "${ROOT}" >/tmp/spk_inv.log 2>&1; then
  ok "源码与文档无不可见字符"
else
  sed 's/^/     /' /tmp/spk_inv.log | tail -6
  bad "存在不可见字符"
fi

# 5.8 FR 对照表：文档里写的「实现位置」必须真实存在（防文档腐化）
if PYTHONIOENCODING=utf-8 python "${ROOT}/engine-ohos/scripts/check-fr-table.py" >/tmp/spk_fr.log 2>&1; then
  ok "FR 对照表实现位置可解析"
else
  sed 's/^/     /' /tmp/spk_fr.log | tail -8
  bad "FR 对照表有失效引用"
fi

# 5.9 UI 合规静态自检（项目约定 §1/§3）：图标实际尺寸、@Entry 转场、duration 字面量、
#     .transition 配套、低对比度、44×44 热区。脚本自身报错（rc=2）同样判 FAIL —— 不许 fail-open。
UI_LOG=/tmp/spk_ui.log
if PYTHONIOENCODING=utf-8 python "${ROOT}/engine-ohos/scripts/check-ui-compliance.py" "${ROOT}" >"${UI_LOG}" 2>&1; then
  ok "UI 合规静态自检（$(tail -1 "${UI_LOG}")）"
else
  sed 's/^/     /' "${UI_LOG}" | tail -20
  bad "UI 合规静态自检未通过（见上，完整输出 ${UI_LOG}）"
fi

# 6. 签名：验签 + profile 类型。
#    调试 profile（type=debug）只能在白名单真机上装，提审会被拒；
#    --submit 时 debug → FAIL，平时只提示。
JAVA="${JAVA_HOME:-}/bin/java"
SIGN_TOOL="${OHOS_SDK_HOME:-}/toolchains/lib/hap-sign-tool.jar"
PROFILE_TYPE="unknown"
PROFILE_BUNDLE="?"
PROFILE_ACLS="?"
PROFILE_JSON="${WORK}/profile.json"
SIGN_OK=0
if [[ -x "${JAVA}" && -f "${SIGN_TOOL}" ]]; then
  HAP_W=$(cygpath -w "${HAP}" 2>/dev/null || echo "${HAP}")
  P7B_W=$(cygpath -w "${WORK}/profile.p7b" 2>/dev/null || echo "${WORK}/profile.p7b")
  JSON_W=$(cygpath -w "${PROFILE_JSON}" 2>/dev/null || echo "${PROFILE_JSON}")
  CER_W=$(cygpath -w "${WORK}/cert.cer" 2>/dev/null || echo "${WORK}/cert.cer")
  if "${JAVA}" -jar "${SIGN_TOOL}" verify-app -inFile "${HAP_W}" -outCertChain "${CER_W}" -outProfile "${P7B_W}" >/dev/null 2>&1; then
    SIGN_OK=1
    ok "签名验签通过（hap-sign-tool verify-app）"
    "${JAVA}" -jar "${SIGN_TOOL}" verify-profile -inFile "${P7B_W}" -outFile "${JSON_W}" >/dev/null 2>&1 || true
    if [[ -f "${PROFILE_JSON}" ]]; then
      read -r PROFILE_TYPE PROFILE_BUNDLE PROFILE_ACLS <<< "$(python - "${PROFILE_JSON}" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding='utf-8'))
c = d.get('content') or {}
bi = c.get('bundle-info') or {}
acls = c.get('acls') or bi.get('acls') or {}
allowed = acls.get('allowed-acls') if isinstance(acls, dict) else acls
print(c.get('type', '?'), bi.get('bundle-name', '?'), len(allowed or []))
PY
)"
      note "profile type=${PROFILE_TYPE} bundle=${PROFILE_BUNDLE} acls=${PROFILE_ACLS} 项"
      [[ "${PROFILE_BUNDLE}" == "com.latentfilm.app" || "${PROBE}" == "1" ]] \
        || bad "profile 里的 bundle 是 ${PROFILE_BUNDLE}"
      [[ "${PROFILE_ACLS}" == "0" ]] \
        || bad "profile 声明了 ${PROFILE_ACLS} 条 ACL，零权限应用不应有"
      if [[ "${PROFILE_TYPE}" != "release" ]]; then
        if [[ "${SUBMIT}" == "1" ]]; then bad "profile 类型是 ${PROFILE_TYPE}，提审必须是 release"
        else note "profile 是 ${PROFILE_TYPE}（仅调试装机可用；提审用 --submit 检查）"; fi
      else ok "profile 类型 release"; fi
    fi
  else
    bad "签名验签失败（证书链/签名块损坏）"
  fi
else
  bad "找不到 java 或 hap-sign-tool.jar（JAVA_HOME / OHOS_SDK_HOME）"
fi

[[ "${SIGN_OK}" == "1" ]] && ok "带签名且证书链可验（${HAP##*/}）" || bad "未签名 / 验签失败，不能发"

echo
if [[ "${fail}" -eq 0 ]]; then echo "RESULT: PASS"; exit 0; else echo "RESULT: ${fail} FAIL"; exit 1; fi
