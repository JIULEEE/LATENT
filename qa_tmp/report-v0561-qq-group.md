# report-v0561-qq-group · 设置 › 加入 QQ 群反馈

> 版本：v0.56.1（versionCode 5601）· 日期：2026-11-14 · 代理：本轮唯一开发代理
> 用户原话：「在设置里面加一个加入qq群反馈问题吧，就是可以拉起qq，然后进入加群的界面」
> 确认参数：群号 1014548812，入口放设置一级页单独一行（不与「关于」二级页共用）。

## 1 现象（改前）
设置一级页没有 QQ 群反馈入口；用户反馈问题只能应用外手动搜群。全应用外链出口
services/openUrl.ets 只有通用 openUrl()（浏览器语义，带 entity.system.browsable），
没有任何拉起 QQ 的路径。

## 2 改法
### 2.1 app/entry/src/main/ets/services/openUrl.ets
- 新增 export const QQ_GROUP_NUMBER: string = '1014548812';（群号单一来源）。
- 新增 joinQQGroup(context)：① 裸 startAbility(viewData, uri=https://qun.qq.com/join.html?_wv=1&_share=1&_biz=2&grp=…)
  ——不带 browsable entity，装了 QQ 且注册 qun.qq.com App Linking 的设备直接拉起 QQ 进群页；
  ② reject（16000001/16000019）→ 回落既有 openUrl(context, 同一URL) 交给浏览器打开加群页，
  openUrl 失败已有自己的 toast，不重复弹；③ 永不 reject。
  两条路径各有 hilog（DOMAIN 0xA100 / TAG LatentOpenUrl：joinQQGroup handled by qq/app-linking /
  joinQQGroup qq path failed code=… fallback to browser / browser fallback opened=…）。
- 文件头「被谁用」注释补 pages/S6Settings；catch 沿用仓内 (error as BusinessError).code 写法，无 any。

### 2.2 app/entry/src/main/ets/pages/S6Settings.ets
- import { joinQQGroup } from '../services/openUrl';（带注释）。
- 「存储与清理」卡与「关于」卡之间新增同款式卡（padding(SPACE.l)+DARK.bgSurface+RADIUS.card+margin({top:SPACE.m})），
  内含现成 this.settingsRow({ title:'加入 QQ 群反馈', sub:'群号 1014548812 · 拉起 QQ 进群交流，问题直接说',
  value:'', accent:false, chevron:true, dim:false, action:()=>{ joinQQGroup(getContext(this) as common.UIAbilityContext); } })。
- 复用 settingsRow ⇒ §1.1 chevron 16×16vp 容器、§1.2 48vp 行热区自动满足。
- 未新增 #hex/rgba(/fontSize(数字)/BlurStyle./.shadow(；SETTINGS_ROW_HEIGHT 等冻结数值未动；转场未动。

### 2.3 版本与 changelog
- app/AppScope/app.json5：5600/0.56.0 → 5601/0.56.1（本轮唯一写入者）。
- model/changelog.ets：最前插入 0.56.1（current:true，2026-11-14，3 条用户短句），0.56.0 current→false；
  恰好一条 current 且是第一条。
- tests/arkts/changelog.test.mjs：硬编码断言「current 版本号为 0.56.0」→「0.56.1」。

### 2.4 文档
- 45-FR实现对照表.md：追加「## v0.56.1 追加（FR-194，2026-11-14，QQ 群反馈入口）」一节一行；
  实现位置 pages/S6Settings.ets#settingsRow、services/openUrl.ets#joinQQGroup 真实存在，过 check-fr-table。
- 00-项目总览与路线图.md：最前插入 v0.56.1 版本行。
- design/21-v0.56.1-差异说明.md：新增，记录新行位置、拉起链（QQ 深链→浏览器回落→toast）、冻结数值核对表、验收口径。

## 3 验收数值（静态/构建，2026-11-14 本机）
| 门禁 | 结果 |
|---|---|
| bash engine-ohos/tests/arkts/run.sh | EXIT=0；全量 1051 项 ok、0 failed（changelog 套件 84/0） |
| python engine-ohos/scripts/check-invisibles.py . | 0 处不可见字符，EXIT=0 |
| python engine-ohos/scripts/check-fr-table.py | 检查 219 个引用，问题 0 个（上轮 218→本轮 FR-194 +1），EXIT=0 |
| python engine-ohos/scripts/check-ui-compliance.py | 扫描 122 个 .ets · 检查 69 处图标 · FAIL 0 · WARN 0 · RESULT: PASS，EXIT=0 |
| bash engine-ohos/scripts/build-hap.sh --app（无 --rebuild-engine、无 x86_64/模拟器参数） | hvigor BUILD SUCCESSFUL in 23 s 241 ms；33 tasks（24 executed/9 up-to-date）；verify-app success；dist/LATENT-v0.56.1-arm64-sign.hap 29,326,839 B（sha256 前缀 b9c77580）、unsigned 29,214,279 B（8b996b64）；HAP 内 .spv 45（期望 45）；liblatent.so 1,326,000 B 未动 |
| S2Editor 色值字面量 | 改前 75 = 改后 75（只减不增） |

## 4 真机项（模拟器/静态验收，真机待补）
本机无 arm64 真机，以下不得下已验收结论：
1. 装了 QQ 的设备点行 → QQ 内直接打开加群页（App Linking 裸 want 路径）；
2. 未装 QQ 的设备点行 → 浏览器打开 qun.qq.com 加群页（回落路径，浏览器内仍可跳 QQ）；
3. 两者皆不可用 → toast「未能打开浏览器…」（openUrl 统一文案，不重复弹）；
4. uitest dumpLayout 读新行 bounds（期望行容器 48vp=168px@3.5x、chevron 16×16vp）；
5. hilog | grep LatentOpenUrl 贴实际走通路径。
verify-release.sh --submit 属发布打包环节，本轮不跑，待打包轮执行。

## 5 附注：非本轮改动（主会话验收时发现）
1. engine-ohos/tests/arkts/round2Fixes.test.mjs 在本轮测试运行期间被外部进程改了一处
   （read() 加 .replace(/\r\n/g,'\n') 的 Windows CRLF 归一化，断言逻辑未动，自称防跨行标记失配）。
   本轮代理未写过该文件；该改动存在时 run.sh 全绿，故未回退。
2. **主会话补记**：同一工作树里还存在一批与本轮无关的未提交改动——
   `S2Editor.ets`（引擎不支持文案走 explainUnsupported 分流，13 行）、`model/errorText.ets`（+explainUnsupported）、
   `DiagnosticsPage.ets`、`engine-ohos/upstream/`（vulkan_gpu.cpp / spk_math_probe.comp / gpu_vulkan_smoke.cpp）及
   `app/build-profile.json5`。这些来自另一条并行工作线（注释标记「v0.56.x」）。本轮 QQ 群功能未触碰其逻辑，
   但本轮 build-hap 是在这批改动**之上**编译通过的；提交时需与那条线的改动分开甄别归属。
   （§3 的「S2Editor 色值 75=75」基线同样是混线状态下的数，非纯净 HEAD 对比。）
