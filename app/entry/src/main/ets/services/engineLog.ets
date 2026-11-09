/**
 * 做什么：把「引擎收到了什么参数、渲染花了多久、overscan 报了什么、撤销动了哪一层」
 *        用固定 tag 打进 hilog（F5）。真机验收里凡是要「日志里有/没有某字符串」的判据
 *        （B11 不触发重建、B14 overscan 断言、B15 UndoLayer）都靠这四类行取证。
 * 依赖谁：@kit.PerformanceAnalysisKit。
 * 被谁用：viewmodels/EditorVM（set_params / 撤销）、services/engineService（render/regrade）、
 *        EditorVM 的错误收口（overscan 警告）。
 *
 * 约定（与 F5 的验收口径一致）：
 * - **一个 tag**：`LatentEngine`；DOMAIN 沿用 App 现有常量 `0xA100`（`cardService.ets:21`）。
 * - **只在 `hilog.isLoggable` 为真时拼字符串**：这四条里有三条在热路径上（每次 set_params、
 *   每次 render 收尾、每次撤销），无条件 `JSON` 拼串会给 2.3 s 的重建之外再加一份无谓开销。
 * - **不吞错、不加锁、不写文件**：hilog 自己就是异步落盘的，这层只做格式化。
 * - 没有性能开关：`hilog` 的域/级别过滤就是开关（关掉对应级别时 `isLoggable` 直接返回 false，
 *   连字符串都不会拼），所以不需要再造一个 App 内的 debug 标志。
 */
import { hilog } from '@kit.PerformanceAnalysisKit';

/** 与 `services/cardService.ets:21-22` 同一个域，规格见 `设计文档`。 */
const DOMAIN = 0xA100;
const TAG = 'LatentEngine';

/** hilog 是否会输出这一级：false 时调用方**连字符串都不要拼**。 */
function loggable(level: hilog.LogLevel): boolean {
  return hilog.isLoggable(DOMAIN, TAG, level);
}

/**
 * 一次 `set_params` 真正下发前记一行：`params <delta>`。
 * `extra` 用来带上下文（层名 / 是否 mock / 是否整份同步），不传就是空。
 * `patch` 是准备发给引擎的 delta JSON 原文——**原样**打，不做截断：验收要 grep 的是键名。
 */
export function logParams(patch: string, extra: string = ''): void {
  if (!loggable(hilog.LogLevel.INFO)) return;
  hilog.info(DOMAIN, TAG, 'params %{public}s%{public}s', patch, extra.length > 0 ? ` ${extra}` : '');
}

/**
 * 一次渲染（render / regrade / 导出档）收尾：`render <reason> <ms>ms`。
 * 与 `renderLifecycle` 的「显影中」判据同口径：这里记的是**引擎回来的耗时**，不是墙钟。
 */
export function logRender(reason: string, ms: number): void {
  if (!loggable(hilog.LogLevel.INFO)) return;
  hilog.info(DOMAIN, TAG, 'render %{public}s %{public}dms', reason, Math.round(ms));
}

/**
 * overscan（画幅/片门形状）告警：引擎侧的原话是
 * `overscan: a %u x %u frame is not the %s gate's shape …`（`overscan.cpp:535`），
 * 它经 `set_params` 的 `error` 字段回到 ArkTS，没有独立的 warning 回调，
 * 所以调用方在错误收口里按前缀识别后调这里。
 */
export function logOverscan(msg: string): void {
  if (!loggable(hilog.LogLevel.WARN)) return;
  hilog.warn(DOMAIN, TAG, 'overscan %{public}s', msg);
}

/** 撤销/重做动了哪一层：`undo <front|back> <layer> <label>`。 */
export function logUndo(kind: string, label: string = ''): void {
  if (!loggable(hilog.LogLevel.INFO)) return;
  hilog.info(DOMAIN, TAG, 'undo %{public}s%{public}s', kind, label.length > 0 ? ` ${label}` : '');
}
