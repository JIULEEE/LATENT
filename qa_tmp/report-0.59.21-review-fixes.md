# 0.59.21 · 华为审核三项驳回的修复（+ 皮肤专属强调色同批出包）

> 版本：**0.59.21 / 5921**（`app.json5` 已由本轮写入）。0.59.20 已被另一个会话的
> 「HSL / 平衡标题行」占用并出包，按「不插空版本」规则本轮顺延；此前那批强调色改动
> 也一并记到 0.59.21（`design/35`）。
> 日期 2026-11-18。设备：**离线**（`hdc list targets` = `[Empty]`），真机项全部待补。
> 报告口径：坐标按审核机 `1260px ÷ 3.5 = 360vp` 换算（与历史驳回同一台）。

---

## 1 现象与根因

### 1.1 对比度 1.0（审核第 3 条）

坐标 `[[98,2472],[176,2521]]` → `28–50vp / 706–720vp`：宽 22vp、高 14vp，是 `catCircle()` 圆钮
**下面那行名字**（基础 / 曝光 / 色温…，`fontSize(11)` + `height(14)`）。

根因：名字在圆钮**外面**、压在页面底 `bgBase` 上，选中态却用 `DARK.pillText` ——
那是「实心药丸里的字色」，只与 `pillFill` 成对：

| 皮肤 | pillText | bgBase | 实测 |
|---|---|---|---|
| 负片 | `#0B0B0C` | `#0B0B0C` | **1.00** |
| 暗袋 | `#2A0E08` | `#0C0B0A` | 1.09 |
| 校样 | `#FDFBF6` | `#ECE9E2` | 1.17 |
| 灯箱 | `#FBFDFF` | `#E7ECF3` | 1.16 |

同一 builder 里，**圆钮上的图标**用 `pillText` 是对的（底是 `pillFill`），只有名字用错。

### 1.2 转场 159ms + 点击图片放大没有动效（审核第 2 条）

同一根因：`enterFullscreen()` 里是裸的 `this.fullscreen = true`。
全屏层虽然有 `.transition(TransitionEffect.OPACITY.animation(...))`，但**状态翻转不在
`animateTo` 里就没有动画上下文**，节点瞬插；审核量到的 11 帧 / 159ms 是紧随其后的
**系统栏收起**（系统动画），所以同一句话里既说「159ms 太短」又说「放大没有动效」。

页级转场另一路：15 个 `@Entry` 页都是 `PageTransitionEnter/Exit({ duration: 250, curve: pageCurve() })`。
`curves.springCurve(0,1,228,30)` 是临界阻尼，标称时长的前 ~64% 就走完大部分可见变化——
`250 × 0.64 ≈ 159ms`，与驳回数值吻合。

### 1.3 长按读数无响应（审核第 1 条）

坐标 `[[894,1996],[1090,2059]]` → `255–311vp / 570–588vp`：56×18vp，正是
`PrintSlider#readout` 的行模式读数（`READOUT_W = 56`、`height(18)`）。

代码里 600ms 长按早已接了 `zeroWithFeedback()`（触感 + toast），但审核的自动化
**只看控件树有没有变化**：toast 是系统浮窗、2s 后消失，控件树里那条长按没留下痕迹；
读数本来就在中性值时连数值都不变 → 判「无响应」。

## 2 改法

| # | 文件 | 改动 |
|---|---|---|
| 1 | `pages/S2Editor.ets#catCircle` | 名字：选中 `DARK.textPrimary`、未选中 `DARK.textTertiary`（不再用 `pillText`）。选中强调由实心圆钮 + 图标承担 |
| 2 | `pages/S2Editor.ets#enterFullscreen/exitFullscreen` | 状态翻转包进 `animateTo({ duration: FS_FADE_MS, curve: pageCurve() })`，`FS_FADE_MS = 300`；新增 `[MOTION] fullscreen enter/exit start` 日志 |
| 3 | `pages/S2Editor.ets#fullscreenLayer` | `.transition` 时长 `pageMotionDuration()`（手机上 220）→ 字面量 300 |
| 4 | 15 个 `@Entry` 页 × 2 | `PageTransitionEnter/Exit` 字面量 **250 → 320** |
| 5 | `components/motion.ets` | `pageEnter/pageExit` 320 + 注释记录 250×0.64≈159 的推导；删掉 S2Editor 里已不用的 `pageMotionDuration` import |
| 6 | `pages/S0Splash.ets`、`pages/OnboardingPage.ets` | `router.clear()` 延时 300 → **400**（必须长于 320ms 出场，否则截断尾段） |
| 7 | `pages/OnboardingPage.ets` | 圆点伸缩 160 → **200**（全工程最后一处 <200ms 的页级动效） |
| 8 | `components/PrintSlider.ets` | 新增 `@Local zeroNudge` + `showZeroNudge()`：长按/点「归零」后读数 **1.5s 内换成「已归零」**再换回；行模式与非行模式两处读数同一状态；`aboutToDisappear` 清定时器。宽高/内边距/热区都不动（56 / 18 / 44） |
| 9 | `design/18 §1` | 转场行 250 → 320；新增「全屏看图」行；动效审计行改为 320 + 两处注明 |
| 10 | `engine-ohos/scripts/check-ui-compliance.py` | **新增 rule 22「药丸字」**（`DARK.pillText` 只能压 `pillFill`，数组形式=SymbolGlyph 放行）、**rule 23「全屏动效」**（`this.fullscreen` 翻转必须包在 `animateTo` 里），各带 selftest |

## 3 验收数值

### 3.1 对比度（复算，门槛文字 4.5）

| 皮肤 | textPrimary / bgBase | textTertiary / bgBase |
|---|---|---|
| 负片 | 16.83 | 7.63 |
| 暗袋 | 15.88 | 5.50 |
| 校样 | 14.36 | **4.72** |
| 灯箱 | 14.75 | **4.90** |

全部 ≥4.5（最低 4.72，校样未选中名字）。`qa_tmp/theme-contrast.py`：**164 组，FAIL 0 · ALL PASS**。

### 3.2 动效

- `grep -c "PageTransition(Enter|Exit)({ duration: 320" ` → **30 处 / 15 页**，全仓无 250 残留。
- 全屏层：`FS_FADE_MS = 300` + `animateTo`；`enterFullscreen` / `exitFullscreen` 均包。
- `router.clear()` 延时 400 > 320；引导页圆点 200。
- 剩余 <200ms：仅 `S2Editor FS_DOUBLE_MS = 180`（双击缩放**手势内部**时长，非页级，`design/18` 已注明）。

### 3.3 门禁

```
bash engine-ohos/tests/arkts/run.sh            → EXIT=0（1480 ok，0 failed；qa_tmp/runsh-05921.log）
check-ui-compliance.py --selftest              → SELFTEST 29/29（新增 5 条：药丸字 ×3、全屏动效 ×2）
check-ui-compliance.py                         → 69 处图标 · FAIL 0 · WARN 0 · RESULT: PASS
check-fr-table.py                              → 检查 766 个引用，问题 0 个
check-invisibles.py                            → 干净
qa_tmp/theme-contrast.py                       → 164 组 FAIL 0
build-hap.sh --app                             → hvigor BUILD SUCCESSFUL（ArkTS 0 error / 0 warn）
```

`build-hap.sh --app` 收尾停在「签名 HAP：检查 build-profile.json5 的 signingConfigs」——
`app/build-profile.json5` 是上轮还原后的无签名版本（`doc/00` 0.59.20 行有记录），
编译与版本一致性已通过；随后按用户要求出正式包：

```
bash engine-ohos/scripts/build-app-release.sh          → EXIT=0
  LATENT-v0.59.21-arm64-sign.hap  26,497,749 B  sha256 24ce4314…d32d1f8
  LATENT-v0.59.21.app             15,258,159 B  sha256 30c37ce6…9aa7d2a
  SPIR-V 45 个（与 build-verify 一致）
  verify-release --submit         → RESULT: PASS（profile type=release、acls 0）
  app/build-profile.json5         → 已还原 db0653b2…（出包前的临时签名配置未残留）
```

### 3.4 新增门禁的反证

两条规则都自带「会红 / 会绿」的夹具，`--selftest` 29/29：

| 夹具 | 期望 | 结果 |
|---|---|---|
| `pilltext_off_fill`（药丸外文字用 pillText） | 药丸字 WARN 1 | PASS |
| `pilltext_on_fill_ok`（同链带 pillFill 底） | WARN 0 | PASS |
| `pilltext_glyph_ok`（SymbolGlyph 数组形式） | WARN 0 | PASS |
| `fullscreen_no_animate`（裸翻 fullscreen） | 全屏动效 FAIL 1 | PASS |
| `fullscreen_animate_ok`（包 animateTo） | FAIL 0 | PASS |

现存代码上 rule 22 只报出两条 `imprintFormatCard`（选中底在**父卡片** Column 上），
已按 `// token-exempt` 标注并写明原因；rule 23 在 `S2Editor` 上 0 报。

## 4 未验 / 待办

1. **真机未验**（设备离线）。上机后补：
   - 长按读数 → 截「已归零」（停留 1.5s 内截）；
   - 点照片进全屏 → 0 / 150 / 300ms 三帧 + `hilog -T MOTION`（`[MOTION] fullscreen enter start` 到画面稳定应 ≥300ms）；
   - 四皮肤下族圆钮名字 `uitest dumpLayout` 取色（选中 textPrimary、未选中 textTertiary）；
   - 一次路由页切换的 `[MOTION] enter … start/end` 时间差（应 ≈320ms）。
2. **横屏两帧**（0.59.18 遗留）仍等设备。
3. 0.59.21 正式包已出（`build-app-release.sh`，见 §3.3）；市场文案 `doc/06-上架材料/11-版本说明-0.59.21.md`。
4. `PrintSlider.ets` 工作区里原有的 0.59.19 改动（`.clip(true)`、`+` 盒 26、`responseRegion` x −9）
   经问 bd / be / 2b 三个会话均不是他们的；本轮在其上追加，**未回退**任何一行，特此留痕。

## 5 改动文件

```
app/AppScope/app.json5                         5920/0.59.20 → 5921/0.59.21
app/entry/src/main/ets/model/changelog.ets     新增 0.59.21 条（0.59.20 改为 current:false）
app/entry/src/main/ets/pages/S2Editor.ets      catCircle 名字色；全屏 animateTo；转场 320；2 条 token-exempt
app/entry/src/main/ets/components/PrintSlider.ets  zeroNudge / showZeroNudge / 两处读数 / aboutToDisappear
app/entry/src/main/ets/components/motion.ets   pageEnter/pageExit 320 + 推导注释
app/entry/src/main/ets/theme/palettes.ets      强调色注释版本号 0.59.20 → 0.59.21
app/entry/src/main/ets/pages/*.ets (14 个)     PageTransitionEnter/Exit 320
app/entry/src/main/ets/pages/OnboardingPage.ets 圆点 200；clear 400
app/entry/src/main/ets/pages/S0Splash.ets      clear 400
design/18-UI硬约束与单一来源.md                转场行 / 全屏看图行 / 动效审计行
design/35-v0.59.21-皮肤专属强调色.md           由 design/34-v0.59.20-… 改名并改版本号
design/36-v0.59.21-审核三项修复.md             新增
doc/00-项目总览与路线图.md                     新增 v0.59.21 版本行
doc/05-开发文档/45-FR实现对照表.md              FR-228 版本号；新增 FR-229~231
engine-ohos/scripts/check-ui-compliance.py     rule 22 / 23 + 5 条 selftest
qa_tmp/report-0.59.21-skin-accents(-proposal).md  由 0.59.20 改名
```

## 6 收口文本（供市场文案取用）

```
0.59.21 · 审核反馈修复与四套皮肤专属强调色
- 长按滑杆读数会显示「已归零」，手势有明确回应
- 点照片看大图改为 300ms 淡入，页面切换动效加长到 320ms
- 深色模式下圆钮下的名称在选中时看得清了
- 校样改蓝晒靛、灯箱改青碧，四套皮肤各有专属强调色
```

## 真机补验（2026-11-19 22:55–23:00，`2NP0224A10015764`，0.59.33 / 5933，零安装）

> 设备当时装的是 0.59.33（含 0.59.21 的全部改动）。只做点击 / 截图 / `dumpLayout`，
> **没有改用户数据**：未切换胶片、未导入导出、未改外观。

### 1. 长按滑杆读数（审核驳回「超过 800ms 无响应」）

- 控件：调色 › 温度 读数，`dumpLayout` 实测 bounds `[889,2039][1078,2100]`（clickable=true）。
- 操作：`uitest uiInput longClick 983 2069`（`LongPressGesture duration: 600`）。
- 结果：读数由 `0` 变为 **「已归零」**（琥珀 `accentInk`），同时 toast **「温度已是中性值」**。
- 证据：`qa_tmp/device-05931/40-longpress-zero.jpeg`。该项由「静态已改」升级为 **真机已验**。

### 2. 底部页签文字对比度（驳回项「Text 对比度 1.0」）

从 `34-mask-then-tap.jpeg` 逐控件取样（crop 外扩 4px，背景取中位色，前景取色距前 15% 均值，
sRGB 相对亮度），负片皮肤：

| 控件 | 前景 RGB | 背景 RGB | 比值 |
|---|---|---|---|
| 材料（未选中） | 160,157,154 | 17,16,16 | **7.09** |
| 前期（未选中） | 163,160,157 | 19,17,17 | **7.30** |
| 调色（选中，琥珀） | 91,164,210* | 16,17,20 | **6.97** |
| 印相 | 67,66,65 | 17,17,17 | 1.90 |

\* 该工程「无胶片」，印相页签处于**禁用态**（页面明示「无胶片：印相 / 相纸 / 测光 / 滤镜不参与成像」），
禁用控件不按 4.5:1 判；如实记录，不计为通过也不计为回退。
三处可用文字均 ≥4.5。**仅测了负片皮肤**；校样 / 灯箱需要改用户「外观」设置，未擅自切换，仍待补。

### 3. 页面转场时长（驳回项「11 帧 / 159ms」）

| 路径 | 日志跨度 |
|---|---|
| 首页 → 编辑器 #1 | `22:55:45.211 → 45.527` = **316 ms** |
| 首页 → 编辑器 #2 | `22:56:36.744 → 37.068` = **324 ms** |
| 编辑器 → 首页 | `23:00:01.234 → 01.552` = **318 ms** |

均 ≥200ms，不再出现 159ms。

### 4. 补测：校样 / 灯箱皮肤的对比度（2026-11-19 23:03–23:04，用户批准切换后复原）

设置页「外观」切到校样 → 灯箱 → 复原负片（`43-skin-proof.jpeg` / `44-skin-lightbox.jpeg` / `45-skin-restored.jpeg`）。
取样与 §2 同法（背景取中位色、前景取亮度 2%/98% 极值端），控件 bounds 取自 `ld3.json`：

| 控件 | 校样 | 灯箱 | 负片（§2） |
|---|---|---|---|
| 分组标题「导入与显示」 | **5.48** | **5.41** | — |
| 分段按钮「省内存」 | **16.00** | **16.54** | — |
| 分段按钮「标准」（选中） | **10.72** | **10.82** | — |
| 分段按钮「按原始尺寸」 | **16.09** | **16.60** | — |
| 外观说明「选择编辑时的环境光」 | **5.95** | **5.90** | — |
| 底栏「首页」 | **6.84** | **6.56** | 7.09 |
| 底栏「市场」 | **7.07** | **6.81** | — |
| 底栏「设置」（选中，强调色） | **8.83** | **8.99** | 6.97（调色选中） |

两套浅色皮肤全部 ≥4.5（最低 5.41）。**暗袋未测**（用户只要求校样/灯箱；如需四项齐全再补一次切换）。
外观设置已复原为「负片」，设备停留设置页，未改其它用户数据。
