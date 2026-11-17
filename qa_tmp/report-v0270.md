# v0.27.0 实现报告：打开方式/分享可见性 + 顶栏收紧 + 设置页收拢

> 用户原话（m00001，汇总四项）：
> 「系统打开方式和图库分享里没有本应用」/「首页市场还有设置的顶部 tab 太高了，缩短」/
> 「导出日志的按钮和引擎诊断要一样」/「把高级和诊断收进关于里面去，版本号什么的以及相关的都放进去」
>
> 范围：app 侧四件事，版本 0.27.0（versionCode 2700）。**未改** `engine-ohos/`、`doc/`、`design/`。
> 设备：`hdc list targets` = `[Empty]`（掉线）⇒ 所有只能在真机上看的项都标「未验证」。

## 0 进度日志（边做边追加）

- [x] 读 `qa_tmp/report-share-skill.md` §1–§4 + `module.json5` + `GlassTopBar.ets` + `S6Settings.ets` 两段 @Builder
- [x] 任务 1：`module.json5` skills 补 `scheme` / 拆 `type` 与 `utd` / `maxFileSupported` / `linkFeature` 双份 / 删 `general.heif`
- [x] 任务 1：接收端把外部 uri 拷进 `cacheDir`（`imageService.stageIncoming`），删 `pendingImageTick` 死代码，加 `[LATENT-WANT]` 诊断日志
- [x] 任务 2：`GLASS_BAR_TITLE_H` 56 → 52 + 三页 `.ignoreLayoutSafeArea(TOP)`
- [x] 任务 3：抽出 `settingsRow(spec: SettingsRowSpec)`，`导出日志` 与 `引擎诊断` 同一套行
- [x] 任务 4：「高级与诊断」收进「关于」，一级卡片重排
- [x] 版本号 0.27.0 / 2700
- [x] 构建 + HAP 回读 `module.json` + 三项校验（测试 0 failed；两个脚本 0 问题）
- [x] 未验证清单（真机项，见 §7）

改到的文件（只这 8 个）：

| 文件 | 改动 |
| --- | --- |
| `app/entry/src/main/module.json5` | skills 五条（四条带 uri + home），全部 `scheme:"file"` |
| `app/entry/src/main/ets/services/imageService.ets` | 新增 `stageIncoming(context, uri)` + `extOf(uri)`（:240 起） |
| `app/entry/src/main/ets/pages/S1Home.ets` | `localizeIncoming()`（:414）先拷进 cacheDir 再读；`[LATENT-WANT]` 日志；`.ignoreLayoutSafeArea`（:912） |
| `app/entry/src/main/ets/entryability/EntryAbility.ets` | 删 `KEY_PENDING_IMAGE_TICK`；want 诊断日志（`uriScheme`/`uriSuffix`，:19/:25/:135-141） |
| `app/entry/src/main/ets/components/GlassTopBar.ets` | `GLASS_BAR_TITLE_H` 56 → 52（:47）；导出 `GLASS_SAFE_AREA_TYPES/EDGES`（:55-56） |
| `app/entry/src/main/ets/pages/S7Market.ets` | `.ignoreLayoutSafeArea`（:1080） |
| `app/entry/src/main/ets/pages/S6Settings.ets` | `SettingsRowSpec`（:44）+ `settingsRow`（:433）+ 关于卡合并（:687 起）+ `.ignoreLayoutSafeArea`（:977） |
| `app/AppScope/app.json5` | versionCode 2700 / versionName 0.27.0 |

## 1 任务 1：系统「打开方式」与图库「分享」里没有本应用

### 1.1 根因（沿用 `qa_tmp/report-share-skill.md` §2 的定论，本轮未重新推导）

`explicit-implicit-want-mappings.md` L144：带 uri 的隐式 want，**`s_uri.scheme` 为空而 `w_uri` 非空 → 匹配失败**。
v0.26.0 的五条 `uris` 只写了 `type`，没写 `scheme`，所以系统在任何带 uri 的匹配里都判我们不匹配。

### 1.2 `module.json5` 改后（HAP 内 `module.json` 回读，原始输出）

```
--- action: ['ohos.want.action.home'] entities: ['entity.system.home']
--- action: ['ohos.want.action.sendData'] entities: ['entity.system.default']
   uri: {"maxFileSupported": 9, "scheme": "file", "type": "image/*"}
   uri: {"maxFileSupported": 9, "scheme": "file", "utd": "general.image"}
   uri: {"maxFileSupported": 9, "scheme": "file", "utd": "general.jpeg"}
   uri: {"maxFileSupported": 9, "scheme": "file", "utd": "general.png"}
   uri: {"maxFileSupported": 9, "scheme": "file", "utd": "general.tiff"}
--- action: ['ohos.want.action.sendMultipleData'] entities: ['entity.system.default']
   uri: {"maxFileSupported": 9, "scheme": "file", "type": "image/*"}
   uri: {"maxFileSupported": 9, "scheme": "file", "utd": "general.image"}
--- action: ['ohos.want.action.viewData'] entities: ['entity.system.default', 'entity.system.browsable']
   uri: {"maxFileSupported": 1, "scheme": "file", "linkFeature": "FileOpen", "type": "image/*"}
   uri: {"maxFileSupported": 1, "scheme": "file", "utd": "general.image", "linkFeature": "FileOpen"}
--- action: ['ohos.want.action.viewData'] entities: ['entity.system.default']
   uri: {"scheme": "file", "type": "image/*"}
   uri: {"scheme": "file", "utd": "general.image"}
   uri: {"scheme": "file", "utd": "general.jpeg"}
   uri: {"scheme": "file", "utd": "general.png"}
   uri: {"scheme": "file", "utd": "general.tiff"}
```

逐条对照要求：

| 要求 | 落点 |
| --- | --- |
| 每个 `uris` 元素补 `scheme:"file"` | 全部 14 条 uri 元素都有（回读里 `schemes: ['file']` × 4 条 skill） |
| MIME 通配与 UTD 拆成两个元素 | 每条 skill 里 `type:"image/*"` 与 `utd:"general.image"` 各占一个元素（同一元素写两个会互相拖累） |
| 删掉不存在的 `general.heif` | 已无；改用 `general.tiff`（本 SDK 的 UTD 枚举里没有 heif） |
| 分享侧 `maxFileSupported: 9` | sendData / sendMultipleData 每条 uri 都是 9（与 `S1Home.MAX_IMPORT = 9` 对齐） |
| 打开方式侧 `linkFeature:"FileOpen"` + 额外一条不带 | 第 4 条 skill（带 `entity.system.browsable` + 两条 linkFeature）与第 5 条 skill（同参数、无 linkFeature） |

为什么多发一条 `sendMultipleData`：部分图库多选时走的是这个 action，只声明 sendData 时「单张能分享、多张看不到本应用」。

### 1.3 接收端：先拷进 `cacheDir` 再导入

- `services/imageService.ets:240` `export function stageIncoming(context: common.UIAbilityContext, uri: string): string`
  —— 拷到 `${cacheDir}/incoming_${Date.now()}${extOf(uri)}`，失败返回 `''`（并 `console.warn('[LATENT-WANT] stage failed: …')`）。
  **为什么**：外部 uri 靠的是别的应用给的一次性临时授权，而导入要「读文件 → 解码 → 写项目目录」几步，
  中途授权失效就表现为「无法打开这张图片」。拷进自家 cacheDir 后不再依赖它；不改动权限声明，所以零权限承诺不变
  （**没有**申请 `READ_IMAGEVIDEO`；`fs.openSync` 自 API 12 直接吃 file URI，所以只拷一次，不做 base64 中转）。
- `pages/S1Home.ets:394` `const raw = this.readPhoto(this.localizeIncoming(uri));`，`localizeIncoming` 在 `:414`。
  放这里而不是 `onCreate`：`onCreate` 早于隐私门（`S0Splash`/`PrivacyPage`），在同意隐私前读用户照片是越界。
- 解码路径没变：`readPhoto → prepareImage → createFrom → openEditor`；热启动仍然只靠
  `MainPage.onPageShow` → `homeToken` → `S1Home` 的 `@Monitor('reloadToken')`，没新增唤醒信号。
- `EntryAbility` 的 `pendingImageTick`（原 :33 常量 + `applyIncoming` 里 warm 分支的写入）已删：全仓无人读它，是死代码。
  （`doc/05-开发文档/36-外部入口-分享与打开方式.md:130/:141` 仍有描述，按纪律本轮不动 `doc/`。）

### 1.4 want 诊断日志（无设备时反推用）

- `EntryAbility.applyIncoming` 末尾：`hilog.info` + `console.info` 各一条，格式
  `[LATENT-WANT] source=share warm=0 action=… type=… scheme=file suffix=.jpg len=78`。
  只记 action/type/scheme/后缀/长度，**不打印 uri**（那是用户照片路径）。
- `S1Home.localizeIncoming`：`[LATENT-WANT] staged ok into cacheDir len=…`。
- 手机上取证：`hdc shell hilog -T LatentM1 | grep LATENT-WANT`（设备回来时用）。

## 2 任务 2：三页顶部玻璃条收紧

用户原话「首页市场还有设置的顶部 tab 太高了，缩短」。约束：标题不能被状态栏压住、内容 `padding top` 用同一常量、市场页顶部页签行不重叠。

### 2.1 量到的现状（真机截图，1260×2844，density ≈ 3.375 px/vp）

内容原点 = 状态栏底 = 37.9vp；标题文字 82–107vp；副标题 114–126vp；市场 chip 胶囊行 136–169vp；
设置首卡 144vp。⇒ HDS 的 MINI 标题条**视觉底沿 ≈126vp**，比我们让出的 94vp 还高 32vp，且标题上方有一条 **≈44vp 空带**
（HDS 把状态栏高度又算了一遍）。

### 2.2 改前 / 改后

| 项 | 改前 | 改后 | 说明 |
| --- | --- | --- | --- |
| `GLASS_BAR_TITLE_H`（`GlassTopBar.ets:47`） | 56 | **52** | 标题行高与内边距一起压 |
| `glassBarInset()` = 状态栏 + 标题行高（状态栏 38 时） | 94vp | **90vp** | 内容 `padding top` 用的就是这个函数，三页同一常量 |
| 兜底 `GLASS_BAR_INSET`（拿不到状态栏真值时） | 92vp | 92vp（不变） | 兜底值本来就贴近，不动 |
| 三页 `HdsNavigation` | 无 | `.ignoreLayoutSafeArea([SYSTEM],[TOP])` | 不让 HDS 把状态栏算第二遍 |
| 标题文字起始 y（估算） | 82vp | 44vp（忽略安全区生效）/ 82vp（不生效） | 见 2.3 |
| 内容顶部起点（估算） | 132vp | 90vp（生效）/ 128vp（不生效） | 与副标题底沿的余量：8vp / 2vp |
| 顶部视觉高度变化 | — | **约 −42vp**（生效）/ ≈ −4vp（不生效） | |

`GLASS_BAR_TITLE_H` 为什么不是 44：SDK 的 `HdsNavigationTitleBarOptions` 只有 `padding(start/end)`，**没有标题栏高度 API**
（`hdsBaseComponent.d.ets`），我们无法让 HDS 变矮，只能控制自己让多少。52 是让「忽略安全区生效 / 不生效」两支都不重叠的那个值
（GlintPlayer 用的 45 是它那台机器量出来的，直接抄会在不生效那支上把副标题压到 chip 行）。

### 2.3 三页落点

- `pages/S1Home.ets:912`、`pages/S7Market.ets:1080`、`pages/S6Settings.ets:977`：
  `.ignoreLayoutSafeArea(GLASS_SAFE_AREA_TYPES, GLASS_SAFE_AREA_EDGES)`（常量在 `GlassTopBar.ets:55-56`，只给 TOP）。
  为什么只 TOP：底部还有悬浮胶囊的 `TAB_BAR_RESERVE` 与 `safeBottomVp` 两套留白，再让一次会把列表底压到胶囊下面。
- `avoidLayoutSafeArea: true` 保持不变（标题永不画进状态栏），所以最坏情况只是「没变矮」，不会「标题被压」。
- 效果本身标「未验证」（§7）：无设备，只能给两支推演。

## 3 任务 3：「导出日志」与「引擎诊断」同款

用户原话「导出日志的按钮和引擎诊断要一样」。改前同一张卡里三种体例：`引擎诊断 / 样张矩阵 / 用内置样张` 是透明底 + 1px 描边 Button；
`导出日志` 是橙底实心（字色 `DARK.bgBase`）；`存储与清理 / 关于` 是行式（标题 + 副标题 + 右侧箭头）。

抽出的组件：

| 项 | 位置 | 形状 |
| --- | --- | --- |
| `interface SettingsRowSpec` | `pages/S6Settings.ets:44` | `{title, sub, value, accent, chevron, dim, action}` |
| `@Builder settingsRow(spec: SettingsRowSpec)` | `pages/S6Settings.ets:433-434` | 标题（`TYPE.bodySize`/`DARK.textPrimary`）+ 可选副标题（`TYPE.microSize`/`textTertiary`）+ 可选右侧值（`accent` 决定强调色）+ 可选 `sys.symbol.chevron_right`；`constraintSize({minHeight: METRICS.touchMin})`，整行可点 |

调用点（12 处，全部同一套行样式）：

| 行 | 位置 | 右侧 |
| --- | --- | --- |
| 存储与清理 | `S6Settings.ets:665` | 值 `可清理 X`（accent）+ 箭头 |
| 版本号 | `:694` | 值 `v0.27.0` |
| 构建号 | `:708` | 值 `2700` |
| 文档与许可 | `:722` | 箭头 → `pages/AboutPage` |
| 使用指南 | `:737` | 箭头 → `pages/OnboardingPage`（replay） |
| 编辑界面说明 | `:752` | 箭头 → `pages/EditorGuidePage` |
| 输入色彩空间 | `:767` | 值 = 当前色域（accent），点一下切下一个 |
| **引擎诊断** | `:782` | 箭头 → `pages/DiagnosticsPage` |
| 样张矩阵 | `:797` | 箭头 → `pages/SampleMatrixPage` |
| **导出日志** | `:812` | 箭头 → `saveLog()` |
| 导出异常日志 | `:827` | 副标题=上次未完成文件名 / 「没有异常日志」，无文件时整行 `dim` |
| 用内置样张打开编辑器 | `:849` | 箭头 → `openBundledSample()` |

`引擎诊断` 与 `导出日志` 现在是**完全同款**的两行（同字号、同行高、同箭头位置），只差文案与点击动作。

## 4 任务 4：「高级与诊断」收进「关于」

一级卡片顺序（`S6Settings.ets` build() 内，自上而下）：

1. **导入与显示**（未改：导入保留原图 / 卡片实时预览 / 显示分屏缩略图带）
2. **导出**（未改：24MP / 参数卡 / 保留副本）
3. **存储与清理**（改用 `settingsRow`，行为不变）
4. **关于**（原「关于」单行卡 +「使用指南/编辑界面说明」卡 +「高级与诊断」卡三块合而为一）：
   版本号 → 构建号 → 文档与许可 → 使用指南 → 编辑界面说明 → 输入色彩空间 → 引擎诊断 → 样张矩阵 →
   导出日志 → 导出异常日志 → 用内置样张打开编辑器 → （材质探测行 `materialLine()`）→
   模拟渲染（仅调试）开关 → 胶片边框与日期背印开关（+「当前引擎未启用边框/背印」提示）→ `exportState`

一级不再有独立的「高级与诊断」卡；`实验性开关`（模拟渲染、边框与日期背印）都在「关于」卡底部。
持久化键一个没动（`experimentalUi`、`inputSpace`、`mockRender`、`keepExportCopy`…全按原样读写）。

复用路径未破：`pages/SettingsPage.ets:50` 仍是 `S6Settings({ showHeader: false, storageRev: this.storageRev })`，
该路径下 `hideTitleBar(true)`、内容 `top: 0`、底部 `SPACE.xl`（不吃 `TAB_BAR_RESERVE`）的逻辑原样保留；
`@Param showHeader/storageRev` 与 `@Monitor('storageRev')` 也都没改。构建通过即证明这条路径没断。

## 5 构建与回读

```
$ bash engine-ohos/scripts/build-hap.sh --app     # 构建前已删 intermediates/{libs,stripped_native_libs,merged_native_libs}
> hvigor Finished :latent:default@CompileArkTS... after 8 s 525 ms
> hvigor BUILD SUCCESSFUL in 15 s 340 ms
==> verify-app  Digest verify result: true … Verify success
  文件                                                大小(B)  sha256   备注
  dist/LATENT-v0.27.0-arm64-unsigned.hap                 25574074  e74e2b96 25M
  dist/LATENT-v0.27.0-arm64-sign.hap                     25657117  e5f1bd2e 25M
  HAP 内 .spv: 44（期望 44）
  1324536  2026-11-05 16:46   libs/arm64-v8a/liblatent.so
```

HAP 内 `module.json` 回读（`unzip -o … module.json` + `json.load`）：

```
versionCode=2700 versionName=0.27.0
ohos.want.action.home -> 0 uris, schemes: n/a
ohos.want.action.sendData -> 5 uris, schemes: ['file']
ohos.want.action.sendMultipleData -> 2 uris, schemes: ['file']
ohos.want.action.viewData -> 2 uris, schemes: ['file']      # linkFeature 那条
ohos.want.action.viewData -> 5 uris, schemes: ['file']      # 审核前兜底那条
```

构建日志里只有既有告警（`getContext` deprecated、`S2Editor.ets:1632 Duplicate '@Builder'`），本轮没有新增 error/warn。

## 6 三项校验

| 校验 | 结果 |
| --- | --- |
| `bash engine-ohos/tests/arkts/run.sh` | 30 / 21 / 9 / 13 / 12 / 21 / 8 全 passed，**0 failed**（`rawGuard`、`splitMath` 全过） |
| `python engine-ohos/scripts/check-invisibles.py .` | exit 0，「没有不可见字符」 |
| `python engine-ohos/scripts/check-fr-table.py .` | 「检查 54 个引用，问题 0 个」 |

## 7 未验证清单（设备掉线，`hdc list targets` = `[Empty]`）

1. **系统列表是否真出现**：`hdc shell bm dump -n com.latentfilm.app` 看 skills 是否被系统收录；图库「分享」面板 / 文件管理器「打开方式」里是否出现 LATENT。
   （`linkFeature:"FileOpen"` 要上架审核后才生效，调试包靠第 5 条无 linkFeature 的 skill。）
2. **冷启动**：从「分享」或「打开方式」拉起 → 首页应直接进编辑器（`EntryAbility.onCreate → applyIncoming → S1Home.aboutToAppear → consumePendingImage`）。
3. **热启动**：应用在后台时再分享一张 → `MainPage.onPageShow → homeToken → @Monitor('reloadToken') → consumePendingImage`。
4. **多图分享**：一次选 3–9 张，本应用应只导入第一张（`parseIncoming` 取 `params.stream[0]`），不得超过 `MAX_IMPORT=9`。
5. **cacheDir 拷贝**：分享后看 `hilog | grep LATENT-WANT` 是否有 `staged ok`；`/data/app/el2/100/base/com.latentfilm.app/cache/incoming_*` 是否留有副产物（cache 由系统按需回收，未额外清理）。
6. **顶栏高度**：三页顶部是否真的变矮约 40vp、标题是否仍在状态栏下方、市场 chip 行是否未被副标题压住（即 §2.3 的哪一支成立）。
7. **窄屏/大字号**：副标题换行时（如「材料介绍与卡片配置」）52 的余量是否还够。
8. **设置页（`showHeader:false` 压栈路径）**：`.ignoreLayoutSafeArea` 是否让内容上移过头（上移会被 `SettingsPage` 自己的 nav 行吃掉，理论上无影响）。
9. **关于卡 13 行**：内嵌 Tab 与压栈页两种容器里滚动是否顺畅、`dim` 行（无异常日志时）点击是否真的不动。
