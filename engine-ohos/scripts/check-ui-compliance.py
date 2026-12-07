#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
做什么：静态扫描 app/entry/src/main/ets/**/*.ets，检查 项目约定 §1 / §3 列出的
        华为审核驳回项（图标实际渲染尺寸、页面转场、低对比度、可点热区）。
依赖谁：只用 Python 3 标准库（Windows / macOS / Linux 都能跑，无第三方包）。
被谁用：engine-ohos/scripts/verify-release.sh（发货门禁）与本地手工自检。
用法：
    python engine-ohos/scripts/check-ui-compliance.py [--strict] [repo_root]
    python engine-ohos/scripts/check-ui-compliance.py --selftest
退出码：0 = PASS；1 = FAIL（--strict 下 WARN 也算 FAIL）；2 = 用法/自身错误。

判定口径（与 项目约定 §1 一一对应）：
  1. 图标：SymbolGlyph / Image 必须满足其一
       a) 自身 .width(N>=8) 且 .height(N>=8)；
       b) 紧邻外层 Stack 容器 .width(M>=16) 且 .height(M>=16)；
          **窄字形例外**：审核量的是 SymbolGlyph 自身 bounds（实例：16×16 容器里
          14fp chevron 仍被量成 7×14vp），所以窄字形要么自身显式尺寸，
          要么字号够大（0.5*fontSize >= 8，即 >=16fp）；
       c) 只有 .fontSize(N)：窄字形（chevron_* / arrow_*）估宽 0.5*N，其余 0.9*N，
          <8 FAIL、==8 WARN、>8 PASS。
     非数字尺寸（'100%' / this.alignW() / Math.round(...)）不判——静态不可知，避免误报。
  2. @Entry 文件必须出现 pageTransition(。
  3. PageTransitionEnter/Exit 的 duration 必须是**数字字面量**且 >=200
     （AGENTS §3：ArkTS 会忽略函数返回值；因此 pageEnter() 这类 helper 传参判 FAIL，
      即使脚本能解析出 helper 内部的 220/250/300，也只作为附注打印）。
  4. .transition(...) 必须带 .animation({ duration: >=200 })；时长经 pageMotionDuration()
     这类项目内 helper 传的，脚本会解析 helper 的字面量链（220/250/300），全部 >=200 判 PASS。
  5. 已知低对比度前景色 #7C8288 / #8E8E93 命中即 WARN（压在 #1B1B1E / #0B0B0C 上
     实测 4.42:1 / 4.13:1，均低于 4.5:1）。
  6. 同一条组件链上有 .onClick(、显式 .width(N)/.height(N) 且 N<44、又没有
     .responseRegion( → WARN（热区不足 44×44vp）。
  7. 每个 LongPressGesture( 之后 20 行内必须出现 .onAction(，否则 WARN。
     为什么只能 WARN：ArkTS 允许把 handler 抽到方法/ Builder 里（如 `.onAction(this.handler)`），
     也可能通过自定义手势对象间接绑定，静态看不到运行期绑定；而且"有没有可见反馈"
     本身是语义判断，脚本无法区分回调里是否 toast / 弹层。所以只提示人工复核。
  8-15 见 design/18 §4（色值/字号/玻璃/Slider/shadow/duration/基线/未使用导入）。
  16. 文字级琥珀必须用 accentInk（填充色不能当文字/描边色）：
       a) 任意 `fontColor(...)` 参数窗口内出现 `DARK.accent`（字面量 / 数组 / 三元 /
          多行三元）一律 FAIL；
       b) `.border(...)` 起 6 行窗口内出现 `DARK.accent` 一律 FAIL；
       c) 对话框选项 `{ text: ..., color: DARK.accent }` 一律 FAIL。
       该行或前 2 行写 `// token-exempt` 可豁免。
       `DARK.accent\b` 不会误伤 accentGhost / accentInk / accentPressed /
       backgroundColor / selectedColor / fill。
  17. theme/palettes.ets 四套皮肤必须字段齐全（26 个 ColorTokens 字段），
       overlayText / overlayTextDim 非空；textPrimary/bgBase、textSecondary/bgRaised、
       textTertiary/bgBase、accentInk/bgBase、onAccent/accent、pillText/pillFill
       六组对比度均 >= 4.5。overlay 文字的**半透明合成**对比度由
       qa_tmp/theme-contrast.py 负责。
  18. pages/ components/ services/ 中模块级 `const X = DARK.y`（行首无缩进）一律 FAIL：
       模块加载时就会冻结当时的皮肤，切换皮肤不生效；应写成函数。
       theme/default.ets 与 theme/palettes.ets 是纯数据，天然不在扫描范围。
  19. `DARK.overlay`（固定压暗遮罩）上禁止主题反色文字：
       `fontColor(DARK.textPrimary|textSecondary|textTertiary)` 与
       `backgroundColor(DARK.overlay)` 的 `_chain_start` 相同 → FAIL（同一控件，
       不限制中间隔多少行）。
       **只查 `DARK.overlay`**：v0.57.2 起 `glassFillColor('overlay')` 随皮肤，
       其上文字本就该用 `textPrimary/textSecondary`，不再报错。
       前置豁免：fontColor 所在元素链自带 `backgroundColor(DARK.bgBase|bgSurface|
       bgRaised|accent|pillFill)` 时跳过（文字压在自己的主题底上，不属于 overlay）；
       `Color.Transparent` 不算。`// token-exempt` 豁免。
  20. 页面/组件里写死深色底且未标 `// token-exempt` → FAIL：
       `backgroundColor('rgba(11,11,12', ...)`、`'#66000000'`、`'#5C000000'`、
       `backgroundColor('rgba(18,18,20', ...)`。应改 `DARK.overlay` / `bgRaised`。
       豁免与 rule 16 相同：该行或前 2 行有 `// token-exempt`。
       范围 `pages/`、`components/`。
  21. 18vp 徽标收边（`theme/glass.ets#BADGE_RING_ALPHA`，现为 0.36）必须能读到，
       且四皮肤 × `bgBase`/`bgSurface`/`bgRaised` 共 12 组「环 vs 页面底」对比度
       >= 2.0。alpha **从源码读**（不抄常量），环 = `textPrimary` RGB + alpha 合成到
       盘面（`glassFill` 合成到页面底）上；量的是**环 vs 页面底**，不是「环 vs 盘面」
       （fc 定下的口径，别改）。
       **门槛 2.0 低于 design/18 的 3:1 装饰线门槛，这是明确接受的取舍**
       （用户已确认保持 0.36）：本脚本是线性合成模型、没有背景模糊；这一组门禁的作用是
       **防回退**（alpha 一调低立刻跌破 2.0），**不是**断言达标。下一个人不要把它
       当成「已经满足 3:1」的证据。
       容错：临时仓库（selftest）里没有 `theme/palettes.ets` 或 `theme/glass.ets` 时静默
       跳过，避免把「这个仓库没有主题文件」误报成对比度 FAIL。

注意：这是**静态启发式**，不是 ArkUI 编译器。它故意只报能给出 file:line 的确定项，
拿不准（相对尺寸、运行时表达式）不报 FAIL——宁可漏报也不制造噪音；真机 bounds 仍以
uitest dumpLayout 为准（AGENTS §1.1 验收方式）。
"""

import json
import os
import re
import sys
import tempfile
import shutil
from pathlib import Path

try:  # Windows 控制台默认 cp936，中文会变乱码；统一按 UTF-8 输出
    sys.stdout.reconfigure(encoding='utf-8')
    sys.stderr.reconfigure(encoding='utf-8')
except Exception:
    pass

SCAN_REL = os.path.join('app', 'entry', 'src', 'main', 'ets')

ICON_RE = re.compile(r'(?<![\w.])(SymbolGlyph|Image)\s*\(')
NARROW_RE = re.compile(r'sys\.symbol\.(chevron|arrow)', re.I)
ENTRY_RE = re.compile(r'^\s*@Entry\b')
PAGE_TRANS_RE = re.compile(r'\bPageTransition(Enter|Exit)\s*\(')
TRANSITION_RE = re.compile(r'\.transition\s*\(')
ONCLICK_RE = re.compile(r'\.onClick\s*\(')
LONGPRESS_RE = re.compile(r'LongPressGesture\s*\(')
LONGPRESS_WINDOW = 20
RESPONSE_RE = re.compile(r'\.responseRegion\s*\(')
DURATION_RE = re.compile(r'\bduration\s*:\s*([^,}\n]+)')

LOW_CONTRAST_FG = {'#7C8288': 4.42, '#8E8E93': 4.13}
LOW_CONTRAST_BG = {'#1B1B1E', '#0B0B0C'}

# ---- rule 16-18：皮肤 / 文字级琥珀 / 模块级 DARK 常量 ----
PALETTE_REL = os.path.join('app', 'entry', 'src', 'main', 'ets', 'theme', 'palettes.ets')
GLASS_REL = os.path.join('app', 'entry', 'src', 'main', 'ets', 'theme', 'glass.ets')
PALETTE_OBJECTS = (
    ('NEGATIVE', 'negative'),
    ('SAFELIGHT', 'safelight'),
    ('PROOF', 'proof'),
    ('LIGHTBOX', 'lightbox'),
)
# ColorTokens 的 26 个字段（接口新增字段时同步这里）。
COLOR_FIELDS = (
    'bgBase', 'bgSurface', 'bgRaised', 'lineSubtle', 'lineStrong',
    'textPrimary', 'textSecondary', 'textTertiary',
    'accent', 'accentPressed', 'accentGhost', 'warn', 'warnText',
    'overlay', 'overlayText', 'overlayTextDim', 'scrim',
    'glassFill', 'glassBorder', 'glassFallback',
    'accentInk', 'onAccent', 'pillFill', 'pillText', 'wash', 'stage',
)
# overlayText / overlayTextDim：压在深色遮罩上的固定浅色字。只要求非空；
# 半透明合成后的对比度由 qa_tmp/theme-contrast.py 负责，避免两套算法漂移。
OVERLAY_TEXT_FIELDS = ('overlayText', 'overlayTextDim')
PALETTE_PAIRS = (
    ('textPrimary', 'bgBase'),
    ('textSecondary', 'bgRaised'),
    ('textTertiary', 'bgBase'),
    ('accentInk', 'bgBase'),
    ('onAccent', 'accent'),
    ('pillText', 'pillFill'),
)
PAGE_COMPONENT_SERVICES = (
    'app/entry/src/main/ets/pages/',
    'app/entry/src/main/ets/components/',
    'app/entry/src/main/ets/services/',
)
# rule 16（扩展）：文字级琥珀不能只匹配字面量，三元 / 数组 / 多行 / 对话框选项都要拦。
FONTCOLOR_RE = re.compile(r'\bfontColor\s*\(')
ACCENT_TOKEN_RE = re.compile(r'DARK\.accent\b')      # 不会命中 accentGhost / accentInk / accentPressed
BORDER_RE = re.compile(r'\.border\s*\(')
DIALOG_OPTION_ACCENT_RE = re.compile(r'\{\s*text\s*:.*color\s*:\s*DARK\.accent\b')
EXEMPT_MARK = 'token-exempt'
BAD_ON_ACCENT_RE = re.compile(r'fontColor\s*\(\s*DARK\.bgBase\s*\)')
ACCENT_BG_RE = re.compile(
    r'backgroundColor\s*\(\s*\[?\s*DARK\.(accent|pillFill)\s*\]?\s*\)')
# rule 19：DARK.overlay（固定压暗遮罩）上禁止用会随皮肤反色的 text* token。
# v0.57.2 起 glassFillColor('overlay') 随皮肤，不再纳入本规则。
OVERLAY_BG_RE = re.compile(r'backgroundColor\s*\(\s*DARK\.overlay\b')
OVERLAY_BAD_TEXT_RE = re.compile(r'DARK\.(?:textPrimary|textSecondary|textTertiary)\b')
# rule 20：写死深色底（应改 DARK.overlay / bgRaised）。
# 先定位 `backgroundColor(` 的参数窗口，再在窗口内找字面量——可覆盖三元 / 多行写法。
BACKGROUND_COLOR_RE = re.compile(r'\.backgroundColor\s*\(')
HARDCODED_DARK_BG_RE = re.compile(
    r"rgba\(\s*11\s*,\s*11\s*,\s*12\s*,|rgba\(\s*18\s*,\s*18\s*,\s*20\s*,"
    r"|#66000000(?![0-9A-Fa-f])|#5C000000(?![0-9A-Fa-f])",
    re.I)
RULE20_SCOPES = (
    'app/entry/src/main/ets/pages/',
    'app/entry/src/main/ets/components/',
)
# 文字自己带主题底（不含 Color.Transparent）时，不归 overlay 规则管：
# 例如 overlay 面板里的 TextInput / 取消按钮各自 backgroundColor(DARK.bgBase)。
# v0.59.22：允许三元/函数参数里出主题底（`backgroundColor(on ? DARK.pillFill : DARK.wash)`），
# 只认同一行的 backgroundColor 调用，避免把链上别处的 DARK.*（描边/字色）误判成底色。
OWN_THEMED_BG_RE = re.compile(
    r'backgroundColor\s*\([^\n]*DARK\.(?:bgBase|bgSurface|bgRaised|accent|pillFill)\b')
MODULE_DARK_RE = re.compile(
    r'^(?:export\s+)?const\s+[A-Za-z_]\w*\s*(?::[^=]+)?=\s*DARK\.[A-Za-z_]\w*\s*;?\s*(?://.*)?$')
# rule 21：18vp 徽标环。alpha 必须从源码读，不许在脚本里抄一份（否则改源码门禁不跟）。
BADGE_RING_ALPHA_RE = re.compile(
    r'^\s*export\s+const\s+BADGE_RING_ALPHA\s*(?::\s*number\s*)?=\s*([0-9]*\.?[0-9]+)\s*;')
BADGE_RING_BASES = ('bgBase', 'bgSurface', 'bgRaised')
# 2.0 是线性模型的下限（实测最小 2.030，余量 0.03）。**不是** design/18 的 3:1 装饰线门槛：
# 用户已确认保持 0.36，这一组只负责「alpha 被调低立刻红」，防止回退。
BADGE_RING_MIN = 2.0
RGBA_RE = re.compile(
    r'rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*(?:,\s*([0-9.]+)\s*)?\)')

MIN_ICON = 8.0
MIN_ICON_BOX = 16.0
MIN_HOTSPOT = 44.0
MIN_MOTION = 200.0

# rule 10：玻璃/模糊的唯一出口是 theme/glass.ets（顶栏的 GlassTopBar 与 MainPage 是历史例外）。
# v0.59.4 起 `backgroundEffect(` 也纳入本规则：页面只许写 `.backgroundEffect(glassEffect('acrylic'))`，
# 参数全在 theme/glass.ets —— 这样「亚克力」不会变成第四个各写各的模糊。
GLASS_OWNERS = (
    'app/entry/src/main/ets/theme/glass.ets',
    'app/entry/src/main/ets/components/GlassTopBar.ets',
    'app/entry/src/main/ets/pages/MainPage.ets',
)
RULE10_RE = re.compile(
    r'\bBlurStyle\.|\bbackgroundBlurStyle\s*\(|\bbackgroundEffect\s*\(|\bsystemMaterialEffect\s*\(')
# 允许的写法：参数由 theme/glass.ets 决定 —— `.backgroundBlurStyle(glassBlur('capsule'))`、
# `.backgroundBlurStyle(this.capsuleBlur())`（helper 内部转调 glassBlur）、
# `.backgroundEffect(glassEffect('acrylic'))`。裸 `BlurStyle.X` 或字面量参数才算违规。
RULE10_OK_RE = re.compile(
    r'\.(?:backgroundBlurStyle|backgroundEffect)\s*\(\s*(?:glassBlur|glassEffect|this\.[A-Za-z_]\w*)\s*\(')
# 三元分支（v0.59.8）：`.backgroundEffect(this.splitMode ? acrylicSelectedEffect() : glassEffect('acrylic'))`。
# 参数是**括号配平**后整段判断：只允许这些「玻璃出口函数」与三元/空格/冒号，
# 出现任何字面量（数字、字符串、BlurStyle.X）仍算违规。
RULE10_TERNARY_OK_RE = re.compile(
    r'^(?:acrylicSelectedEffect|glassBlur|glassEffect|this\.[A-Za-z_]\w*)\s*\([^()]*\)$')
RULE10_TERNARY_SPLIT_RE = re.compile(r'\?|:')


def is_comment(line):
    t = line.strip()
    return (t.startswith('//') or t.startswith('*') or t.startswith('/*')
            or t.startswith('*/') or t == '')


def read_ets(root):
    """返回 {相对路径: [行]}，只收 app/entry/src/main/ets 下的 .ets。"""
    base = Path(root) / SCAN_REL
    files = {}
    if not base.is_dir():
        return files
    for p in sorted(base.rglob('*.ets')):
        try:
            text = p.read_text(encoding='utf-8', errors='replace')
        except OSError as e:
            print('读取失败 %s: %s' % (p, e), file=sys.stderr)
            continue
        files[str(p.relative_to(Path(root))).replace('\\', '/')] = text.splitlines()
    return files


def scan_call(lines, li, open_col, max_lines=80):
    """从 lines[li][open_col] 的 '(' 起做括号配平，返回 (文本, 结束行, 结束列)。"""
    depth = 0
    chars = []
    j = li
    idx = open_col
    while j < len(lines) and j - li <= max_lines:
        line = lines[j]
        while idx < len(line):
            ch = line[idx]
            chars.append(ch)
            if ch == '(':
                depth += 1
            elif ch == ')':
                depth -= 1
                if depth == 0:
                    return ''.join(chars), j, idx
            idx += 1
        chars.append('\n')
        j += 1
        idx = 0
    return ''.join(chars), min(j, len(lines) - 1), 0


def build_symbols(files):
    """收集 const NAME = <数值表达式> 与 const OBJ = { prop: 数值 } 两类常量。"""
    consts = {}
    for lines in files.values():
        i = 0
        while i < len(lines):
            line = lines[i]
            m = re.match(r'\s*(?:export\s+)?const\s+([A-Za-z_]\w*)\s*(?::[^=]+)?=\s*\{', line)
            if m:
                name = m.group(1)
                depth = line.count('{') - line.count('}')
                j = i + 1
                while j < len(lines) and depth > 0:
                    # v0.54.0：token 表改成 interface + `readonly x: 1` 写法（ArkTS 禁 as const），
                    # 属性前缀 `readonly` 必须剥掉，否则 theme/layout.ets 里的数一个都收不进来。
                    pm = re.match(r'\s*(?:readonly\s+)?([A-Za-z_]\w*)\s*:\s*(-?\d+(?:\.\d+)?)\s*,?\s*$',
                                  lines[j])
                    if pm:
                        consts['%s.%s' % (name, pm.group(1))] = pm.group(2)
                    depth += lines[j].count('{') - lines[j].count('}')
                    j += 1
                i = j
                continue
            m = re.match(r'\s*(?:export\s+)?const\s+([A-Za-z_]\w*)\s*(?::[^=]+)?=\s*([^;]+);', line)
            if m:
                consts.setdefault(m.group(1), m.group(2).strip())
            i += 1
    return consts


def eval_expr(expr, consts, depth=0):
    """把 'TOP_BTN / 2'、'TYPE.sectionSize + 2' 这类纯算术表达式求值；失败返回 None。"""
    if depth > 6:
        return None
    s = expr.strip().rstrip(',')
    s = re.sub(r'//.*$', '', s).strip()
    if not s:
        return None

    def repl(m):
        name = m.group(0)
        if name in consts:
            return '(' + consts[name] + ')'
        return name

    # 常量可以指向另一个常量（`const CAT_ICON = CAT.icon;`，指向 theme/layout.ets 的数值），
    # 所以替换要迭代到不动点：只替换一遍时 `CAT_ICON` → `(CAT.icon)` 仍含字母，会被误判成"非字面量"。
    expanded = s
    for _ in range(8):
        nxt = re.sub(r'[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)?', repl, expanded)
        if nxt == expanded:
            break
        expanded = nxt
    if re.search(r'[A-Za-z_]', expanded):
        return None
    if not re.fullmatch(r'[\d\s.+\-*/()]+', expanded):
        return None
    try:
        val = eval(expanded, {'__builtins__': {}}, {})  # 已限定字符集，无名字
        if isinstance(val, (int, float)) and val == val:
            return float(val)
    except Exception:
        return None
    return None


def num_of(text, consts):
    """把 .width(...) 的参数文本转成数值；非数字返回 None。"""
    v = eval_expr(text, consts)
    return v


def build_functions(files):
    """function NAME(...) { body } —— 只用于解析转场 helper 的 duration 字面量链。"""
    funcs = {}
    for lines in files.values():
        text = '\n'.join(lines)
        for m in re.finditer(r'(?:export\s+)?function\s+([A-Za-z_]\w*)\s*\(', text):
            name = m.group(1)
            # 找参数表结束
            i = m.end() - 1
            depth = 0
            while i < len(text):
                if text[i] == '(':
                    depth += 1
                elif text[i] == ')':
                    depth -= 1
                    if depth == 0:
                        break
                i += 1
            # 找函数体 {
            j = text.find('{', i)
            if j < 0:
                continue
            depth = 0
            k = j
            while k < len(text):
                if text[k] == '{':
                    depth += 1
                elif text[k] == '}':
                    depth -= 1
                    if depth == 0:
                        break
                k += 1
            funcs.setdefault(name, text[j + 1:k])
    return funcs


def resolve_values(expr, funcs, consts, depth=0):
    """把 duration 表达式解析成候选数值列表（可能多档：220/250/300）。"""
    if depth > 6:
        return None
    s = expr.strip().rstrip(',;').strip()
    if not s:
        return None
    m = re.fullmatch(r'-?\d+(?:\.\d+)?', s)
    if m:
        return [float(s)]
    m = re.fullmatch(r'([A-Za-z_]\w*)\s*\([^()]*\)', s)
    if m and m.group(1) in funcs:
        body = funcs[m.group(1)]
        dm = DURATION_RE.search(body)
        if dm:
            return resolve_values(dm.group(1), funcs, consts, depth + 1)
        vals = []
        for rm in re.finditer(r'\breturn\s+([^;]+);', body):
            sub = resolve_values(rm.group(1), funcs, consts, depth + 1)
            if sub:
                vals.extend(sub)
        return vals or None
    if s in consts:
        return resolve_values(consts[s], funcs, consts, depth + 1)
    # 三元 / 二元：把每个数字字面量都当候选
    if re.search(r'\?|:', s):
        nums = [float(x) for x in re.findall(r'-?\d+(?:\.\d+)?', s)]
        return nums or None
    v = eval_expr(s, consts)
    if v is not None:
        return [v]
    return None


def icon_chain(lines, li, match):
    """返回 (chain_text, end_line)。chain 含组件调用本身与紧随其后的 .modifier 行。"""
    open_col = lines[li].find('(', match.start())
    call_text, end_li, end_col = scan_call(lines, li, open_col)
    rest = lines[end_li][end_col + 1:]
    chain = [call_text]
    if rest.strip().startswith('.'):
        chain.append(rest)
    j = end_li + 1
    while j < len(lines):
        s = lines[j].strip()
        if s.startswith('.'):
            chain.append(lines[j])
            j += 1
        else:
            break
    return '\n'.join(chain), end_li


def immediate_wrapper(lines, end_li, consts):
    """图标后紧跟 '}' 再跟 Stack 的 .width/.height >=16 的写法（项目主流写法）。"""
    saw_close = False
    for k in range(end_li, min(len(lines), end_li + 8)):
        s = lines[k].strip()
        if s.startswith('}'):
            saw_close = True
            continue
        if saw_close and s.startswith('.'):
            if not s.startswith('.width'):
                continue
            blob = '\n'.join(lines[k:k + 5])
            w = num_of(_first_arg(blob, 'width'), consts)
            h = num_of(_first_arg(blob, 'height'), consts)
            if w is not None and h is not None and w >= MIN_ICON_BOX and h >= MIN_ICON_BOX:
                return (w, h)
        elif saw_close:
            break
    return None


def _balanced_arg(text, open_idx):
    depth = 0
    for i in range(open_idx, len(text)):
        if text[i] == '(':
            depth += 1
        elif text[i] == ')':
            depth -= 1
            if depth == 0:
                return text[open_idx + 1:i]
    return ''


def _first_arg(text, prop):
    """取 .prop(...) 的完整参数（支持 this.alignW() / Math.round(...) 这类嵌套括号）。"""
    m = re.search(r'\.' + prop + r'\s*\(', text)
    if not m:
        return ''
    return _balanced_arg(text, m.end() - 1)


def check_icons(fname, lines, consts, results):
    for li, line in enumerate(lines):
        if is_comment(line):
            continue
        for m in ICON_RE.finditer(line):
            kind = m.group(1)
            chain, end_li = icon_chain(lines, li, m)
            w_txt = _first_arg(chain, 'width')
            h_txt = _first_arg(chain, 'height')
            w = num_of(w_txt, consts) if w_txt else None
            h = num_of(h_txt, consts) if h_txt else None
            ln = li + 1

            # a) 自身显式尺寸
            if w is not None and h is not None:
                if w >= MIN_ICON and h >= MIN_ICON:
                    results.append(('PASS', '图标', fname, ln,
                                    '%s 自身 %gx%gvp' % (kind, w, h)))
                else:
                    results.append(('FAIL', '图标', fname, ln,
                                    '%s 自身 %gx%gvp（任一 <8）' % (kind, w, h)))
                continue

            # b) 紧邻外层 Stack 容器
            # 窄字形例外：容器只是布局盒子，审核读的是 SymbolGlyph 自身 bounds。
            # 只有字号估宽 >=8（>=16fp）时才允许用容器兜底；否则继续走 c) 判 FAIL。
            box = immediate_wrapper(lines, end_li, consts)
            fs_txt = _first_arg(chain, 'fontSize')
            fs = num_of(fs_txt, consts) if fs_txt else None
            narrow = bool(NARROW_RE.search(chain))
            box_ok = box is not None and (
                not narrow or fs is None or 0.5 * fs >= MIN_ICON)
            if box_ok:
                results.append(('PASS', '图标', fname, ln,
                                '%s 外层容器 %gx%gvp' % (kind, box[0], box[1])))
                continue

            # c) 只有 fontSize：按字形估宽
            if fs is not None:
                est = (0.5 if narrow else 0.9) * fs
                shape = '窄字形' if narrow else '常规字形'
                if est < MIN_ICON:
                    results.append(('FAIL', '图标', fname, ln,
                                    '%s fontSize(%g) %s 估宽 %.1fvp <8' % (kind, fs, shape, est)))
                elif abs(est - MIN_ICON) < 0.01:
                    results.append(('WARN', '图标', fname, ln,
                                    '%s fontSize(%g) %s 估宽 %.1fvp ==8（临界）' % (kind, fs, shape, est)))
                else:
                    results.append(('PASS', '图标', fname, ln,
                                    '%s fontSize(%g) %s 估宽 %.1fvp' % (kind, fs, shape, est)))
                continue

            # 相对尺寸（'100%' / this.alignW() / Math.round(...)）：静态不可知，不判。
            if w_txt or h_txt:
                results.append(('PASS', '图标', fname, ln,
                                '%s 使用非字面量尺寸（%s / %s），静态不判'
                                % (kind, w_txt or '-', h_txt or '-')))
            else:
                results.append(('FAIL', '图标', fname, ln,
                                '%s 无显式尺寸/字号，无法证明 ≥8vp' % kind))


def check_entry_and_transitions(fname, lines, funcs, consts, results):
    has_entry = any(ENTRY_RE.match(l) for l in lines)
    has_page_trans = any((not is_comment(l)) and 'pageTransition(' in l for l in lines)
    if has_entry:
        ln = next((i + 1 for i, l in enumerate(lines) if ENTRY_RE.match(l)), 1)
        if has_page_trans:
            results.append(('PASS', '转场页', fname, ln, '@Entry 已挂 pageTransition'))
        else:
            results.append(('FAIL', '转场页', fname, ln,
                            '@Entry 页缺 pageTransition()（首跳会瞬切）'))

    for li, line in enumerate(lines):
        if is_comment(line):
            continue
        for m in PAGE_TRANS_RE.finditer(line):
            open_col = line.find('(', m.start())
            args, end_li, _ = scan_call(lines, li, open_col)
            arg = args[1:-1].strip()
            ln = li + 1
            dm = DURATION_RE.search(arg)
            expr = dm.group(1).strip() if dm else ''
            if not expr:
                # 允许 helper 传参，但按 AGENTS §3 判 FAIL，并把可解析值作为附注
                vals = resolve_values(arg, funcs, consts)
                extra = ('（helper 解析到 %s）' % '/'.join('%g' % v for v in dict.fromkeys(vals))) if vals else ''
                results.append(('FAIL', '转场时长', fname, ln,
                                'PageTransition%s 无 duration 字面量：%s%s'
                                % (m.group(1), arg[:48] or '空', extra)))
                continue
            if not re.fullmatch(r'-?\d+(?:\.\d+)?', expr):
                vals = resolve_values(expr, funcs, consts)
                extra = ('（解析到 %s）' % '/'.join('%g' % v for v in dict.fromkeys(vals))) if vals else ''
                results.append(('FAIL', '转场时长', fname, ln,
                                'PageTransition%s duration 非字面量：%s%s'
                                % (m.group(1), expr[:40], extra)))
                continue
            dur = float(expr)
            if dur >= MIN_MOTION:
                results.append(('PASS', '转场时长', fname, ln,
                                'PageTransition%s duration %gms' % (m.group(1), dur)))
            else:
                results.append(('FAIL', '转场时长', fname, ln,
                                'PageTransition%s duration %gms <200' % (m.group(1), dur)))


def check_transition_modifiers(fname, lines, funcs, consts, results):
    for li, line in enumerate(lines):
        if is_comment(line):
            continue
        for m in TRANSITION_RE.finditer(line):
            open_col = line.find('(', m.start())
            args, end_li, _ = scan_call(lines, li, open_col)
            ln = li + 1
            window = args
            am = re.search(r'\.animation\s*\(\s*\{', args)
            if not am:
                # 只沿同一条组件链往下看（后续行必须仍以 '.' 开头），
                # 不能把下一个组件的 .animation 误当成本组件的。
                tail_lines = []
                k = end_li + 1
                while k < len(lines) and k <= end_li + 8:
                    s = lines[k].strip()
                    if not s.startswith('.'):
                        break
                    tail_lines.append(lines[k])
                    k += 1
                tail = '\n'.join(tail_lines)
                if re.search(r'\.animation\s*\(\s*\{', tail):
                    window = args + '\n' + tail
                else:
                    results.append(('FAIL', '过渡', fname, ln,
                                    '.transition(...) 缺 .animation({...})'))
                    continue
            dm = DURATION_RE.search(window)
            if not dm:
                results.append(('FAIL', '过渡', fname, ln,
                                '.transition(...).animation 缺 duration'))
                continue
            expr = dm.group(1).strip()
            vals = resolve_values(expr, funcs, consts)
            if vals is None:
                results.append(('FAIL', '过渡', fname, ln,
                                '.transition duration 无法解析为数值：%s' % expr[:40]))
            elif min(vals) < MIN_MOTION:
                results.append(('FAIL', '过渡', fname, ln,
                                '.transition duration %s <200'
                                % '/'.join('%g' % v for v in dict.fromkeys(vals))))
            else:
                results.append(('PASS', '过渡', fname, ln,
                                '.transition duration %s'
                                % '/'.join('%g' % v for v in dict.fromkeys(vals))))


def check_contrast(fname, lines, results):
    for li, line in enumerate(lines):
        if is_comment(line):
            continue
        for fg, ratio in LOW_CONTRAST_FG.items():
            if fg.lower() in line.lower():
                results.append(('WARN', '对比度', fname, li + 1,
                                '%s 压在深底实测 %.2f:1 <4.5' % (fg, ratio)))
                break


def _glass_outlet_arg_ok(lines, li, open_col):
    """`backgroundEffect(...)` / `backgroundBlurStyle(...)` 的参数是否只由玻璃出口决定。

    允许两种形状（v0.59.8 加三元）：
      1. 单个出口调用：`glassEffect('acrylic')` / `glassBlur('capsule')` / `this.capsuleBlur()`
      2. 三元两支都是出口调用：`this.splitMode ? acrylicSelectedEffect() : glassEffect('acrylic')`
    任何字面量（数字、`BlurStyle.X`、字符串色值）都不允许 —— 那等于页面自己定玻璃参数。
    """
    args, _end_li, _ = scan_call(lines, li, open_col)
    code = _strip_code_comment(args).strip()
    # scan_call 返回的文本**含最外层括号**，先剥掉再判断内容。
    if code.startswith('(') and code.endswith(')'):
        code = code[1:-1].strip()
    if not code:
        return False
    if '?' in code:
        # 三元：只切**第一个** `?` 与它配对的 `:`，条件本身不参与判断（它只是布尔）。
        # `this.splitMode ? acrylicSelectedEffect() : glassEffect('acrylic')`
        #   → then = 'acrylicSelectedEffect()', else = "glassEffect('acrylic')"
        q = code.find('?')
        then_part = code[q + 1:]
        # 在 then 部分找配对的 ':'（跳过被括号包住的，本函数的参数都不含嵌套括号）
        c = then_part.find(':')
        if c < 0:
            return False
        branches = [then_part[:c].strip(), then_part[c + 1:].strip()]
        return len(branches) == 2 and all(RULE10_TERNARY_OK_RE.match(b) for b in branches)
    return bool(re.fullmatch(
        r'(?:glassBlur|glassEffect|acrylicSelectedEffect|this\.[A-Za-z_]\w*)\s*\([^()]*\)', code))


def check_glass_outlet(fname, lines, results):
    """rule 10：BlurStyle / backgroundBlurStyle / backgroundEffect / systemMaterialEffect
    只许出现在 theme/glass.ets（以及历史例外 GlassTopBar / MainPage）。

    v0.59.4 分两档：
    - `backgroundEffect(` 用字面量参数 → **FAIL**。这是亚克力新机制，必须走
      `.backgroundEffect(glassEffect('acrylic'))`，否则「亚克力」会变成第四个各写各的模糊。
    - `backgroundBlurStyle(...)` / 裸 `BlurStyle.X` 用字面量 → **WARN**。
      现存违规是 0.5x 时代的手写玻璃（EditorGuidePage 的「!」徽标），
      属历史债，本轮不动那个页面；新代码请用 `glassBlur(kind)`。

    v0.59.8：参数改为**括号配平**后整段判断（`_glass_outlet_arg_ok`），
    支持 `cond ? acrylicSelectedEffect() : glassEffect('acrylic')` 这种三元；
    仍拦一切字面量。
    """
    if fname in GLASS_OWNERS:
        return
    for li, line in enumerate(lines):
        if is_comment(line) or not RULE10_RE.search(line):
            continue
        m = re.search(r'\b(backgroundBlurStyle|backgroundEffect|systemMaterialEffect)\s*\(', line)
        if m:
            open_col = line.find('(', m.start())
            if open_col >= 0 and _glass_outlet_arg_ok(lines, li, open_col):
                continue
        elif RULE10_OK_RE.search(line):
            continue
        level = 'FAIL' if re.search(r'\bbackgroundEffect\s*\(', line) else 'WARN'
        results.append((level, '玻璃出口', fname, li + 1,
                        'BlurStyle/backgroundBlurStyle/backgroundEffect 只许出现在 theme/glass.ets；'
                        '页面请用 glassBlur(kind) / glassEffect(kind)'))


def check_hotspots(fname, lines, consts, results):
    for li, line in enumerate(lines):
        if is_comment(line) or not ONCLICK_RE.search(line):
            continue
        # 向上找这条组件链的起点（连续的 .modifier 行）
        j = li
        while j > 0:
            prev = lines[j - 1].strip()
            if prev.startswith('.') or prev == '':
                j -= 1
            else:
                break
        blob = '\n'.join(lines[j:min(len(lines), li + 4)])
        if RESPONSE_RE.search(blob):
            continue
        bad = []
        for prop in ('width', 'height'):
            for m in re.finditer(r'\.' + prop + r'\s*\(', blob):
                arg = _balanced_arg(blob, m.end() - 1)
                v = num_of(arg, consts)
                if v is not None and v < MIN_HOTSPOT:
                    bad.append('%s(%g)' % (prop, v))
        if bad:
            results.append(('WARN', '热区', fname, li + 1,
                            '.onClick 所在链 %s <44 且无 responseRegion'
                            % ' '.join(sorted(set(bad)))))


def check_longpress(fname, lines, results):
    """§3：LongPressGesture 后 20 行内必须有 onAction，否则 WARN（无法判定可见反馈）。"""
    for li, line in enumerate(lines):
        if is_comment(line) or not LONGPRESS_RE.search(line):
            continue
        window = lines[li:li + LONGPRESS_WINDOW]
        has_action = any('.onAction(' in w and not is_comment(w) for w in window)
        if not has_action:
            results.append(('WARN', '长按', fname, li + 1,
                            'LongPressGesture 后 %d 行内未见 onAction（长按可能无响应）'
                            % LONGPRESS_WINDOW))


def _strip_code_comment(text):
    """去掉行注释与（单/多行）块注释，避免注释里的 DARK.accent 造成误报。"""
    text = re.sub(r'/\*.*?\*/', '', text, flags=re.S)
    text = re.sub(r'//.*', '', text)
    return text


def _exempt(lines, li):
    """`// token-exempt` 出现在该行或前 2 行 → 跳过该条规则。"""
    for k in range(max(0, li - 2), min(len(lines), li + 1)):
        if EXEMPT_MARK in lines[k]:
            return True
    return False


def _exempt_span(lines, start, end):
    """多行表达式：起点前 2 行到表达式结束行之间出现 token-exempt 即豁免。"""
    for k in range(max(0, start - 2), min(len(lines), end + 1)):
        if EXEMPT_MARK in lines[k]:
            return True
    return False


def _fontcolor_calls(lines):
    """yield (起始行, 结束行, 完整参数文本)：括号配平，能覆盖三元 / 数组 / 多行。"""
    for li, line in enumerate(lines):
        if is_comment(line):
            continue
        for m in FONTCOLOR_RE.finditer(line):
            open_col = line.find('(', m.start())
            if open_col < 0:
                continue
            args, end_li, _ = scan_call(lines, li, open_col)
            yield li, end_li, args


def _chain_start(lines, li):
    """同一条元素链的起始行：向上连续的 `.modifier` 行都算同一条链。"""
    j = li
    while j > 0 and lines[j - 1].strip().startswith('.'):
        j -= 1
    return j


def _chain_bounds(lines, li):
    """一条元素链（组件行 + 连续 `.modifier` 行）的起止行。"""
    start = li
    while start > 0 and lines[start - 1].strip().startswith('.'):
        start -= 1
    end = li
    while end + 1 < len(lines) and lines[end + 1].strip().startswith('.'):
        end += 1
    return start, end


def _has_own_themed_bg(lines, li):
    """该 fontColor 所在元素链自身是否带主题底色（bgBase/bgSurface/bgRaised/accent/pillFill）。

    `backgroundColor(Color.Transparent)` 不算：透明意味着父级 overlay 仍是实际底色。
    """
    start, end = _chain_bounds(lines, li)
    blob = _strip_code_comment('\n'.join(lines[start:end + 1]))
    return bool(OWN_THEMED_BG_RE.search(blob))


def check_accent_ink(fname, lines, results):
    """rule 16（扩展）：文字级琥珀只许 accentInk；琥珀底上的字只许 onAccent / pillText。

    FAIL 条件（该行或前 2 行有 `// token-exempt` 时跳过）：
      a) 任意 fontColor(...) 的参数窗口内出现 DARK.accent —— 覆盖字面量 / 数组 /
         三元 / 多行三元；`DARK.accent\b` 不会命中 accentGhost / accentInk / accentPressed。
      b) `.border(...)` 起 6 行窗口内出现 DARK.accent（描边在浅色档只有 1.8–2.1:1）。
      c) 对话框选项 `{ text: ..., color: DARK.accent }`。
    另外保留「DARK.bgBase 压在 DARK.accent / pillFill 上」的检查。
    """
    reported = set()
    # a) fontColor 参数窗口（-1 为同一行多个 fontColor 去重）
    for li, end_li, args in _fontcolor_calls(lines):
        if not ACCENT_TOKEN_RE.search(_strip_code_comment(args)):
            continue
        if _exempt_span(lines, li, end_li) or li in reported:
            continue
        reported.add(li)
        results.append(('FAIL', '文字色', fname, li + 1,
                        'DARK.accent 是填充色，文字级必须用 DARK.accentInk'
                        '（含三元/数组/多行）'))

    # b) border 的**自身参数窗口**（括号配平，可跨行）
    #    不用「6 行」是因为相邻的 `.backgroundColor(DARK.accent)` 是合法填充，
    #    按行截窗会把它误报成描边（FilmSheet 108 一类）。参数窗口既覆盖多行 border，
    #    又天然排除链上下一个修饰符。
    for li, line in enumerate(lines):
        if is_comment(line):
            continue
        for m in BORDER_RE.finditer(line):
            open_col = line.find('(', m.start())
            if open_col < 0:
                continue
            args, end_li, _ = scan_call(lines, li, open_col)
            if not ACCENT_TOKEN_RE.search(_strip_code_comment(args)):
                continue
            if _exempt_span(lines, li, end_li):
                continue
            results.append(('FAIL', '文字色', fname, li + 1,
                            '.border 用 DARK.accent，浅色档描边对比度不足，'
                            '必须用 DARK.accentInk'))
            break

    # c) 对话框选项
    for li, line in enumerate(lines):
        if is_comment(line):
            continue
        if (DIALOG_OPTION_ACCENT_RE.search(_strip_code_comment(line))
                and not _exempt(lines, li)):
            results.append(('FAIL', '文字色', fname, li + 1,
                            '对话框选项文字用 DARK.accent，必须用 DARK.accentInk'))

    # 保留原规则：bgBase 压在 accent / pillFill 上。
    for li, line in enumerate(lines):
        if is_comment(line) or not BAD_ON_ACCENT_RE.search(line):
            continue
        if _exempt(lines, li):
            continue
        # 同一条组件链：上下连续以 '.' 开头的行。
        j = li
        while j > 0 and lines[j - 1].strip().startswith('.'):
            j -= 1
        k = li
        while k + 1 < len(lines) and lines[k + 1].strip().startswith('.'):
            k += 1
        blob = '\n'.join(lines[j:k + 1])
        m = ACCENT_BG_RE.search(blob)
        if m:
            results.append(('FAIL', '文字色', fname, li + 1,
                            'DARK.bgBase 压在 DARK.%s 上，必须用 DARK.%s'
                            % (m.group(1), 'onAccent' if m.group(1) == 'accent' else 'pillText')))


def check_pilltext_on_fill(fname, lines, results):
    """rule 22：`DARK.pillText` 只能压在 `DARK.pillFill` 上。

    来源：2026-11-18 华为审核驳回（深色模式文字对比度 **1.0**）——`S2Editor#catCircle` 的
    名字在圆钮**外面**、压 `bgBase`，却用了「药丸里的字色」`pillText`，四皮肤实测
    1.00 / 1.09 / 1.17 / 1.16。药丸外的文字一律用 `textPrimary` / `textTertiary`。

    判据与 check_overlay_text 同一套：只看**同一条元素链**是否自带 `pillFill` 底；
    `fontColor([...])`（数组 = SymbolGlyph）跳过——图标坐在圆钮里，本来就在 pillFill 上。
    """
    for li, end_li, args in _fontcolor_calls(lines):
        code = _strip_code_comment(args).strip()
        if code.startswith('(') and code.endswith(')'):
            code = code[1:-1].strip()     # scan_call 含最外层括号
        if code.startswith('['):          # SymbolGlyph 的数组形式
            continue
        if 'DARK.pillText' not in code:
            continue
        if _exempt_span(lines, li, end_li):
            continue
        if _has_own_themed_bg(lines, li):
            continue
        results.append(('WARN', '药丸字', fname, li + 1,
                        'DARK.pillText 只用于 pillFill 底；药丸外的文字用 textPrimary/textTertiary'))


def check_fullscreen_motion(fname, lines, results):
    """rule 23：`this.fullscreen` 的翻转必须在 `animateTo(...)` 里。

    来源：2026-11-18 华为审核驳回（「编辑界面的点击图片放大没有动效」）——
    全屏层写了 `.transition(...)`，但状态翻转没有动画上下文就不会播，节点瞬插。
    判据：赋值行往上 8 行内必须出现 `animateTo(`。
    """
    for li, line in enumerate(lines):
        if is_comment(line) or not re.search(r'this\.fullscreen\s*=\s*(?:true|false)\b', line):
            continue
        window = lines[max(0, li - 8):li + 1]
        if any('animateTo(' in w and not is_comment(w) for w in window):
            continue
        results.append(('FAIL', '全屏动效', fname, li + 1,
                        'this.fullscreen 的翻转没有包在 animateTo 里：.transition 不会播'))


def check_overlay_text(fname, lines, results):
    """rule 19：`DARK.overlay`（四套皮肤里都是深色遮罩）上禁止主题反色文字。

    `fontColor(DARK.textPrimary|textSecondary|textTertiary)` 与
    `backgroundColor(DARK.overlay)` 的 `_chain_start` 相同 → FAIL（同一控件，
    不限制中间隔多少行）。v0.57.2 起 `glassFillColor('overlay')` 随皮肤，
    其上文字应当用 `text*`，因此不再检查玻璃浮层子树。
    自带主题底的子控件（TextInput / 按钮各自 `backgroundColor(DARK.bgBase)`）豁免，
    因为文字压在自己的底上，不属于 overlay 规则；`Color.Transparent` 不豁免。
    「宁可少报不要大面积误报」。
    """
    bad_calls = []
    for li, end_li, args in _fontcolor_calls(lines):
        if OVERLAY_BAD_TEXT_RE.search(_strip_code_comment(args)):
            bad_calls.append((li, end_li))
    if not bad_calls:
        return

    reported = set()

    # `backgroundColor(DARK.overlay)` 与 fontColor 在**同一条元素链**（_chain_start 相同）。
    # 不设行数距离：边距/圆角/backgroundBlurStyle 等修饰符会把两者拉开十几行，
    # 但相邻控件不会同 _chain_start，所以不会因此放大误报。
    overlay_bg_lines = [
        li for li, line in enumerate(lines)
        if not is_comment(line)
        and OVERLAY_BG_RE.search(_strip_code_comment(line))
    ]
    for bg_li in overlay_bg_lines:
        bg_chain = _chain_start(lines, bg_li)
        for li, end_li in bad_calls:
            if li in reported:
                continue
            if _chain_start(lines, li) != bg_chain:
                continue
            if _has_own_themed_bg(lines, li):
                continue
            if _exempt_span(lines, li, end_li) or _exempt(lines, bg_li):
                continue
            reported.add(li)
            results.append(('FAIL', '浮层文字', fname, li + 1,
                            'DARK.overlay 上的文字用了 DARK.text*（浅色档会变成墨字压深底），'
                            '必须用 DARK.overlayText / overlayTextDim'))


def check_hardcoded_dark_bg(fname, lines, results):
    """rule 20：写死深色底（rgba(11,11,12,*) / #66000000 / #5C000000 /
    rgba(18,18,20,*)）且未标 `// token-exempt` → FAIL。

    这些是历史遗留的固定压暗色；v0.57.2 起应改用 `DARK.overlay` 或 `bgRaised`，
    否则浅色皮肤下会出现「黑底」浮层。豁免口径同 rule 16：该行或前 2 行有
    `// token-exempt`。
    """
    for li, line in enumerate(lines):
        if is_comment(line):
            continue
        for m in BACKGROUND_COLOR_RE.finditer(line):
            open_col = line.find('(', m.start())
            if open_col < 0:
                continue
            args, end_li, _ = scan_call(lines, li, open_col)
            code = _strip_code_comment(args)
            for lm in HARDCODED_DARK_BG_RE.finditer(code):
                if _exempt_span(lines, li, end_li):
                    continue
                results.append(('FAIL', 'rule20', fname, li + 1,
                                '写死深色底 %s，未标 // token-exempt；'
                                '应改 DARK.overlay / DARK.bgRaised' % lm.group(0)))


def _hex_rgb(value):
    m = re.fullmatch(r'#([0-9A-Fa-f]{6})', value.strip())
    if not m:
        return None
    h = m.group(1)
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))


def _relative_luminance(value):
    rgb = _hex_rgb(value)
    if rgb is None:
        return None

    def channel(c):
        c = c / 255.0
        return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4

    r, g, b = (channel(c) for c in rgb)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def contrast_ratio(fg, bg):
    a = _relative_luminance(fg)
    b = _relative_luminance(bg)
    if a is None or b is None:
        return None
    hi, lo = max(a, b), min(a, b)
    return (hi + 0.05) / (lo + 0.05)


def _parse_color(value):
    """'#RRGGBB' 或 'rgba(r,g,b,a)' → (r, g, b, a)；无法解析返回 None。

    现有 `_hex_rgb` 只认 `#RRGGBB`，而 `glassFill` / 徽标环都是 `rgba(...)` 字符串，
    所以 rule 21 需要一个能同时吃两种写法的入口。alpha 缺省按 1.0。
    """
    v = (value or '').strip()
    m = re.fullmatch(r'#([0-9A-Fa-f]{6})', v)
    if m:
        h = m.group(1)
        return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4)) + (1.0,)
    m = RGBA_RE.fullmatch(v)
    if not m:
        return None
    a = float(m.group(4)) if m.group(4) is not None else 1.0
    return (int(m.group(1)), int(m.group(2)), int(m.group(3)), a)


def _blend(fg_rgba, bg_hex):
    """把 (r,g,b,a) 合成到不透明 `#RRGGBB` 底上，返回 '#RRGGBB'。

    合成后再交给现有 `contrast_ratio()`——**不要**另写一套亮度公式，
    否则会和 rule 17 的口径漂移（本文件的 `_relative_luminance` 用 0.04045 阈值，
    qa_tmp/theme-contrast.py 用 0.03928，以本文件为准）。
    """
    bg = _hex_rgb(bg_hex)
    if bg is None or fg_rgba is None:
        return None
    r, g, b, a = fg_rgba
    return '#%02X%02X%02X' % (
        int(round(r * a + bg[0] * (1 - a))),
        int(round(g * a + bg[1] * (1 - a))),
        int(round(b * a + bg[2] * (1 - a))),
    )


def _read_badge_ring_alpha(root):
    """从 theme/glass.ets 读 `export const BADGE_RING_ALPHA = 0.36;`；读不到返回 None。"""
    path = Path(root) / GLASS_REL
    if not path.is_file():
        return None
    try:
        lines = path.read_text(encoding='utf-8', errors='replace').splitlines()
    except OSError:
        return None
    for line in lines:
        m = BADGE_RING_ALPHA_RE.match(line)
        if m:
            return float(m.group(1))
    return None


def check_badge_ring(root, results):
    """rule 21：18vp 徽标收边（textPrimary @ BADGE_RING_ALPHA）vs 页面底 >= 2.0。

    口径（fc 定，别改）：**量的是「环 vs 页面底」**，不是「环 vs 盘面」。
      页面底 = bgBase / bgSurface / bgRaised（不透明 hex）
      盘面   = glassFill（rgba）合成到页面底
      环     = textPrimary RGB + alpha 合成到**盘面**
      比值   = contrast_ratio(环, 页面底)
    徽标画在盘面边缘，与页面底相接的是环的外沿，所以这才是观感上的红线。

    alpha **从源码读**（`BADGE_RING_ALPHA`），不在脚本里抄常量；读不到 → FAIL。
    palettes.ets / glass.ets 任一不存在（selftest 的临时仓库）→ 静默跳过：
    这不是对比度问题，不该让现有 20 条用例全红。
    """
    objects = parse_palettes(root)
    alpha = _read_badge_ring_alpha(root)
    if objects is None and alpha is None:
        return  # 临时仓库没有主题文件：不是本规则的对象
    rel = GLASS_REL.replace(os.sep, '/')
    if alpha is None:
        results.append(('FAIL', '徽标环', rel, 0, '找不到 BADGE_RING_ALPHA'))
        return
    if objects is None:
        return
    start = len(results)
    for obj_name, theme in PALETTE_OBJECTS:
        fields = objects.get(obj_name)
        if not fields:
            # 缺整套皮肤由 rule 17 报，这里不重复刷屏。
            continue
        if 'textPrimary' not in fields:
            results.append(('FAIL', '徽标环', rel, 0,
                            '%s：缺 textPrimary，无法算徽标环' % theme))
            continue
        fg = _parse_color(fields['textPrimary'][0])
        if fg is None:
            results.append(('FAIL', '徽标环', rel, fields['textPrimary'][1],
                            '%s：textPrimary 不是 #RRGGBB（%s）'
                            % (theme, fields['textPrimary'][0])))
            continue
        ring_rgba = (fg[0], fg[1], fg[2], alpha)
        fill_value = fields.get('glassFill', (None, 0))[0]
        fill_rgba = _parse_color(fill_value) if fill_value else None
        if fill_rgba is None:
            results.append(('FAIL', '徽标环', rel, 0,
                            '%s：glassFill 不是 rgba(...)/#RRGGBB（%s）'
                            % (theme, fill_value or '缺失')))
            continue
        for base_name in BADGE_RING_BASES:
            if base_name not in fields:
                results.append(('FAIL', '徽标环', rel, 0,
                                '%s：缺 %s，无法算徽标环' % (theme, base_name)))
                continue
            page = fields[base_name][0]
            if _hex_rgb(page) is None:
                results.append(('FAIL', '徽标环', rel, fields[base_name][1],
                                '%s：%s 不是 #RRGGBB（%s）'
                                % (theme, base_name, page)))
                continue
            plate = _blend(fill_rgba, page)
            ring = _blend(ring_rgba, plate) if plate else None
            ratio = contrast_ratio(ring, page) if ring else None
            if ratio is None:
                results.append(('FAIL', '徽标环', rel, 0,
                                '%s/%s：颜色无法合成（盘面 %s / 环 %s）'
                                % (theme, base_name, plate, ring)))
            elif ratio < BADGE_RING_MIN:
                results.append(('FAIL', '徽标环', rel, 0,
                                '%s/%s：环 vs 页面底 %.3f:1 < %.1f'
                                '（alpha %.2f，环 %s on %s）'
                                % (theme, base_name, ratio, BADGE_RING_MIN,
                                   alpha, ring, page)))
            else:
                results.append(('PASS', '徽标环', rel, 0,
                                '%s/%s：环 vs 页面底 %.3f:1（alpha %.2f，环 %s on %s）'
                                % (theme, base_name, ratio, alpha, ring, page)))
    if not any(r[0] == 'FAIL' for r in results[start:]):
        results.append(('PASS', '徽标环', rel, 0,
                        '四皮肤 × %d 底 = %d 组环 vs 页面底均 >= %.1f（alpha 从源码读，'
                        '门禁作用是防回退，不等于达到 design/18 的 3:1）'
                        % (len(BADGE_RING_BASES),
                           len(BADGE_RING_BASES) * len(PALETTE_OBJECTS), BADGE_RING_MIN)))


def _parse_color_token_objects(path):
    """解析单个文件中的 `export const X: ColorTokens = {...}` 与别名 `= Y`。"""
    if not path.is_file():
        return None, {}
    try:
        lines = path.read_text(encoding='utf-8', errors='replace').splitlines()
    except OSError:
        return None, {}
    objects = {}
    aliases = {}
    i = 0
    while i < len(lines):
        m = re.match(r'\s*export\s+const\s+([A-Za-z_]\w*)\s*:\s*ColorTokens\s*=\s*\{',
                     lines[i])
        if m:
            name = m.group(1)
            fields = {}
            j = i + 1
            while j < len(lines) and '};' not in lines[j]:
                fm = re.match(r"\s*([A-Za-z_]\w*)\s*:\s*'([^']*)'\s*,?", lines[j])
                if fm:
                    fields[fm.group(1)] = (fm.group(2), j + 1)
                j += 1
            objects[name] = fields
            i = j + 1
            continue
        am = re.match(r'\s*export\s+const\s+([A-Za-z_]\w*)\s*:\s*ColorTokens\s*=\s*([A-Za-z_]\w*)\s*;',
                      lines[i])
        if am:
            aliases[am.group(1)] = am.group(2)
        i += 1
    return objects, aliases


def parse_palettes(root):
    """解析 theme/palettes.ets 的四个 `export const X: ColorTokens = {...}`（含复用 default.ets 的别名）。

    返回 {对象名: {字段: (色值, 行号)}}；文件不存在返回 None。
    """
    palette_path = Path(root) / PALETTE_REL
    objects, aliases = _parse_color_token_objects(palette_path)
    if objects is None:
        return None
    if aliases:
        default_objects, _ = _parse_color_token_objects(palette_path.parent / 'default.ets')
        pool = dict(objects)
        if default_objects:
            pool.update(default_objects)
        for name, target in aliases.items():
            if target in pool:
                objects[name] = pool[target]
    return objects


def check_palettes(root, results):
    """rule 17：四套皮肤 26 个字段齐全，六组对比度 >= 4.5。

    overlayText / overlayTextDim 只做非空检查：它们的对比度依赖半透明合成，
    统一由 qa_tmp/theme-contrast.py 计算，避免两套算法各算一份。
    """
    rel = PALETTE_REL.replace(os.sep, '/')
    objects = parse_palettes(root)
    if objects is None:
        results.append(('FAIL', '色板', rel, 0, '找不到 theme/palettes.ets'))
        return
    start = len(results)
    for obj_name, theme in PALETTE_OBJECTS:
        fields = objects.get(obj_name)
        if fields is None:
            results.append(('FAIL', '色板', rel, 0,
                            '%s：找不到 `export const %s: ColorTokens = {`' % (theme, obj_name)))
            continue
        missing = [f for f in COLOR_FIELDS if f not in fields]
        if missing:
            results.append(('FAIL', '色板', rel, 0,
                            '%s：缺 %d 个字段（%s）' % (theme, len(missing), ', '.join(missing))))
        for field in OVERLAY_TEXT_FIELDS:
            if field in fields and not fields[field][0].strip():
                results.append(('FAIL', '色板', rel, fields[field][1],
                                '%s：%s 为空（四套皮肤都必须有固定浅色 overlay 文字）'
                                % (theme, field)))
        for fg_key, bg_key in PALETTE_PAIRS:
            if fg_key not in fields or bg_key not in fields:
                continue  # 上面的缺字段已经报过
            fg, ln = fields[fg_key]
            bg = fields[bg_key][0]
            ratio = contrast_ratio(fg, bg)
            if ratio is None:
                results.append(('FAIL', '色板', rel, ln,
                                '%s：%s / %s 不是 #RRGGBB（%s / %s）'
                                % (theme, fg_key, bg_key, fg, bg)))
            elif ratio < 4.5:
                results.append(('FAIL', '色板', rel, ln,
                                '%s：%s / %s = %.2f:1 < 4.5（%s on %s）'
                                % (theme, fg_key, bg_key, ratio, fg, bg)))
    if not any(r[0] == 'FAIL' for r in results[start:]):
        results.append(('PASS', '色板', rel, 0,
                        '四套 × %d 字段齐全（overlay 文字非空），%d 组对比度均 >= 4.5'
                        % (len(COLOR_FIELDS), len(PALETTE_PAIRS))))


PERMISSION_API_MARKERS = {
    'ohos.permission.VIBRATE': ('vibrator',),
    'ohos.permission.DETECT_GESTURE': ('holdingHandChanged',),
}


def _strip_json5_comments(text):
    out = []
    in_str = False
    esc = False
    i = 0
    n = len(text)
    while i < n:
        c = text[i]
        if in_str:
            out.append(c)
            if esc:
                esc = False
            elif c == '\\':
                esc = True
            elif c == '"':
                in_str = False
            i += 1
        else:
            if c == '"':
                in_str = True
                out.append(c)
                i += 1
            elif c == '/' and i + 1 < n and text[i + 1] == '/':
                while i < n and text[i] != '\n':
                    i += 1
            else:
                out.append(c)
                i += 1
    return ''.join(out)


def _active_ets_blob(files):
    chunks = []
    for lines in files.values():
        for line in lines:
            if not is_comment(line):
                chunks.append(line)
    return '\n'.join(chunks)


def check_main_pages_reachability(root, files, results):
    """rule 22：main_pages.json 里的每个页面（S0Splash 除外）必须在 ets/ 中有可达引用。"""
    rel = 'app/entry/src/main/resources/base/profile/main_pages.json'
    path = os.path.join(root, *rel.split('/'))
    if not os.path.isfile(path):
        return
    with open(path, 'r', encoding='utf-8') as f:
        data = json.load(f)
    blob = _active_ets_blob(files)
    for page in data.get('src', []):
        if page == 'pages/S0Splash':
            continue
        if ("'%s'" % page) not in blob and ('"%s"' % page) not in blob:
            results.append(('FAIL', '页面可达性', rel, 0,
                            '%s 未在 ets/ 中被 pushUrl/replaceUrl 或路由字符串引用' % page))


def check_module_permissions(root, files, results):
    """rule 23：module.json5 声明的每个权限必须在 ets/ 中有对应活跃 API 调用。"""
    rel = 'app/entry/src/main/module.json5'
    path = os.path.join(root, *rel.split('/'))
    if not os.path.isfile(path):
        return
    with open(path, 'r', encoding='utf-8') as f:
        data = json.loads(_strip_json5_comments(f.read()))
    blob = _active_ets_blob(files)
    perms = data.get('module', {}).get('requestPermissions', [])
    for item in perms:
        name = item.get('name', '')
        markers = PERMISSION_API_MARKERS.get(name)
        if markers is None:
            results.append(('WARN', '权限可达性', rel, 0,
                            '%s 未在 PERMISSION_API_MARKERS 登记对应 API' % name))
            continue
        if not any(m in blob for m in markers):
            results.append(('FAIL', '权限可达性', rel, 0,
                            '%s 未在 ets/ 中找到对应 API 调用（%s）'
                            % (name, ', '.join(markers))))


def check_module_dark_consts(fname, lines, results):
    """rule 18：模块级 const 绑定 DARK.* 会冻结加载时皮肤，改为函数。"""
    for li, line in enumerate(lines):
        if is_comment(line):
            continue
        if MODULE_DARK_RE.match(line):
            results.append(('FAIL', '皮肤常量', fname, li + 1,
                            '模块级 const 绑定 DARK.*，切皮肤不会更新；改为函数'))


def analyze(root):
    files = read_ets(root)
    if not files:
        raise RuntimeError('找不到 %s（repo_root 传错？）' % SCAN_REL)
    consts = build_symbols(files)
    funcs = build_functions(files)
    results = []
    for fname, lines in files.items():
        check_icons(fname, lines, consts, results)
        check_entry_and_transitions(fname, lines, funcs, consts, results)
        check_transition_modifiers(fname, lines, funcs, consts, results)
        check_contrast(fname, lines, results)
        check_glass_outlet(fname, lines, results)
        check_hotspots(fname, lines, consts, results)
        check_longpress(fname, lines, results)
        check_fullscreen_motion(fname, lines, results)
        if fname.startswith(PAGE_COMPONENT_SERVICES):
            check_accent_ink(fname, lines, results)
            check_overlay_text(fname, lines, results)
            check_pilltext_on_fill(fname, lines, results)
            check_module_dark_consts(fname, lines, results)
        if fname.startswith(RULE20_SCOPES):
            check_hardcoded_dark_bg(fname, lines, results)
    check_palettes(root, results)
    check_badge_ring(root, results)
    check_main_pages_reachability(root, files, results)
    check_module_permissions(root, files, results)
    return results, len(files)


def report(results, strict):
    order = {'FAIL': 0, 'WARN': 1, 'PASS': 2}
    # PASS 默认不刷屏；但 @Entry 清单与 rule 21 的 12 组比值必须完整列出
    # （前者 AGENTS §3 要求，后者验收要贴数字）。
    shown = [r for r in results
             if r[0] != 'PASS' or r[1] in ('转场页', '徽标环')]
    for level, cat, fname, ln, msg in sorted(shown, key=lambda r: (order[r[0]], r[2], r[3])):
        loc = '%s:%d' % (fname, ln) if ln else fname
        print('[%s] %s %s %s' % (level, cat, loc, msg))
    if not shown:
        print('（无 FAIL / WARN）')

    n_icon = sum(1 for r in results if r[1] == '图标')
    n_fail = sum(1 for r in results if r[0] == 'FAIL')
    n_warn = sum(1 for r in results if r[0] == 'WARN')
    ok = n_fail == 0 and (not strict or n_warn == 0)
    print('检查 %d 处图标 · FAIL %d · WARN %d · RESULT: %s'
          % (n_icon, n_fail, n_warn, 'PASS' if ok else 'FAIL'))
    return 0 if ok else 1


# ---------------------------------------------------------------- 自检（假输入）

# rule 21 的临时主题文件：四皮肤 26 字段齐全（与 palettes.ets 同值），
# alpha 由用例指定。selftest 只关心 `徽标环` 计数，但字段给全可以让
# rule 17 的 FAIL 不干扰阅读输出。
SELFTEST_PALETTES = '''\
export const NEGATIVE: ColorTokens = {
  bgBase: '#0B0B0C',
  bgSurface: '#141416',
  bgRaised: '#1B1B1E',
  lineSubtle: '#242427',
  lineStrong: '#3A3A3E',
  textPrimary: '#EDEDEF',
  textSecondary: '#9BA3A8',
  textTertiary: '#9CA2A8',
  accent: '#E8A33D',
  accentPressed: '#C98528',
  accentGhost: 'rgba(232,163,61,0.12)',
  warn: '#C9584A',
  warnText: '#D26354',
  overlay: 'rgba(0,0,0,0.72)',
  overlayText: '#EDEDEF',
  overlayTextDim: '#9CA2A8',
  scrim: 'rgba(0,0,0,0.32)',
  glassFill: 'rgba(20,20,22,0.34)',
  glassBorder: 'rgba(255,255,255,0.06)',
  glassFallback: '#0B0B0C',
  accentInk: '#E8A33D',
  onAccent: '#0B0B0C',
  pillFill: '#FFFFFF',
  pillText: '#0B0B0C',
  wash: 'rgba(255,255,255,0.06)',
  stage: '#0F0F11'
};

export const SAFELIGHT: ColorTokens = {
  bgBase: '#0B0709',
  bgSurface: '#161014',
  bgRaised: '#221821',
  lineSubtle: '#2E2129',
  lineStrong: '#433039',
  textPrimary: '#F0E1DE',
  textSecondary: '#C8969A',
  textTertiary: '#B57F85',
  accent: '#E8A33D',
  accentPressed: '#C98528',
  accentGhost: 'rgba(232,163,61,0.14)',
  warn: '#D2553F',
  warnText: '#FF7A5C',
  overlay: 'rgba(10,4,8,0.72)',
  overlayText: '#F0E1DE',
  overlayTextDim: '#C8969A',
  scrim: 'rgba(10,4,8,0.32)',
  glassFill: 'rgba(34,24,33,0.34)',
  glassBorder: 'rgba(255,255,255,0.07)',
  glassFallback: '#0B0709',
  accentInk: '#E8A33D',
  onAccent: '#1A0A0D',
  pillFill: '#F6EDEA',
  pillText: '#170E11',
  wash: 'rgba(255,255,255,0.07)',
  stage: '#0F0F11'
};

export const PROOF: ColorTokens = {
  bgBase: '#ECE9E2',
  bgSurface: '#F6F3EC',
  bgRaised: '#FDFBF6',
  lineSubtle: '#DDD8CD',
  lineStrong: '#7E7A6F',
  textPrimary: '#1B1A16',
  textSecondary: '#57544B',
  textTertiary: '#6A665C',
  accent: '#E8A33D',
  accentPressed: '#C98528',
  accentGhost: 'rgba(232,163,61,0.22)',
  warn: '#A6402F',
  warnText: '#A6402F',
  overlay: 'rgba(26,24,20,0.72)',
  overlayText: '#F5F3EE',
  overlayTextDim: '#D8D5CE',
  scrim: 'rgba(26,24,20,0.32)',
  glassFill: 'rgba(253,251,246,0.58)',
  glassBorder: 'rgba(26,24,20,0.10)',
  glassFallback: '#ECE9E2',
  accentInk: '#7C4E0C',
  onAccent: '#0B0B0C',
  pillFill: '#1B1A16',
  pillText: '#FDFBF6',
  wash: 'rgba(26,24,20,0.06)',
  stage: '#0F0F11'
};

export const LIGHTBOX: ColorTokens = {
  bgBase: '#E7ECF3',
  bgSurface: '#F2F6FB',
  bgRaised: '#FBFDFF',
  lineSubtle: '#D3DAE3',
  lineStrong: '#83878B',
  textPrimary: '#131A23',
  textSecondary: '#4C5665',
  textTertiary: '#5C6674',
  accent: '#E8A33D',
  accentPressed: '#C98528',
  accentGhost: 'rgba(232,163,61,0.22)',
  warn: '#B23A28',
  warnText: '#A6402F',
  overlay: 'rgba(19,26,35,0.72)',
  overlayText: '#F3F6FA',
  overlayTextDim: '#D3DAE3',
  scrim: 'rgba(19,26,35,0.32)',
  glassFill: 'rgba(252,253,255,0.55)',
  glassBorder: 'rgba(19,26,35,0.10)',
  glassFallback: '#E7ECF3',
  accentInk: '#8A5A10',
  onAccent: '#0B0B0C',
  pillFill: '#131A23',
  pillText: '#FBFDFF',
  wash: 'rgba(19,26,35,0.06)',
  stage: '#0F0F11'
};
'''


def selftest_theme_files(alpha):
    """rule 21 用例的临时主题文件：{相对路径: 内容}。"""
    return {
        'app/entry/src/main/ets/theme/palettes.ets': SELFTEST_PALETTES,
        'app/entry/src/main/ets/theme/glass.ets':
            'export const BADGE_RING_ALPHA = %s;\n' % alpha,
    }


SELFTEST_CASES = [
    ('pilltext_off_fill', '''@Entry
@ComponentV2
struct A {
  @Local on: boolean = true;
  pageTransition() {
    PageTransitionEnter({ duration: 320 })
  }
  build() {
    Column() {
      Text('曝光')
        .fontSize(11)
        .fontColor(this.on ? DARK.pillText : DARK.textTertiary)
    }
  }
}
''', {'pilltext_warn': 1}),
    ('pilltext_on_fill_ok', '''@Entry
@ComponentV2
struct B {
  @Local on: boolean = true;
  pageTransition() {
    PageTransitionEnter({ duration: 320 })
  }
  build() {
    Column() {
      Text('曝光')
        .fontSize(11)
        .fontColor(this.on ? DARK.pillText : DARK.textTertiary)
        .backgroundColor(DARK.pillFill)
    }
  }
}
''', {'pilltext_warn': 0}),
    ('pilltext_glyph_ok', '''@Entry
@ComponentV2
struct C {
  @Local on: boolean = true;
  pageTransition() {
    PageTransitionEnter({ duration: 320 })
  }
  build() {
    Column() {
      SymbolGlyph($r('sys.symbol.camera'))
        .fontSize(18)
        .fontColor([this.on ? DARK.pillText : DARK.textSecondary])
    }
  }
}
''', {'pilltext_warn': 0}),
    ('fullscreen_no_animate', '''@Entry
@ComponentV2
struct D {
  @Local fullscreen: boolean = false;
  pageTransition() {
    PageTransitionEnter({ duration: 320 })
  }
  build() {
    Column() {
      Text('x')
    }
  }
  private enter(): void {
    this.fullscreen = true;
  }
}
''', {'fullscreen_fail': 1}),
    ('fullscreen_animate_ok', '''@Entry
@ComponentV2
struct E {
  @Local fullscreen: boolean = false;
  pageTransition() {
    PageTransitionEnter({ duration: 320 })
  }
  build() {
    Column() {
      Text('x')
    }
  }
  private enter(): void {
    animateTo({ duration: 300 }, () => {
      this.fullscreen = true;
    });
  }
}
''', {'fullscreen_fail': 0}),
    ('icon_narrow_fail', '''\
@Entry
@ComponentV2
struct A {
  pageTransition() {
    PageTransitionEnter({ duration: 220 })
  }
  build() {
    Row() {
      SymbolGlyph($r('sys.symbol.chevron_left'))
        .fontSize(12)
    }
  }
}
''', {'icon_fail': 1}),
    ('icon_wrapped_ok', '''\
@Entry
@ComponentV2
struct B {
  pageTransition() {
    PageTransitionEnter({ duration: 220 })
  }
  build() {
    Stack() {
      SymbolGlyph($r('sys.symbol.chevron_left'))
        .fontSize(18)
    }
    .width(16)
    .height(16)
  }
}
''', {'icon_fail': 0}),
    ('icon_narrow_wrapped_fail', '''\
@Entry
@ComponentV2
struct B2 {
  pageTransition() {
    PageTransitionEnter({ duration: 220 })
  }
  build() {
    Stack() {
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(14)
    }
    .width(16)
    .height(16)
  }
}
''', {'icon_fail': 1}),
    ('entry_missing_transition', '''\
@Entry
@ComponentV2
struct C {
  build() {
    Column() {}
  }
}
''', {'entry_fail': 1}),
    ('transition_duration', '''\
@Entry
@ComponentV2
struct D {
  pageTransition() {
    PageTransitionEnter({ duration: 120 })
    PageTransitionExit({ duration: 220 })
  }
  build() {
    Column() {
      Text('x')
        .transition(TransitionEffect.OPACITY)
      Text('y')
        .transition(TransitionEffect.OPACITY.animation({ duration: 250 }))
    }
  }
}
''', {'motion_fail': 2}),
    ('hotspot_and_contrast', '''\
@Entry
@ComponentV2
struct E {
  pageTransition() {
    PageTransitionEnter({ duration: 220 })
  }
  build() {
    Column() {
      Text('a')
        .width(30)
        .height(30)
        .onClick(() => {})
      Text('b')
        .width(48)
        .height(48)
        .responseRegion({ x: 0, y: 0, width: 48, height: 48 })
        .onClick(() => {})
        .fontColor('#8E8E93')
    }
  }
}
''', {'hotspot_warn': 1, 'contrast_warn': 1}),
    ('longpress_without_action', '''\
@Entry
@ComponentV2
struct F {
  pageTransition() {
    PageTransitionEnter({ duration: 220 })
  }
  build() {
    Text('x')
      .gesture(LongPressGesture({ repeat: false, duration: 600 }))
  }
}
''', {'longpress_warn': 1}),
    ('longpress_with_action', '''\
@Entry
@ComponentV2
struct G {
  pageTransition() {
    PageTransitionEnter({ duration: 220 })
  }
  build() {
    Text('x')
      .gesture(LongPressGesture({ repeat: false, duration: 600 })
        .onAction(() => {}))
  }
}
''', {'longpress_warn': 0}),
    ('accent_ink_rules', '''\
@Entry
@ComponentV2
struct H {
  pageTransition() {
    PageTransitionEnter({ duration: 220 })
  }
  build() {
    Column() {
      Text('a')
        .fontColor(DARK.accent)
      Text('b')
        .fontColor(DARK.bgBase)
        .backgroundColor(DARK.pillFill)
    }
  }
}
''', {'accent_ink_fail': 2}),
    ('accent_variants', '''\
@Entry
@ComponentV2
struct H2 {
  pageTransition() {
    PageTransitionEnter({ duration: 220 })
  }
  build() {
    Column() {
      Text('a')
        .fontColor(DARK.accent)
      Text('b')
        .backgroundColor(DARK.accent)
      Text('c')
        .border({ width: 1, color: DARK.accent })
      Text('d')
        .fontColor(this.danger ? DARK.accent : DARK.textPrimary)
      Text('e')
        .fontColor(DARK.accentInk)
      Text('f')
        .fontColor(DARK.accentGhost)
    }
  }
}
''', {'accent_ink_fail': 3}),
    ('accent_exempt', '''\
@Entry
@ComponentV2
struct H3 {
  pageTransition() {
    PageTransitionEnter({ duration: 220 })
  }
  build() {
    Column() {
      Text('a')
        // token-exempt：历史品牌字，已单独审
        .fontColor(DARK.accent)
      Text('b')
        .border({ width: 1, color: DARK.accent }) // token-exempt
    }
  }
}
''', {'accent_ink_fail': 0}),
    ('overlay_text_ok', '''\
@Entry
@ComponentV2
struct J {
  pageTransition() {
    PageTransitionEnter({ duration: 220 })
  }
  build() {
    Column() {
      Text('a')
        .fontColor(DARK.overlayText)
        .backgroundColor(DARK.overlay)
      Text('b')
        .fontColor(DARK.overlayTextDim)
        .backgroundColor(DARK.overlay)
    }
  }
}
''', {'overlay_text_fail': 0}),
    ('overlay_text_fail', '''\
@Entry
@ComponentV2
struct K {
  pageTransition() {
    PageTransitionEnter({ duration: 220 })
  }
  build() {
    Column() {
      Text('a')
        .fontColor(DARK.textPrimary)
        .backgroundColor(DARK.overlay)
      Text('b')
        .fontColor(DARK.textTertiary)
        .backgroundColor(DARK.overlay)
      Text('c')
        .fontColor(DARK.textSecondary)
        .backgroundColor(DARK.bgBase)
    }
  }
}
''', {'overlay_text_fail': 2}),
    ('glass_ternary_outlet_ok', '''\
@Entry
@ComponentV2
struct G {
  @Local splitMode: boolean = false;
  pageTransition() {
    PageTransitionEnter({ duration: 220 })
  }
  @Builder
  splitToggle() {
    Column() {
      Row() {}
      .backgroundEffect(this.splitMode ? acrylicSelectedEffect() : glassEffect('acrylic'))
    }
  }
  build() {
    Column() {}
  }
}
''', {'glass_outlet_fail': 0}),
    ('glass_ternary_literal_fail', '''\
@Entry
@ComponentV2
struct H {
  @Local on: boolean = false;
  pageTransition() {
    PageTransitionEnter({ duration: 220 })
  }
  @Builder
  bad() {
    Column() {
      Row() {}
      .backgroundEffect(this.on ? { radius: 20 } : glassEffect('acrylic'))
    }
  }
  build() {
    Column() {}
  }
}
''', {'glass_outlet_fail': 1}),
    ('glass_overlay_text_ok', '''\
@Entry
@ComponentV2
struct L {
  pageTransition() {
    PageTransitionEnter({ duration: 220 })
  }
  @Builder
  kindMenuItem(label: string) {
    Row() {
      Text(label)
        .fontColor(DARK.textPrimary)
        .backgroundColor(glassFillColor('overlay'))
    }
  }
  build() {
    Column() {}
  }
}
''', {'overlay_text_fail': 0}),
    ('glass_overlay_subtree_text_ok', '''\
@Entry
@ComponentV2
struct M {
  pageTransition() {
    PageTransitionEnter({ duration: 220 })
  }
  @Builder
  sectionHeader(title: string) {
    Row() {
      Text(title)
        .fontColor(DARK.textSecondary)
    }
    .width('100%')
    .backgroundColor(glassFillColor('overlay'))
  }
  @Builder
  detailPanel() {
    Row() {
      SymbolGlyph($r('sys.symbol.chevron_left'))
        .fontColor([DARK.textPrimary])
    }
    .backgroundColor(glassFillColor('overlay'))
    Text('材料详情')
      .fontColor(DARK.textSecondary)
  }
  build() {
    Column() {}
  }
}
''', {'overlay_text_fail': 0}),
    ('overlay_same_chain_far', '''\
@Entry
@ComponentV2
struct N0 {
  pageTransition() {
    PageTransitionEnter({ duration: 220 })
  }
  build() {
    Column() {
      Text('缩放')
        .fontSize(10)
        .fontColor(DARK.textSecondary)
        .fontFamily('sans')
        .textAlign(TextAlign.Center)
        .width(32)
        .height(32)
        .borderRadius(16)
        .backgroundColor(DARK.overlay)
    }
  }
}
''', {'overlay_text_fail': 1}),
    ('overlay_own_bg_exempt', '''\
@Entry
@ComponentV2
struct N {
  pageTransition() {
    PageTransitionEnter({ duration: 220 })
  }
  @Builder
  renameLayer() {
    Column({ space: 8 }) {
      TextInput({ text: this.name })
        .fontColor(DARK.textPrimary)
        .backgroundColor(DARK.overlay)
        .backgroundColor(DARK.bgBase)
      Button('透明底不算')
        .fontColor(DARK.textSecondary)
        .backgroundColor(DARK.overlay)
        .backgroundColor(Color.Transparent)
    }
  }
  build() {
    Column() {}
  }
}
''', {'overlay_text_fail': 1}),
    ('module_dark_const', '''\
const BAD = DARK.textPrimary;

@Entry
@ComponentV2
struct I {
  pageTransition() {
    PageTransitionEnter({ duration: 220 })
  }
  build() {
    Column() {}
  }
}
''', {'dark_const_fail': 1}),
    ('hardcoded_dark_bg_rule20', '''\
@Entry
@ComponentV2
struct O {
  pageTransition() {
    PageTransitionEnter({ duration: 220 })
  }
  build() {
    Column() {
      Text('a')
        .backgroundColor('rgba(11,11,12,0.72)')
      Text('b')
        // token-exempt：历史压暗层，已单独审
        .backgroundColor('#66000000')
      Text('c')
        .backgroundColor('#5C000000')
      Text('d')
        .backgroundColor('rgba(18,18,20,0.6)') // token-exempt
      Text('e')
        .backgroundColor(DARK.overlay)
    }
  }
}
''', {'hardcoded_bg_fail': 2}),
    ('hardcoded_dark_bg_token_ok', '''\
@Entry
@ComponentV2
struct P {
  pageTransition() {
    PageTransitionEnter({ duration: 220 })
  }
  build() {
    Column() {
      Text('a')
        .backgroundColor(DARK.overlay)
      Text('b')
        .backgroundColor(DARK.bgRaised)
    }
  }
}
''', {'hardcoded_bg_fail': 0}),
    # rule 21：alpha 0.36（源码现值）→ 12 组全过；0.18 → 浅色档跌破 2.0。
    # 临时仓库必须同时放 palettes.ets 与 glass.ets，alpha 由 glass.ets 提供。
    ('badge_ring_ok', '''\
@Entry
@ComponentV2
struct Q {
  pageTransition() {
    PageTransitionEnter({ duration: 220 })
  }
  build() {
    Column() {}
  }
}
''', {'badge_ring_fail': 0}, selftest_theme_files('0.36')),
    ('badge_ring_fail', '''\
@Entry
@ComponentV2
struct R {
  pageTransition() {
    PageTransitionEnter({ duration: 220 })
  }
  build() {
    Column() {}
  }
}
''', {'badge_ring_fail': 12}, selftest_theme_files('0.18')),
]


def selftest():
    tmp = tempfile.mkdtemp(prefix='ui-compliance-selftest-')
    passed = 0
    try:
        for idx, case in enumerate(SELFTEST_CASES, 1):
            # 前 20 条是 (name, src, expect)；rule 21 的两条多一个 theme_files。
            name, src, expect = case[:3]
            theme_files = case[3] if len(case) > 3 else {}
            root = os.path.join(tmp, 'case%d' % idx)
            page_dir = os.path.join(root, SCAN_REL, 'pages')
            os.makedirs(page_dir)
            with open(os.path.join(page_dir, name + '.ets'), 'w', encoding='utf-8') as f:
                f.write(src)
            for rel, content in theme_files.items():
                dest = os.path.join(root, *rel.split('/'))
                os.makedirs(os.path.dirname(dest), exist_ok=True)
                with open(dest, 'w', encoding='utf-8') as f:
                    f.write(content)
            try:
                results, _ = analyze(root)
            except Exception as e:
                print('SELFTEST %d %-28s ERROR %s' % (idx, name, e))
                continue
            fails = [r for r in results if r[0] == 'FAIL']
            warns = [r for r in results if r[0] == 'WARN']
            got = {
                'icon_fail': sum(1 for r in fails if r[1] == '图标'),
                'entry_fail': sum(1 for r in fails if r[1] == '转场页'),
                'motion_fail': sum(1 for r in fails if r[1] in ('转场时长', '过渡')),
                'hotspot_warn': sum(1 for r in warns if r[1] == '热区'),
                'contrast_warn': sum(1 for r in warns if r[1] == '对比度'),
                'longpress_warn': sum(1 for r in warns if r[1] == '长按'),
                'accent_ink_fail': sum(1 for r in fails if r[1] == '文字色'),
                'overlay_text_fail': sum(1 for r in fails if r[1] == '浮层文字'),
                'dark_const_fail': sum(1 for r in fails if r[1] == '皮肤常量'),
                'hardcoded_bg_fail': sum(1 for r in fails if r[1] == 'rule20'),
                'badge_ring_fail': sum(1 for r in fails if r[1] == '徽标环'),
                'glass_outlet_fail': sum(1 for r in fails if r[1] == '玻璃出口'),
                'pilltext_warn': sum(1 for r in warns if r[1] == '药丸字'),
                'fullscreen_fail': sum(1 for r in fails if r[1] == '全屏动效'),
            }
            ok = all(got.get(k, 0) == v for k, v in expect.items())
            passed += 1 if ok else 0
            print('SELFTEST %d %-28s %s  %s'
                  % (idx, name, 'PASS' if ok else 'FAIL', got))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    total = len(SELFTEST_CASES)
    print('SELFTEST %d/%d' % (passed, total))
    return 0 if passed == total else 1


USAGE = """用法: python check-ui-compliance.py [--strict] [--selftest] [repo_root]

规则：
  1-7  图标实际渲染尺寸 / @Entry 转场 / duration 字面量 / .transition 动画 /
       已知低对比度色 / 44vp 热区 / LongPress 反馈（详见文件顶部 docstring）
  8-15 design/18 §4：色值与字号字面量 / 玻璃 / 裸 Slider / shadow / duration /
       基线计数 / 未使用导入（由 verify-release.sh 接入）
  16   文字级/描边级琥珀只用 DARK.accentInk（覆盖三元、数组、多行、对话框选项、
       .border 6 行窗口）；DARK.bgBase 不得压在 accent / pillFill 上
  17   theme/palettes.ets 四套皮肤 26 字段齐全（overlayText/Dim 非空），六组对比度 >= 4.5
  18   pages/ components/ services/ 禁止模块级 `const X = DARK.y`（会冻结皮肤）
  19   DARK.text* 压在 DARK.overlay 上（同一元素链；不查随皮肤的 glassFillColor('overlay')）
  20   写死深色底（rgba(11,11,12,*) / #66000000 / #5C000000 / rgba(18,18,20,*)）
       且未标 // token-exempt（应改 DARK.overlay / bgRaised）
  21   18vp 徽标环：theme/glass.ets#BADGE_RING_ALPHA（源码读）合成后，四皮肤 ×
       bgBase/bgSurface/bgRaised 共 12 组「环 vs 页面底」>= 2.0。门槛 2.0 低于
       design/18 的 3:1，属明确接受的取舍；本规则只防 alpha 回退

退出码：0 = PASS；1 = FAIL（--strict 下 WARN 也算 FAIL）；2 = 用法/自身错误。"""


def main(argv):
    args = [a for a in argv[1:]]
    if '--help' in args or '-h' in args:
        print(USAGE)
        return 0
    if '--selftest' in args:
        return selftest()
    strict = '--strict' in args
    args = [a for a in args if a not in ('--strict', '--selftest')]
    if any(a.startswith('-') for a in args):
        print(USAGE, file=sys.stderr)
        return 2
    root = args[0] if args else os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
    try:
        results, n_files = analyze(root)
    except Exception as e:
        print('自检脚本自身错误: %s' % e, file=sys.stderr)
        return 2
    print('扫描 %d 个 .ets（%s）' % (n_files, os.path.join(root, SCAN_REL)))
    return report(results, strict)


if __name__ == '__main__':
    sys.exit(main(sys.argv))
