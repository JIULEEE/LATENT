/**
 * 做什么：市场 › 配方页签的文件与数据操作（导入 / 导出 / 分享 / 官方转存 / 重命名 / 删除）。
 * 依赖谁：services/presetService、services/shareService、model/preset、model/marketModel。
 * 被谁用：pages/S7Market.ets、components/MarketPresetView.ets。
 */
import { common } from '@kit.AbilityKit';
import { uniformTypeDescriptor as utd } from '@kit.ArkData';
import { fileUri, picker } from '@kit.CoreFileKit';
import { PresetMeta, shareFileName } from '../model/preset';
import { PresetCard } from '../model/marketModel';
import { presetService } from './presetService';
import { shareImage } from './shareService';

/** m14：按扩展名取真实 UTD；系统不认识 `.latentpreset` 时回落到通用文件类型。 */
export function presetShareUtd(): string {
  try {
    return utd.getUniformDataTypeByFilenameExtension('.latentpreset',
      utd.UniformDataType.FILE);
  } catch (error) {
    return utd.UniformDataType.FILE;
  }
}

/** 用系统文件选择器导入 `.latentpreset` / `.json`，取消返回 null。 */
export async function importPresetWithPicker(
  context: common.UIAbilityContext
): Promise<PresetMeta | null> {
  const options = new picker.DocumentSelectOptions();
  options.maxSelectNumber = 1;
  options.fileSuffixFilters = ['.latentpreset', '.json'];
  const uris = await new picker.DocumentViewPicker(context).select(options);
  if (uris === undefined || uris === null || uris.length === 0) return null;
  return await presetService().importFromUri(context, uris[0]);
}

/** 用系统文件选择器保存 `.latentpreset`，取消返回 false。 */
export async function exportPresetWithPicker(
  context: common.UIAbilityContext,
  card: PresetCard
): Promise<boolean> {
  const options = new picker.DocumentSaveOptions();
  // m1：统一走 shareFileName（非法字符替换 + PRESET_NAME_MAX 截断）。
  options.newFileNames = [shareFileName(card.name)];
  const uris = await new picker.DocumentViewPicker(context).save(options);
  if (uris === undefined || uris === null || uris.length === 0) return false;
  if (card.official) {
    await presetService().exportBodyToFile(context, card.name, card.body, uris[0]);
  } else {
    await presetService().exportToFile(context, card.key, uris[0]);
  }
  return true;
}

/** 通过系统分享面板发送配方文件。 */
export async function sharePresetCard(
  context: common.UIAbilityContext,
  card: PresetCard
): Promise<void> {
  const path = card.official
    ? await presetService().fileForBodyShare(context, card.name, card.body)
    : await presetService().fileForShare(context, card.key);
  await shareImage(
    context,
    fileUri.getUriFromPath(path),
    shareFileName(card.name),
    presetShareUtd()
  );
}

/** 官方 → 我的（正文深拷贝 + 名字去重），返回新配方元信息。 */
export async function copyOfficialToMine(
  context: common.UIAbilityContext,
  card: PresetCard,
  thumbPath: string
): Promise<PresetMeta> {
  return await presetService().saveFromOfficial(
    context,
    card.name,
    card.body,
    thumbPath.length > 0 ? thumbPath : undefined
  );
}

/** 重命名用户配方。 */
export async function renamePresetById(
  context: common.UIAbilityContext,
  id: string,
  name: string
): Promise<PresetMeta> {
  return await presetService().rename(context, id, name);
}

/** 删除用户配方。 */
export async function deletePresetById(
  context: common.UIAbilityContext,
  id: string
): Promise<void> {
  await presetService().remove(context, id);
}
