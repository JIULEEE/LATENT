#!/usr/bin/env bash
# 做什么：在真机/模拟器上抓「应用市场截图」——装 release 包 → 按步骤驱动界面 → snapshot_display → 落到本地目录。
# 为什么不用手工截屏：市场要求 1080 宽、同一张照片贯穿多张、不能有通知栏干扰，脚本化才能保证每次一致。
# 用法：
#   bash engine-ohos/scripts/shot-app.sh --install          # 只装 release 包（默认取 dist 里最新的）
#   bash engine-ohos/scripts/shot-app.sh                    # 跑默认步骤文件 engine-ohos/scripts/shots.txt
#   bash engine-ohos/scripts/shot-app.sh <steps.txt>        # 跑指定步骤文件
#   bash engine-ohos/scripts/shot-app.sh --interactive      # 全手动：你自己在手机上点，按回车截一张
# 步骤文件语法（一行一条，# 注释）：
#   launch                 启动应用（aa start EntryAbility）
#   wait 800               等 800ms
#   shot 01-首页           截图并命名
#   enter 02-编辑器        等人摆好画面后回车，再截图（人工点界面时用这个）
#   tap 选胶片             按无障碍文本找控件并点击（uitest dumpLayout）
#   tapxy 540 1600         按坐标点一下
#   swipe 540 1900 540 1200 上滑
#   back                   返回
# 产物：shots/<name>.png
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=env.sh
source "${SCRIPT_DIR}/env.sh"

ROOT="$SPEKTRALAB_ROOT"
DIST="${ROOT}/dist"
OUT="${ROOT}/../shots"
BUNDLE="com.latentfilm.app"
ABILITY="EntryAbility"
STEPS="${SCRIPT_DIR}/shots.txt"
INTERACTIVE=0
INSTALL_ONLY=0
HAP=""

HDC="${HDC:-${DEVECO_SDK_HOME}/default/openharmony/toolchains/hdc.exe}"
[[ -x "${HDC}" ]] || HDC="$(command -v hdc || true)"

log()  { printf '\n==> %s\n' "$*"; }
die()  { echo "ERROR: $*" >&2; exit 1; }
note() { printf '    %s\n' "$*"; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --install) INSTALL_ONLY=1 ;;
        --interactive) INTERACTIVE=1 ;;
        -h|--help) sed -n '2,20p' "${BASH_SOURCE[0]}"; exit 0 ;;
        *) [[ "$1" == *.hap ]] && HAP="$1" || STEPS="$1" ;;
    esac
    shift
done

[[ -n "${HDC}" && -x "${HDC}" ]] || die "找不到 hdc（设 HDC 环境变量或装 DevEco）"

TARGET="$("${HDC}" list targets 2>/dev/null | grep -v '127\.0\.0\.1' | grep -v '\[Empty\]' | grep -v '^$' | head -1 || true)"
[[ -n "${TARGET}" ]] || die "没有可用设备：先在 DevEco Device Manager 启动模拟器，或用 USB 连真机并打开开发者模式（hdc list targets 目前是空的）"
note "设备 ${TARGET:0:20}…"

h() { "${HDC}" -t "${TARGET}" "$@" 2>/dev/null | tr -d '\r'; }

# ---- 装包 -------------------------------------------------------------------
if [[ -z "${HAP}" ]]; then
    HAP=$(ls -t "${DIST}"/LATENT-v*-arm64-sign.hap 2>/dev/null | head -1 || true)
fi
if [[ "${INSTALL_ONLY}" == "1" || -n "${HAP}" ]]; then
    [[ -n "${HAP}" && -f "${HAP}" ]] || die "没有可安装的 hap：先跑 bash engine-ohos/scripts/build-app-release.sh"
    log "安装 $(basename "${HAP}")"
    h install -r "$(cygpath -w "${HAP}" 2>/dev/null || echo "${HAP}")" | tail -2
fi
[[ "${INSTALL_ONLY}" == "1" ]] && exit 0

mkdir -p "${OUT}"

# ---- 抓图 -------------------------------------------------------------------
shot() {
    local name="$1" tmp="/data/local/tmp/spk_shot.jpeg"
    h shell snapshot_display -f "${tmp}" >/dev/null
    "${HDC}" -t "${TARGET}" file recv "${tmp}" "${OUT}/${name}.jpeg" >/dev/null 2>&1 \
        || die "抓图失败（snapshot_display 需要真机；模拟器请改用 DevEco 截图按钮）"
    [[ -s "${OUT}/${name}.jpeg" ]] || die "抓图得到空文件: ${OUT}/${name}.jpeg"
    python - "${OUT}/${name}.jpeg" "${OUT}/${name}.png" <<'PY'
import sys
from PIL import Image
src, dst = sys.argv[1], sys.argv[2]
im = Image.open(src).convert('RGB')
im.save(dst, 'PNG', optimize=True)
w, h = im.size
print(f'    {dst.split("/")[-1]}  {w}×{h}')
PY
    rm -f "${OUT}/${name}.jpeg"
}

launch() {
    h shell aa start -a "${ABILITY}" -b "${BUNDLE}" >/dev/null || die "启动失败（包名/ability 名不对，或没装包）"
}

# 按无障碍文本找控件中心坐标：uitest dumpLayout 出整棵树的 bounds
tap_text() {
    local needle="$1" layout="/data/local/tmp/spk_layout.json"
    h shell uitest dumpLayout -p "${layout}" >/dev/null
    "${HDC}" -t "${TARGET}" file recv "${layout}" /tmp/spk_layout.json >/dev/null 2>&1
    local xy
    xy=$(python - /tmp/spk_layout.json "${needle}" <<'PY'
import json, re, sys
data = json.load(open(sys.argv[1], encoding='utf-8'))
needle = sys.argv[2]
hits = []
def walk(n):
    if not isinstance(n, dict):
        return
    for key in ('text', 'label', 'description', 'accessibilityText'):
        v = n.get(key)
        if isinstance(v, str) and needle in v:
            b = n.get('bounds') or n.get('rect') or ''
            m = re.findall(r'-?\d+', str(b))
            if len(m) >= 4:
                x1, y1, x2, y2 = map(int, m[:4])
                hits.append(((x1 + x2) // 2, (y1 + y2) // 2))
            break
    for c in n.get('children', []) or []:
        walk(c)
walk(data)
print(f'{hits[0][0]} {hits[0][1]}' if hits else '')
PY
)
    [[ -n "${xy}" ]] || die "界面上找不到「${needle}」（用 --interactive + tapxy 兜底）"
    note "tap「${needle}」→ ${xy}"
    # shellcheck disable=SC2086
    h shell uinput -T -c ${xy} >/dev/null
}

run_steps() {
    local file="$1"
    [[ -f "${file}" ]] || die "步骤文件不存在: ${file}（示例见本脚本头部注释）"
    while IFS= read -r line; do
        line="${line%%#*}"
        line="$(echo "${line}" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
        [[ -z "${line}" ]] && continue
        local cmd="${line%% *}" arg="${line#* }"
        [[ "${arg}" == "${line}" ]] && arg=""
        case "${cmd}" in
            launch) launch ;;
            wait) sleep "$(awk '{printf "%.2f", $1/1000}' <<<"${arg}")" ;;
            shot) log "截 ${arg}"; shot "${arg}" ;;
            enter) read -r -p "    >>> 在设备上摆好「${arg}」，回车截图: " _; shot "${arg}" ;;
            tap) tap_text "${arg}" ;;
            tapxy) h shell uinput -T -c ${arg} >/dev/null; note "tapxy ${arg}" ;;
            swipe) h shell uinput -T -m ${arg} >/dev/null; note "swipe ${arg}" ;;
            back) h shell uinput -K -d 2 -u 2 >/dev/null; note back ;;
            *) die "未知步骤: ${line}" ;;
        esac
    done < "${file}"
}

if [[ "${INTERACTIVE}" == "1" ]]; then
    log "交互式截图（Ctrl-C 结束）"
    n=1
    while :; do
        read -r -p "    >>> 摆好画面后回车截第 ${n} 张（或输入名字）: " name
        [[ -z "${name}" ]] && name=$(printf '%02d-shot' "${n}")
        shot "${name}"
        n=$((n + 1))
    done
else
    log "按步骤执行 ${STEPS}"
    run_steps "${STEPS}"
fi

log "完成，产物在 ${OUT}/"
python - "${OUT}" <<'PY'
import os, sys
from PIL import Image
d = sys.argv[1]
files = sorted(f for f in os.listdir(d) if f.lower().endswith(('.png', '.jpg', '.jpeg')))
if not files:
    print('    （空）')
for f in files:
    with Image.open(os.path.join(d, f)) as im:
        w, h = im.size
    flag = 'ok ' if w >= 1080 else ('WARN' if w >= 720 else 'FAIL')
    print(f'    {flag} {f}  {w}×{h}')
PY
