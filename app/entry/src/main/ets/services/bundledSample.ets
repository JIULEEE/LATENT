/**
 * 做什么：把内置样张（CC0，`rawfile/sample/default_scene.jpg`）落到 filesDir，并写成
 *         「外部入口待处理图片」，交给首页现有的 `consumePendingImage → importExternalBatch
 *         → createFrom → openEditor` 链路。三条入口（设置 › 关于、首页空态、编辑器失败态）
 *         共用这一个 helper，不再各自复制一份写盘代码。
 * 依赖谁：@kit.AbilityKit（common）、@kit.CoreFileKit（fileIo）、services/imageService（SAMPLE_RAWFILE）。
 * 被谁用：pages/AboutDetailPage（诊断入口）、pages/S1Home（空态「用示例照片试试」）、
 *         pages/S2Editor（失败态「载入示例照片」）。
 *
 * 为什么绕 filesDir：外部入口链路只接受 uri；样张在 rawfile 里没有可被 `stageIncoming`
 * 直接读取的路径，先落一份实体文件，顺便把「外部图片进入应用」整条链路跑一遍。
 * 版权：CC0 1.0，可商用、免署名；来源核对见 `rawfile/sample/LICENSE.txt` 与
 * 《86-内置样张与版权》。
 */
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { SAMPLE_RAWFILE } from './imageService';

/** 待处理图片在 AppStorage 里的键，与 EntryAbility / S1Home 同一口径。 */
const KEY_PENDING_IMAGE_URI = 'pendingImageUri';
const KEY_PENDING_IMAGE_SOURCE = 'pendingImageSource';

/**
 * 落盘样张并登记为待导入图片，返回落盘后的绝对路径。
 * @param context UIAbilityContext（`getContext(this)`）
 * @param targetName filesDir 下的文件名；不同入口用不同名字，避免互相覆盖正在读的副本
 */
export function stageBundledSample(context: common.UIAbilityContext,
  targetName: string = 'bundled-sample.jpg'): string {
  const raw = context.resourceManager.getRawFileContentSync(SAMPLE_RAWFILE);
  const path = `${context.filesDir}/${targetName}`;
  const file = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
  try {
    // m10：ArkTS 的 Uint8Array 可能带 offset，必须按视图切片，不能整块 buffer 写。
    fs.writeSync(file.fd,
      raw.buffer.slice(raw.byteOffset, raw.byteOffset + raw.byteLength) as ArrayBuffer);
  } finally {
    fs.closeSync(file);
  }
  AppStorage.setOrCreate(KEY_PENDING_IMAGE_URI, `file://${path}`);
  AppStorage.setOrCreate(KEY_PENDING_IMAGE_SOURCE, 'open');
  return path;
}
