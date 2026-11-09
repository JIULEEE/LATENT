/**
 * 做什么：官方内置配方（`rawfile/presets/official.json`）的纯数据模型 + 解析内核。
 * 依赖谁：`model/preset`（PresetBody / normalizePresetBody）、`model/materials`、`model/frameParams`。
 *         **不 import 任何 @kit**——本文件必须能在 Node 上直跑，`official.json` 的解析
 *         与字段合法性才能进单测（`engine-ohos/tests/arkts/preset_test.mjs`）。
 * 被谁用：`services/officialPresetService.ets`（读 rawfile → 这里解析）、S7Market / PresetSheet。
 *
 * 文件形状（与 PresetFile 不同：官方配方不是用户配方，没有 thumbPath / 时间戳）：
 *   [{ "id": "...", "name": "...", "desc": "...", "body": { ...PresetBody... } }, ...]
 * `body` 与 `PresetBody` 同构，缺字段由 `normalizePresetBody` 补默认值——和导入同一套宽松规则。
 */
import {
  PRESET_SCHEMA,
  normalizePresetBody,
  normalizePresetName
} from './preset.ts';
import type { PresetBody } from './preset.ts';
import { findFilm, findPaper } from './materials.ts';
import type { FilmStock, PaperStock } from './materials.ts';
import { FRAME_FORMATS, frameFormatOf } from './frameParams.ts';

/** 一条官方配方：只读，`body` 已补齐为可直接套用的完整 PresetBody。 */
export interface OfficialPreset {
  id: string;
  name: string;
  desc: string;
  body: PresetBody;
}

interface RawOfficialPreset {
  id?: string;
  name?: string;
  desc?: string;
  body?: PresetBody;
}

/** 官方配方的胶片名（查不到回 id，宁可显示原文也不显示空行）。 */
export function officialFilmName(preset: OfficialPreset): string {
  const film: FilmStock | null = findFilm(preset.body.filmId);
  return film !== null ? film.name : preset.body.filmId;
}

/** 官方配方的相纸名。 */
export function officialPaperName(preset: OfficialPreset): string {
  const paper: PaperStock | null = findPaper(preset.body.paperId);
  return paper !== null ? paper.name : preset.body.paperId;
}

/** 卡片一行 meta：`胶片 × 相纸`。 */
export function officialMeta(preset: OfficialPreset): string {
  return `${officialFilmName(preset)} × ${officialPaperName(preset)}`;
}

/** 详情里的片门名（半格配方要让人一眼看出不是 135 全画幅）。 */
export function officialFrameName(preset: OfficialPreset): string {
  const frame = preset.body.frame;
  const id = frame !== undefined && frame !== null ? frame.overscan_format : FRAME_FORMATS[0].id;
  return frameFormatOf(id).label;
}

/**
 * 解析官方配方文件。**永不抛**：坏条目跳过，整份坏掉返回空数组——
 * 官方数据缺失时市场只显示「我的配方」，不能让整页崩掉。
 */
export function parseOfficialPresets(text: string): OfficialPreset[] {
  let parsed: RawOfficialPreset[] | null = null;
  try {
    parsed = JSON.parse(text) as RawOfficialPreset[];
  } catch (error) {
    return [];
  }
  if (!Array.isArray(parsed)) return [];
  const out: OfficialPreset[] = [];
  for (let i = 0; i < parsed.length; i++) {
    const raw = parsed[i];
    if (raw === null || raw === undefined) continue;
    const id = typeof raw.id === 'string' ? raw.id.trim() : '';
    const name = normalizePresetName(typeof raw.name === 'string' ? raw.name : '');
    if (id.length === 0 || name.length === 0) continue;
    const body = normalizePresetBody(raw.body);
    body.schema = PRESET_SCHEMA;
    out.push({
      id: id,
      name: name,
      desc: typeof raw.desc === 'string' ? raw.desc.trim() : '',
      body: body
    });
  }
  return out;
}

/** 在官方表里按 id 找一条（查不到回 null）。 */
export function findOfficialPreset(list: OfficialPreset[], id: string): OfficialPreset | null {
  for (let i = 0; i < list.length; i++) {
    if (list[i].id === id) return list[i];
  }
  return null;
}
