#!/usr/bin/env python3
"""市场文案数据门禁：设计文档 的 id 必须与代码里的真源完全一致。

为什么要它：市场页的介绍文案是**数据**不是代码，一旦 id 写错（拼错、自造、
删了某个材料忘了改），开发时就会静默丢条目、或者列表里出现点不开的卡片。
这里把「设计稿的 JSON」和「ArkTS 里的材料表」做一次集合比对。

用法：python engine-ohos/scripts/check-market-data.py .
退出码：0 = 一致；1 = 有差异。
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(sys.argv[1] if len(sys.argv) > 1 else '.').resolve()
DATA = ROOT / 'design' / '10-材料市场-数据.json'
MATERIALS = ROOT / 'app' / 'entry' / 'src' / 'main' / 'ets' / 'model' / 'materials.ets'
FRAMES = ROOT / 'app' / 'entry' / 'src' / 'main' / 'ets' / 'model' / 'frameParams.ets'

ID_RE = r"id: '([a-z0-9_]+)'"


def ids_in(text):
    return set(re.findall(ID_RE, text))


def block(text, start, end):
    """截取 start 之后、end 之前的片段；找不到就报错，绝不静默返回空。"""
    i = text.find(start)
    if i < 0:
        raise SystemExit(f'ERROR: 找不到起点 {start!r}')
    j = text.find(end, i + 1)
    if j < 0:
        raise SystemExit(f'ERROR: 找不到终点 {end!r}')
    return text[i:j]


def main():
    problems = []
    materials = MATERIALS.read_text(encoding='utf-8')
    frames = FRAMES.read_text(encoding='utf-8')

    # 胶片与相纸在同一个文件里，按数组声明切块再各自取 id。
    film_ids = ids_in(block(materials, 'export const MVP_FILMS', 'export const MVP_PAPERS'))
    paper_ids = ids_in(block(materials, 'export const MVP_PAPERS', 'export function findFilm'))
    frame_ids = ids_in(frames)

    if not DATA.exists():
        print(f'ERROR: 缺少 {DATA}')
        return 1
    data = json.loads(DATA.read_text(encoding='utf-8'))

    for key, truth in (('films', film_ids), ('papers', paper_ids), ('frames', frame_ids)):
        items = data.get(key) or []
        got = {i.get('id') for i in items}
        missing = truth - got
        extra = got - truth
        if missing:
            problems.append(f'{key}: 数据里缺少 {len(missing)} 个 → {sorted(missing)}')
        if extra:
            problems.append(f'{key}: 数据里有代码中不存在的 id → {sorted(extra)}')
        empty = [i.get('id') for i in items
                 if not (i.get('meta') or '').strip() or not (i.get('desc') or '').strip()]
        if empty:
            problems.append(f'{key}: 元信息或介绍为空 → {empty}')
        print(f'{key}: 数据 {len(got)} / 代码 {len(truth)}')

    if problems:
        for p in problems:
            print(f'ERROR: {p}')
        return 1
    print('RESULT: PASS（市场文案与材料表逐条对齐）')
    return 0


if __name__ == '__main__':
    sys.exit(main())
