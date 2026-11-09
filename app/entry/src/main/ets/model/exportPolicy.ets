/**
 * 做什么：导出前的会话可用性判定（纯函数，Node 单测覆盖）。
 * 为什么单独拿出来：`EditorVM.exportDI()` 里的「先重建再导出」是 v0.49.1 F5/R2 的修复点，
 * EditorVM 带 @kit/装饰器无法在 Node 里直接跑，判定抽出来后至少策略本身可回归。
 */

/** v0.49.1 F5/R2：没有会话或 token 为空时必须先 `rebuildShoot()`，不能直接报「会话未建立」。 */
export function needsSessionRebuild(sessionOpen: boolean, token: string): boolean {
  return !sessionOpen || token.length === 0;
}

/**
 * 导出面板「分享」是否需要先按需生成一份分享用 JPEG。
 *
 * 规则：没有现成 uri（还没导出 / 导出的是需要用户选位置的格式且已取消）时可以生成；
 * 但导出正在进行时不生成——那会和导出抢引擎渲染，按钮此时应置灰。
 */
export function shouldPrepareShare(shareUri: string, exportState: string): boolean {
  return shareUri.length === 0 && exportState !== 'running';
}

/**
 * MA-2：分享准备在飞时，三个导出入口（JPG / DI / CUBE）与 `prepareShareJpeg`
 * 必须共用同一把渲染门。返回非 null = 拒绝原因（直接 toast）。
 */
export function sharePrepBlockReason(prepShareBusy: boolean): string | null {
  return prepShareBusy ? '正在准备分享，稍后再导出' : null;
}

/**
 * MA-1：任何参数/材料/几何/调色/裁切提交都会让缓存的分享 uri 指向旧画面。
 * 只要还握着 uri/name 就必须失效（清空），下次分享才会重渲当前画面。
 */
export function shouldInvalidateShare(shareUri: string, shareName: string): boolean {
  return shareUri.length > 0 || shareName.length > 0;
}

/** 分享按钮文案：生成中给「准备中…」，避免用户以为没反应而连点。 */
export function shareActionLabel(busy: boolean): string {
  return busy ? '准备中…' : '分享';
}
