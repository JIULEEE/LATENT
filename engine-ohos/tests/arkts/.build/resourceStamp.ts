/**
 * 做什么：引擎资源（filesDir/spk）的版本戳与「要不要重新解包」判定。纯函数，无 @kit import。
 * 依赖谁：无。
 * 被谁用：services/resourceService（同步 / 异步两条解包路径共用）、
 *         engine-ohos/tests/arkts/resourceStamp.test.mjs。
 *
 * 为什么戳里要带 versionCode 与 updateTime：旧戳只有 `versionName:文件数`，
 * 同版本号重装（开发包 / 覆盖安装改了 shader）时戳不变 → 沿用旧 SPIR-V 配新 .so
 * （AGENTS §4「全图暗红」）。`updateTime` 每次安装都会变，所以任何一次装包都会重新解包。
 */

/** 解包中间文件的后缀：先写 `<目标>.<tag>.tmp` 再 rename，绝不截断正被 mmap 的目标文件。 */
export const RESOURCE_TMP_SUFFIX = '.tmp';

export function resourceStamp(versionName: string, versionCode: number, updateTime: number,
  fileCount: number): string {
  return `${versionName}:${versionCode}:${updateTime}:${fileCount}`;
}

/** 标记缺失 / 与当前戳不同（含旧格式 `versionName:文件数`）都要重新解包。 */
export function needsDeploy(marker: string, stamp: string): boolean {
  return marker.length === 0 || marker !== stamp;
}

/** 中间文件路径；`tag` 区分同步（s）与异步（a）两条路径，互不踩对方的半成品。 */
export function resourceTempPath(destination: string, tag: string): string {
  return `${destination}.${tag}${RESOURCE_TMP_SUFFIX}`;
}
