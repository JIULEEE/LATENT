/**
 * 做什么：把系统保存选择器的返回值翻译成三态结果。
 * 依赖谁：无（纯函数，Node 单测直接跑）。
 * 被谁用：services/saveDialog。
 *
 * 为什么单独拿出来：`DocumentViewPicker.save()` 的「取消」在不同机型上表现为
 * **返回空数组**或**抛异常**两种，业务代码只需要 `saved | canceled | failed`；
 * 判定规则放在这里，才能在不连设备的情况下用单测钉住「取消不得回退沙箱」。
 */

/** 保存落点：成功 / 用户取消 / 处理失败。 */
export type SaveOutcome = 'saved' | 'canceled' | 'failed';

/**
 * 只看 picker 的返回值：
 * - 拿到至少一个 uri → `saved`；
 * - 空数组 / undefined / null → `canceled`（用户取消，**不得**再退回应用沙箱）。
 *
 * 注意：picker **抛异常**由调用方直接判 `canceled`（规范要求），不经过这里。
 */
export function decideSaveOutcome(uris: string[] | null | undefined): 'saved' | 'canceled' {
  return uris !== null && uris !== undefined && uris.length > 0 ? 'saved' : 'canceled';
}

/** 多文件保存：返回的 uri 数必须与文件名数一致才算成功。 */
export function decideManySaveOutcome(uris: string[] | null | undefined,
  expected: number): 'saved' | 'canceled' | 'failed' {
  if (decideSaveOutcome(uris) === 'canceled') return 'canceled';
  return uris !== null && uris !== undefined && uris.length === expected ? 'saved' : 'failed';
}
