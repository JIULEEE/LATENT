/**
 * 做什么：隐私政策的**唯一事实源** —— 正式政策公网地址。
 * 依赖谁：无（纯常量模块）。
 * 被谁用：pages/AboutDetailPage（设置 → 关于 →「隐私政策」行）、pages/PrivacyPage（只读政策页）。
 *
 * ★ v0.49.x 为什么砍到只剩一个常量：已接入 Huawei AGC **隐私托管**，首次启动的隐私声明弹窗
 *   由华为应用市场托管。应用若再自绘同意页/再请求同意，首启就会「双弹窗」——华为审核通知
 *   明确要求删除自建弹窗。故：不再请求同意、不再读写本地同意键（旧键已删）。
 * ★ 本应用 `module.json5` 无 INTERNET 权限，正文一律交给系统浏览器（services/openUrl）。
 * ★ 改地址只改这一处；必须与 AGC「隐私声明」里填写/托管的 URL 完全一致。
 */
export const PRIVACY_URL: string = 'https://agreement-drcn.hispace.dbankcloud.cn/index.html?lang=zh&agreementId=2076989633148810688';
