#!/usr/bin/env python3
"""把 `设计文档` 生成成 ArkTS 数据模块。

为什么要有这一步：市场页的 44 条文案是**内容**不是逻辑。手抄进 `.ets` 有两个坏处——
改文案要改两处、抄错一个字没人发现。这里让 JSON 当唯一真源，
生成 `app/entry/src/main/ets/model/marketData.ets`，并由
`engine-ohos/scripts/check-market-data.py` 保证 id 与材料表一致。

用法：
  python engine-ohos/scripts/gen-market-data.py          # 生成 / 覆盖
  python engine-ohos/scripts/gen-market-data.py --check   # 只校验是否与 JSON 同步（CI 用）
"""
import io
import io
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
SRC = ROOT / 'design' / '10-材料市场-数据.json'
OUT = ROOT / 'app' / 'entry' / 'src' / 'main' / 'ets' / 'model' / 'marketData.ets'

HEADER = '''/**
 * 做什么：材料市场的全部文案（28 支胶片 / 7 种相纸 / 10 个边框）。
 *
 * ★ 本文件由 `engine-ohos/scripts/gen-market-data.py` 从
 *   `设计文档` 生成，**不要手改**：改文案去改 JSON 再重新生成。
 *   真源之所以是 JSON：设计稿 `<设计文档>` 读的是同一份数据，
 *   设计稿和 App 里看到的是同一句话。
 *
 * 依赖谁：无（纯数据）。
 * 被谁用：pages/S7Market.ets、services/marketConfig.ets。
 */

export interface MarketFilm {
  id: string;
  brand: string;
  name: string;
  group: string;
  meta: string;
  desc: string;
  available: boolean;
}

export interface MarketPaper {
  id: string;
  brand: string;
  name: string;
  group: string;
  /** 稳定类别键：`color` / `bw`。页面不要用中文 group 判黑白。 */
  groupKey: string;
  meta: string;
  desc: string;
  available: boolean;
}

export interface MarketFrame {
  id: string;
  name: string;
  group: string;
  meta: string;
  desc: string;
  ratio: number;
}
'''


def q(text):
    """TS 字符串字面量：JSON 的转义规则与 TS 相同，直接用 json.dumps 更稳。"""
    return json.dumps(text, ensure_ascii=False)


def emit(films, papers, frames):
    lines = [HEADER]
    lines.append('export const MARKET_FILMS: MarketFilm[] = [')
    for f in films:
        lines.append(
            '  {\n'
            f'    id: {q(f["id"])}, brand: {q(f["brand"])}, name: {q(f["name"])},\n'
            f'    group: {q(f["group"])}, meta: {q(f["meta"])},\n'
            f'    desc: {q(f["desc"])}, available: {"true" if f.get("available") else "false"}\n'
            '  },')
    lines.append('];\n')

    lines.append('export const MARKET_PAPERS: MarketPaper[] = [')
    for p in papers:
        paper_group_key = 'bw' if '黑白' in p['group'] else 'color'
        lines.append(
            '  {\n'
            f'    id: {q(p["id"])}, brand: {q(p["brand"])}, name: {q(p["name"])},\n'
            f'    group: {q(p["group"])}, groupKey: {q(paper_group_key)},\n'
            f'    meta: {q(p["meta"])},\n'
            f'    desc: {q(p["desc"])}, available: {"true" if p.get("available") else "false"}\n'
            '  },')
    lines.append('];\n')

    lines.append('export const MARKET_FRAMES: MarketFrame[] = [')
    for fr in frames:
        lines.append(
            '  {\n'
            f'    id: {q(fr["id"])}, name: {q(fr["name"])}, group: {q(fr["group"])},\n'
            f'    meta: {q(fr["meta"])}, desc: {q(fr["desc"])}, ratio: {fr["ratio"]}\n'
            '  },')
    lines.append('];\n')

    lines.append('''/** 按 id 找一条市场文案；找不到返回 null（调用方自己降级，不抛异常）。 */
export function findMarketFilm(id: string): MarketFilm | null {
  for (let i = 0; i < MARKET_FILMS.length; i++) {
    if (MARKET_FILMS[i].id === id) return MARKET_FILMS[i];
  }
  return null;
}

export function findMarketPaper(id: string): MarketPaper | null {
  for (let i = 0; i < MARKET_PAPERS.length; i++) {
    if (MARKET_PAPERS[i].id === id) return MARKET_PAPERS[i];
  }
  return null;
}

export function findMarketFrame(id: string): MarketFrame | null {
  for (let i = 0; i < MARKET_FRAMES.length; i++) {
    if (MARKET_FRAMES[i].id === id) return MARKET_FRAMES[i];
  }
  return null;
}
''')
    return '\n'.join(lines)


def main():
    check = '--check' in sys.argv
    data = json.loads(SRC.read_text(encoding='utf-8'))
    text = emit(data['films'], data['papers'], data['frames'])
    if check:
        if not OUT.exists() or OUT.read_text(encoding='utf-8') != text:
            print(f'ERROR: {OUT} 与 {SRC.name} 不同步，请运行 gen-market-data.py')
            return 1
        print('RESULT: PASS（marketData.ets 与设计稿 JSON 同步）')
        return 0
    with io.open(OUT, 'w', encoding='utf-8', newline='\n') as fh:
        fh.write(text)
    print(f'wrote {OUT.relative_to(ROOT)} '
          f'({len(data["films"])} films / {len(data["papers"])} papers / {len(data["frames"])} frames)')
    return 0


if __name__ == '__main__':
    sys.exit(main())
