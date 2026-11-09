/**
 * 做什么：滑杆组件与参数 spec 之间的窄契约。印相层（4 支）与前期层（4 支）的 spec
 *         都满足它，`PrintSlider` 只依赖这里，不再写死 `PrintParamSpec`。
 * 依赖谁：无。
 * 被谁用：components/PrintSlider、model/printParams、model/shootParams。
 *
 * 只放"画一支刻度尺需要知道的东西"：行名、单位、量程、刻度、小数位、换算比例。
 * 引擎 key 与层（PRINT/SHOOT）不在这里——那是各自 model 的事。
 */

export interface SliderSpec {
  /** 滑杆左侧的行名。 */
  label: string;
  /** 读数单位，与数值分开放（设计文档 §8.1）。 */
  unit: string;
  /** UI 单位下的量程与刻度。 */
  min: number;
  max: number;
  step: number;
  majorStep: number;
  decimals: number;
  /** UI 值 / 引擎值；曝光与前期倍率是 1，M/Y 是 40（1 CC = 0.025 引擎单位）。 */
  scale: number;
  /** 可选：印相曝光用 key 决定是否显示"相对中性"说明。 */
  key?: string;
}
