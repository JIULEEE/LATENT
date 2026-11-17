#!/usr/bin/env python3
"""做什么：校验 `设计文档` 里写的「实现位置」是否真的存在。

为什么：这张表是 PRD ↔ 代码 ↔ 验证的枢纽，但它靠手写维护。
        2026-11-04 一次自查就发现两处腐化——FR-37 撞号（两行同号不同义）、
        FR-37 还写着 `DECK_PARAMS_FIXED = 196`（v0.9.8 已换成 `deckTotal`）。
        编译器不会管文档，所以让脚本管。

怎么判：只看「实现位置」列里反引号包起来的 token，支持四种写法
        （v0.59.9 之前只认第一种，导致 62% 的引用从未被检查）：

          1. `pages/S1Home.ets`                       文件存在即可
          2. `viewmodels/EditorVM.ets#exportJpeg`     文件里必须出现该标识符
          3. `pages/S2Editor.ets:2017` / `:135-148`  行号必须在文件范围内
          4. `theme/glass.ets#a/b/c`                  `/` 是**符号分隔符**，三个都要在
             `components/GlassTopBar.ets#glassBarInset()`        带括号的去掉参数表再查
             `model/glass.ets#EDITOR.materialDeckH`              成员表达式只查末段

        跳过：
          - 含 `…` 或空格的（明显是省略/说明）
          - 被 `~~删除线~~` 包住的：表里用它标记「已移除的功能」，引用当然找不到。
            删线内的 token 一律不检查——这正是 v0.59.5 移除 FR-197 后的写法。

        **`#` 后的符号按「此处出现」判定，不按「此处定义」判定。**
        因为 FR 表的「实现位置」列混用两种语义（`GlassTopBar.ets#glassBarInset`
        指定义，`S2Editor.ets#statsButton` 指调用点），按定义判定会制造大量误报。
        这条口径的代价：函数被改名后，若旧名在新位置仍以任何形式出现，检查会漏。
"""
import os
import re
import sys
try:
    sys.stdout.reconfigure(encoding='utf-8')
except Exception:
    pass

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
TABLE = os.path.join(ROOT, 'doc', '05-开发文档', '45-FR实现对照表.md')
SCAN_DIRS = [
    os.path.join(ROOT, 'app', 'entry', 'src', 'main', 'ets'),
    os.path.join(ROOT, 'engine-ohos', 'tests'),
    # v0.59.10：原生源码也要能被查（FR 表的「实现位置」列已出现 .cpp/.h）
    os.path.join(ROOT, 'app', 'entry', 'src', 'main', 'cpp'),
    os.path.join(ROOT, 'engine-ohos', 'upstream', 'engine', 'src'),
    os.path.join(ROOT, 'engine-ohos', 'upstream', 'engine', 'include'),
]

# 表里「实现位置」列用 `~~...~~` 标记已删除的引用（GitHub 删除线）。
# 删线内的 token 不检查：它们按定义就指向不存在的代码。
STRIKE_RE = re.compile(r'~~(.+?)~~')

# 路径尾部可带行号：`:2017` / `:135-148` / `:415,596`（多段用逗号）
TOKEN_RE = re.compile(r'`([^`]+)`')
# 可检查的源码类型。v0.59.10 扩展：原先只认 `.ets` / `.test.mjs`，原生
# `.cpp/.h/.hpp` token 会整条**静默跳过**——与 v0.59.9 修的「62% 从未被检查」
# 是同一类洞（FR-219 的引擎引用一写进来就撞上）。
SOURCE_EXTS = ('.ets', '.test.mjs', '.cpp', '.hpp', '.h')
PATH_LINE_RE = re.compile(r'^(.*?\.(?:test\.mjs|ets|cpp|hpp|h))(?::([\d,\-]+))?$')


def index_files():
    """{文件名: [(相对路径, 绝对路径)]}。相对路径用于尾部片段匹配。"""
    idx = {}
    for base in SCAN_DIRS:
        for dirpath, _dirs, files in os.walk(base):
            for name in files:
                if not name.endswith(SOURCE_EXTS):
                    continue
                full = os.path.join(dirpath, name)
                rel = os.path.relpath(full, base).replace(os.sep, '/')
                idx.setdefault(name, []).append((rel, full))
    return idx


def resolve(index, path):
    """按尾部片段找文件。表里可能写全路径，也可能只写 `components/X.ets`。"""
    frag = path.replace(os.sep, '/').lstrip('./')
    base = frag.split('/')[-1]
    hits = index.get(base, [])
    if '/' in frag:
        # 双向后缀：表写全路径、索引存相对路径，两个方向都可能
        hits = [h for h in hits if h[0].endswith(frag) or frag.endswith(h[0])]
    return hits


def split_symbols(frag):
    """`a/b/c` → ['a','b','c']；去掉每个符号的尾部行号与参数表。

    注意 `/` 是**符号分隔符**，不是路径分隔符 —— `theme/glass.ets#a/b/c` 的
    `#` 之后三个名字都指同一个文件里的符号。
    """
    out = []
    for s in frag.split('/'):
        s = re.sub(r':[\d,\-]+$', '', s)      # 尾部行号（GlassKind:12）
        s = re.sub(r'\(.*\)$', '', s)         # 参数表（glassBarInset('x')）
        s = s.strip().lstrip('#')
        if s:
            out.append(s)
    return out


def line_numbers(spec):
    """`:135-148` / `:2017` / `:415,596` → 需要检查的行号列表。"""
    nums = []
    for part in spec.split(','):
        part = part.strip()
        if not part:
            continue
        if '-' in part:
            lo, _, hi = part.partition('-')
            try:
                nums.append((int(lo), int(hi)))
            except ValueError:
                return None
        else:
            try:
                n = int(part)
                nums.append((n, n))
            except ValueError:
                return None
    return nums


def check_table(table_text, index):
    """校验一份 FR 表文本，返回 (检查数, [问题...])。

    抽成纯函数是为了 --selftest 能在内存里造表，不必写临时仓库。
    """
    checked = 0
    bad = []
    for line in table_text.splitlines():
        if not line.startswith('| FR-'):
            continue
        cells = [c.strip() for c in line.strip().strip('|').split('|')]
        if len(cells) < 3:
            continue
        fr = cells[0]
        impl = cells[2]

        # 先把删线段整段抹掉，再从中提取 token。两种写法都要处理：
        #   ``~~`pages/X.ets#old`~~``（反引号在删线内）→ 整段消失
        #   `` `~~X.ets~~` ``（反引号在外）→ 抹成空串，被 .ets 过滤掉
        checkable = STRIKE_RE.sub(' ', impl)

        for token in TOKEN_RE.findall(checkable):
            token = token.strip()
            if '…' in token or ' ' in token:
                continue
            # 只检查源码 token（.ets / .test.mjs / .cpp / .hpp / .h）；`#` 后是符号，
            # 不能被当成扩展名的一部分。
            head = token.split('#', 1)[0].split(':', 1)[0]
            if not head.endswith(SOURCE_EXTS):
                continue

            # 拆 `path[:行号][#符号/符号]`
            path_part = token
            frag = ''
            if '#' in path_part:
                path_part, _, frag = path_part.partition('#')
            m = PATH_LINE_RE.match(path_part)
            if not m:
                continue          # 不是可识别的文件 token（如纯注释）
            path, linespec = m.group(1), m.group(2)

            checked += 1
            hits = resolve(index, path)
            if not hits:
                bad.append(f'{fr}: 文件不存在 `{token}`')
                continue

            syms = split_symbols(frag) if frag else []
            want_lines = line_numbers(linespec) if linespec else None
            if not syms and not want_lines:
                continue

            ok_any = False
            detail = ''
            for _rel, full in hits:
                try:
                    src = open(full, encoding='utf-8', errors='ignore').read()
                except OSError:
                    continue
                # 符号：全部都要出现（`#a/b/c` 是「三个都在」）
                if syms:
                    missing = [s for s in syms
                               if not re.search(r'\b' + re.escape(s.split('.')[-1]) + r'\b', src)]
                    if missing:
                        detail = '找不到 ' + '/'.join(missing)
                        continue
                # 行号：必须在文件范围内
                if want_lines:
                    nl = src.count('\n') + 1
                    over = [(a, b) for a, b in want_lines if b > nl]
                    if over:
                        detail = '行号超出（文件 %d 行）: %s' % (
                            nl, ','.join('%d-%d' % ab for ab in over))
                        continue
                ok_any = True
                break

            if not ok_any:
                bad.append(f'{fr}: `{path}` {detail}')
    return checked, bad


# ---------------------------------------------------------------- 自检
#
# 为什么要有：这个脚本本身修过一次「62% 的引用从未被检查」的洞
# （v0.59.9 之前 token 必须以 .ets 结尾，`file.ets#func` / `file.ets:12` 全被跳过）。
# 没有自检的话，下一个人改正则很容易把洞改回去而不自知。

SELFTEST_FILES = {
    'pages/Good.ets': 'export function goodFunc(): void {}\nconst SOME_CONST = 1;\n',
    'pages/Long.ets': '\n' * 199,            # 200 行
    'components/Wrap.ets': 'export function wrapped(): void {}\n',
    'native/Good.cpp': 'void goodFunc() {}\nconst int NATIVE_CONST = 1;\n',
    'native/Good.h': 'int goodHeader;\n',
}

SELFTEST_CASES = [
    # (名字, 表内容, 期望检查数, 期望问题数)
    ('file_only_ok', '| FR-1 | x | `pages/Good.ets` | v |\n', 1, 0),
    ('file_missing', '| FR-2 | x | `pages/Nope.ets` | v |\n', 1, 1),
    # v0.59.9 的核心修复：这三种写法以前**一次都没被检查**
    ('func_form_ok', '| FR-3 | x | `pages/Good.ets#goodFunc` | v |\n', 1, 0),
    ('func_form_missing', '| FR-4 | x | `pages/Good.ets#ghostFunc` | v |\n', 1, 1),
    ('line_form_ok', '| FR-5 | x | `pages/Long.ets:150` | v |\n', 1, 0),
    ('line_form_over', '| FR-6 | x | `pages/Long.ets:999` | v |\n', 1, 1),
    ('line_range_ok', '| FR-7 | x | `pages/Long.ets:100-150` | v |\n', 1, 0),
    # `/` 是符号分隔符，不是路径分隔符：三个都要在
    ('multi_symbol_ok', '| FR-8 | x | `pages/Good.ets#goodFunc/SOME_CONST` | v |\n', 1, 0),
    ('multi_symbol_missing', '| FR-9 | x | `pages/Good.ets#goodFunc/ghostConst` | v |\n', 1, 1),
    # 带参数表的函数：去掉 `()` 再查
    ('paren_func_ok', '| FR-10 | x | `components/Wrap.ets#wrapped()` | v |\n', 1, 0),
    # 删线标记「已移除」：不检查，也不计入
    ('strike_skipped', '| FR-11 | x | ~~`pages/Nope.ets#gone`~~ | v |\n', 0, 0),
    ('strike_then_live', '| FR-12 | x | ~~`pages/Nope.ets#gone`~~、`pages/Good.ets#goodFunc` | v |\n', 1, 0),
    # 省略号 / 空格：跳过
    ('ellipsis_skipped', '| FR-13 | x | `pages/Good.ets#a…` | v |\n', 0, 0),
    # v0.59.10：原生源码 token（.cpp/.h/.hpp）必须被检查，不许再静默跳过
    ('cpp_func_ok', '| FR-20 | x | `native/Good.cpp#goodFunc` | v |\n', 1, 0),
    ('cpp_func_missing', '| FR-21 | x | `native/Good.cpp#ghostFunc` | v |\n', 1, 1),
    ('cpp_multi_symbol_ok', '| FR-22 | x | `native/Good.cpp#goodFunc/NATIVE_CONST` | v |\n', 1, 0),
    ('h_file_ok', '| FR-23 | x | `native/Good.h` | v |\n', 1, 0),
    ('h_file_missing', '| FR-24 | x | `native/Nope.h` | v |\n', 1, 1),
]


def selftest():
    import tempfile
    import shutil
    tmp = tempfile.mkdtemp(prefix='spk_frtbl_')
    try:
        for rel, body in SELFTEST_FILES.items():
            full = os.path.join(tmp, rel)
            os.makedirs(os.path.dirname(full), exist_ok=True)
            with open(full, 'w', encoding='utf-8') as f:
                f.write(body)
        # 用临时目录建索引（与 main() 同一套逻辑，但根目录不同）
        idx = {}
        for dirpath, _dirs, files in os.walk(tmp):
            for name in files:
                if not name.endswith(SOURCE_EXTS):
                    continue
                full = os.path.join(dirpath, name)
                rel = os.path.relpath(full, tmp).replace(os.sep, '/')
                idx.setdefault(name, []).append((rel, full))
        passed = 0
        for name, table, want_checked, want_bad in SELFTEST_CASES:
            checked, bad = check_table(table, idx)
            ok = checked == want_checked and len(bad) == want_bad
            passed += 1 if ok else 0
            print('SELFTEST %-22s %s  checked=%d(期望 %d) bad=%d(期望 %d)%s'
                  % (name, 'PASS' if ok else 'FAIL',
                     checked, want_checked, len(bad), want_bad,
                     '' if ok else '  ' + '; '.join(bad)))
        print('SELFTEST %d/%d' % (passed, len(SELFTEST_CASES)))
        return 0 if passed == len(SELFTEST_CASES) else 1
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def main():
    if not os.path.exists(TABLE):
        print(f'FAIL 找不到 {TABLE}')
        return 1
    index = index_files()
    text = open(TABLE, encoding='utf-8').read()
    checked, bad = check_table(text, index)
    print(f'  FR 表实现位置：检查 {checked} 个引用，问题 {len(bad)} 个')
    for b in bad:
        print(f'       {b}')
    return 1 if bad else 0


if __name__ == '__main__':
    if '--selftest' in sys.argv[1:]:
        sys.exit(selftest())
    if '--help' in sys.argv[1:] or '-h' in sys.argv[1:]:
        print('用法: python check-fr-table.py [--selftest]')
        print('  校验 doc/05-开发文档/45-FR实现对照表.md 的「实现位置」列是否真的存在。')
        print('  退出码 0 = 通过；1 = 有问题；--selftest 只跑解析器自身的用例。')
        sys.exit(0)
    sys.exit(main())
