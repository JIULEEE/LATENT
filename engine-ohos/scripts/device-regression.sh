#!/usr/bin/env bash
# =============================================================================
# LATENT 真机回归（自动可验项）
#
# 做什么：一条命令跑完「不需要人眼/人手」的真机回归项，输出 Markdown 报告 +
#        每步截图 + uitest dumpLayout JSON。失败不中断，继续跑完全部步骤。
# 不能做什么：观感、触感、转场、系统弹窗授权、分享面板/相册、折叠屏形态 —— 见
#        设计文档。
#
# 用法：
#   bash engine-ohos/scripts/device-regression.sh --help
#   bash engine-ohos/scripts/device-regression.sh --dry-run
#   bash engine-ohos/scripts/device-regression.sh [--fresh] [--hap <hap>] [--serial <sn>]
#
# 设计约束：
# - 只认**真机**：hdc list targets 里排除 127.0.0.1:5555 / localhost / emulator；
#   只剩模拟器时明确拒绝（exit 3），不拿模拟器冒充真机验收。
# - Windows Git Bash：所有 hdc 调用前清 MSYS 路径转换（见脚本底部导出）。
# - 不读剪贴板、不点系统 picker / 分享面板里的外部项；导出用应用内「分享当前成片」
#   落到 cache/share 的那份 JPEG 取证（v0.52+ 已不再写 files/exports）。
#
# 退出码：0 全部跑完（可能有 FAIL）；2 无真机；3 仅模拟器/拒绝；4 安装失败；
#         5 hdc 不可用；6 跑之前就缺 HAP。
# =============================================================================
set -uo pipefail

export MSYS2_ARG_CONV_EXCL="*"
export MSYS_NO_PATHCONV=1

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
HDC="${HDC:-D:/Software/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe}"
BUNDLE="com.latentfilm.app"
ABILITY="EntryAbility"
HAP=""
OUT=""
SERIAL=""
DRY_RUN=0
FRESH=0
EMU_RE='^(127\.0\.0\.1|localhost|emulator|Emulator)'

usage() {
  cat <<'EOF'
LATENT 真机回归脚本（自动可验项）

用法：
  bash engine-ohos/scripts/device-regression.sh [选项]

选项：
  --help              显示本帮助
  --dry-run           不连设备，只打印将执行的步骤与产物路径（无真机也返回 0）
  --fresh             安装前 bm uninstall（清掉项目/偏好；会删除已有项目）
  --hap <path>        指定 HAP（默认取 engine-ohos/dist 下最新的 arm64-sign.hap）
  --serial <sn>       指定真机串号（仍拒绝模拟器）
  --out <dir>         指定输出目录（默认 .qa-out/device-regress/<时间戳>）

产物：
  report.md           汇总表 + 每步证据
  dumps/*.json        uitest dumpLayout 原始布局
  shots/*.jpeg        每步截图
  logs/*.txt          hilog 快照（LatentEngine / 全量）
  export/*.jpg        从设备拉回的导出成片（若导出步骤成功）

判定：
  PASS    自动判定通过（证据里贴了 bounds / 日志行 / 文件尺寸）
  FAIL    自动判定不通过（看证据）
  MANUAL  自动链路被系统 UI 拦住（如授权弹窗），证据已采集，需人工补
  SKIP    本机上不适用
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h) usage; exit 0 ;;
    --dry-run) DRY_RUN=1; shift ;;
    --fresh) FRESH=1; shift ;;
    --hap) HAP=${2:-}; shift 2 ;;
    --serial) SERIAL=${2:-}; shift 2 ;;
    --out) OUT=${2:-}; shift 2 ;;
    *) echo "未知参数: $1（--help 看用法）" >&2; exit 1 ;;
  esac
done

# --------------------------------------------------------------- HAP 解析 ---
resolve_hap() {
  if [[ -n "$HAP" ]]; then
    printf '%s' "$HAP"
    return
  fi
  local f
  f=$(ls -1 "$ROOT"/engine-ohos/dist/LATENT-*-arm64-sign.hap 2>/dev/null | sort -V | tail -n 1)
  printf '%s' "$f"
}

HAP=$(resolve_hap)
if [[ -z "$HAP" ]]; then
  HAP="$ROOT/engine-ohos/dist/LATENT-<ver>-arm64-sign.hap"
fi
if [[ "$HAP" != /* && ! -e "$HAP" ]]; then
  HAP="$ROOT/engine-ohos/dist/$(basename "$HAP")"
fi
if [[ -z "$OUT" ]]; then
  OUT="$ROOT/.qa-out/device-regress/$(date +%Y%m%d-%H%M%S)"
fi

# --------------------------------------------------------------- 设备发现 ---
targets_raw() {
  if [[ ! -x "$HDC" ]]; then
    echo "hdc 不可用: $HDC" >&2
    return 5
  fi
  "$HDC" list targets 2>/dev/null | tr -d '\r' | sed '/^\[Empty\]$/d; /^$/d'
}

list_real_devices() {
  local t
  targets_raw | while IFS= read -r t; do
    [[ -z "$t" ]] && continue
    [[ "$t" =~ $EMU_RE ]] && continue
    printf '%s\n' "$t"
  done
}

if [[ $DRY_RUN == 1 ]]; then
  echo "== LATENT 真机回归 · DRY RUN =="
  echo "  根目录 : $ROOT"
  echo "  hdc    : $HDC"
  echo "  HAP    : $HAP"
  echo "  输出   : $OUT"
  echo "  设备   : 不探测（--dry-run）；真跑时会排除 127.0.0.1:5555 等模拟器"
  echo ""
  cat <<EOF
将执行：
  01 探测真机 → 拒绝模拟器（$EMU_RE）
  02 安装 + 冷启动等待首页（hdc install -r / aa start）
  03 [A] 冷启动 → 首页：标题「潜影」/「N 张」/ 顶栏 ＋ 或两枚图标
  04 [B] 导入示例照片（首页「用示例照片试试」，回退设置→用内置样张）→ 编辑器出图
  05 [C] 切 3 支胶片 + 2 张相纸，抓 LatentEngine 的 render:*:reprint <ms>
  06 [D] 材料(胶片/边框/相纸) + 印相 + 前期 + 调色 六个状态逐个 dump，比对画布/参数区 bounds
  07 [E] 旋转 90° / 裁切 1:1 各做一次 → 撤销，比对 dump 关键文本与画布 bounds
  08 [F] 导出：导出 →「分享当前成片」→ 应用内 cache/share JPEG → hdc 拉回校验尺寸
  09 [G] 沉浸全屏开关（截图差异）+ 存储与清理统计 / 一键清缓存
  10 [H] hilog 全量扫 JSCRASH / SIGSEGV / native crash / faultlogger
产物：
  $OUT/report.md · dumps/ · shots/ · logs/ · export/
EOF
  exit 0
fi

if [[ ! -x "$HDC" ]]; then
  echo "hdc 不可用: $HDC" >&2
  exit 5
fi

ALL_TARGETS=$(targets_raw)
REAL_TARGETS=$(list_real_devices)

if [[ -z "$REAL_TARGETS" ]]; then
  echo "真机未连接：以下 target 都不是真机（模拟器已排除）："
  printf '%s\n' "${ALL_TARGETS:-（空）}" | sed 's/^/    /'
  echo ""
  echo "本脚本拒绝在模拟器上跑「真机回归」：模拟器无 Vulkan，渲染/触感/观感结论无效。"
  echo "请连真机后重试（hdc list targets 应出现非 127.0.0.1 / localhost 的串号）。"
  exit 3
fi

if [[ -n "$SERIAL" ]]; then
  if ! printf '%s\n' "$REAL_TARGETS" | grep -qx "$SERIAL"; then
    echo "指定串号不是可用真机: $SERIAL" >&2
    printf '可用真机:\n%s\n' "$REAL_TARGETS" | sed 's/^/    /' >&2
    exit 3
  fi
else
  SERIAL=$(printf '%s\n' "$REAL_TARGETS" | head -n 1)
fi

if [[ ! -f "$HAP" ]]; then
  echo "找不到 HAP: $HAP" >&2
  echo "先构建，或用 --hap 指定。" >&2
  exit 6
fi

mkdir -p "$OUT"/{dumps,shots,evidence,logs,export}
OUT=$(cd "$OUT" && pwd)
DUMPS="$OUT/dumps"; SHOTS="$OUT/shots"; EVID="$OUT/evidence"; LOGS="$OUT/logs"
ROWS="$OUT/rows.tsv"; : > "$ROWS"
PASSED=0; FAILED=0; MANUALC=0; SKIPPED=0

log()  { printf '%s\n' "$*"; }
h()    { "$HDC" -t "$SERIAL" "$@"; }
wpath() {
  if command -v cygpath >/dev/null 2>&1; then cygpath -w "$1"; else
    if [[ $1 == /?/* ]]; then printf '%s:\\%s' "${1:1:1}" "${1:3//\//\\}"; else printf '%s' "$1"; fi
  fi
}

# =========================================================== 布局解析器 =====
pyq() {
  local _mode=$1 _file=$2; shift 2
  python - "$_mode" "$(wpath "$_file")" "$@" <<'PY'
import json, re, sys

def load(p):
    with open(p, encoding='utf-8') as f:
        return json.load(f)

def walk(n, out):
    if not isinstance(n, dict):
        return
    a = n.get('attributes')
    if isinstance(a, dict):
        out.append(a)
    elif 'bounds' in n:
        out.append(n)
    for c in (n.get('children') or []):
        walk(c, out)

def rect(b):
    m = re.findall(r'-?\d+', str(b or ''))
    if len(m) < 4:
        return None
    return (int(m[0]), int(m[1]), int(m[2]), int(m[3]))

def txt(a):
    for k in ('text', 'accessibilityText', 'label'):
        v = a.get(k)
        if isinstance(v, str) and v.strip():
            return v
    return ''

def nodes(p):
    out = []
    walk(load(p), out)
    res = []
    for a in out:
        r = rect(a.get('bounds'))
        if r is None:
            continue
        res.append((a, r, txt(a)))
    return res

def screen(ns):
    w = h = 0
    for a, r, t in ns:
        w = max(w, r[2]); h = max(h, r[3])
    return w, h

def body(ns, needle, mode):
    hits = [(a, r, t) for a, r, t in ns if needle in t or t == needle]
    if not hits:
        return ''
    def key(item):
        a, r, t = item
        exact = 0 if t == needle else 1
        istext = 0 if a.get('type') == 'Text' else 1
        area = (r[2]-r[0]) * (r[3]-r[1]) / 10000.0
        return (exact, istext, area)
    if mode == 'bottom':
        hits.sort(key=lambda i: (i[1][3], key(i)))
    elif mode == 'top':
        hits.sort(key=lambda i: (i[1][1], key(i)))
    else:
        hits.sort(key=key)
    r = hits[0][1]
    return "%d %d %d %d %d %d" % ((r[0]+r[2])//2, (r[1]+r[3])//2, r[0], r[1], r[2], r[3])

def bar(ns):
    w, _ = screen(ns)
    cands = []
    for a, r, t in ns:
        x1, y1, x2, y2 = r
        hgt = y2 - y1
        if x1 <= 12 and x2 >= w - 12 and 140 <= hgt <= 300 and 60 <= y1 <= 260:
            cands.append(r)
    if not cands:
        return ''
    r = max(cands, key=lambda r: r[3]-r[1])
    return "%d %d %d %d" % r

def icons(ns):
    w, _ = screen(ns)
    b = bar(ns)
    if not b:
        return ''
    x1b, y1b, x2b, y2b = [int(v) for v in b.split()]
    out = []
    for a, r, t in ns:
        if t:
            continue
        x1, y1, x2, y2 = r
        if y1 < y1b or y2 > y2b:
            continue
        if x1 < w * 0.68:
            continue
        wd, hgt = x2-x1, y2-y1
        if not (40 <= wd <= 220 and 40 <= hgt <= 200):
            continue
        out.append((x1, y1, x2, y2, a.get('type', '?')))
    keep = []
    for i, a in enumerate(out):
        inner = True
        for j, b2 in enumerate(out):
            if i == j:
                continue
            if b2[0] >= a[0] and b2[1] >= a[1] and b2[2] <= a[2] and b2[3] <= a[3] and b2 != a:
                inner = False
                break
        if inner:
            keep.append(a)
    keep.sort()
    return "\n".join("%d %d %d %d %s" % o for o in keep)

def photo(ns):
    w, h = screen(ns)
    pic, any_ = [], []
    for a, r, t in ns:
        wd, hgt = r[2]-r[0], r[3]-r[1]
        if wd < w*0.30 or hgt < h*0.15:
            continue
        ty = str(a.get('type', '')).lower()
        if any(k in ty for k in ('image', 'canvas', 'xcomponent')):
            pic.append(r)
        elif ty not in ('root', 'windowscene', 'stack', 'column', 'row', 'flex',
                        'tabs', 'swiper', 'list', 'scroll', 'grid', 'navigation', ''):
            any_.append(r)
    pool = pic or any_
    if not pool:
        return ''
    best = max(pool, key=lambda r: (r[2]-r[0])*(r[3]-r[1]))
    return "%d %d %d %d" % best

def rowval(ns, anchor):
    b = body(ns, anchor, 'first')
    if not b:
        return ''
    cx, cy = int(b.split()[0]), int(b.split()[1])
    vals = []
    for a, r, t in ns:
        if not t or t == anchor:
            continue
        yc = (r[1]+r[3])//2
        if abs(yc - cy) <= 16 and r[2] <= cx and r[0] >= 0:
            vals.append((r[0], t))
    vals.sort()
    return ' | '.join(v for _, v in vals)

mode = sys.argv[1]
f = sys.argv[2]
ns = nodes(f)
if mode == 'texts':
    seen, out = set(), []
    for a, r, t in ns:
        if t and t not in seen:
            seen.add(t); out.append(t.replace('\n', ' '))
    print('\n'.join(out))
elif mode == 'has':
    print(1 if body(ns, sys.argv[3], 'first') else 0)
elif mode == 'count':
    n = sum(1 for a, r, t in ns if sys.argv[3] in t)
    print(n)
elif mode == 'find':
    print(body(ns, sys.argv[3], sys.argv[4] if len(sys.argv) > 4 else 'first'))
elif mode == 'bounds':
    b = body(ns, sys.argv[3], sys.argv[4] if len(sys.argv) > 4 else 'first')
    print(' '.join(b.split()[2:]) if b else '')
elif mode == 'photo':
    print(photo(ns))
elif mode == 'bar':
    print(bar(ns))
elif mode == 'icons':
    print(icons(ns))
elif mode == 'rowval':
    print(rowval(ns, sys.argv[3]))
elif mode == 'screen':
    w, h = screen(ns)
    print("%d %d" % (w, h))
else:
    print('', file=sys.stderr)
PY
}

# ================================================================ 记录行 =====
declare -A T_TITLE=() T_HINT=()
ROW_TABLE=$(cat <<'EOF'
A|冷启动 → 首页（标题 / 张数 / 顶栏 ＋）|看 shots/A_home.jpeg：标题「潜影」、右上 ＋ 与多选图标在位。
B|导入示例照片 → 编辑器出图|[ENGINE]/[RENDER] 无 fail，画布有 bounds；文件产物见 export/。
C|切 3 胶 + 2 纸并抓 reprint 耗时|每步都应出现 render:…:reprint <ms>；超过 20s 或没有行要人看。
D|六个页签参数区 / 画布 bounds 一致|六态 dump 的画布 bounds 应完全相同，参数区不上下跳。
E|旋转 / 裁切 → 撤销|[RENDER] undo 后 dump 关键文本与画布 bounds 回到操作前。
F|导出 JPEG（应用内路径）|cache/share 最新 JPEG 存在、尺寸 >1000 长边、可被 JPEG 解析。
G|沉浸全屏 + 存储统计 / 清缓存|开关后截图有差异；清理后存储页显示「已清理」或释放数字。
H|崩溃扫描|hilog / faultlogger 无 JSCRASH、SIGSEGV、native crash。
EOF
)
while IFS='|' read -r _id _title _hint; do
  [[ -z "$_id" ]] && continue
  T_TITLE[$_id]=$_title; T_HINT[$_id]=$_hint
done <<< "$ROW_TABLE"

C_ID=""; C_EV=""; C_FILES=""; C_HINT=""
begin() { C_ID=$1; C_EV=""; C_FILES=""; C_HINT=""; }
ev()   { C_EV+="$*"$'\n'; }
addf() { case ",$C_FILES," in *",$1,"*) ;; *) C_FILES="${C_FILES:+$C_FILES, }$1";; esac; }

finish() {
  local v=$1 flat
  printf '%s' "$C_EV" > "$EVID/$C_ID.txt"
  flat=$(printf '%s' "$C_EV" | tr '\n' ' ' | cut -c1-500)
  printf '%s\t%s\t%s\t%s\t%s\n' "$C_ID" "${T_TITLE[$C_ID]:-}" "$v" "${C_FILES:-—}" "$flat" >> "$ROWS"
  printf '[%-2s] %-6s %s\n' "$C_ID" "$v" "${T_TITLE[$C_ID]:-}"
  [[ $v == MANUAL && -n "$C_HINT" ]] && printf '     ↳ 人工补：%s\n' "$C_HINT"
  case $v in
    PASS) PASSED=$((PASSED+1)) ;;
    FAIL) FAILED=$((FAILED+1)) ;;
    MANUAL) MANUALC=$((MANUALC+1)) ;;
    SKIP) SKIPPED=$((SKIPPED+1)) ;;
  esac
}

# ============================================================== 设备动作 =====
DUMP_FILE=""
W=1260; H=2844

dumpn() {
  local remote="/data/local/tmp/reg_$1.json"
  h shell "uitest dumpLayout -p $remote" >/dev/null 2>&1
  DUMP_FILE="$DUMPS/$1.json"
  # Windows hdc 不认 MSYS 的 /d/... 绝对路径；目标必须转成 D:/... 形式
  h file recv "$remote" "$(wpath "$DUMP_FILE")" >/dev/null 2>&1 || return 1
  [[ -s "$DUMP_FILE" ]]
}

tap_xy() {
  local x=$1 y=$2
  [[ "$x" =~ ^[0-9]+$ && "$y" =~ ^[0-9]+$ ]] || return 1
  h shell "uitest uiInput click $x $y" >/dev/null 2>&1 && return 0
  h shell "uinput -T -c $x $y" >/dev/null 2>&1
}

back_key() { h shell "uitest uiInput keyEvent Back" >/dev/null 2>&1; sleep 0.5; }

card_band_y() {  # 素材卡横滚的 y：以「胶片/相纸」子切换行下方约 240px 为带
  local b
  b=$(pyq bounds "$DUMP_FILE" '胶片' first 2>/dev/null || true)
  [[ -z "$b" ]] && b=$(pyq bounds "$DUMP_FILE" '相纸' first 2>/dev/null || true)
  if [[ -n "$b" ]]; then
    set -- $b
    printf '%d' "$(( $2 + 240 ))"
  else
    printf '%d' "$((H*62/100))"
  fi
}
swipe_left_cards() { local y; y=$(card_band_y); h shell "uitest uiInput swipe $((W*4/5)) $y $((W/5)) $y 500" >/dev/null 2>&1; sleep 0.7; }
swipe_right_cards() { local y; y=$(card_band_y); h shell "uitest uiInput swipe $((W/5)) $y $((W*4/5)) $y 500" >/dev/null 2>&1; sleep 0.7; }
swipe_up() { h shell "uitest uiInput swipe $((W/2)) $((H*4/5)) $((W/2)) $((H*2/5)) 600" >/dev/null 2>&1; sleep 0.6; }

wait_text() {
  local n=$1 t=${2:-20} i=0
  while (( i < t )); do
    if dumpn probe && [[ "$(pyq has "$DUMP_FILE" "$n")" == 1 ]]; then return 0; fi
    sleep 1; i=$((i+1))
  done
  return 1
}
wait_gone() {
  local n=$1 t=${2:-25} i=0
  while (( i < t )); do
    if dumpn probe && [[ "$(pyq has "$DUMP_FILE" "$n")" == 0 ]]; then return 0; fi
    sleep 1; i=$((i+1))
  done
  return 1
}

tap_text() {
  local xy cx cy
  dumpn probe || return 1
  xy=$(pyq find "$DUMP_FILE" "$1" "${2:-first}")
  [[ -n "$xy" ]] || return 1
  read -r cx cy _ <<< "$xy"
  tap_xy "$cx" "$cy"
}

tap_hscroll() {  # 横向素材卡：找不到就左滑再找
  local txt=$1 i=0
  while (( i < 7 )); do
    dumpn probe >/dev/null 2>&1
    local xy cx cy
    xy=$(pyq find "$DUMP_FILE" "$txt" first)
    if [[ -n "$xy" ]]; then read -r cx cy _ <<< "$xy"; tap_xy "$cx" "$cy"; return 0; fi
    swipe_left_cards; i=$((i+1))
  done
  return 1
}

tap_scroll() {  # 纵向页面：找不到就上滑再找
  local i=0
  while (( i < 7 )); do
    if dumpn probe; then
      local xy cx cy
      xy=$(pyq find "$DUMP_FILE" "$1" bottom)
      if [[ -n "$xy" ]]; then read -r cx cy _ <<< "$xy"; tap_xy "$cx" "$cy"; return 0; fi
    fi
    swipe_up; i=$((i+1))
  done
  return 1
}

shot() {
  local name=$1 remote="/data/local/tmp/reg_$1.jpeg"
  h shell "snapshot_display -f $remote" >/dev/null 2>&1 || return 1
  if h file recv "$remote" "$(wpath "$SHOTS/$name.jpeg")" >/dev/null 2>&1 && [[ -s "$SHOTS/$name.jpeg" ]]; then
    addf "$name.jpeg"; return 0
  fi
  return 1
}

snap_log() {  # snap_log <name> → logs/<name>.txt（LatentEngine 快照）
  h shell "hilog -x -T LatentEngine" 2>/dev/null | tr -d '\r' > "$LOGS/$1.txt"
  addf "logs/$1.txt"
}

last_render() {  # last_render <logfile> → 最后一行 render 记录
  grep -E 'render render:' "$1" 2>/dev/null | tail -n 1 | sed 's/^.*render render:/render:/'
}

to_home() {
  h shell "aa force-stop $BUNDLE" >/dev/null 2>&1
  sleep 0.8
  h shell "aa start -a $ABILITY -b $BUNDLE" >/dev/null 2>&1
  wait_text '首页' 40
}

to_tab() {
  tap_text "$1" bottom >/dev/null 2>&1
  wait_text "$2" 20
}
to_settings() { to_home && to_tab '设置' '指南与显示偏好'; }
to_about()    { to_settings && tap_scroll '关于' && wait_text 'LATENT · 胶片光谱模拟' 20; }
in_editor()   { dumpn probe >/dev/null 2>&1 && [[ "$(pyq has "$DUMP_FILE" '印相')" == 1 ]]; }

to_editor_via_sample() {
  # 首页空态的示例入口；已有项目时回退到设置 → 关于 → 用内置样张。
  if to_home && [[ "$(dumpn probe >/dev/null 2>&1; pyq has "$DUMP_FILE" '用示例照片试试')" == 1 ]]; then
    tap_text '用示例照片试试' first || return 1
    ev "入口: 首页空态「用示例照片试试」"
  else
    to_about || return 1
    tap_scroll '用内置样张打开编辑器' || return 1
    ev "入口: 设置 → 关于 → 用内置样张打开编辑器"
  fi
  wait_text '相纸' 60 || return 1
  wait_gone '显影中' 60
}

geom_sig() {  # 画布 bounds + 与几何相关的关键文本
  local p t
  p=$(pyq photo "$DUMP_FILE")
  t=$(pyq texts "$DUMP_FILE" | grep -E '^(原始|1:1|自由比例|.*°|旋转.*|裁切.*|左转.*|右转.*)$' | sort -u | tr '\n' ';')
  printf 'photo=[%s] text=[%s]' "$p" "$t"
}

# ================================================================== 安装 =====
log "== LATENT 真机回归 =="
log "  设备 : $SERIAL"
log "  HAP  : $HAP"
log "  输出 : $OUT"
log ""
ESTART=$(date +%s)

MODEL=$(h shell "param get const.product.model" 2>/dev/null | tr -d '\r')
DTYPE=$(h shell "param get const.product.devicetype" 2>/dev/null | tr -d '\r')
API=$(h shell "param get const.ohos.apiversion" 2>/dev/null | tr -d '\r')
log "  型号 : ${MODEL:-?} (${DTYPE:-?}) api ${API:-?}"
log ""

begin S0
dumpn S0 >/dev/null 2>&1 && read -r W H <<< "$(pyq screen "$DUMP_FILE")"
[[ "$W" =~ ^[0-9]+$ && "$H" =~ ^[0-9]+$ ]] || { W=1260; H=2844; }
ev "设备: $SERIAL model=${MODEL:-?} type=${DTYPE:-?} api=${API:-?} screen=${W}x${H}"
if [[ $FRESH == 1 ]]; then
  h shell "bm uninstall -n $BUNDLE" >/dev/null 2>&1
  ev "--fresh: bm uninstall（项目/偏好全清）"
fi
log "安装中: hdc install -r $HAP"
INST_OUT=$(h install -r "$HAP" 2>&1)
INST_RC=$?
if (( INST_RC != 0 )) || printf '%s' "$INST_OUT" | grep -qi 'failed'; then
  ev "安装失败 rc=$INST_RC"
  ev "输出: $(printf '%s' "$INST_OUT" | tr '\n' ' ' | cut -c1-500)"
  finish FAIL
  log "安装失败，退出"
  exit 4
fi
ev "安装成功: $(printf '%s' "$INST_OUT" | tail -n 1)"
snap_log install
finish PASS
log ""

# ---- A 冷启动 → 首页 -------------------------------------------------------
begin A
if ! to_home; then ev "冷启 40s 内首页没出现「首页」"; finish FAIL; else
  dumpn A_home >/dev/null 2>&1 && addf A_home.json
  shot A_home >/dev/null 2>&1
  local_title=$(pyq texts "$DUMP_FILE" | grep -m1 '^潜影$' || true)
  count_line=$(pyq texts "$DUMP_FILE" | grep -m1 -E '^[0-9]+ 张$' || true)
  icons=$(pyq icons "$DUMP_FILE")
  ok=1
  [[ -n "$local_title" ]] && ev "标题「潜影」在位" || { ok=0; ev "标题「潜影」缺失"; }
  [[ -n "$count_line" ]] && ev "张数行: $count_line" || ev "张数行未识别（空库可能显示 0 张，需人工确认）"
  if [[ -n "$icons" ]]; then
    ev "顶栏右侧图标:"; while read -r l; do [[ -n $l ]] && ev "  $l"; done <<< "$icons"
    n=$(printf '%s\n' "$icons" | grep -c . || true)
    (( n >= 2 )) && ev "图标数量 $n（多选 + ＋）" || { ok=0; ev "顶栏图标只有 $n 个（期望 2）"; }
  else
    ok=0; ev "顶栏右侧图标一个都没解析到（可能无节点）"
  fi
  snap_log A_home
  [[ $ok == 1 ]] && finish PASS || finish FAIL
fi

# ---- B 示例照片 → 编辑器出图 ----------------------------------------------
begin B
LSNAP_BEFORE="$LOGS/B_before.txt"
snap_log B_before >/dev/null 2>&1
if ! to_editor_via_sample; then
  ev "60s 内没进编辑器（等不到「相纸」或「显影中」不消失）"
  finish FAIL
else
  sleep 2
  dumpn B_editor >/dev/null 2>&1 && addf B_editor.json
  shot B_editor >/dev/null 2>&1
  snap_log B_editor
  pb=$(pyq photo "$DUMP_FILE")
  ok=1
  if [[ -n "$pb" ]]; then ev "画布 bounds=[$pb]"; else ok=0; ev "找不到画布（无大图块）"; fi
  for t in 材料 印相 前期 调色; do
    [[ "$(pyq has "$DUMP_FILE" "$t")" == 1 ]] && ev "胶囊「$t」在位" || { ok=0; ev "胶囊缺「$t」"; }
  done
  [[ "$(pyq has "$DUMP_FILE" '显影中')" == 1 ]] && { ok=0; ev "仍在「显影中」"; } || ev "「显影中」已消失"
  r=$(last_render "$LOGS/B_editor.txt")
  if [[ -n "$r" ]]; then ev "LatentEngine 末条: $r"; else
    ok=0; ev "hilog 里没有 render render:* 行（可能引擎未跑/日志级别被关）"
  fi
  # 与进入前的日志快照比，确认是本轮新增的渲染
  before_n=$(wc -l < "$LOGS/B_before.txt" 2>/dev/null || echo 0)
  after_n=$(wc -l < "$LOGS/B_editor.txt" 2>/dev/null || echo 0)
  ev "LatentEngine 行数: 进入前 $before_n → 出图后 $after_n"
  (( after_n > before_n )) || ev "日志行数未增长（缓冲可能已滚动；以末条 render 行为准）"
  [[ "$r" == *':fail'* ]] && { ok=0; ev "末条 render 带 :fail"; }
  [[ $ok == 1 ]] && finish PASS || finish FAIL
fi

# ---- C 3 胶 + 2 纸 --------------------------------------------------------
begin C
if ! in_editor; then ev "不在编辑器"; finish FAIL; else
  tap_text '材料' bottom >/dev/null 2>&1; sleep 1
  tap_text '胶片' first >/dev/null 2>&1; sleep 1
  ok=1; n=0
  for film in 'Portra 400' 'Portra 160' 'Portra 800'; do
    n=$((n+1))
    if ! tap_hscroll "$film"; then ev "胶片「$film」找不到（横滚 7 次）"; ok=0; continue; fi
    sleep 3.2
    snap_log "C_film_$n" >/dev/null 2>&1
    dumpn "C_film_$n" >/dev/null 2>&1 && addf "C_film_$n.json"
    r=$(last_render "$LOGS/C_film_$n.txt")
    ms=$(printf '%s' "$r" | grep -oE '[0-9]+ms' | tail -1 || true)
    if [[ -n "$r" ]]; then
      ev "胶片「$film」→ $r"
      [[ -z "$ms" ]] && ev "  未解析到 ms（日志格式变了？）"
    else
      ok=0; ev "胶片「$film」后没有 render 行"
    fi
  done
  tap_text '相纸' first >/dev/null 2>&1; sleep 1
  for paper in 'Portra Endura' 'Endura Premier'; do
    n=$((n+1))
    if ! tap_hscroll "$paper"; then ev "相纸「$paper」找不到（横滚 7 次）"; ok=0; continue; fi
    sleep 3.2
    snap_log "C_paper_$n" >/dev/null 2>&1
    dumpn "C_paper_$n" >/dev/null 2>&1 && addf "C_paper_$n.json"
    r=$(last_render "$LOGS/C_paper_$n.txt")
    if [[ -n "$r" ]]; then ev "相纸「$paper」→ $r"; else ok=0; ev "相纸「$paper」后没有 render 行"; fi
  done
  ev "共切换 $n 次；ms 为引擎耗时（含 reprint），不含 UI 等待"
  [[ $ok == 1 ]] && finish PASS || finish FAIL
fi

# ---- D 六个状态 bounds -----------------------------------------------------
begin D
if ! in_editor; then ev "不在编辑器"; finish FAIL; else
  ok=1; ref_photo=""; ref_bar=""; i=0
  for state in '材料:胶片' '材料:边框' '材料:相纸' '印相:' '前期:' '调色:'; do
    tab=${state%%:*}; sub=${state##*:}
    i=$((i+1))
    tap_text "$tab" bottom >/dev/null 2>&1; sleep 0.9
    if [[ -n "$sub" ]]; then tap_text "$sub" first >/dev/null 2>&1; sleep 0.9; fi
    label="${tab}${sub:+·$sub}"
    if ! dumpn "D_$i" >/dev/null 2>&1; then ok=0; ev "$label: dump 失败"; continue; fi
    addf "D_$i.json"
    p=$(pyq photo "$DUMP_FILE")
    b=$(pyq bar "$DUMP_FILE")
    ev "$label: 画布 bounds=[$p] 顶栏=[$b]"
    if [[ -z "$p" ]]; then ok=0; ev "$label: 画布缺失"; continue; fi
    [[ -z "$ref_photo" ]] && ref_photo="$p"
    [[ -z "$ref_bar" ]] && ref_bar="$b"
    [[ "$p" != "$ref_photo" ]] && { ok=0; ev "$label: 画布与首态不同（$p vs $ref_photo）"; }
    [[ -n "$ref_bar" && "$b" != "$ref_bar" ]] && ev "$label: 顶栏与首态不同（允许沉浸/滚动差异，人工看一眼）"
  done
  shot D_last >/dev/null 2>&1
  [[ $ok == 1 ]] && finish PASS || finish FAIL
fi

# ---- E 旋转 / 裁切 → 撤销 --------------------------------------------------
begin E
if ! in_editor; then ev "不在编辑器"; finish FAIL; else
  ok=1
  # 旋转
  tap_text '前期' bottom >/dev/null 2>&1; sleep 0.8
  if ! tap_text '旋转' first >/dev/null 2>&1; then ev "前期里找不到「旋转」类别"; ok=0; else
    sleep 0.8; dumpn E_rot_before >/dev/null 2>&1 && addf E_rot_before.json
    sig0=$(geom_sig)
    ev "旋转前: $sig0"
    if ! tap_text '左转 90°' first >/dev/null 2>&1; then ev "找不到「左转 90°」"; ok=0; else
      sleep 2.5; wait_gone '显影中' 20
      dumpn E_rot_after >/dev/null 2>&1 && addf E_rot_after.json
      sig1=$(geom_sig); ev "左转后: $sig1"
      snap_log E_rot >/dev/null 2>&1
      ev "渲染日志: $(last_render "$LOGS/E_rot.txt")"
      [[ "$sig0" == "$sig1" ]] && ev "警告：左转后签名没变（可能没生效）" || ev "左转生效（签名变化）"
      if ! tap_text '撤销' first >/dev/null 2>&1; then ev "找不到「撤销」"; ok=0; else
        sleep 2.5; wait_gone '显影中' 20
        dumpn E_rot_undo >/dev/null 2>&1 && addf E_rot_undo.json
        sig2=$(geom_sig); ev "撤销后: $sig2"
        [[ "$sig2" == "$sig0" ]] && ev "撤销回到旋转前" || { ok=0; ev "撤销后未回到旋转前（$sig2 vs $sig0）"; }
      fi
    fi
  fi
  # 裁切
  tap_text '前期' bottom >/dev/null 2>&1; sleep 0.8
  if ! tap_text '裁切' first >/dev/null 2>&1; then ev "前期里找不到「裁切」类别"; ok=0; else
    sleep 0.8; dumpn E_crop_before >/dev/null 2>&1 && addf E_crop_before.json
    sig0=$(geom_sig); ev "裁切前: $sig0"
    tap_text '1:1' first >/dev/null 2>&1
    sleep 1
    if ! tap_text '应用裁切' first >/dev/null 2>&1; then ev "找不到「应用裁切」"; ok=0; else
      sleep 3; wait_gone '显影中' 20
      dumpn E_crop_after >/dev/null 2>&1 && addf E_crop_after.json
      sig1=$(geom_sig); ev "应用 1:1 后: $sig1"
      snap_log E_crop >/dev/null 2>&1
      ev "渲染日志: $(last_render "$LOGS/E_crop.txt")"
      [[ "$sig0" == "$sig1" ]] && ev "警告：裁切后签名没变（可能没生效）" || ev "裁切生效（签名变化）"
      if ! tap_text '撤销' first >/dev/null 2>&1; then ev "找不到「撤销」"; ok=0; else
        sleep 3; wait_gone '显影中' 20
        dumpn E_crop_undo >/dev/null 2>&1 && addf E_crop_undo.json
        sig2=$(geom_sig); ev "撤销后: $sig2"
        [[ "$sig2" == "$sig0" ]] && ev "撤销回到裁切前" || { ok=0; ev "撤销后未回到裁切前（$sig2 vs $sig0）"; }
      fi
    fi
  fi
  [[ $ok == 1 ]] && finish PASS || finish FAIL
fi

# ---- F 导出 JPEG（应用内路径）----------------------------------------------
begin F
if ! in_editor; then ev "不在编辑器"; finish FAIL; else
  ok=1
  if ! tap_text '导出' first >/dev/null 2>&1; then ev "找不到顶栏「导出」"; ok=0; else
    sleep 1.2
    dumpn F_menu >/dev/null 2>&1 && addf F_menu.json
    shot F_menu >/dev/null 2>&1
    [[ "$(pyq has "$DUMP_FILE" '分享当前成片')" == 1 ]] || { ok=0; ev "导出下拉里没有「分享当前成片」"; }
    if [[ $ok == 1 ]]; then
      tap_text '分享当前成片' first >/dev/null 2>&1
      ev "已点「分享当前成片」：应用内 prepareShareJpeg 落 cache/share（不经过系统 picker）"
      sleep 15
      dumpn F_share >/dev/null 2>&1 && addf F_share.json
      shot F_share >/dev/null 2>&1
      # 关闭系统分享面板 / 回到编辑器（分享面板可能不在 dump 里，按一次返回后复查）
      back_key; sleep 1
      if dumpn F_after >/dev/null 2>&1 && [[ "$(pyq has "$DUMP_FILE" '印相')" == 0 ]]; then
        back_key; sleep 0.8
      fi
      addf F_after.json
      snap_log F_export >/dev/null 2>&1
      shareline=$(grep -E 'share: on-demand export ok|export: save via=' "$LOGS/F_export.txt" 2>/dev/null | tail -n 1 || true)
      [[ -n "$shareline" ]] && ev "日志: $shareline" || ev "日志里没抓到 share/export 行（可能只进了文件日志）"
      # 找应用内 JPEG：先 files/exports（旧版本），再 cache/share（v0.52+）
      remote=""
      for d in \
        /data/app/el2/100/base/$BUNDLE/files/exports \
        /data/app/el2/100/base/$BUNDLE/haps/latent/cache/share \
        /data/app/el2/100/base/$BUNDLE/haps/entry/cache/share; do
        f=$(h shell "ls -t $d/*.jpg 2>/dev/null | head -n 1" | tr -d '\r')
        [[ -n "$f" ]] && { remote="$f"; ev "找到应用内 JPEG: $f"; break; }
      done
      if [[ -z "$remote" ]]; then
        # 兜底：全盘找最新 share jpg（真机 shell 通常可读 el2 base）
        remote=$(h shell "find /data/app/el2/100/base/$BUNDLE -name 'latent_share_*.jpg' -type f 2>/dev/null | head -n 1" | tr -d '\r')
        [[ -n "$remote" ]] && ev "全盘找到: $remote"
      fi
      if [[ -z "$remote" ]]; then
        ok=0; ev "应用内目录里没找到导出的 JPEG（cache/share、files/exports 都空）"
      else
        fn=$(basename "$remote")
        if h file recv "$remote" "$(wpath "$OUT/export/$fn")" >/dev/null 2>&1 && [[ -s "$OUT/export/$fn" ]]; then
          addf "export/$fn"
          bytes=$(wc -c < "$OUT/export/$fn" | tr -d ' ')
          dims=$(python - "$(wpath "$OUT/export/$fn")" <<'PY'
import struct, sys
p=sys.argv[1]
b=open(p,'rb').read(200000)
if b[:2]!=b'\xff\xd8':
    print('NOT_JPEG'); raise SystemExit
i=2
while i < len(b)-9:
    if b[i]!=0xFF: i+=1; continue
    m=b[i+1]
    if m in (0xD8,0xD9): i+=2; continue
    ln=struct.unpack('>H', b[i+2:i+4])[0]
    if m in (0xC0,0xC1,0xC2,0xC3,0xC5,0xC6,0xC7,0xC9,0xCA,0xCB,0xCD,0xCE,0xCF):
        h,w=struct.unpack('>HH', b[i+5:i+9]); print(f'{w}x{h}'); break
    i+=2+ln
else:
    print('NO_SOF')
PY
)
          ev "拉回: export/$fn bytes=$bytes dims=$dims"
          [[ "$dims" =~ ^([0-9]+)x([0-9]+)$ ]] || { ok=0; ev "不是可解析的 JPEG（$dims）"; }
          if [[ "$dims" =~ ^([0-9]+)x([0-9]+)$ ]]; then
            lw=${BASH_REMATCH[1]}; lh=${BASH_REMATCH[2]}
            long=$(( lw > lh ? lw : lh ))
            ev "长边 $long px（要求 ≥1000）"
            (( long >= 1000 )) || { ok=0; ev "长边不足 1000px"; }
          fi
          (( bytes > 100000 )) || { ok=0; ev "文件小于 100KB（疑似空图）"; }
        else
          ok=0; ev "hdc file recv 失败: $remote"
        fi
      fi
    fi
  fi
  [[ $ok == 1 ]] && finish PASS || finish FAIL
  C_HINT="若失败且 dump 停在系统分享面板：这是外部 UI，脚本无法点；人工点「取消」后重跑，或看 cache/share 是否已有文件。"
fi

# ---- G 沉浸全屏 + 存储 ------------------------------------------------------
begin G
ok=1
if ! to_settings; then ev "设置打不开"; finish FAIL; else
  if tap_scroll '沉浸全屏' >/dev/null 2>&1; then
    sleep 0.6; dumpn G_before >/dev/null 2>&1 && addf G_before.json
    shot G_before >/dev/null 2>&1
    b=$(pyq bounds "$DUMP_FILE" '沉浸全屏')
    ev "沉浸全屏行 bounds=[$b]"
    if [[ -n "$b" ]]; then
      read -r x1 y1 x2 y2 <<< "$b"
      tap_xy $((W-120)) $(((y1+y2)/2))
      sleep 2
      dumpn G_after >/dev/null 2>&1 && addf G_after.json
      shot G_after >/dev/null 2>&1
      if [[ -f "$SHOTS/G_before.jpeg" && -f "$SHOTS/G_after.jpeg" ]]; then
        s1=$(sha256sum "$SHOTS/G_before.jpeg" | cut -d' ' -f1)
        s2=$(sha256sum "$SHOTS/G_after.jpeg" | cut -d' ' -f1)
        if [[ "$s1" != "$s2" ]]; then ev "开关后截图变化（sha 前 8 位 ${s1:0:8} → ${s2:0:8}）"; else
          ev "开关后截图完全相同（开关可能没生效）"; ok=0
        fi
      else
        ev "截图缺失，无法比对开关效果"
      fi
      # 恢复原状，避免影响后续人工验收
      tap_xy $((W-120)) $(((y1+y2)/2)); sleep 1.5
      ev "已再次点击恢复原值"
    else
      ok=0; ev "找不到「沉浸全屏」行"
    fi
  else
    ok=0; ev "设置里找不到「沉浸全屏」"
  fi
  # 存储与清理
  if tap_scroll '存储与清理' >/dev/null 2>&1; then
    wait_text '可清理' 25 >/dev/null 2>&1
    dumpn G_storage >/dev/null 2>&1 && addf G_storage.json
    shot G_storage >/dev/null 2>&1
    for t in 可清理 清理全部可清理项; do
      [[ "$(pyq has "$DUMP_FILE" "$t")" == 1 ]] && ev "存储页「$t」在位" || { ok=0; ev "存储页缺「$t」"; }
    done
    # 记录明细行的数字（可清理 X / 已清理）
    pyq texts "$DUMP_FILE" | grep -E '可清理|已清理|配方预览缓存|导出中转' | head -n 8 | while read -r l; do ev "  $l"; done
    if tap_text '清理全部可清理项' first >/dev/null 2>&1; then
      sleep 1
      if tap_text '确认清理' first >/dev/null 2>&1; then
        sleep 3
        dumpn G_cleared >/dev/null 2>&1 && addf G_cleared.json
        shot G_cleared >/dev/null 2>&1
        if pyq texts "$DUMP_FILE" | grep -qE '已清理|释放|已经是空的'; then
          ev "清理后出现「已清理/释放/已经是空的」"
        else
          ev "清理后 dump 无「已清理/释放」字样（可能 toast 已消失，看截图）"
        fi
      else
        ok=0; ev "找不到二次确认「确认清理」"
      fi
    else
      ok=0; ev "找不到「清理全部可清理项」"
    fi
  else
    ok=0; ev "设置里找不到「存储与清理」"
  fi
  back_key
  [[ $ok == 1 ]] && finish PASS || finish FAIL
fi

# ---- H 崩溃扫描 ------------------------------------------------------------
begin H
h shell "hilog -x" 2>/dev/null | tr -d '\r' > "$LOGS/hilog-all.txt"
addf "logs/hilog-all.txt"
h shell "ls -lt /data/log/faultlog/faultlogger 2>/dev/null | head -n 10" 2>/dev/null | tr -d '\r' > "$LOGS/faultlogger.txt"
addf "logs/faultlogger.txt"
crash=$(grep -aE 'JSCRASH|SIGSEGV|native crash|Fault thread|CPP_CRASH' "$LOGS/hilog-all.txt" | head -n 20 || true)
if [[ -n "$crash" ]]; then
  ev "hilog 命中崩溃关键字:"
  while read -r l; do [[ -n "$l" ]] && ev "  $l"; done <<< "$crash"
  finish FAIL
else
  ev "hilog 未命中 JSCRASH / SIGSEGV / native crash / Fault thread"
  if grep -q "$BUNDLE" "$LOGS/faultlogger.txt" 2>/dev/null; then
    ev "faultlogger 里有含 $BUNDLE 的条目:"
    ev "$(grep "$BUNDLE" "$LOGS/faultlogger.txt" | head -n 3)"
    finish FAIL
  else
    ev "faultlogger 无 $BUNDLE 新条目"
    ev "faultlogger 前几行: $(head -n 3 "$LOGS/faultlogger.txt" | tr '\n' ' ')"
    finish PASS
  fi
fi

h shell "aa force-stop $BUNDLE" >/dev/null 2>&1

# ================================================================== 汇总 =====
EEND=$(date +%s); DUR=$((EEND-ESTART))
VER=$(h shell "bm dump -n $BUNDLE" 2>/dev/null | tr -d '\r' | grep -m1 'versionName' | sed 's/.*versionName"*: *//; s/[" ,]//g' || true)

{
  echo "# LATENT 真机回归自动报告"
  echo ""
  echo "| 项 | 值 |"
  echo "| --- | --- |"
  echo "| 时间 | $(date '+%Y-%m-%d %H:%M:%S') |"
  echo "| 机型 / 串号 | ${MODEL:-?} / $SERIAL |"
  echo "| 屏幕 | ${W}x${H} |"
  echo "| 系统 API | ${API:-?} |"
  echo "| HAP | \`$HAP\` |"
  echo "| versionName | ${VER:-?} |"
  echo "| 耗时 | ${DUR}s |"
  echo "| 结果 | PASS $PASSED · FAIL $FAILED · MANUAL $MANUALC · SKIP $SKIPPED |"
  echo ""
  echo "判定约定：**PASS** 自动通过；**FAIL** 自动不通过；**MANUAL** 被系统 UI 拦住、证据已采样；**SKIP** 本机不适用。"
  echo ""
  echo "> 只能人工的项见项目文档（出图观感 / 触感 / 转场 / 系统弹窗授权 / 分享与相册 / 折叠屏）。"
  echo ""
  echo "## 汇总表"
  echo ""
  echo "| 项 | 条目 | 结论 | 证据文件 |"
  echo "| --- | --- | --- | --- |"
  while IFS=$'\t' read -r id title v files flat; do
    echo "| $id | $title | **$v** | ${files} |"
  done < "$ROWS"
  echo ""
  echo "## 证据明细"
  echo ""
  while IFS=$'\t' read -r id title v files flat; do
    echo "### $id · $title — $v"
    echo ""
    echo '```'
    head -n 60 "$EVID/$id.txt" 2>/dev/null | sed 's/\r$//'
    echo '```'
    [[ "$files" != "—" ]] && echo "文件：$files"
    echo ""
  done < "$ROWS"
  echo "---"
  echo "原始 dump: \`dumps/\`　截图: \`shots/\`　日志: \`logs/\`　导出: \`export/\`　机读表: \`rows.tsv\`"
} > "$OUT/report.md"

log ""
log "报告: $OUT/report.md"
log "PASS $PASSED · FAIL $FAILED · MANUAL $MANUALC · SKIP $SKIPPED （${DUR}s）"
(( FAILED > 0 )) && exit 1
exit 0
