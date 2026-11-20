#!/usr/bin/env bash
# =============================================================================
# device-acceptance.sh —— LATENT / 潜影 真机自动验收
#
# 覆盖 设计文档 的 §15.33（29 条）+ §15.34（27 条）
# 共 56 条：能自动判的自动判，判不了的打「人工确认」并把布局 dump / 截图 / 日志
# 落到 --out 目录，供人眼复核。另附 6 条 EXTRA 冒烟项（启动到首页、底栏三项、
# 设置 8 个二级页、编辑器可用、导出面板三档、关于页版本号）。
#
# 用法：
#   device-acceptance.sh                       # 用默认 hap + 默认输出目录
#   device-acceptance.sh --apk <hap> --out <dir> --serial <串号> [--fresh] [--keep] [--only EX-02,33-01]
#   device-acceptance.sh --help
#
# 退出码：
#   0 全部 PASS / MANUAL（无 FAIL）
#   1 有 FAIL
#   2 没有设备（hdc list targets 为空）
#   3 找不到 hap
#   4 安装失败
#   5 hdc 本身不可用 / dump 一直失败
# =============================================================================
set -uo pipefail

# Windows/MSYS：别把 /data/local/tmp/x 改写成 C:/...
export MSYS2_ARG_CONV_EXCL="*"
export MSYS_NO_PATHCONV=1
export PYTHONIOENCODING=utf-8
export PYTHONUTF8=1

ROOT=$(cd "$(dirname "$0")/../.." && pwd)

BUNDLE=com.latentfilm.app
ABILITY=EntryAbility
DEFAULT_HAP="$ROOT/engine-ohos/dist/LATENT-v0.34.5-arm64-sign.hap"

HAP=""
OUT=""
SERIAL=""
FRESH=0
KEEP=0
NOINSTALL=0
# v0.59.32：--only 只收窄会碰设备的自动条目；人工/SKIP 行不受影响。
# 环境变量 ONLY 作为默认（重跑 wrapper 会 export ONLY），--only 覆盖它。
ONLY=${ONLY:-}

usage() {
  cat <<EOF
用法: $(basename "$0") [选项]

  --apk <hap 路径>    要装的包（默认: engine-ohos/dist/LATENT-v0.34.5-arm64-sign.hap）
  --out <目录>        输出目录（默认: .qa-out/acc-<YYYYmmdd-HHMMSS>）
  --serial <串号>     设备串号（默认: hdc list targets 第一行）
  --fresh             先 bm uninstall 清数据再装（项目/偏好全清）
  --no-install        跳过安装，直接验设备上已装的同版本（版本不一致只告警，不退出）
  --keep              结束后不 force-stop（默认也不停，占位用于对称）
  --only <ids>        只跑指定条目（逗号分隔，如 EX-02,33-01）；也可用环境变量 ONLY，--only 优先
  -h, --help          打印本帮助

产出（在 --out 下）：
  summary.md          56+6 条汇总表 + 证据明细
  dumps/*.json        uitest dumpLayout 原始布局
  shots/*.jpeg        snapshot_display 截图
  evidence/<编号>.txt 每条的判定证据（可粘贴的 bounds / 文本行）
  rows.tsv            机读汇总

退出码: 0 无 FAIL | 1 有 FAIL | 2 没有设备 | 3 无 hap | 4 安装失败 | 5 hdc 异常
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --apk) HAP=${2:-}; shift 2 ;;
    --out) OUT=${2:-}; shift 2 ;;
    --serial) SERIAL=${2:-}; shift 2 ;;
    --fresh) FRESH=1; shift ;;
    --no-install) NOINSTALL=1; shift ;;
    --keep) KEEP=1; shift ;;
    --only) ONLY=${2:-}; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "未知参数: $1" >&2; usage >&2; exit 64 ;;
  esac
done

# 去掉空格，统一成 ,EX-02,33-01, 便于精确匹配
ONLY=$(printf '%s' "$ONLY" | tr -d '[:space:]')

# want <id>：未给 --only 时全部运行；给了就只跑列出的条目
want() {
  [[ -z "$ONLY" ]] && return 0
  case ",$ONLY," in *",$1,"*) return 0 ;; esac
  return 1
}

# ---------------------------------------------------------------- hdc 定位 ---
HDC=${HDC:-}
if [[ -z "$HDC" ]]; then
  for c in "$(command -v hdc 2>/dev/null || true)" \
           "D:/Software/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe" \
           "C:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe"; do
    if [[ -n "$c" && -f "$c" ]]; then HDC=$c; break; fi
  done
fi
if [[ -z "$HDC" ]]; then
  echo "hdc 不可用：PATH 里没有，也没有找到 DevEco SDK toolchains/hdc.exe" >&2
  exit 5
fi

h() { "$HDC" "$@"; }

# ------------------------------------------------------------ 设备探测优先 ---
# 顺序很重要：没有设备时必须 exit 2，不能因为默认 hap 不存在变成 exit 3。
TARGETS=$(h list targets 2>/dev/null | tr -d '\r' | grep -v '^\s*$' || true)
if [[ -z "$TARGETS" || "$TARGETS" == "[Empty]" ]]; then
  echo "没有设备：hdc list targets = [Empty]"
  echo "  接上真机后先确认 \`hdc list targets\` 有串号，再重跑本脚本。"
  exit 2
fi
[[ -z "$SERIAL" ]] && SERIAL=$(printf '%s\n' "$TARGETS" | head -n1 | awk '{print $1}')
if ! printf '%s\n' "$TARGETS" | grep -q "^$SERIAL"; then
  echo "没有设备：串号 $SERIAL 不在 hdc list targets 里" >&2
  exit 2
fi
export HDC_SERIAL_OPT=""
h() { "$HDC" -t "$SERIAL" "$@"; }

# ------------------------------------------------------------------- hap ----
[[ -z "$HAP" ]] && HAP=$DEFAULT_HAP
if [[ ! -f "$HAP" ]]; then
  echo "找不到 hap: $HAP" >&2
  echo "  用 --apk 指定实际包路径（engine-ohos/dist/ 下现在有什么：）" >&2
  ls -1 "$ROOT/engine-ohos/dist" 2>/dev/null | sed 's/^/    /' >&2
  exit 3
fi

# ------------------------------------------------------------------- 目录 ----
if [[ -z "$OUT" ]]; then
  OUT="$ROOT/.qa-out/acc-$(date +%Y%m%d-%H%M%S)"
fi
mkdir -p "$OUT"/{dumps,shots,evidence}
OUT=$(cd "$OUT" && pwd)
DUMPS="$OUT/dumps"
SHOTS="$OUT/shots"
EVID="$OUT/evidence"
ROWS="$OUT/rows.tsv"
: > "$ROWS"

PASSED=0; FAILED=0; MANUALC=0; SKIPPED=0

log()  { printf '%s\n' "$*"; }
warn() { printf '! %s\n' "$*"; }

# =========================================================== 布局解析器 =====
# 用法: pyq <mode> <args...>
#   texts <f>                    去重文本，每行一条
#   has <f> <needle>             1/0（text 或 accessibilityText 包含）
#   count <f> <needle>          命中节点数
#   find <f> <needle> [first|bottom|top]
#   exact <f> <text>             仅整串相等（先 Text 再最小面积；避开「无胶片」里的「胶片」）
#   id <f> <id>                  按 id/accessibilityId/key 精确命中（同 find 输出）
#   bounds <f> <needle>          "x1 y1 x2 y2"
#   photo <f>                   最大图像块 bounds
#   bar <f>                     标题玻璃条 bounds
#   icons <f>                   顶栏右侧图标（无文本节点）"x1 y1 x2 y2 type"
#   gap <f>                     最佳相邻等宽图块间隙 "GAP px l r" / "NONE"
#   rowval <f> <anchor>         与锚点同一行的文本（参数值）
#   screen <f>                  "W H"
# Windows 上 python 是原生 exe，看不懂 /d/... 这种 MSYS 路径：转成 D:/... 再给 python
if command -v cygpath >/dev/null 2>&1; then
  wpath() { cygpath -m "$1"; }
else
  wpath() {
    if [[ $1 == /?/* ]]; then printf '%s:/%s' "${1:1:1}" "${1:3}"; else printf '%s' "$1"; fi
  }
fi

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
    # v0.59.32：优先取标题栏组件本身。0.59.30 上 home/设置 的 HdsTitleBar 是 293px，
    # 市场却是 23px（标题行塌成一行）；旧判据 140..300px 直接把市场判成「找不到标题条」。
    # 现在只要求「全宽 + 顶边在 60..260」，高度差异由调用方只比 y1。
    tb = []
    for a, r, t in ns:
        ty = str(a.get('type', '')).lower()
        if 'titlebar' in ty and r[0] <= 12 and r[2] >= w - 12 and 60 <= r[1] <= 260:
            tb.append(r)
    if tb:
        r = max(tb, key=lambda r: (r[3]-r[1], r[2]-r[0]))
        return "%d %d %d %d" % r
    cands = []
    for a, r, t in ns:
        x1, y1, x2, y2 = r
        hgt = y2 - y1
        if x1 <= 12 and x2 >= w - 12 and 20 <= hgt <= 700 and 60 <= y1 <= 260:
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
    # 只留最内层（Stack 包着 XComponent 时取 XComponent）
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

def gap(ns):
    w, h = screen(ns)
    pans = []
    for a, r, t in ns:
        wd, hgt = r[2]-r[0], r[3]-r[1]
        if wd < 1 or hgt < h*0.12:
            continue
        # v0.59.32：详情分屏是两个 ~541px 并排图块，但同一区域还叠着整屏宽的容器
        # （Stack/XComponent 全宽 1260）。判据必须把「贴满左右边」的整宽节点排掉，
        # 否则它们插在两张图之间，间隙算出负数被滤掉 → NONE。
        if r[0] <= 12 and r[2] >= w-12:
            continue
        if 'image' in str(a.get('type', '')).lower() or 'canvas' in str(a.get('type', '')).lower() or wd >= h*0.25:
            if 40 <= r[1] <= h-260:
                pans.append(r)
    pans = sorted(set(pans))
    # 去掉「包含其它候选」的容器（例如把两图包在一起的 Row [54,317][1206,678]）：
    # 它会把两张真正的图隔开，间隙算成负数。只留最内层的图块。
    inner = []
    for r in pans:
        contained = False
        for o in pans:
            if o == r:
                continue
            if o[0] >= r[0] and o[1] >= r[1] and o[2] <= r[2] and o[3] <= r[3] and o != r:
                contained = True
                break
        if not contained:
            inner.append(r)
    pans = inner or pans
    best = None
    for i in range(len(pans)-1):
        l, r2 = pans[i], pans[i+1]
        g = r2[0] - l[2]
        wl, wr = l[2]-l[0], r2[2]-r2[0]
        if 0 <= g <= 90 and wl >= 100 and abs(wl-wr) <= max(12, wl*0.06):
            if best is None or g < best[0]:
                best = (g, l, r2)
    if not best:
        return 'NONE'
    g, l, r2 = best
    return "GAP %d %d,%d,%d,%d %d,%d,%d,%d" % (g, l[0], l[1], l[2], l[3], r2[0], r2[1], r2[2], r2[3])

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

def byid(ns, needle):
    # v0.59.32：顶栏圆钮只带 id（部分版本落在 key），没有 accessibilityText
    for a, r, t in ns:
        for k in ('id', 'accessibilityId', 'key'):
            v = a.get(k)
            if isinstance(v, str) and v == needle:
                return "%d %d %d %d %d %d" % ((r[0]+r[2])//2, (r[1]+r[3])//2, r[0], r[1], r[2], r[3])
    return ''

def exact(ns, needle):
    # v0.59.32：只认整串相等。find 的 bottom/top 会先按边排序，
    # 「胶片」会命中卡片文案「无胶片」；子页/胶囊标签必须用本模式。
    hits = [(a, r, t) for a, r, t in ns if t.strip() == needle]
    if not hits:
        return ''
    def key(item):
        a, r, t = item
        istext = 0 if a.get('type') == 'Text' else 1
        area = (r[2]-r[0]) * (r[3]-r[1])
        return (istext, area)
    hits.sort(key=key)
    r = hits[0][1]
    return "%d %d %d %d %d %d" % ((r[0]+r[2])//2, (r[1]+r[3])//2, r[0], r[1], r[2], r[3])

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
elif mode == 'exact':
    print(exact(ns, sys.argv[3]))
elif mode == 'id':
    print(byid(ns, sys.argv[3]))
elif mode == 'bounds':
    b = body(ns, sys.argv[3], sys.argv[4] if len(sys.argv) > 4 else 'first')
    print(' '.join(b.split()[2:]) if b else '')
elif mode == 'photo':
    print(photo(ns))
elif mode == 'bar':
    print(bar(ns))
elif mode == 'icons':
    print(icons(ns))
elif mode == 'gap':
    print(gap(ns))
elif mode == 'rowval':
    print(rowval(ns, sys.argv[3]))
elif mode == 'screen':
    w, h = screen(ns)
    print("%d %d" % (w, h))
else:
    print('', file=sys.stderr)
PY
}

# ============================================================== 图像统计 =====
imgq() {
  local _mode=$1 _file=$2; shift 2
  python - "$_mode" "$(wpath "$_file")" "$@" <<'PY'
import sys
from PIL import Image

def box(s):
    return [int(v) for v in s.replace(' ', '').split(',')]

mode, p = sys.argv[1], sys.argv[2]
im = Image.open(p).convert('RGB')
if mode == 'std':
    x1, y1, x2, y2 = box(sys.argv[3])
    c = im.crop((x1, y1, x2, y2)).convert('L')
    px = list(c.getdata())
    n = len(px) or 1
    mean = sum(px) / n
    var = sum((v - mean) ** 2 for v in px) / n
    print("%.1f" % (var ** 0.5))
elif mode == 'p95':
    x1, y1, x2, y2 = box(sys.argv[3])
    c = im.crop((x1, y1, x2, y2)).convert('L')
    px = sorted(c.getdata())
    print(px[int(len(px) * 0.95)] if px else 0)
elif mode == 'crop':
    x1, y1, x2, y2 = box(sys.argv[4])
    im.crop((x1, y1, x2, y2)).save(sys.argv[3])
    print(sys.argv[3])
PY
}

# ================================================================ 记录行 =====
declare -A T_KIND=() T_TITLE=() T_HINT=()
ROW_TABLE=$(cat <<'EOF'
INSTALL|AUTO|设备与安装（探测 / 屏幕 / 安装 / 版本）|
33-01|AUTO|玻璃顶栏统一（四类页）|
33-02|MANUAL|玻璃穿透（条带灰度 std ≥ 40）|看 shots/33_02_*.jpeg：标题条带里应能看到被磨砂糊掉的缩略图/文字，不是均匀色块。std 已自动量在证据里，判读需人眼（首页无内容时 std 低是正常的）。
33-03|AUTO|底部沉浸尾巴（三页）|
33-04|SKIP|自动握持生效|v0.32.2 注：FAB 入口已移除，本条只作历史记录（见清单 §15.33 第 4–7 条注）。
33-05|SKIP|握持三处同步|v0.32.2 注：同上，历史条目。
33-06|SKIP|强制档压过自动档|v0.32.2 注：同上，历史条目。
33-07|SKIP|首页 FAB 位置与间隙|v0.32.2 注：同上，历史条目。
33-08|AUTO|市场三段切换（胶片/相纸/边框）|
33-09|MANUAL|圆钮不遮勾选列|进市场「配置」态（顶栏 checkmark 图标），右列勾选框应能全部点到，不得点到圆钮。
33-10|MANUAL|参数区固定高（不滚动）|编辑器五个页签各拖一次参数区：不应能上下滚动（无橡皮筋回弹）；胶片/边框/相纸 ≈140vp，印相/前期 ≈84vp。
33-11|MANUAL|「曝光」标签不再被裁|印相页签把曝光滑杆推到底，标签上沿应有净空（真机 ≈57px），不得切掉半个字。
33-12|AUTO|切页签照片不跳（画布 bounds 稳定）|
33-13|MANUAL|素材卡外观|胶片页签横滚一遍、边框/相纸各看一遍：17 张封面尺寸一致、无空白块；XPAN 齿孔等距；相纸能看出纸基色差。
33-14|MANUAL|胶片卡与边框卡宽度|胶片卡 100vp 宽一行横滚不挤 chip 行；边框卡在 140vp 区内不溢出、不裁字。
33-15|MANUAL|边框卡回退素材|把 rawfile/spk/covers/frame_135.png 改名后重装（或选一张引擎不出缩略图的边框）：卡片应显示素材图而不是空白/破图。需改包内素材，脚本不动源码。
33-16|MANUAL|内置样张可用|市场→任一胶片详情：左「原图」应是阿尔卑斯日出样张且清晰；系统图库查该文件应无 EXIF/ICC（脚本无法读 rawfile 元数据）。
33-17|AUTO|显影中遮罩只盖照片区（FR-102）|
33-18|AUTO|防连击（300ms）：导出只弹一层、返回只退一页|
33-19|MANUAL|日期背印四维|说明页或编辑器背印行：格式 3 档 / 位置 4 角 / 字号 3 档 / 亮度 3 档逐一改，画面背印跟着变；亮度最低与最高肉眼可分。
33-20|MANUAL|背印不改构图|只切背印位置与字号：主体不得位移或缩放（背印只画在边距上）。
33-21|AUTO|样张矩阵计数（28 / 7 / 10）|
33-22|MANUAL|样张矩阵满量稳定性|点全量跑完：不得 OOM / 黑格（重点 cinestill_800t）；失败清单每条应带「页签 · label — stage: error」；记录首次/热跑耗时。
33-23|AUTO|诊断页四块 + 渲染原文|
33-24|SKIP|市场详情左右对比|被 §15.34 第 14 条取代（1vp 发丝线 → 8vp 真空隙），见 34-14。
33-25|MANUAL|详情换材料不串图|详情里连点 5 支不同胶片：右图逐次更新，快速连点不得「A 的图停在 B 标题下」；失败时白块 +「本机渲染失败」。
33-26|SKIP|编辑说明页分组滑动（41 条）|被 §15.34 第 21 条取代（41 → 57 条），见 34-21。
33-27|MANUAL|说明页折行与吸顶|系统字号最大 + 360vp 窄屏：每条三段文案不截断不重叠；组标题吸顶不被玻璃条压住。
33-28|MANUAL|导入来源选择|首页 ＋：先弹「从图库 / 从文件」（上次那条高亮）；从文件能多选 jpg/heic/dng 进项目；再点仍弹且高亮；长按仍是 RAW。系统选择器不可注入，需人点。
33-29|MANUAL|导入失败文案|依次试：取消选择 / txt 改名 jpg / 超 24MP：应分别给「已取消」「不是图片」「超过 24MP，请用系统相册裁剪」，不得静默或崩溃。
34-01|AUTO|顶栏两枚图标可见（亮度近似判据）|
34-02|AUTO|顶栏图标顺序与命中（多选在左、＋在最右）|
34-03|MANUAL|无材质兜底条上的图标|需一台不支持系统材质的机型（或把 glassTitleBar() 逼到 GLASS_FALLBACK_BG）：条变 #0B0B0C 后图标仍须可见。
34-04|MANUAL|15 页玻璃扫一遍|脚本已逐页采集顶栏 bounds + 截图（见 evidence/34-04.txt），磨砂质感/是否第二种写法需人眼。
34-05|AUTO|设置二级页返回路径（系统返回不塌顶栏）|
34-06|MANUAL|软边观感（6 个接入点）|首页/市场/设置/存储/关于/样张矩阵滚到顶栏下：交接处应是 14vp 柔和渐变，不得硬切口、不得出现亮/暗横带。
34-07|MANUAL|软边与悬浮胶囊叠压|市场滚到最上：软边不得在 48vp 圆钮下压出暗带；首页看 FAB 与垃圾桶。
34-08|MANUAL|软边不吃点击|在软边覆盖的 14vp 内点列表第一行与返回箭头：都应正常响应（HitTestMode.None 不该吃掉点击）。
34-09|AUTO|卡片「!」可见且够点（数量 + 热区）|
34-10|AUTO|「!」不穿透、卡片仍可切换|
34-11|MANUAL|详情文案与市场完全一致|抽 3 条（胶片/相纸/边框）：品牌/分组/徽标/描述与市场详情逐字相同；底部路径行与市场真实位置一致。
34-12|MANUAL|详情大图回退链|对有本机成片 / 从没渲过的材料各点「!」：前者是本片真实渲染，后者是 spk/covers 封面；都拿不到时是干净占位。
34-13|AUTO|详情关闭方式（关闭钮 / 系统返回）|
34-14|AUTO|市场详情分屏间距 ≈8vp（量出来）|
34-15|MANUAL|边框成片不裁齿孔|详情切到边框协议胶片：右图整张可见（Contain），齿孔与哑光边完整；胶片/相纸协议时应铺满（Cover）。
34-16|MANUAL|出图瞬间不跳比例|快速连切 5 支胶片（录屏逐帧）：右图画框尺寸不得跳变。
34-17|MANUAL|转场时长分档|小屏 ≈220ms / 中屏 ≈250ms / 大屏 ≈300ms（±20ms）；不得 <200ms。需录屏或秒表。
34-18|MANUAL|转场无位移|进出二级页只淡入淡出：不得上滑/横推/缩放；旧 8px 上移必须消失（录屏逐帧看首末帧）。
34-19|MANUAL|滚动边缘弹簧（抽查 6 处）|首页/参数区/市场/设置/存储/说明页滚到顶或底继续拖：应有阻尼回弹，相邻页手感一致。手感项。
34-20|MANUAL|触感（预期为空，记缺口）|点卡片/拉滑杆/翻页/导出成功/失败各一次：本轮预期**无振动**（FR-99 未实现）；若意外有振动，说明另有代码路径。
34-21|AUTO|说明页分组条数合计（139）|
34-22|AUTO|chip 跳转（第 4 组居中）+ 8 组齐全|
34-23|MANUAL|图标与事实校订（抽 5 条）|对照界面核：①「局部对比范围」滑杆名 ②「DIR 耦合」写法 ③「日期背印」无引号 ④宽容度不再写「自动补 1.5/1.0 档」 ⑤十种片门不再写「竖构图自动反推」；每条左侧图标应是相关字形。
34-24|MANUAL|渲染中离开再回来|拖滑杆显影后立刻返回首页再进编辑器：不得闪旧帧/白屏，只补渲一次；hilog 该会话 render 行不得两条并发。
34-25|MANUAL|连点换片 A→B→A|渲染中点 A、B、再点 A：最终必须是 A；切回 A 应跳过整次重建（体感立刻就有）。
34-26|MANUAL|后台 + 存储不足|显影中按 Home 10s 回来只补渲一次；存储接近满时显影：明确失败文案且 8s 内不重复弹，改参数后可再提示。
34-27|MANUAL|20 次换片内存告警|连续换 20 支胶片等出片：hilog 的 mem 行 base/peak/growth，growth 不得单调上涨；出现 PEAK GROWTH 即 FAIL 并停测。
EX-01|AUTO|启动到首页 + 底栏三项|
EX-02|AUTO|设置 8 个二级页可达|
EX-03|AUTO|编辑器加载完成 + 照片区以外可点（参数值变化）|
EX-04|AUTO|导出面板三档|
EX-05|AUTO|关于页版本号（构建号在包元数据）|
EX-06|MANUAL|隐私页可打开（不实际跳浏览器）|关于页里「隐私政策」行存在且可点；点击会跳到系统浏览器（外部 UI，脚本不点，避免把浏览器留在前台）。需人点一次确认打开隐私与数据页。
EOF
)
while IFS='|' read -r _id _kind _title _hint; do
  [[ -z "$_id" ]] && continue
  T_KIND[$_id]=$_kind; T_TITLE[$_id]=$_title; T_HINT[$_id]=$_hint
done <<< "$ROW_TABLE"

C_ID=""; C_EV=""; C_FILES=""; C_HINT=""
begin() { C_ID=$1; C_EV=""; C_FILES=""; C_HINT=""; }
ev()   { C_EV+="$*"$'\n'; }
evf()  { C_EV+="  $*"$'\n'; }
addf() { case ",$C_FILES," in *",$1,"*) ;; *) C_FILES="${C_FILES:+$C_FILES, }$1";; esac; }

finish() {
  local v=$1 flat
  printf '%s' "$C_EV" > "$EVID/$C_ID.txt"
  flat=$(printf '%s' "$C_EV" | tr '\n' ' ' | cut -c1-400)
  printf '%s\t%s\t%s\t%s\t%s\n' "$C_ID" "${T_TITLE[$C_ID]}" "$v" "${C_FILES:-—}" "$flat" >> "$ROWS"
  printf '[%-6s] %-6s %s\n' "$C_ID" "$v" "${T_TITLE[$C_ID]}"
  if [[ $v == MANUAL && -n "$C_HINT" ]]; then printf '         ↳ 人工确认：%s\n' "$C_HINT"; fi
  case $v in
    PASS) PASSED=$((PASSED+1)) ;;
    FAIL) FAILED=$((FAILED+1)) ;;
    MANUAL) MANUALC=$((MANUALC+1)) ;;
    SKIP) SKIPPED=$((SKIPPED+1)) ;;
  esac
}

# ============================================================== 设备动作 =====
DUMP_FILE=""

# hdc 在 Windows 上会把「绝对路径」当相对路径拼到当前目录后面
# （`/d/repo/qa/x.json` → `D:\repo\/d/repo/qa/x.json`，直接 open 失败）。
# 而脚本的 OUT 经 `cd && pwd` 一定是 MSYS 绝对路径，于是 recv 全部静默失败：
# 2026-11-18 两次整轮验收都因此「首页打不开 / dump 失败」而判成 16 FAIL。
# 传本地路径前一律折算成相对 $PWD（脚本约定从仓库根运行）。
local_path() {
  case "$1" in
    "$PWD"/*) printf '%s' "${1#"$PWD"/}" ;;
    *) printf '%s' "$1" ;;
  esac
}

dumpn() {  # dumpn <name> → DUMP_FILE
  local remote="/data/local/tmp/acc_$1.json"
  h shell "uitest dumpLayout -p $remote" >/dev/null 2>&1
  DUMP_FILE="$DUMPS/$1.json"
  h file recv "$remote" "$(local_path "$DUMP_FILE")" >/dev/null 2>&1 || return 1
  [[ -s "$DUMP_FILE" ]]
}

tap_xy() {
  local x=$1 y=$2
  [[ "$x" =~ ^[0-9]+$ && "$y" =~ ^[0-9]+$ ]] || return 1
  h shell "uitest uiInput click $x $y" >/dev/null 2>&1 && return 0
  h shell "uinput -T -c $x $y" >/dev/null 2>&1
}

back_key() { h shell "uitest uiInput keyEvent Back" >/dev/null 2>&1; sleep 0.4; }

W=1260; H=2844
swipe_up()   { h shell "uitest uiInput swipe $((W/2)) $((H*4/5)) $((W/2)) $((H*2/5)) 600" >/dev/null 2>&1; sleep 0.9; }
swipe_down() { h shell "uitest uiInput swipe $((W/2)) $((H*2/5)) $((W/2)) $((H*4/5)) 600" >/dev/null 2>&1; sleep 0.9; }

wait_text() {  # wait_text <needle> [秒]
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

tap_text() {  # tap_text <文本> [first|bottom|top]
  local xy cx cy
  dumpn probe || return 1
  xy=$(pyq find "$DUMP_FILE" "$1" "${2:-first}")
  [[ -n "$xy" ]] || return 1
  read -r cx cy _ <<< "$xy"
  tap_xy "$cx" "$cy"
}

tap_exact() {  # tap_exact <文本>：整串相等，避开「无胶片」里的「胶片」这类超串
  local xy cx cy
  dumpn probe || return 1
  xy=$(pyq exact "$DUMP_FILE" "$1")
  [[ -n "$xy" ]] || return 1
  read -r cx cy _ <<< "$xy"
  tap_xy "$cx" "$cy"
}

tap_scroll() {  # 找不到就上滑再找，最多 6 次
  local i=0
  while (( i < 6 )); do
    if dumpn probe; then
      local xy cx cy
      # v0.59.32：先整串匹配（「关于」不会误中「关于页…」这类说明文字），再退回子串
      xy=$(pyq exact "$DUMP_FILE" "$1")
      [[ -z "$xy" ]] && xy=$(pyq find "$DUMP_FILE" "$1" bottom)
      if [[ -n "$xy" ]]; then read -r cx cy _ <<< "$xy"; tap_xy "$cx" "$cy"; return 0; fi
    fi
    swipe_up; i=$((i+1))
  done
  return 1
}

shot() {
  local name=$1 remote="/data/local/tmp/acc_$1.jpeg"
  h shell "snapshot_display -f $remote" >/dev/null 2>&1 || return 1
  if h file recv "$remote" "$(local_path "$SHOTS/$name.jpeg")" >/dev/null 2>&1 && [[ -s "$SHOTS/$name.jpeg" ]]; then
    addf "$name.jpeg"; return 0
  fi
  return 1
}

to_home() {
  # v0.59.32：`aa force-stop` 在忙设备上偶尔没杀干净，`aa start` 只是把仍旧在跑的
  # 二级页带回前台 → wait '首页' 超时。改成「杀 → 等 2s → 起 → 等 25s」，失败就整套再来一次。
  local i
  for i in 1 2; do
    h shell "aa force-stop $BUNDLE" >/dev/null 2>&1
    sleep 2
    h shell "aa start -a $ABILITY -b $BUNDLE" >/dev/null 2>&1
    if wait_text '首页' 25; then
      # 取消未完成草稿的恢复弹窗，否则后续底栏点击会被遮挡
      if dumpn probe >/dev/null 2>&1 && [[ "$(pyq has "$DUMP_FILE" '继续上次编辑')" == 1 ]]; then
        tap_exact '放弃' >/dev/null 2>&1
        sleep 0.6
      fi
      return 0
    fi
  done
  return 1
}

to_tab() {  # to_tab <底栏文本> <等待标记>
  # 2026-11-19：首页刚起来时底栏点击会落进 200ms 转场里被吞；先等半秒再点
  sleep 0.5
  tap_text "$1" bottom >/dev/null 2>&1
  # 标记一出现就点下一行，容易落进页面转场里被吞；等一帧再交还
  wait_text "$2" 20 || return 1
  sleep 1
}

# v0.59.32：市场会记住上次类别（胶片/相纸/边框/配方），所以不能用「官方配方只读」当标记；
# 顶栏标题里的「▾」是四个类别共有的唯一标记。
# 2026-11-19：accept6 两轮里市场偶发「打不开」= 首页起来后第一次底栏点击被吞，改为整套重试一次。
to_market_once() { to_home && to_tab '市场' '▾'; }
to_market()      { to_market_once || to_market_once; }

# 导航偶发失败（首帧 dump 早于页面稳定）：每个入口重试一次
to_settings_once() { to_home && to_tab '设置' '指南与显示偏好'; }
to_settings()      { to_settings_once || to_settings_once; }
to_about_once()    { to_settings_once && tap_scroll '关于' && wait_text 'LATENT · 胶片光谱模拟' 20 && sleep 0.8; }
to_about()         { to_about_once || to_about_once; }
to_guide_once()    { to_settings_once && tap_scroll '编辑界面说明' && wait_text '底部胶囊 · 四项' 20 && sleep 0.8; }
to_guide()         { to_guide_once || to_guide_once; }

# v0.59.32：市场段选在顶栏「<段> ▾」，先点标题再点菜单项
to_market_seg() {  # to_market_seg <胶片|相纸|边框|配方>
  local seg=$1 xy cx cy
  dumpn probe >/dev/null 2>&1 || return 1
  xy=$(pyq find "$DUMP_FILE" '▾' first)
  [[ -n "$xy" ]] || return 1
  read -r cx cy _ <<< "$xy"
  tap_xy "$cx" "$cy"; sleep 1
  tap_exact "$seg" >/dev/null 2>&1 || return 1
  sleep 1.2
  wait_text "$seg ▾" 20
}

# v0.59.32：编辑器底栏 4 项（材料/印相/前期/调色），文字中心上移 73px 才是图标行。
# 标签必须整串匹配：「材料详情」「无胶片」等都含标签子串。
go_launcher() {  # go_launcher <材料|前期|调色>
  local xy cx cy
  dumpn probe >/dev/null 2>&1 || return 1
  xy=$(pyq exact "$DUMP_FILE" "$1")
  [[ -n "$xy" ]] || return 1
  read -r cx cy _ <<< "$xy"
  tap_xy "$cx" $((cy-73))
  sleep 1.2
}

to_editor()   {
  to_about || return 1
  tap_scroll '用内置样张打开编辑器' || return 1
  # v0.59.32：旧标记「相纸」已降为材料子页；改用底栏「材料」或画幅文案
  wait_text '材料' 60 || wait_text '画幅' 10 || return 1
  sleep 2
  wait_gone '显影中' 45
}
in_editor() { dumpn probe && [[ "$(pyq has "$DUMP_FILE" '印相')" == 1 ]]; }

bar_of() {  # bar_of <dump名> → "y1 y2"
  pyq bar "$DUMPS/$1.json"
}

# ================================================================= 检查项 ====

# ---- EX-01 启动到首页 + 底栏三项 -------------------------------------------
c_ex_01() {
  begin EX-01
  if ! to_home; then ev "冷启 40s 内没出现底栏「首页」"; finish FAIL; return; fi
  dumpn EX_01 && addf EX_01.json
  local t ok=1
  ev "启动: aa start -a $ABILITY -b $BUNDLE → 底栏出现「首页」"
  for t in 首页 市场 设置; do
    local b; b=$(pyq bounds "$DUMP_FILE" "$t" bottom)
    if [[ -z "$b" ]]; then ok=0; ev "底栏缺项: $t"; else ev "底栏 $t bounds=[$b]"; fi
  done
  [[ $ok == 1 ]] && finish PASS || finish FAIL
}

# ---- 33-01 玻璃顶栏统一（四类页） -----------------------------------------
c_33_01() {
  begin 33-01
  local pg b hs=()
  local ref=""
  for pg in 首页 市场 设置 说明; do
    case $pg in
      首页) to_home || { ev "$pg 打不开"; finish FAIL; return; } ;;
      市场) to_market || { ev "$pg 打不开"; finish FAIL; return; } ;;
      设置) to_settings || { ev "$pg 打不开"; finish FAIL; return; } ;;
      说明) to_guide || { ev "$pg 打不开"; finish FAIL; return; } ;;
    esac
    dumpn "33_01_$pg" >/dev/null 2>&1
    b=$(bar_of "33_01_$pg")
    [[ -z "$b" ]] && { ev "$pg: 找不到标题玻璃条"; finish FAIL; return; }
    read -r x1 y1 x2 y2 <<< "$b"
    ev "$pg: HdsTitleBar bounds=[$x1,$y1][$x2,$y2] 高 $((y2-y1))px"
    hs+=("$y1 $y2")
    [[ -z "$ref" ]] && ref="$y1 $y2"
  done
  addf 33_01_首页.json; addf 33_01_说明.json
  local ok=1 pair
  # v0.59.32：只比「顶边 y1」与「全宽」。0.59.30 上各页标题栏节点的**高度本来就不同**
  # （home/设置 293px，市场 23px 的单行标题），拿整体 bounds 比会把正常页判红。
  for pair in "${hs[@]}"; do
    local a b2; read -r a b2 <<< "$pair"
    read -r r1 r2 <<< "$ref"
    (( a < r1-6 || a > r1+6 )) && { ok=0; ev "与首页顶边不一致: y1=$a (参考 $r1)"; }
  done
  read -r r1 r2 <<< "$ref"
  local hgt=$((r2-r1)) bw=$((x2-x1))
  (( r1 < 100 || r1 > 210 )) && { ok=0; ev "条顶 $r1 不在 132±(100..210) 区间"; }
  ev "首页条高 $hgt px（88vp@3.375），宽 $bw px；四页只比顶边 y1=$r1 与全宽"
  if dumpn "33_01_说明" >/dev/null 2>&1; then
    local cb; cb=$(pyq bounds "$DUMP_FILE" '界面与顶栏' top)
    ev "说明页 chip 行首组 bounds=[$cb]（期望顶边 ≈348）"
  fi
  [[ $ok == 1 ]] && finish PASS || finish FAIL
}

# ---- 33-02 玻璃穿透（人工判读，自动量 std + 截图） -------------------------
c_33_02() {
  begin 33-02
  to_home || { ev "首页打不开"; finish MANUAL; C_HINT=${T_HINT[33-02]}; return; }
  swipe_up; swipe_up; swipe_up
  dumpn 33_02 >/dev/null 2>&1
  addf 33_02.json
  shot 33_02_home >/dev/null 2>&1
  local b; b=$(bar_of 33_02)
  if [[ -n "$b" ]]; then
    read -r x1 y1 x2 y2 <<< "$b"
    local std=""
    [[ -f "$SHOTS/33_02_home.jpeg" ]] && std=$(imgq std "$SHOTS/33_02_home.jpeg" "$((x1+80)),$((y1+30)),$((x2-80)),$((y2-30))")
    ev "首页滚到底：标题条 bounds=[$x1,$y1][$x2,$y2]，条带灰度 std=${std:-n/a}（判据 ≥40，需人眼复核）"
  fi
  to_market >/dev/null 2>&1 && { swipe_up; swipe_up; shot 33_02_market >/dev/null 2>&1; ev "市场列表中部截图: shots/33_02_market.jpeg"; }
  C_HINT=${T_HINT[33-02]}
  finish MANUAL
}

# ---- 33-03 底部沉浸尾巴（三页） -------------------------------------------
c_33_03() {
  begin 33-03
  local pg ok=1 i
  for pg in 首页 市场 设置; do
    case $pg in
      首页) to_home >/dev/null 2>&1 ;;
      市场) to_market >/dev/null 2>&1 ;;
      设置) to_settings >/dev/null 2>&1 ;;
    esac
    for ((i=0;i<8;i++)); do swipe_up; done
    if ! dumpn "33_03_$pg" >/dev/null 2>&1; then ok=0; ev "$pg: dump 失败"; continue; fi
    addf "33_03_$pg.json"
    local b; b=$(pyq bounds "$DUMP_FILE" 'SPEKTRA FILM ENGINE')
    if [[ -z "$b" ]]; then ok=0; ev "$pg: 滚到最底没有「潜影 · SPEKTRA FILM ENGINE」"; else ev "$pg: 尾巴 bounds=[$b]"; fi
  done
  [[ $ok == 1 ]] && finish PASS || finish FAIL
}

# ---- 33-08 市场三段切换 ----------------------------------------------------
c_33_08() {
  begin 33-08
  to_market || { ev "市场打不开"; finish FAIL; return; }
  dumpn 33_08_0 >/dev/null 2>&1
  local b; b=$(pyq bounds "$DUMP_FILE" '▾')
  if [[ -z "$b" ]]; then
    ev "顶栏找不到段选入口（期望形如「胶片 ▾」）。市场三段已从右下圆钮迁到顶栏 titleMenu（v0.33），本条按功能验。"
    finish FAIL; return
  fi
  ev "段选入口 bounds=[$b]（形态：顶栏「配方 ▾」菜单；v0.33 前是右下三圆钮）"
  # v0.59.32：默认段改为「配方」，依次切 相纸→边框→胶片→配方，每次都验标题变「<段> ▾」
  local ok=1 seg
  for seg in 相纸 边框 胶片 配方; do
    tap_text '▾' bottom >/dev/null 2>&1
    sleep 0.6
    dumpn "33_08_menu_$seg" >/dev/null 2>&1
    local n; n=$(pyq count "$DUMP_FILE" "$seg")
    if [[ "$n" == 0 ]]; then ok=0; ev "菜单里没有「$seg」"; continue; fi
    tap_exact "$seg" >/dev/null 2>&1
    sleep 1
    dumpn "33_08_$seg" >/dev/null 2>&1
    if [[ "$(pyq has "$DUMP_FILE" "$seg ▾")" == 1 ]]; then
      ev "切到「$seg」：顶栏变为「$seg ▾」"
    else
      ok=0; ev "切到「$seg」后顶栏没有「$seg ▾」"
    fi
  done
  addf 33_08_相纸.json; addf 33_08_边框.json; addf 33_08_胶片.json; addf 33_08_配方.json
  [[ $ok == 1 ]] && finish PASS || finish FAIL
}

# ---- 33-12 切页签照片不跳 ------------------------------------------------
c_33_12() {
  begin 33-12
  in_editor || to_editor >/dev/null 2>&1
  in_editor || { ev "进不了编辑器"; finish MANUAL; C_HINT='先确认设置→关于→用内置样张能进编辑器'; return; }
  local tab g1="" g2="" g3="" ok=1
  # v0.59.32：底栏改为 材料/印相/前期/调色；「印相」在无胶片下禁用（FR-206 方案 A），不测。
  # 画布顶边有**两组**：材料 658；前期/调色 719（差 61px = 18vp，design/18 的 deck 高度差）。
  # 判据改为「组内完全不动 + 组间 ≤70px」，不再要求四页同值。
  for tab in 材料 前期 调色; do
    go_launcher "$tab" >/dev/null 2>&1
    dumpn "33_12_$tab" >/dev/null 2>&1 || { ok=0; ev "$tab: dump 失败"; continue; }
    addf "33_12_$tab.json"
    local p; p=$(pyq photo "$DUMP_FILE")
    ev "$tab: 画布 bounds=[$p]"
    case $tab in
      材料) g1=$p ;;
      前期) g2=$p ;;
      调色) [[ "$p" != "$g2" ]] && { ok=0; ev "调色画布与前期不同（$p vs $g2）"; } ;;
    esac
  done
  # v0.59.32：材料页的三个子页（胶片/边框/相纸）也应保持画布不动
  if go_launcher 材料 >/dev/null 2>&1; then
    for tab in 胶片 边框 相纸; do
      tap_exact "$tab" >/dev/null 2>&1
      sleep 1.2
      dumpn "33_12_材料_$tab" >/dev/null 2>&1 || { ok=0; ev "材料/$tab: dump 失败"; continue; }
      addf "33_12_材料_$tab.json"
      local p; p=$(pyq photo "$DUMP_FILE")
      ev "材料/$tab: 画布 bounds=[$p]"
      if [[ "$p" != "$g1" ]]; then
        ok=0; ev "材料/$tab 画布与材料页不同（$p vs $g1）"
      fi
    done
  fi
  local y1a y1b
  y1a=$(echo "$g1" | awk '{print $2}'); y1b=$(echo "$g2" | awk '{print $2}')
  if [[ -n "$y1a" && -n "$y1b" ]]; then
    local d=$((y1b-y1a)); d=${d#-}
    ev "两组画布顶边差 ${d}px（设计允许一次性整体上移 ≈47px）"
    (( d > 70 )) && { ok=0; ev "偏移 $d px 超过设计值"; }
  fi
  [[ $ok == 1 ]] && finish PASS || finish FAIL
}

# ---- 33-17 显影中遮罩只盖照片区 -------------------------------------------
c_33_17() {
  begin 33-17
  in_editor || to_editor >/dev/null 2>&1
  in_editor || { ev "进不了编辑器"; finish MANUAL; C_HINT='需要能进编辑器（设置→关于→用内置样张）'; return; }
  # v0.59.32：「印相」在无胶片下禁用，改用「调色」的「+」触发显影
  go_launcher 调色 >/dev/null 2>&1
  local i lock="" d=0
  for ((i=0;i<5;i++)); do
    dumpn probe >/dev/null 2>&1 || break
    local xy; xy=$(pyq find "$DUMP_FILE" '+' first)
    [[ -z "$xy" ]] && { ev "参数区找不到「+」步进钮"; break; }
    local cx cy; read -r cx cy _ <<< "$xy"
    tap_xy "$cx" "$cy"
    sleep 0.35
    if dumpn "33_17_lock_$i" >/dev/null 2>&1; then
      addf "33_17_lock_$i.json"
      if [[ "$(pyq has "$DUMP_FILE" '显影中')" == 1 ]]; then lock="33_17_lock_$i"; d=1; break; fi
    fi
  done
  if [[ $d == 0 ]]; then
    ev "5 次触发都没抓到显影锁（渲染太快或「+」没生效）"
    C_HINT='手工在编辑器里连点参数「+」，看显影时锁的形状：应只盖照片区'
    finish MANUAL; return
  fi
  local lb b1 b2
  lb=$(pyq bounds "$DUMPS/$lock.json" '显影中，照片区暂不可操作')
  [[ -z "$lb" ]] && lb=$(pyq bounds "$DUMPS/$lock.json" '显影中')
  # v0.59.32：底栏页签用「调色」，参数锚点用「温度」（旧「相纸/曝光」已不在该层）
  local tab; tab=$(pyq bounds "$DUMPS/$lock.json" '调色' bottom)
  local chip; chip=$(pyq bounds "$DUMPS/$lock.json" '温度' first)
  ev "显影锁 bounds=[$lb]"
  ev "底部页签 bounds=[$tab]"
  ev "参数 chip「温度」bounds=[$chip]"
  addf "$lock.json"
  read -r lx1 ly1 lx2 ly2 <<< "$lb"
  read -r tx1 ty1 tx2 ty2 <<< "$tab"
  local ok=1
  if [[ -n "$lb" && -n "$tab" ]]; then
    (( ly2 > ty1 )) && { ok=0; ev "锁底 $ly2 越过页签顶 $ty1（盖住了照片区以外）"; }
  else
    ok=0; ev "拿不到锁或页签 bounds"
  fi
  if [[ -n "$lb" && -n "$chip" ]]; then
    read -r cx1 cy1 cx2 cy2 <<< "$chip"
    if (( ly2 < cy2 )); then ok=0; ev "锁底 $ly2 压到参数行（chip 底 $cy2）"; else ev "锁底 $ly2 < 参数行底 $cy2：参数区在锁外（FR-102：照片区以外可点）"; fi
  fi
  [[ $ok == 1 ]] && finish PASS || finish FAIL
}

# ---- 33-18 防连击 ---------------------------------------------------------
c_33_18() {
  begin 33-18
  in_editor || to_editor >/dev/null 2>&1
  in_editor || { ev "进不了编辑器"; finish MANUAL; C_HINT='需要能进编辑器'; return; }
  local xy cx cy
  dumpn probe >/dev/null 2>&1
  # v0.59.32：导出钮只有 id（tour_export），没有可读文本
  xy=$(pyq id "$DUMP_FILE" tour_export)
  [[ -z "$xy" ]] && { ev "找不到导出按钮（id=tour_export）"; finish FAIL; return; }
  read -r cx cy _ <<< "$xy"
  tap_xy "$cx" "$cy"; tap_xy "$cx" "$cy"
  sleep 1.2
  dumpn 33_18_export >/dev/null 2>&1 && addf 33_18_export.json
  local n; n=$(pyq count "$DUMP_FILE" '分享 · 3400')
  ev "双击导出后「分享 · 3400」节点数=$n（期望 1；2 说明叠了两层面板）"
  back_key; sleep 0.8
  local ok=1
  [[ "$n" != "1" ]] && ok=0
  # v0.59.32：编辑器返回钮在 dump 里没有 accessibilityText，按实测 Stack bounds
  # [54,165][182,293] 固定点 (118,229)
  tap_xy 118 229; tap_xy 118 229
  sleep 1.5
  if dumpn 33_18_back >/dev/null 2>&1; then
    addf 33_18_back.json
    if [[ "$(pyq has "$DUMP_FILE" '首页')" == 1 ]]; then ev "双击返回后停在首页（没连退两页/没白屏）"; else ok=0; ev "双击返回后不在首页"; fi
  else ok=0; ev "双击返回后 dump 失败"; fi
  [[ $ok == 1 ]] && finish PASS || finish FAIL
}

# ---- 33-21 样张矩阵计数 ---------------------------------------------------
c_33_21() {
  begin 33-21
  # v0.59.32：样张矩阵已从设置根迁到 关于 → 高级与诊断
  to_about || { ev "关于页打不开"; finish FAIL; return; }
  if ! tap_scroll '样张矩阵'; then ev "关于页里找不到「样张矩阵」行"; finish FAIL; return; fi
  wait_text '重跑' 25
  dumpn 33_21 >/dev/null 2>&1 && addf 33_21.json
  local ok=1 pair
  # 2026-11-19：胶片数已从 27 增到 28（真机 dump 原文「胶片 28 · 相纸 7 · 边框 10 · 失败 0」）
  for pair in '胶片 28' '相纸 7' '边框 10'; do
    if [[ "$(pyq has "$DUMP_FILE" "$pair")" == 1 ]]; then ev "页签计数: $pair"; else ok=0; ev "缺页签计数「$pair」"; fi
  done
  ev "全量跑（失败 0 / 耗时）属 33-22 人工项"
  [[ $ok == 1 ]] && finish PASS || finish FAIL
}

# ---- 33-23 诊断页四块 -----------------------------------------------------
c_33_23() {
  begin 33-23
  # v0.59.32：引擎诊断已从设置根迁到 关于 → 高级与诊断
  to_about || { ev "关于页打不开"; finish FAIL; return; }
  if ! tap_scroll '引擎诊断'; then ev "关于页里找不到「引擎诊断」"; finish FAIL; return; fi
  # 2026-11-19：页面第一屏就有「复制全部」；「探针自检」标题在页面下半部，dumpLayout 抓不到。
  wait_text '复制全部' 25
  if tap_exact '内置样张' >/dev/null 2>&1; then
    # 渲染完成后渲染块出现「总耗时」；status= 在 source 里是渲染状态行的一部分，
    # 但 0.59.30/0.59.33 的 dumpLayout 只稳定暴露「总耗时」，所以以它为判据。
    wait_text '总耗时' 90
  fi
  dumpn 33_23 >/dev/null 2>&1 && addf 33_23.json
  local ok=1 b
  for b in 图片 会话 渲染; do
    if [[ "$(pyq has "$DUMP_FILE" "$b")" == 1 ]]; then ev "块「$b」在位"; else ok=0; ev "缺块「$b」"; fi
  done
  if [[ "$(pyq has "$DUMP_FILE" '总耗时')" == 1 || "$(pyq has "$DUMP_FILE" 'kernel 命中')" == 1 ]]; then
    local line; line=$(pyq texts "$DUMP_FILE" | grep -m1 -E '总耗时|kernel 命中' || true)
    ev "引擎渲染原文: ${line:-已在渲染块量到（分块显示）}"
  else ok=0; ev "没有渲染统计（总耗时 / kernel 命中）"; fi
  # 「环境」块在首屏下方：上滑一次再判
  swipe_up
  dumpn 33_23_env >/dev/null 2>&1 && addf 33_23_env.json
  if [[ "$(pyq has "$DUMP_FILE" '环境')" == 1 ]]; then ev "块「环境」在位（上滑后）"; else ok=0; ev "缺块「环境」（上滑后仍没有）"; fi
  ev "status= 原文只出现在「复制全部」的 payload 里（页面渲染块不逐行暴露）；复制按钮需人工"
  [[ $ok == 1 ]] && finish PASS || finish FAIL
}

# ---- 34-01 顶栏两枚图标可见 ----------------------------------------------
c_34_01() {
  begin 34-01
  to_home || { ev "首页打不开"; finish FAIL; return; }
  dumpn 34_01 >/dev/null 2>&1 && addf 34_01.json
  local ic; ic=$(pyq icons "$DUMP_FILE")
  if [[ -z "$ic" ]]; then ev "顶栏右侧一个图标节点都没找到（标题条识别失败或图标无节点）"; finish FAIL; return; fi
  ev "顶栏右侧图标节点:"; while read -r l; do [[ -n $l ]] && evf "$l"; done <<< "$ic"
  shot 34_01 >/dev/null 2>&1
  local ok=1 n=0 lum
  while read -r x1 y1 x2 y2 ty; do
    [[ -z "${x1:-}" ]] && continue
    n=$((n+1))
    lum=""
    [[ -f "$SHOTS/34_01.jpeg" ]] && lum=$(imgq p95 "$SHOTS/34_01.jpeg" "$x1,$y1,$x2,$y2")
    ev "图标$n bounds=[$x1,$y1][$x2,$y2] type=$ty 亮度p95=${lum:-n/a}（判据 ≥140，近似）"
    [[ -n "$lum" ]] && (( lum < 140 )) && { ok=0; ev "图标$n 偏暗（p95=$lum），可能是「近黑隐形」"; }
  done <<< "$ic"
  (( n < 2 )) && { ok=0; ev "只找到 $n 个图标（期望 2：多选 + ＋）"; }
  ev "颜色判据是亮度近似值，裁剪图见 shots/34_01.jpeg；两种材质状态（沉浸开/关）仍需人眼各看一次"
  [[ $ok == 1 ]] && finish PASS || finish FAIL
}

# ---- 34-02 图标顺序与命中 -------------------------------------------------
c_34_02() {
  begin 34-02
  to_home || { ev "首页打不开"; finish FAIL; return; }
  dumpn 34_02 >/dev/null 2>&1 && addf 34_02.json
  local ic; ic=$(pyq icons "$DUMP_FILE")
  local n; n=$(printf '%s\n' "$ic" | grep -c . || true)
  if (( n < 2 )); then ev "顶栏图标不足 2 个（$n），无法验顺序"; finish FAIL; return; fi
  local fx fy lx ly
  read -r fx fy _ <<< "$(printf '%s\n' "$ic" | head -n1)"
  read -r lx ly _ <<< "$(printf '%s\n' "$ic" | tail -n1)"
  ev "图标顺序（按 x）: 左=[$fx,$fy] 右=[$lx,$ly]（左应=多选，右应=＋）"
  local ok=1
  tap_xy "$fx" "$fy"; sleep 1
  dumpn 34_02_select >/dev/null 2>&1 && addf 34_02_select.json
  if [[ "$(pyq has "$DUMP_FILE" '已选')" == 1 ]]; then ev "点左图标 → 多选态（顶栏「已选 N」）"; else ok=0; ev "点左图标没进多选态"; fi
  tap_text '完成' first >/dev/null 2>&1; sleep 1
  dumpn probe >/dev/null 2>&1
  if [[ "$(pyq has "$DUMP_FILE" '已选')" == 1 ]]; then ok=0; ev "点「完成」没退出多选"; fi
  ic=$(pyq icons "$DUMP_FILE")
  read -r lx ly _ <<< "$(printf '%s\n' "$ic" | tail -n1)"
  tap_xy "$lx" "$ly"; sleep 1
  dumpn 34_02_plus >/dev/null 2>&1 && addf 34_02_plus.json
  if [[ "$(pyq has "$DUMP_FILE" '从图库')" == 1 || "$(pyq has "$DUMP_FILE" '从文件')" == 1 ]]; then
    ev "点右图标 → 弹「从图库 / 从文件」"
    local b; b=$(pyq bounds "$DUMP_FILE" '从图库')
    ev "来源面板首项 bounds=[$b]"
  else ok=0; ev "点右图标没弹来源面板"; fi
  back_key
  ev "未覆盖：两枚图标各连点 5 次漏点率（人眼/手感项）"
  [[ $ok == 1 ]] && finish PASS || finish FAIL
}

# ---- 34-04 15 页玻璃扫一遍（采集，判读人工） ------------------------------
c_34_04() {
  begin 34-04
  local ok=0 pgs="首页 市场 设置 关于 文档与许可 引擎诊断 说明 使用指南 存储与清理 样张矩阵"
  local pg
  for pg in $pgs; do
    case $pg in
      首页) to_home >/dev/null 2>&1 ;;
      市场) to_market >/dev/null 2>&1 ;;
      设置) to_settings >/dev/null 2>&1 ;;
      关于) to_about >/dev/null 2>&1 ;;
      文档与许可) to_about >/dev/null 2>&1 && tap_scroll '文档与许可' >/dev/null 2>&1 ;;
      # v0.59.32：高级与诊断已收进关于详情，不再挂在设置根
      引擎诊断) to_about >/dev/null 2>&1 && tap_scroll '引擎诊断' >/dev/null 2>&1 ;;
      说明) to_guide >/dev/null 2>&1 ;;
      使用指南) to_settings >/dev/null 2>&1 && tap_scroll '使用指南' >/dev/null 2>&1 ;;
      存储与清理) to_settings >/dev/null 2>&1 && tap_scroll '存储与清理' >/dev/null 2>&1 ;;
      样张矩阵) to_about >/dev/null 2>&1 && tap_scroll '样张矩阵' >/dev/null 2>&1 ;;
    esac
    sleep 0.8
    if dumpn "34_04_$pg" >/dev/null 2>&1; then
      local b; b=$(bar_of "34_04_$pg")
      shot "34_04_$pg" >/dev/null 2>&1
      if [[ -n "$b" ]]; then ev "$pg: 顶栏 bounds=[$b]"; ok=$((ok+1)); else ev "$pg: 没识别到顶栏"; fi
    else ev "$pg: 打不开/dump 失败"; fi
  done
  ev "已采集 $ok 页顶栏 bounds + shots/34_04_*.jpeg；隐私页（首启合规页）设置里不可达，见 EX-06"
  C_HINT=${T_HINT[34-04]}
  finish MANUAL
}

# ---- 34-05 设置二级页返回路径 ---------------------------------------------
c_34_05() {
  begin 34-05
  local pg marker backmarker ok=1
  for pg in 关于 引擎诊断 编辑界面说明; do
    # 走系统返回（标题栏箭头见下方「未覆盖」说明）
    case $pg in
      # 2026-11-19：返回后设置页停在底部（关于行附近），顶部「指南与显示偏好」已滚出屏；
      # 用同屏可见的「存储与清理」行作返回落点标记。
      关于) marker='LATENT · 胶片光谱模拟'; backmarker='存储与清理' ;;
      # v0.59.32：引擎诊断在 关于 → 高级与诊断，返回落点是关于页；本项只验返回路径，
      # 标记用页面标题「探针自检」，不依赖必须先跑一次渲染的 status= 行
      # 从诊断页返回后关于页停在「高级与诊断」段（顶部字标滚出屏），用段标题作标记。
      引擎诊断) marker='复制全部'; backmarker='高级与诊断' ;;
      # 编辑界面说明行在设置中部，返回后「存储与清理」在屏外；用同屏的「输入色彩空间」行作标记。
      编辑界面说明) marker='底部胶囊 · 四项'; backmarker='输入色彩空间' ;;
    esac
    if [[ $pg == 引擎诊断 ]]; then
      to_about >/dev/null 2>&1 || { ok=0; ev "关于页打不开"; continue; }
    else
      to_settings >/dev/null 2>&1 || { ok=0; ev "设置打不开"; break; }
    fi
    if ! tap_scroll "$pg" >/dev/null 2>&1; then ok=0; ev "$pg: 进不去"; continue; fi
    if wait_text "$marker" 20; then
      dumpn "34_05_$pg" >/dev/null 2>&1
      local b1; b1=$(bar_of "34_05_$pg")
      ev "$pg: 进入后顶栏=[$b1]"
      back_key; sleep 1
      if dumpn "34_05_${pg}_back" >/dev/null 2>&1; then
        local b2; b2=$(bar_of "34_05_${pg}_back")
        if [[ "$(pyq has "$DUMP_FILE" "$backmarker")" == 1 ]]; then
          ev "$pg: 系统返回 → 回到「$backmarker」所在页，顶栏=[$b2]"
          [[ -n "$b1" && "$b1" != "$b2" ]] && { ok=0; ev "$pg: 返回后顶栏 bounds 变了（塌顶栏）"; }
        else ok=0; ev "$pg: 返回后不在预期页（缺「$backmarker」）"; fi
      else ok=0; ev "$pg: 返回后 dump 失败（白屏？）"; fi
    else ok=0; ev "$pg: 进不去（等不到标记 $marker）"; fi
    addf "34_05_$pg.json"
  done
  ev "未覆盖：标题栏返回箭头本身（脚本用系统返回；箭头点击需人点一次，另 设置页作为 Tab 时无返回箭头由 hideBackButton 决定）"
  [[ $ok == 1 ]] && finish PASS || finish FAIL
}

# ---- 34-09 卡片「!」数量与热区 --------------------------------------------
c_34_09() {
  begin 34-09
  in_editor || to_editor >/dev/null 2>&1
  in_editor || { ev "进不了编辑器"; finish MANUAL; C_HINT='需要能进编辑器'; return; }
  # v0.59.32：材料子页在「材料」启动器里，标签必须整串匹配（页面还有「无胶片」）
  go_launcher 材料 >/dev/null 2>&1
  local tab ok=1 total=0
  for tab in 胶片 边框 相纸; do
    tap_exact "$tab" >/dev/null 2>&1; sleep 1.2
    dumpn "34_09_$tab" >/dev/null 2>&1 || { ok=0; ev "$tab: dump 失败"; continue; }
    addf "34_09_$tab.json"
    local n; n=$(pyq count "$DUMP_FILE" '!')
    local b; b=$(pyq bounds "$DUMP_FILE" '!')
    ev "$tab: '!' 节点数=$n 首个字形 bounds=[$b]"
    (( n < 2 )) && { ok=0; ev "$tab: '!' 太少（$n），卡片可能没渲染出来"; }
    total=$((total+n))
    local xy cx cy
    xy=$(pyq find "$DUMP_FILE" '!' first)
    if [[ -z "$b" || -z "$xy" ]]; then ok=0; ev "$tab: 拿不到「!」字形"; continue; fi
    read -r x1 y1 x2 y2 <<< "$b"
    local wd=$((x2-x1)) hg=$((y2-y1))
    ev "$tab: 字形 ${wd}x${hg}px（视觉圆 18vp≈61px；dumpLayout 不暴露 44×44vp responseRegion，热区靠 +40px 探针反证）"
    # 1) 点字形中心，必须弹「材料详情」
    read -r cx cy _ <<< "$xy"
    tap_xy "$cx" "$cy"; sleep 1
    dumpn "34_09_open_$tab" >/dev/null 2>&1 && addf "34_09_open_$tab.json"
    if [[ "$(pyq has "$DUMP_FILE" '材料详情')" == 1 ]]; then
      ev "$tab: 点字形中心 → 详情弹出"
      # v0.59.32：用「关闭」收浮层，不再用系统返回（0.59.30 的返回会直接退出编辑器，
      # 导致第二次找不到「!」；FR-237 在 0.59.32 才修）
      tap_exact '关闭' >/dev/null 2>&1; sleep 0.8
    else
      ok=0; ev "$tab: 点字形中心没弹详情"
    fi
    # 2) 从字形中心右移 40px（视觉圆半径≈30px 之外、44vp 热区半宽≈74px 之内）
    dumpn probe >/dev/null 2>&1
    xy=$(pyq find "$DUMP_FILE" '!' first)
    if [[ -n "$xy" ]]; then
      read -r cx cy _ <<< "$xy"
      tap_xy $((cx+40)) "$cy"; sleep 1
      dumpn "34_09_hot_$tab" >/dev/null 2>&1 && addf "34_09_hot_$tab.json"
      if [[ "$(pyq has "$DUMP_FILE" '材料详情')" == 1 ]]; then
        ev "$tab: 字形中心 +40px 仍弹详情 → 热区宽于可视圆（44vp≈149px，半宽≈74px）"
        tap_exact '关闭' >/dev/null 2>&1; sleep 0.8
      else
        ok=0; ev "$tab: +40px 没弹详情（44vp responseRegion 未生效？）"
      fi
    else
      ok=0; ev "$tab: 第二次找不到「!」"
    fi
  done
  ev "合计 '!' 节点 $total 个；每张卡片都能点开需逐张人点（脚本只点每页第一颗）"
  [[ $ok == 1 ]] && finish PASS || finish FAIL
}

# ---- 34-10 「!」不穿透、卡片仍可切换 --------------------------------------
c_34_10() {
  begin 34-10
  in_editor || to_editor >/dev/null 2>&1
  in_editor || { ev "进不了编辑器"; finish MANUAL; C_HINT='需要能进编辑器'; return; }
  # v0.59.32：材料子页在「材料」启动器里，标签必须整串匹配（页面还有「无胶片」）
  go_launcher 材料 >/dev/null 2>&1
  tap_exact '胶片' >/dev/null 2>&1; sleep 1.2
  dumpn 34_10_0 >/dev/null 2>&1 && addf 34_10_0.json
  local before; before=$(pyq texts "$DUMP_FILE" | grep -m1 -E 'Portra|Ultra|Ektar|Gold' || true)
  ev "初始选中胶片候选行: ${before:-未识别}"
  local xy cx cy ok=1
  xy=$(pyq find "$DUMP_FILE" '!' first)
  [[ -z "$xy" ]] && { ev "找不到「!」"; finish FAIL; return; }
  read -r cx cy _ <<< "$xy"
  tap_xy "$cx" "$cy"; sleep 1
  dumpn 34_10_tip >/dev/null 2>&1 && addf 34_10_tip.json
  if [[ "$(pyq has "$DUMP_FILE" '材料详情')" == 1 ]]; then ev "点「!」→ 只弹详情"; else ok=0; ev "点「!」没弹详情"; fi
  back_key; sleep 0.8
  dumpn 34_10_back >/dev/null 2>&1
  if [[ "$(pyq has "$DUMP_FILE" '材料详情')" == 0 ]]; then ev "详情已关闭，回到编辑器"; else ok=0; ev "详情没关掉"; fi
  # 卡片空白处（卡片中心偏左）
  dumpn probe >/dev/null 2>&1
  local pb; pb=$(pyq photo "$DUMP_FILE")
  ev "画布 bounds=[$pb]（卡片条在画布下方，本项用「!」与卡片文本分离度验）"
  ev "未覆盖：点卡片空白是否只切换选中（需按卡片坐标点，卡片横滚位置随上次操作变化；人工点一次）"
  [[ $ok == 1 ]] && finish PASS || finish FAIL
}

# ---- 34-13 详情关闭方式 ---------------------------------------------------
c_34_13() {
  begin 34-13
  in_editor || to_editor >/dev/null 2>&1
  in_editor || { ev "进不了编辑器"; finish MANUAL; C_HINT='需要能进编辑器'; return; }
  # v0.59.32：材料子页在「材料」启动器里，标签必须整串匹配（页面还有「无胶片」）
  go_launcher 材料 >/dev/null 2>&1
  tap_exact '胶片' >/dev/null 2>&1; sleep 1.2
  dumpn probe >/dev/null 2>&1
  local xy cx cy ok=1
  xy=$(pyq find "$DUMP_FILE" '!' first)
  [[ -z "$xy" ]] && { ev "找不到「!」"; finish FAIL; return; }
  read -r cx cy _ <<< "$xy"
  # 1) 关闭钮
  tap_xy "$cx" "$cy"; sleep 1
  dumpn 34_13_open >/dev/null 2>&1 && addf 34_13_open.json
  if [[ "$(pyq has "$DUMP_FILE" '材料详情')" == 1 ]]; then ev "详情已打开"; else ok=0; ev "详情没打开"; fi
  if tap_exact '关闭' >/dev/null 2>&1; then sleep 1; else ev "没有「关闭」钮"; ok=0; fi
  dumpn 34_13_closed >/dev/null 2>&1 && addf 34_13_closed.json
  if [[ "$(pyq has "$DUMP_FILE" '材料详情')" == 0 ]]; then ev "点「关闭」→ 详情消失"; else ok=0; ev "点「关闭」没关掉"; fi
  # 2) 系统返回
  dumpn probe >/dev/null 2>&1
  xy=$(pyq find "$DUMP_FILE" '!' first)
  if [[ -n "$xy" ]]; then
    read -r cx cy _ <<< "$xy"
    tap_xy "$cx" "$cy"; sleep 1
    back_key; sleep 1
    dumpn 34_13_back >/dev/null 2>&1 && addf 34_13_back.json
    if [[ "$(pyq has "$DUMP_FILE" '材料详情')" == 0 && "$(pyq has "$DUMP_FILE" '印相')" == 1 ]]; then
      ev "系统返回 → 详情关闭且回到编辑器"
    else ok=0; ev "系统返回后状态不对（详情还在或退出了编辑器）"; fi
  fi
  ev "未覆盖：点遮罩空白处关闭（需按遮罩坐标点，遮罩外仍有卡片热区，人工点一次）"
  [[ $ok == 1 ]] && finish PASS || finish FAIL
}

# ---- 34-14 市场详情分屏间距 -----------------------------------------------
c_34_14() {
  begin 34-14
  to_market || { ev "市场打不开"; finish FAIL; return; }
  # v0.59.32：市场默认段是「配方」，先切到「胶片」再找列表行
  to_market_seg 胶片 || { ev "市场切不到「胶片」段"; finish FAIL; return; }
  dumpn probe >/dev/null 2>&1
  local xy cx cy
  xy=$(pyq find "$DUMP_FILE" 'Kodak Portra 400' first)
  [[ -z "$xy" ]] && xy=$(pyq find "$DUMP_FILE" 'Portra 400' first)
  [[ -z "$xy" ]] && { ev "胶片段列表里找不到 Kodak Portra 400"; finish FAIL; return; }
  read -r cx cy _ <<< "$xy"
  tap_xy "$cx" "$cy"; sleep 1
  if ! wait_text '原图' 20; then
    ev "点了胶片名没进详情（没有「原图」/「成片」）"; finish FAIL; return
  fi
  sleep 2
  dumpn 34_14 >/dev/null 2>&1 && addf 34_14.json
  local g; g=$(pyq gap "$DUMP_FILE")
  local lob; lob=$(pyq bounds "$DUMP_FILE" '原图' first)
  local rob; rob=$(pyq bounds "$DUMP_FILE" '成片' first)
  ev "左「原图」bounds=[$lob] 右「成片」bounds=[$rob]"
  ev "相邻等宽图块测量: $g"
  local ok=1
  if [[ "$g" == NONE ]]; then ok=0; ev "没找到并排的两块图（分屏没出现？）"; else
    local px; px=$(echo "$g" | awk '{print $2}')
    ev "间隙 ${px}px ≈ $(awk -v p="$px" 'BEGIN{printf "%.1f", p/3.375}')vp（期望 8vp ≈27px，旧行为 1vp/贴合判 FAIL）"
    (( px < 14 )) && { ok=0; ev "间隙 ${px}px 太小（贴合/发丝线）"; }
    (( px > 45 )) && { ok=0; ev "间隙 ${px}px 太大（不是 8vp 真空隙）"; }
  fi
  [[ $ok == 1 ]] && finish PASS || finish FAIL
}

# ---- 34-21 说明页条数 = 57 ------------------------------------------------
c_34_21() {
  begin 34-21
  to_guide || { ev "说明页打不开"; finish FAIL; return; }
  # 2026-11-19：标题栏副标题（`139 条 · 8 组 · 左右滑动换分组`）不进 dumpLayout，
  # 改为逐组点 chip、读每组内容头的「N 条」再求和。8 组（源码 EDITOR_GUIDE）。
  local ok=1 g n sum=0 cnt=0
  for g in '界面与顶栏' '材料 · 胶片' '材料 · 边框' '材料 · 相纸' '印相' '前期' '调色' '市场与配方'; do
    if ! tap_exact "$g" >/dev/null 2>&1; then
      # chip 行是两条横滑带：目标在屏外时先横滑一次再点
      h shell "uitest uiInput swipe 1150 420 180 420 400" >/dev/null 2>&1; sleep 0.6
      h shell "uitest uiInput swipe 1150 570 180 570 400" >/dev/null 2>&1; sleep 0.6
      tap_exact "$g" >/dev/null 2>&1 || { ok=0; ev "点不到 chip「$g」"; continue; }
    fi
    sleep 0.8
    cnt=$((cnt+1))
    dumpn "34_21_g$cnt" >/dev/null 2>&1 && addf "34_21_g$cnt.json"
    n=$(pyq texts "$DUMP_FILE" | grep -m1 -E '^[0-9]+ 条$' | tr -dc '0-9' || true)
    if [[ -n "$n" ]]; then ev "组「$g」: $n 条"; sum=$((sum+n)); else ok=0; ev "组「$g」: 读不到条数"; fi
  done
  ev "八组合计 $sum 条（源码 EDITOR_GUIDE：139 条 / 8 组；旧清单写 57 条已过期）"
  (( sum == 139 )) || { ok=0; ev "条数合计 $sum ≠ 139"; }
  local i last
  for ((i=0;i<12;i++)); do swipe_up; done
  dumpn 34_21_end >/dev/null 2>&1 && addf 34_21_end.json
  last=$(pyq texts "$DUMP_FILE" | tail -n1)
  ev "滚到底最后一行文本: ${last:-空}"
  ev "滚到底不回弹、掉帧属人眼项（34-22 覆盖 chip）"
  [[ $ok == 1 ]] && finish PASS || finish FAIL
}

# ---- 34-22 chip 跳转 + 6 组齐全 -------------------------------------------
c_34_22() {
  begin 34-22
  to_guide || { ev "说明页打不开"; finish FAIL; return; }
  dumpn 34_22 >/dev/null 2>&1 && addf 34_22.json
  local groups="界面与顶栏 胶片 印相 前期 边框 相纸" ok=1 g
  for g in $groups; do
    if [[ "$(pyq has "$DUMP_FILE" "$g")" == 1 ]]; then ev "chip 组「$g」在位"; else ok=0; ev "缺 chip 组「$g」"; fi
  done
  # 点第 4 组「前期」，看 chip 是否居中 + 跳转
  if tap_text '前期' first >/dev/null 2>&1; then
    sleep 1
    dumpn 34_22_jump >/dev/null 2>&1 && addf 34_22_jump.json
    local b; b=$(pyq bounds "$DUMP_FILE" '前期' first)
    ev "点「前期」后 chip bounds=[$b]"
    if [[ -n "$b" ]]; then
      read -r x1 _ x2 _ <<< "$b"
      local c=$(( (x1+x2)/2 ))
      ev "chip 中心 x=$c，屏宽 $W（可见判据 |x-$((W/2))| ≤ 120；chip 行不滚动，点击只换内容区）"
      local d=$((c - W/2)); d=${d#-}
      (( d > 120 )) && { ok=0; ev "被点的 chip 不在屏内居中带（偏移 $d px）"; }
    fi
    # v0.59.33：说明页没有「第 N 组」标题（旧判据一直识别不到）。当前组的真实读数是
    # 内容区大标题（组名，如「前期」）+ 右上角「<n> 条」。用 前期 组的 53 条作判据
    # （条数与 34-21 八组合计 139 同源），并确认首条正文「颗粒」已跳到位。
    local cnt; cnt=$(pyq bounds "$DUMP_FILE" '53 条')
    if [[ -n "$cnt" && "$(pyq has "$DUMP_FILE" '颗粒')" == 1 ]]; then
      ev "跳转后当前组读数：内容标题「前期」+「53 条」bounds=[$cnt]，首条「颗粒」在位"
    else
      ok=0; ev "跳转后读不到当前组读数（53 条 / 颗粒）: 53条=[$cnt]"
    fi
  else
    ok=0; ev "点不到「前期」chip"
  fi
  ev "未覆盖：反向滑动时 chip 选中态跟随、软底不糊字（人眼）"
  [[ $ok == 1 ]] && finish PASS || finish FAIL
}

# ---- EX-02 设置 8 个二级页 ------------------------------------------------
c_ex_02() {
  begin EX-02
  local ok=1
  # 1 使用指南
  if to_settings >/dev/null 2>&1 && tap_scroll '使用指南' >/dev/null 2>&1 && wait_text '先放一张照片进来' 25; then
    dumpn EX_02_guide_walk >/dev/null 2>&1 && addf EX_02_guide_walk.json
    ev "① 使用指南: 进入成功（首步「先放一张照片进来」），顶栏=[$(bar_of EX_02_guide_walk)]"
    back_key
  else ok=0; ev "① 使用指南: 进不去"; fi
  # 2 编辑界面说明（v0.59.32：拆开三段，失败时落一份现场 dump，能区分「设置没开 / 行没点到 / 页没标」）
  if ! to_settings >/dev/null 2>&1; then
    ok=0; ev "② 编辑界面说明: 设置打不开"
  elif ! tap_scroll '编辑界面说明' >/dev/null 2>&1; then
    ok=0; ev "② 编辑界面说明: 设置页里找不到该行"
    dumpn EX_02_g2_fail >/dev/null 2>&1 && addf EX_02_g2_fail.json
  elif wait_text '底部胶囊 · 四项' 25; then
    dumpn EX_02_editor_guide >/dev/null 2>&1 && addf EX_02_editor_guide.json
    ev "② 编辑界面说明: 进入成功（首条「底部胶囊 · 四项」在位）"
    back_key
  else
    ok=0; ev "② 编辑界面说明: 点了行，但 25s 内等不到「底部胶囊 · 四项」"
    dumpn EX_02_g2_open >/dev/null 2>&1 && addf EX_02_g2_open.json
  fi
  # 3 存储与清理
  if ! to_settings >/dev/null 2>&1; then
    ok=0; ev "③ 存储与清理: 设置打不开"
  elif ! tap_scroll '存储与清理' >/dev/null 2>&1; then
    ok=0; ev "③ 存储与清理: 设置页里找不到该行"
    dumpn EX_02_g3_fail >/dev/null 2>&1 && addf EX_02_g3_fail.json
  elif wait_text '清理全部可清理项' 25; then
    dumpn EX_02_storage >/dev/null 2>&1 && addf EX_02_storage.json
    ev "③ 存储与清理: 进入成功（「清理全部可清理项」按钮在位）"
    back_key
  else
    ok=0; ev "③ 存储与清理: 点了行，但 25s 内等不到「清理全部可清理项」"
    dumpn EX_02_g3_open >/dev/null 2>&1 && addf EX_02_g3_open.json
  fi
  # 4 关于
  if to_about >/dev/null 2>&1; then ev "④ 关于: 进入成功"; else ok=0; ev "④ 关于: 进不去"; fi
  # 5 文档与许可（关于内）
  if tap_scroll '文档与许可' >/dev/null 2>&1 && wait_text '源码随包提供' 25; then
    dumpn EX_02_license >/dev/null 2>&1 && addf EX_02_license.json
    ev "⑤ 文档与许可: 进入成功（「源码随包提供」正文在位）"
    back_key
  else ok=0; ev "⑤ 文档与许可: 进不去"; fi
  # 6 引擎诊断（关于内）
  if to_about >/dev/null 2>&1 && tap_scroll '引擎诊断' >/dev/null 2>&1 && wait_text '复制全部' 25; then
    dumpn EX_02_diag >/dev/null 2>&1 && addf EX_02_diag.json
    ev "⑥ 引擎诊断: 进入成功"
    back_key
  else ok=0; ev "⑥ 引擎诊断: 进不去"; fi
  # 7 样张矩阵（关于内）
  if to_about >/dev/null 2>&1 && tap_scroll '样张矩阵' >/dev/null 2>&1 && wait_text '重跑' 25; then
    dumpn EX_02_matrix >/dev/null 2>&1 && addf EX_02_matrix.json
    ev "⑦ 样张矩阵: 进入成功"
    back_key
  else ok=0; ev "⑦ 样张矩阵: 进不去"; fi
  # 8 关于详情/隐私政策行存在（隐私页本身要跳浏览器 → EX-06）
  if to_about >/dev/null 2>&1; then
    if [[ "$(pyq has "$DUMP_FILE" '隐私政策')" == 1 ]]; then ev "⑧ 关于页里「隐私政策」行在位（真实跳转见 EX-06）"; else ok=0; ev "⑧ 关于页没有「隐私政策」行"; fi
  else ok=0; ev "⑧ 关于页打不开"; fi
  [[ $ok == 1 ]] && finish PASS || finish FAIL
}

# ---- EX-03 编辑器加载完成 + 照片区以外可点 ---------------------------------
c_ex_03() {
  begin EX-03
  if ! to_editor; then ev "40s 内没进编辑器（设置→关于→用内置样张打开编辑器）"; finish FAIL; return; fi
  dumpn EX_03_load >/dev/null 2>&1 && addf EX_03_load.json
  local ok=1
  if [[ "$(pyq has "$DUMP_FILE" '显影中')" == 1 ]]; then ok=0; ev "45s 后仍在显影（锁未撤）"; else ev "显影已结束，无「显影中」锁"; fi
  if [[ "$(pyq has "$DUMP_FILE" '当前设备不支持引擎渲染')" == 1 ]]; then ok=0; ev "进入 unsupported 态：缺少 Vulkan（需真机 GPU）"; fi
  local pb; pb=$(pyq photo "$DUMP_FILE")
  ev "画布 bounds=[$pb]"
  # v0.59.32：印相在无胶片下禁用；改用「调色」的「+」，读数锚点取「归零」行
  go_launcher 调色 >/dev/null 2>&1
  dumpn EX_03_chip >/dev/null 2>&1 && addf EX_03_chip.json
  local v0 v1 xy cx cy
  v0=$(pyq rowval "$DUMP_FILE" '归零')
  ev "点「+」前 调色读数行: ${v0:-未识别}"
  xy=$(pyq find "$DUMP_FILE" '+' first)
  if [[ -z "$xy" ]]; then ok=0; ev "调色参数行找不到「+」步进钮"; else
    read -r cx cy _ <<< "$xy"
    tap_xy "$cx" "$cy"; sleep 0.8
    tap_xy "$cx" "$cy"; sleep 0.8
    dumpn EX_03_plus >/dev/null 2>&1 && addf EX_03_plus.json
    v1=$(pyq rowval "$DUMP_FILE" '归零')
    ev "点「+」两次后 调色读数行: ${v1:-未识别}"
    if [[ -n "$v0" && -n "$v1" && "$v0" != "$v1" ]]; then
      ev "参数值变了 → 照片区以外的参数区可点（FR-102）"
    else ok=0; ev "参数值没变（照片区以外不可点？）"; fi
  fi
  ev "编辑器加载完成判据: 显影锁消失 + 有画布 + 参数行有数字"
  [[ $ok == 1 ]] && finish PASS || finish FAIL
}

# ---- EX-04 导出面板三档 ---------------------------------------------------
c_ex_04() {
  begin EX-04
  in_editor || to_editor >/dev/null 2>&1
  in_editor || { ev "进不了编辑器"; finish FAIL; return; }
  local xy cx cy
  dumpn probe >/dev/null 2>&1
  # v0.59.32：导出钮只有 id（tour_export）
  xy=$(pyq id "$DUMP_FILE" tour_export)
  [[ -z "$xy" ]] && { ev "找不到导出按钮（id=tour_export）"; finish FAIL; return; }
  read -r cx cy _ <<< "$xy"
  tap_xy "$cx" "$cy"; sleep 1.5
  dumpn EX_04 >/dev/null 2>&1 && addf EX_04.json
  local ok=1 t
  # v0.59.32：档位文案带分隔点与单位
  for t in '分享 · 3400 长边' '原尺寸 · 最多 12 MP' '高像素 · 24 MP'; do
    if [[ "$(pyq has "$DUMP_FILE" "$t")" == 1 ]]; then ev "档位「$t」在位"; else ok=0; ev "缺档位「$t」"; fi
  done
  if [[ "$(pyq has "$DUMP_FILE" '取消')" == 1 ]]; then ev "面板有关闭入口（取消）"; else ev "没有「取消」文案，用系统返回关"; fi
  back_key
  [[ $ok == 1 ]] && finish PASS || finish FAIL
}

# ---- EX-05 关于页版本号与构建号 -------------------------------------------
c_ex_05() {
  begin EX-05
  to_about || { ev "关于页打不开"; finish FAIL; return; }
  dumpn EX_05 >/dev/null 2>&1 && addf EX_05.json
  local ver build ok=1 vv
  # v0.59.32：bm dump 原始输出前面有 `com.latentfilm.app:` 行，且重复出现空的 versionName；
  # 从第一个 { 起整段按 JSON 解析，一次取 versionName + versionCode。
  vv=$(h shell "bm dump -n $BUNDLE" 2>/dev/null | tr -d '\r' | python -c '
import json, sys
s = sys.stdin.read()
i = s.find("{")
if i < 0:
    sys.exit(1)
o = json.loads(s[i:])
ai = o.get("applicationInfo") or {}
def pick(*vals):
    for v in vals:
        if v not in (None, "", 0, "0"):
            return v
    return ""
print(pick(o.get("versionName"), ai.get("versionName")))
print(pick(o.get("versionCode"), ai.get("versionCode")))
' 2>/dev/null)
  ver=$(printf '%s\n' "$vv" | sed -n '1p' | tr -d '\r')
  build=$(printf '%s\n' "$vv" | sed -n '2p' | tr -d '\r')
  ev "bm dump: versionName=${ver:-?} versionCode=${build:-?}"
  local hasver; hasver=$(pyq texts "$DUMP_FILE" | grep -m1 -E '^v[0-9]+\.[0-9]+\.[0-9]+' || true)
  ev "关于页版本文本: ${hasver:-未识别}"
  # 2026-11-19：构建号按 v0.39.x 用户要求已从关于页删除（AboutDetailPage 只留 `v<versionName>`），
  # 所以构建号只在包元数据（bm dump）里核对，不再要求出现在页面文本。
  ev "构建号: bm dump versionCode=${build:-?}；关于页按 v0.39.x 设计不显示构建号"
  if [[ -n "$ver" && "$hasver" == *"$ver"* ]]; then ev "版本号与安装包一致（$ver）"; else ok=0; ev "版本号不一致或没显示"; fi
  if [[ -n "$build" && "$build" =~ ^[0-9]+$ ]]; then ev "构建号可从包元数据读取（$build）"; else ok=0; ev "bm dump 里没有 versionCode"; fi
  [[ $ok == 1 ]] && finish PASS || finish FAIL
}

# ---- EX-06 隐私页（MANUAL） ----------------------------------------------
c_ex_06() {
  begin EX-06
  if to_about >/dev/null 2>&1; then
    dumpn EX_06 >/dev/null 2>&1 && addf EX_06.json
    local b; b=$(pyq bounds "$DUMP_FILE" '隐私政策')
    ev "关于页「隐私政策」行 bounds=[$b]（行在位，点击会跳系统浏览器）"
    shot EX_06_about >/dev/null 2>&1
  else ev "关于页打不开"; fi
  C_HINT=${T_HINT[EX-06]}
  finish MANUAL
}

# ---- 通用人工条目 ---------------------------------------------------------
manrow() {
  begin "$1"
  ev "${T_HINT[$1]}"
  C_HINT=${T_HINT[$1]}
  finish MANUAL
}
skiprow() {
  begin "$1"
  ev "${T_HINT[$1]}"
  finish SKIP
}

# ================================================================== 主流程 ===
log "== LATENT 真机验收 =="
log "  设备   : $SERIAL"
log "  包     : $HAP"
log "  输出   : $OUT"
log "  过滤   : ${ONLY:-全部}"
log ""

ESTART=$(date +%s)

# ---- 设备 / 安装 ----------------------------------------------------------
begin INSTALL
MODEL=$(h shell "param get const.product.model" 2>/dev/null | tr -d '\r')
DTYPE=$(h shell "param get const.product.devicetype" 2>/dev/null | tr -d '\r')
API=$(h shell "param get const.ohos.apiversion" 2>/dev/null | tr -d '\r')
ev "设备: $SERIAL model=${MODEL:-?} type=${DTYPE:-?} api=${API:-?}"
dumpn INSTALL >/dev/null 2>&1 && read -r W H <<< "$(pyq screen "$DUMP_FILE")"
if [[ ! "$W" =~ ^[0-9]+$ || ! "$H" =~ ^[0-9]+$ ]]; then W=1260; H=2844; ev "dump 拿不到屏幕尺寸，回退 1260x2844"; fi
ev "屏幕: ${W}x${H}"
log "  型号   : ${MODEL:-?}  屏幕 ${W}x${H}  api ${API:-?}"

if [[ $FRESH == 1 ]]; then
  log "--fresh: bm uninstall $BUNDLE"
  h shell "bm uninstall -n $BUNDLE" >/dev/null 2>&1
  ev "--fresh: 已 bm uninstall（项目/偏好全清）"
fi

if (( NOINSTALL == 1 )); then
  # 2026-11-19：设备上已是目标版本（0.59.33）时只读验收，不重装、不降级。
  ev "--no-install: 跳过安装，直接验设备上已装的版本"
  INST_OUT="(skipped)"
  INST_RC=0
else
log "安装中: hdc install -r $HAP"
INST_OUT=$(h install -r "$HAP" 2>&1)
INST_RC=$?
printf '%s\n' "$INST_OUT" | tail -n 5 | sed 's/^/    /'
if (( INST_RC != 0 )) || printf '%s' "$INST_OUT" | grep -qi 'failed'; then
  ev "安装失败 rc=$INST_RC"
  ev "输出: $(printf '%s' "$INST_OUT" | tr '\n' ' ' | cut -c1-400)"
  finish FAIL
  log "安装失败，退出"
  exit 4
fi
ev "安装成功（hdc install -r）: $(printf '%s' "$INST_OUT" | tail -n 1)"
fi
VER=$(h shell "bm dump -n $BUNDLE" 2>/dev/null | tr -d '\r' | python -c '
import json, sys
s = sys.stdin.read(); i = s.find("{")
if i >= 0:
    o = json.loads(s[i:]); ai = o.get("applicationInfo") or {}
    print(o.get("versionName") or ai.get("versionName") or "")
' 2>/dev/null | tr -d '\r')
ev "安装后 versionName=${VER:-?}"
finish PASS
log ""

# ---- 首页 / 顶栏 ---------------------------------------------------------
want EX-01 && c_ex_01
want 33-01 && c_33_01
want 33-02 && c_33_02
want 33-03 && c_33_03
want 34-01 && c_34_01
want 34-02 && c_34_02
skiprow 33-04
skiprow 33-05
skiprow 33-06
skiprow 33-07

# ---- 市场 ---------------------------------------------------------------
want 33-08 && c_33_08
want 34-14 && c_34_14
skiprow 33-24
skiprow 33-26
manrow 33-09
manrow 33-16

# ---- 设置 / 二级页 -------------------------------------------------------
want EX-02 && c_ex_02
want EX-05 && c_ex_05
want 33-23 && c_33_23
want 33-21 && c_33_21
want 34-21 && c_34_21
want 34-22 && c_34_22
want 34-05 && c_34_05
want 34-04 && c_34_04
manrow 33-27
manrow 34-23

# ---- 编辑器 -------------------------------------------------------------
want EX-03 && c_ex_03
want 33-17 && c_33_17
want 33-12 && c_33_12
want 33-18 && c_33_18
want 34-09 && c_34_09
want 34-10 && c_34_10
want 34-13 && c_34_13
want EX-04 && c_ex_04

# ---- 其余只能人工的 -----------------------------------------------------
for id in 33-10 33-11 33-13 33-14 33-15 33-19 33-20 33-22 33-25 33-28 33-29 \
          34-03 34-06 34-07 34-08 34-11 34-12 34-15 34-16 34-17 34-18 34-19 34-20 \
          34-24 34-25 34-26 34-27; do
  manrow "$id"
done
want EX-06 && c_ex_06

h shell "aa force-stop $BUNDLE" >/dev/null 2>&1

# ================================================================== 汇总 =====
EEND=$(date +%s)
DUR=$((EEND-ESTART))

{
  echo "# LATENT 真机验收自动汇总"
  echo ""
  echo "| 项 | 值 |"
  echo "| --- | --- |"
  echo "| 时间 | $(date '+%Y-%m-%d %H:%M:%S') |"
  echo "| 机型 / 串号 | ${MODEL:-?} / $SERIAL |"
  echo "| 屏幕 | ${W}x${H} |"
  echo "| 系统 API | ${API:-?} |"
  echo "| 包 | \`$HAP\` |"
  echo "| 过滤 | ${ONLY:-全部} |"
  echo "| versionName | ${VER:-?} |"
  echo "| 耗时 | ${DUR}s |"
  echo "| 结果 | PASS $PASSED · FAIL $FAILED · MANUAL $MANUALC · SKIP $SKIPPED |"
  echo ""
  echo "结论约定：**PASS** 自动判定通过；**FAIL** 自动判定不通过（看证据）；**MANUAL** 打印了「人工确认」，证据已采样，需人眼/人点；**SKIP** 清单里已作废或被替代的条目。"
  echo ""
  echo "## 汇总表"
  echo ""
  echo "| 编号 | 条目 | 结论 | 证据文件 |"
  echo "| --- | --- | --- | --- |"
  while IFS=$'\t' read -r id title v files flat; do
    echo "| $id | $title | **$v** | ${files} |"
  done < "$ROWS"
  echo ""
  echo "## 人工项清单（$MANUALC 条，逐条打「人工确认」）"
  echo ""
  while IFS=$'\t' read -r id title v files flat; do
    [[ "$v" == MANUAL ]] && echo "- **$id** $title — ${flat}"
  done < "$ROWS"
  echo ""
  echo "## 证据明细"
  echo ""
  while IFS=$'\t' read -r id title v files flat; do
    echo "### $id · $title — $v"
    echo ""
    echo '```'
    head -n 40 "$EVID/$id.txt" 2>/dev/null | sed 's/\r$//'
    echo '```'
    [[ "$files" != "—" ]] && echo "文件：$files"
    echo ""
  done < "$ROWS"
  echo "---"
  echo "原始 dump: \`dumps/\`　截图: \`shots/\`　每条证据: \`evidence/\`　机读表: \`rows.tsv\`"
} > "$OUT/summary.md"

log ""
log "汇总: $OUT/summary.md"
log "PASS $PASSED · FAIL $FAILED · MANUAL $MANUALC · SKIP $SKIPPED （${DUR}s）"
(( FAILED > 0 )) && exit 1
exit 0
