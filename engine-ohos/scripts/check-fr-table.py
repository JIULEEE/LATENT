#!/usr/bin/env python3
"""做什么：校验 `设计文档` 里写的「实现位置」是否真的存在。

为什么：这张表是 PRD ↔ 代码 ↔ 验证的枢纽，但它靠手写维护。
        2026-11-04 一次自查就发现两处腐化——FR-37 撞号（两行同号不同义）、
        FR-37 还写着 `DECK_PARAMS_FIXED = 196`（v0.9.8 已换成 `deckTotal`）。
        编译器不会管文档，所以让脚本管。

怎么判：只看「实现位置」列里反引号包起来、以 `.ets` / `.test.mjs` 结尾的 token。
        - 文件必须存在（允许只写尾部路径片段，如 `components/PrintSlider.ets`）
        - 带 `#func` 的，文件里必须出现 `func(`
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
]

def index_files():
    idx = {}
    for base in SCAN_DIRS:
        for dirpath, _dirs, files in os.walk(base):
            for name in files:
                if not (name.endswith('.ets') or name.endswith('.test.mjs')):
                    continue
                full = os.path.join(dirpath, name)
                rel = os.path.relpath(full, base).replace(os.sep, '/')
                idx.setdefault(name, []).append((rel, full))
    return idx

def main():
    if not os.path.exists(TABLE):
        print(f'FAIL 找不到 {TABLE}')
        return 1
    index = index_files()
    text = open(TABLE, encoding='utf-8').read()

    checked = 0
    bad = []
    for line in text.splitlines():
        if not line.startswith('| FR-'):
            continue
        cells = [c.strip() for c in line.strip().strip('|').split('|')]
        if len(cells) < 3:
            continue
        fr = cells[0]
        impl = cells[2]
        for token in re.findall(r'`([^`]+)`', impl):
            token = token.strip()
            if not (token.endswith('.ets') or token.endswith('.test.mjs')):
                continue
            if '…' in token or ' ' in token:
                continue
            path, _, func = token.partition('#')
            frag = path.replace(os.sep, '/').lstrip('./')
            base = frag.split('/')[-1]
            hits = index.get(base, [])
            if '/' in frag:
                hits = [h for h in hits if h[0].endswith(frag)]
            checked += 1
            if not hits:
                bad.append(f'{fr}: 文件不存在 `{token}`')
                continue
            if func:
                found = False
                for _rel, full in hits:
                    src = open(full, encoding='utf-8', errors='ignore').read()
                    if re.search(r'\b' + re.escape(func) + r'\s*\(', src):
                        found = True
                        break
                if not found:
                    bad.append(f'{fr}: `{path}` 里找不到 `{func}(`')

    print(f'  FR 表实现位置：检查 {checked} 个引用，问题 {len(bad)} 个')
    for b in bad:
        print(f'       {b}')
    return 1 if bad else 0

if __name__ == '__main__':
    sys.exit(main())
