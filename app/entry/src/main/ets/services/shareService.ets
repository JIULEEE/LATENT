/**
 * 做什么：M4 收尾——把导出成功的图交给系统分享面板（Share Kit）。
 * 依赖谁：@kit.ShareKit、@kit.ArkData（UTD）、@kit.BasicServicesKit（错误码）。
 * 被谁用：components/ExportPanel 的「分享」按钮。
 *
 * 语义：返回值只表达「面板是否成功弹出」。
 * - 成功弹出 → true；
 * - 用户取消（面板 dismiss / 取消类错误码）→ false，**不弹任何提示**；
 * - 真失败（参数、IPC、类型不支持）→ 打日志 + toast「分享失败」，仍返回 false。
 *
 * 分享不需要任何新权限：图库 uri 由系统在分享时给接收方临时读授权；
 * filesDir 副本用 fileUri 转成的 file:// uri 同样由系统临时授权。
 */
import { common } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor as utd } from '@kit.ArkData';

const DOMAIN = 0x0000;
const TAG = 'share';
/** 用户主动取消分享时系统可能回的错误码（面板 dismiss 是主路径，这里兜底）。 */
const CANCEL_CODES: number[] = [1400001];

/**
 * 弹出系统分享面板。
 *
 * @param context UIAbilityContext（`getContext(this) as common.UIAbilityContext`）
 * @param uri     图库 uri（`file://media/...`）或 filesDir 的 file uri
 * @param title   分享标题，面板上显示；用导出文件名
 * @param utdType 可选，默认 JPEG；FR-15 的 16bit TIFF / .cube 要传各自类型
 * @returns true = 面板已弹出；false = 用户取消或失败
 */
export async function shareImage(
  context: common.UIAbilityContext,
  uri: string,
  title: string,
  utdType: string = utd.UniformDataType.JPEG
): Promise<boolean> {
  if (uri.length === 0) {
    hilog.warn(DOMAIN, TAG, 'share: failed reason=empty uri');
    return false;
  }
  // SharedRecord.utd 是 string；UniformDataType.JPEG 的实际值就是 'general.jpeg'
  // （@ohos.data.uniformTypeDescriptor.d.ts:444），用枚举避免手写字符串。
  const record: systemShare.SharedRecord = {
    utd: utdType,
    uri: uri,
    title: title
  };
  const controller = new systemShare.ShareController(new systemShare.SharedData(record));
  // 取消的主信号是 dismiss 事件：show() 在面板弹出后就 resolve 了，
  // 用户关掉面板不会再让 Promise reject。
  let dismissed = false;
  const onDismiss = (): void => {
    dismissed = true;
    hilog.info(DOMAIN, TAG, 'share dismissed by user');
  };
  controller.on('dismiss', onDismiss);
  try {
    await controller.show(context, {
      selectionMode: systemShare.SelectionMode.SINGLE,
      previewMode: systemShare.SharePreviewMode.DETAIL
    });
    hilog.info(DOMAIN, TAG, `share shown uri=${uri}`);
    return true;
  } catch (error) {
    const code = errorCodeOf(error);
    if (dismissed || CANCEL_CODES.indexOf(code) >= 0) {
      hilog.info(DOMAIN, TAG, `share: canceled code=${code}`);
      return false;
    }
    hilog.error(DOMAIN, TAG, `share: failed reason=code ${code} error=${messageOf(error)}`);
    promptAction.showToast({ message: '分享失败' });
    return false;
  } finally {
    try {
      controller.off('dismiss', onDismiss);
    } catch (error) {
      // 面板已销毁时 off 可能报错，不影响分享结果
    }
  }
}

/**
 * 按导出文件名挑分享用的 UTD：
 * - `.tif/.tiff` → general.tiff（相册/看图软件能直接接）；
 * - `.cube` → general.plain-text（系统没有 LUT 类型，而 .cube 本身是纯文本，
 *   用 text 至少能让文件管理器/文本编辑器收下，不落到"不支持的类型"）。
 */
export function shareUtdFor(name: string): string {
  const lower = name.toLowerCase();
  if (lower.endsWith('.tif') || lower.endsWith('.tiff')) return utd.UniformDataType.TIFF;
  if (lower.endsWith('.cube')) return utd.UniformDataType.PLAIN_TEXT;
  return utd.UniformDataType.JPEG;
}

function errorCodeOf(error: Error): number {
  const code = (error as BusinessError).code;
  return typeof code === 'number' ? code : -1;
}

function messageOf(error: Error): string {
  return error instanceof Error ? error.message : `${error}`;
}
