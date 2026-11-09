/**
 * 引擎错误的人话翻译。
 *
 * 为什么要这一层：渲染失败时 `statusLine()` 直接把引擎的原话贴给用户
 * （例如 `重建失败 · Unexpected end Text in JSON`），这句话对用户没有任何可执行信息，
 * 看起来像 App 坏了。这里把**已知的失败族**翻译成「发生了什么 + 该怎么办」，
 * 同时把原话保留在诊断面板里，方便我们排查。
 *
 * 本文件刻意不 import 任何 kit：Node 侧的 `tests/arkts` 直接跑它做回归
 * （见 `设计文档`）。
 */

/** 一条错误的展示形态：短标题给状态行，动作给次级提示。 */
export interface ErrorSay {
  title: string;
  action: string;
}

interface Rule {
  /** 命中任意一个片段即认为属于该族（大小写不敏感）。 */
  match: string[];
  title: string;
  action: string;
}

/**
 * 规则表。顺序有意义：**越具体的放前面**（例如 `device lost` 要先于 `vk_`）。
 * 每一条都对应一个我们真实遇到过的失败，注释里写明出处。
 */
const RULES: Rule[] = [
  {
    // 真机 2026-11-03：napi 的 512 字节缓冲把 setParams 的返回 JSON 截断
    match: ['unexpected end text in json', 'unexpected end of json'],
    title: '引擎返回不完整',
    action: '应用与引擎版本不匹配，请更新到同版本安装包'
  },
  {
    // 45MP 单帧在 Mate 60 上的真实失败（设计文档）
    match: ['device_lost', 'device lost', 'vk_error_device_lost'],
    title: '显存不足',
    action: '已切换到安全模式，可降低画幅或改用 12MP 档后重试'
  },
  {
    match: ['out of memory', 'oom', 'allocation failed'],
    title: '内存不足',
    action: '关闭其他应用，或把「导入保留原图」关掉后重试'
  },
  {
    // 夹值缺口的症状（v0.7.3 之前）：validate_delta 整包拒绝
    match: ['out of range'],
    title: '参数超出范围',
    action: '该滑杆的值已自动收敛，请再试一次'
  },
  {
    match: ['unknown parameter', 'unknown parameter name'],
    title: '参数与引擎不匹配',
    action: '请更新到同版本安装包'
  },
  {
    // 开边框但画幅比例不匹配时 overscan 的原话（overscan.cpp:530）
    match: ['crop the picture to the gate first'],
    title: '画幅比例不匹配',
    action: '开启边框会自动居中裁到该画幅比例，请重新打开一次'
  },
  {
    // 引擎启动自检：Adreno/Maleoon 的 float 精度兜底
    match: ['math probe', 'product residual'],
    title: '设备 GPU 精度不达标',
    action: '这台设备的 Vulkan 实现无法跑本引擎，请换机测试'
  },
  {
    match: ['not created', 'engine not created', 'no session', 'session not open'],
    title: '引擎未启动',
    action: '返回首页重新打开这张照片'
  },
  {
    match: ['timeout', 'timed out'],
    title: '渲染超时',
    action: '照片可能过大，试试使用 12MP 档或更小的图'
  },
  {
    match: ['no space', 'enospc', 'disk full'],
    title: '存储空间不足',
    action: '清理缓存或相册后重试'
  },
  {
    match: ['permission', 'permission denied', 'not authorized'],
    title: '没有权限',
    action: '在系统设置里允许潜影访问照片后重试'
  }
];

/** 原文里可能有换行/超长堆栈，状态行只能放一行短句。 */
function tidy(raw: string): string {
  let s = raw.replace(/\r/g, ' ').replace(/\n/g, ' ').replace(/\t/g, ' ');
  while (s.indexOf('  ') >= 0) s = s.replace(/  /g, ' ');
  return s.trim();
}

/**
 * 把引擎原话翻译成 { title, action }。
 * 未命中时 `title` 回落到截断后的原话（保留可读性，不吞掉信息）。
 */
export function explainError(raw: string): ErrorSay {
  const text = tidy(raw === undefined || raw === null ? '' : raw);
  if (text.length === 0) {
    return { title: '引擎未启动', action: '返回首页重新打开这张照片' };
  }
  const lower = text.toLowerCase();
  for (const rule of RULES) {
    for (const needle of rule.match) {
      if (lower.indexOf(needle) >= 0) {
        return { title: rule.title, action: rule.action };
      }
    }
  }
  const short = text.length > 48 ? `${text.substring(0, 48)}…` : text;
  return { title: short, action: '可在设置 → 引擎诊断里复制完整日志反馈' };
}

/** 状态行用的单行文案：`重建失败 · <title>`。 */
export function friendlyError(raw: string): string {
  return `重建失败 · ${explainError(raw).title}`;
}

/** 是否是我们能给出建议的已知失败（UI 用它决定要不要显示第二行提示）。 */
export function isKnownError(raw: string): boolean {
  const text = tidy(raw === undefined || raw === null ? '' : raw).toLowerCase();
  if (text.length === 0) return true;
  for (const rule of RULES) {
    for (const needle of rule.match) {
      if (text.indexOf(needle) >= 0) return true;
    }
  }
  return false;
}
