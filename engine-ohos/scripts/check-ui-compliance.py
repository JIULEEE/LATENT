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

注意：这是**静态启发式**，不是 ArkUI 编译器。它故意只报能给出 file:line 的确定项，
拿不准（相对尺寸、运行时表达式）不报 FAIL——宁可漏报也不制造噪音；真机 bounds 仍以
uitest dumpLayout 为准（AGENTS §1.1 验收方式）。
"""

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

MIN_ICON = 8.0
MIN_ICON_BOX = 16.0
MIN_HOTSPOT = 44.0
MIN_MOTION = 200.0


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
        check_hotspots(fname, lines, consts, results)
        check_longpress(fname, lines, results)
    return results, len(files)


def report(results, strict):
    order = {'FAIL': 0, 'WARN': 1, 'PASS': 2}
    # PASS 默认不刷屏；但 @Entry 清单必须完整列出（AGENTS §3 要求）
    shown = [r for r in results if r[0] != 'PASS' or r[1] == '转场页']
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

SELFTEST_CASES = [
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
]


def selftest():
    tmp = tempfile.mkdtemp(prefix='ui-compliance-selftest-')
    passed = 0
    try:
        for idx, (name, src, expect) in enumerate(SELFTEST_CASES, 1):
            root = os.path.join(tmp, 'case%d' % idx)
            page_dir = os.path.join(root, SCAN_REL, 'pages')
            os.makedirs(page_dir)
            with open(os.path.join(page_dir, name + '.ets'), 'w', encoding='utf-8') as f:
                f.write(src)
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


def main(argv):
    args = [a for a in argv[1:]]
    if '--selftest' in args:
        return selftest()
    strict = '--strict' in args
    args = [a for a in args if a not in ('--strict', '--selftest')]
    if any(a.startswith('-') for a in args):
        print('用法: python check-ui-compliance.py [--strict] [repo_root]', file=sys.stderr)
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
