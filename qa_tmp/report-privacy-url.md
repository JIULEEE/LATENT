# 隐私政策 URL 接线报告（2026-11-06）

> 根 `D:/12423/Documents/project/SpektraLab-oh` · 真机离线（代码 + 编译交付）
> 正式 URL：`https://agreement-drcn.hispace.dbankcloud.cn/index.html?lang=zh&agreementId=2076989633148810688`

## §1 链接替换

**先说实话**：我接手时这一项**已经是正式地址**（v0.33.0 树里没人再指向占位）——

```
app/entry/src/main/ets/services/privacyService.ets:28
export const PRIVACY_URL: string = 'https://agreement-drcn.hispace.dbankcloud.cn/index.html?lang=zh&agreementId=2076989633148810688';
```

所以本轮**没有做「替换」这个动作**，只做了三件事：①核实唯一性与占位归零；②把「应用内可打开」接线到两处入口；③回填文档 + 编译回读。为避免误读，只把该行注释里的版本日期从「2026-11-05 版」改成「2026-11-06 正式接线」。

验收 grep（仓库根执行）：

| 命令 | 结果 |
|---|---|
| `grep -rn --include=*.ets "agreementId=2076989633148810688" app/` | **1 命中** = `privacyService.ets:28`（唯一常量定义） |
| `grep -rn "agreementId=2076989633148810688" app/` | 6 命中 + 1 源文件：除上面那条外全是**构建产物**（`build/…/privacyService.ts` 转译副本、`compiler.cache/*.msgpack`、`privacyService.protoBin`、`modules.abc`、`outputs/*.hap` ×2）。这是产物不是第二处定义，验收时别把 `build/` 里的命中算成散落硬编码 |
| `grep -rn "developer.huawei.com" app/` | **0 命中**（占位链接归零） |
| 文档引用 | `doc/05-开发文档/{11,42,45,51,79}` + `doc/06-上架材料/01-隐私政策.md` |

**其他非隐私占位链接**（扫 `app/entry/src/main/ets` 全部 `http(s)://`，仅 3 条）：`S2Editor.ets:367` 是一句**注释**里的设计参考（`https://spektralab.app/zh/`，代码里没有可点链接）；另两条是 `privacyService.ets:28` 与 `openUrl.ets:36` 的 scheme 判断。**没有别的可点外链**，不需要处理。

## §2 打开路径

### 新增 `app/entry/src/main/ets/services/openUrl.ets`

唯一外链出口，两个调用点共用：

```ts
export async function openUrl(context: common.UIAbilityContext, url: string): Promise<boolean>
```

- `isHttpUrl()` 只放行 `http(s)`（空串 / 写错 scheme 提前拦下，不让系统抛看不懂的码）；
- `context.startAbility({ action: 'ohos.want.action.viewData', entities: ['entity.system.browsable'], uri: url })`；
- `try/catch` 全包，**永不 reject**；失败 `promptAction.showToast(OPEN_URL_FAILED)` 并返回 `false`
  （`OPEN_URL_FAILED = '未能打开浏览器，请检查系统默认浏览器设置'`），另记一条 `hilog.warn`（TAG `LatentOpenUrl`，DOMAIN `0xA100`，带错误码）。**不存在静默失败路径。**

### 入口 ①：首启隐私页

`app/entry/src/main/ets/pages/PrivacyPage.ets#openPolicy` 原来用 `UIAbilityContext.openLink`，现在：

```ts
openUrl(context, PRIVACY_URL).then((opened: boolean) => { this.linkNote = opened ? '' : OPEN_URL_FAILED; });
```

URL 为空时 `linkNote = '政策链接未配置'`（原来是静默 `return`，点下去毫无反应）。按钮本来就按 `PRIVACY_URL.length > 0` 置灰，这条只是兜底。

### 入口 ②：设置 → 关于 → 隐私政策

`app/entry/src/main/ets/pages/AboutDetailPage.ets`「文档」卡里，「文档与许可」下面新增一行：

```ts
this.row({ title: '隐私政策', sub: '正式政策正文 · 在浏览器打开', chevron: true, action: () => { this.openPrivacyPolicy(); } })
// openPrivacyPolicy() → openUrl(getContext(this) as common.UIAbilityContext, PRIVACY_URL)
```

**为什么加在关于二级页而不是设置一级页**：v0.27.0 起「关于」已是二级页（`71-设置页重排与存储清理.md` §7），设置一级页那张卡只剩一行摘要；入口放这里与「文档与许可 / 许可与致谢」同卡，语义一致，也不必动 `S6Settings.ets`。市场要求的「设置内可达」由 `设置 → 关于 → 隐私政策` 这条链路满足。

### `action.system.browsable` 在 SDK 里不存在

brief 里的这个写法查不到实现，SDK 原文只有 **entity**：

```
D:/Software/DevEco Studio/sdk/default/openharmony/ets/api/@ohos.ability.wantConstant.d.ts:290
ENTITY_BROWSABLE = 'entity.system.browsable',
```

即 `browsable` 是「谁能接这个 want」的 entity，action 必须配 `ohos.want.action.viewData` 浏览器才会认领。这与项目里已有写法完全一致（`components/ExportPanel.ets:326` 打开导出件用的就是 `action: 'ohos.want.action.viewData'`），所以照抄它而不是自创 action 字符串。

## §3 权限结论

**拉起外部浏览器不需要 `ohos.permission.INTERNET`，本轮没有改 `module.json5`。**

- 依据：`startAbility` 是**跨应用跳转**，联网的是浏览器进程；本应用只是把 URI 交出去。INTERNET 是 `ohos.permission.INTERNET`（`system_grant`，`module.json5` 的 `requestPermissions` 里才生效），只约束**本进程**自己的 socket/HTTP。
- 当前清单实况（`app/entry/src/main/module.json5:16-20`）只有 `ohos.permission.DETECT_GESTURE`（v0.30.7 自动握持，`system_grant`，安装即授予），**没有 INTERNET**。
- 被否掉的方案：应用内 Web 组件内嵌政策页 → 必须申请 `ohos.permission.INTERNET` → 直接打破隐私政策与首启页「应用没有联网权限 / 不收集任何信息」的承诺（`doc/06-上架材料/01-隐私政策.md` 每一条都据此写死）。为看一眼政策去破 0 网络权限，不划算，**选外部浏览器**。
- 顺带发现（**未改，越界**）：`PrivacyPage.ets` 摘要仍写着「不申请任何系统权限」，而 `module.json5` 已有 `DETECT_GESTURE`。这句现在严格讲不成立，建议下一轮改成「不申请相机/相册/存储等敏感权限；仅声明一个安装即授予的手势感应权限」——文案改动会影响 `doc/06-上架材料/01-隐私政策.md`、`02-权限说明.md` 三处，不适合塞进本轮。

## §4 文档

| 文件 | 改了什么 |
|---|---|
| `doc/05-开发文档/51-隐私确认与首启门.md` | 新增「## 正式政策 URL 与打开路径（2026-11-06）」：URL / 常量位置 / 生效日期 / 与 AGC 表单同一条 / 两处入口 / `openUrl` 实现 / **为什么外部浏览器** / `action.system.browsable` 不存在；「遗留」里「关于页没有政策入口」标记为已补 |
| `doc/05-开发文档/45-FR实现对照表.md` | FR-62 行：`PRIVACY_URL`（占位）→ 正式地址；实现位置补 `services/openUrl.ets#openUrl`、`pages/AboutDetailPage.ets#openPrivacyPolicy`；证据换成 `build-hap.sh --app --clean` → `BUILD SUCCESSFUL 26s` + 双份 `modules.abc` 命中；状态 `🟡 结构已做（待 AGC + 正式 URL）` → **`🟡 代码已实现·待真机`** |
| `doc/05-开发文档/42-离线回归与发货检查.md` | 末尾新增「§2.13 隐私政策 URL 可打开（发布前人工项）」：6 条清单（grep 归零 / 唯一常量 / **`modules.abc` 回读** / 两处入口实测 / 判 FAIL 条件 / 无浏览器必须 toast） |
| `doc/05-开发文档/79-转场动画与隐私合规.md` | §4.3 表、§6 第 1/6/7 行、§6 的 ⚠️「不换就还是假入口」段落、§7 第 6 条与两条「遗留」全部改成现状（正式 URL 已接、入口已补，真机仍未验） |
| `doc/05-开发文档/11-真机测试清单.md` | §15.27 前言（只留 AGC 一个外部条件）+ 第 4 条改写为「两处入口都能打开」 |

`生效日期` 口径：文档记「2026-11-06 正式接线；政策正文自身的生效日期显示在 AGC 页首，离线包读不到，待真机补录」——没有把猜测写成日期。

## §5 构建回读

```
bash engine-ohos/scripts/build-hap.sh --app --clean     # 首次（清掉旧字节码，避免增量复用）
  → hvigor BUILD SUCCESSFUL in 26 s 425 ms
  → verify-app success（Digest verify result: true, SHA-256）
  → dist/LATENT-v0.33.0-arm64-sign.hap  27 072 774 B  sha256 654138d5
  → HAP 内 .spv: 44（期望 44）

bash engine-ohos/scripts/build-hap.sh --app              # 终态（改完 privacyService 注释后复编）
  → BUILD SUCCESSFUL in 9 s 994 ms；verify-app success
  → dist/LATENT-v0.33.0-arm64-sign.hap  27 072 776 B  sha256 7c81b945
```

回读（本次验收的硬证据，`grep -c -a`）：

| 目标 | 结果 |
|---|---|
| `app/entry/build/default/intermediates/loader_out/default/ets/modules.abc` | `agreementId=2076989633148810688` **1** 次 |
| 同上 | `LatentOpenUrl` **1**、`entity.system.browsable` **1**、`未能打开浏览器` **1**、`正式政策正文`（关于页新行）**1** |
| HAP 内 `ets/modules.abc`（`unzip -p … ets/modules.abc`） | `agreementId=…` **1**、`未能打开浏览器` **1** |

门禁：

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | **EXIT 0**，101 条 `ok`，末组 `PASS 12/12` |
| `python engine-ohos/scripts/check-invisibles.py .` | **EXIT 0**（无不可见字符） |
| `python engine-ohos/scripts/check-fr-table.py` | **EXIT 0**，`检查 88 个引用，问题 0 个` |

> 版本号未动（仍是 `0.33.0`），禁改文件（`S1Home/S2Editor/S7Market/EditorGuidePage/SampleMatrixPage/app.json5/EntryAbility/module.json5`）一律未碰。

## §6 未验证

1. **真机全未验**（设备离线，`hdc list targets` 无设备）：两处入口点了是否真拉起浏览器、是否真加载到本应用的政策页。
2. **失败分支未验**：无浏览器 / 设备策略禁止时的 `startAbility` reject → toast 路径只走了编译与代码审读。
3. **政策页内容不可离线核验**：`curl` 该 URL 返回 `200 / 17 870 B`，但 HTML 是 AGC 的 **SPA 外壳**（`<body style="display: none">` + JS 渲染），里面没有任何政策正文。**风险**：若 AGC 后台该 `agreementId` 未发布/未公开，浏览器里会看到空页或一直转圈；这一点只能靠真机或浏览器实测。
4. **AGC 官方弹窗**依旧未知（后台是否已为 `com.latentfilm.app` 配置隐私声明），降级路径 `1006700003` 未在设备上走过。
5. **关于页新行的视觉**未看：与「文档与许可」行间距、玻璃顶栏下滚动、390vp 与 360vp 两边文字是否截断。
6. **文案不一致（已记录，未改）**：首启页「不申请任何系统权限」vs `module.json5` 的 `DETECT_GESTURE`，见 §3 末条。
7. **仍有未同步的旧表述**：`doc/00-项目总览与路线图.md:16` 那行是 v0.25.0 历史记录（写「`PRIVACY_URL` 仍是占位」），保留原样属历史陈述；`doc/06-上架材料/04-上架检查清单.md:23` 仍标「⬜ 外链」，留给上架那轮打勾。
8. **增量编译坑复现说明**：本轮先 `--clean` 再复编，两次 `modules.abc` 都命中新串；但 `grep app/` 会打到 `build/` 里的旧产物，**验收必须回读 `modules.abc` 而不是只看源码 grep**。

---

### 最后 10 行摘要

1. `PRIVACY_URL` 接手时**已是正式地址**（`privacyService.ets:28`），本轮核实唯一性 + 占位归零（`developer.huawei.com` 在 `app/` 为 0 命中）。
2. 新增 `services/openUrl.ets#openUrl`：`startAbility` + `ohos.want.action.viewData` + `entity.system.browsable`，`try/catch` + 失败 toast + 返回布尔，永不 reject。
3. `PrivacyPage.ets#openPolicy` 从 `openLink` 改为 `openUrl`，失败回到行内提示（不再静默）。
4. `AboutDetailPage.ets` 新增「隐私政策」行（`openPrivacyPolicy`），链路 = 设置 → 关于 → 隐私政策，满足市场「设置内可达」。
5. `action.system.browsable` 在 SDK 不存在（只有 `ENTITY_BROWSABLE`，`wantConstant.d.ts:290`），故用 `viewData`，与 `ExportPanel.ets:326` 同写法。
6. 权限：拉起外部浏览器**不需要** INTERNET；Web 内嵌才需要，会破「不联网」承诺，故选外部浏览器，`module.json5` 未改。
7. 文档回填 `51`（URL + 生效日期 + 两处入口 + 理由）、`45`（FR-62 → 🟡 代码已实现·待真机）、`42`（§2.13 发布前人工清单）、`79`、`11`。
8. 构建：`build-hap.sh --app --clean` → `BUILD SUCCESSFUL 26s` + `verify-app success`；终态复编 `BUILD SUCCESSFUL 10s`，`LATENT-v0.33.0-arm64-sign.hap` 27 072 776 B / sha256 `7c81b945`。
9. 回读：`modules.abc`（构建产物与 HAP 内各 1 份）命中 `agreementId=2076989633148810688` 1 次，并含 `LatentOpenUrl` / toast 文案；三道门禁 EXIT 0（arkts 101 ok / invisibles / fr-table 88 引用 0 问题）。
10. 未验证：真机点击、失败 toast、浏览器里政策页是否真有内容（URL 只返回 JS 外壳）、AGC 弹窗；另记首启页「不申请任何系统权限」与新权限 `DETECT_GESTURE` 的文案冲突（未改）。
