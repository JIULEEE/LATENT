/**
 * 做什么：读取并缓存官方配方（`rawfile/presets/official.json`），只读，不落盘。
 * 依赖谁：@kit.AbilityKit（context）、@kit.ArkTS（UTF-8 解码）、model/officialPresets（解析内核）。
 * 被谁用：`pages/S7Market.ets`（配方页签）、`components/PresetSheet.ets`（编辑器配方库）。
 *
 * 语义：
 * - 同步读 rawfile（< 16 KB），首次调用后进程内缓存；文件坏了返回空数组并打 error，
 *   市场只显示「我的配方」，不阻塞页面。
 * - 官方配方**永不**写进 `presetService`；用户点「加入我的配方」时由调用方复制。
 */
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { OfficialPreset, parseOfficialPresets } from '../model/officialPresets';

const RAWFILE = 'presets/official.json';
const TAG = '[OFFICIAL_PRESET]';

let cache: OfficialPreset[] | null = null;
let failed = false;

/** 官方配方列表（只读引用，调用方不得修改 body）。 */
export function officialPresets(context: common.UIAbilityContext): OfficialPreset[] {
  if (cache !== null) return cache;
  if (failed) return [];
  try {
    const raw = context.resourceManager.getRawFileContentSync(RAWFILE);
    const bytes = new Uint8Array(raw.buffer.slice(raw.byteOffset, raw.byteOffset + raw.byteLength));
    const text = new util.TextDecoder('utf-8').decodeToString(bytes);
    const list = parseOfficialPresets(text);
    if (list.length === 0) {
      failed = true;
      console.error(`${TAG} empty or invalid ${RAWFILE}`);
      return [];
    }
    cache = list;
    return cache;
  } catch (error) {
    failed = true;
    console.error(`${TAG} read ${RAWFILE} FAILED ${(error as Error).message}`);
    return [];
  }
}
