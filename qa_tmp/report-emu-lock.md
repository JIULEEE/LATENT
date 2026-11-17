# 模拟器交互失灵：取证 → 根因 → 修复 → 回归（v0.34.6 / 3406）

设备：HarmonyOS 6.1.1 模拟器 `127.0.0.1:5555`（x86_64 / API 24 / 无 Vulkan）
产物：`engine-ohos/dist/LATENT-v0.34.6-x86_64-sign.hap`（装机）、`LATENT-v0.34.6-arm64-sign.hap`（发布门禁）

---

## §1 复现

装 x86_64 包（arm64 包在本机装不上：`install parse native so failed ... Abi type ... does not match`）→ `aa start -a EntryAbility -b com.latentfilm.app` → 等 20 s。

| 动作 | 坐标 | 改前结果（0.34.5） |
| --- | --- | --- |
| 点第一张照片（`[56,360][326,630]`） | `191 495` | 无反应：`emu-s3.jpeg` / `emu-s4.jpeg` 与 `emu-s0.jpeg` **字节数完全相同**（214488 / 214443），`hilog -x \| grep A0d005` 无新行 |
| 点右上「＋」（`[1080,164][1220,304]`） | `1150 234` | 无反应 |
| 点底栏「市场」（`[477,2512][799,2680]`） | `638 2600` | **切换成功**（`emu-s2.jpeg`） |

用户原话三条全部命中：「只能点击 tab」「点击图片没反应」「tab 上面点了都没反应」。

## §2 证据（dump 关键行）

`qa_tmp/emu-d0.json` / `emu-d1.json` / `emu-d3.json`（152 节点，三次点击前后完全一致）：

```
Image '' [56,360][326,630] hitTestBehavior=HitTestMode.Default  clickable=true   ← 卡片本身可点，链路无 Block
6 Column '' [0,137][1276,2848] HitTestMode.None     ← EdgeFadeTop 外层：整页尺寸
  7 Column '' [0,332][1276,381]  Default            ← 渐变条（14vp）
  7 Blank  '' [0,381][1276,2848] Default            ← Blank 撑满剩余高度（吃触摸的真凶之一）
6 Column '' [0,137][1276,2848] HitTestMode.None     ← EdgeFadeBottom 外层
  7 Blank  '' [0,137][1276,2799] Default
  7 Column '' [0,2799][1276,2848] Default           ← 渐变条
```

底栏 `Column [477,2512][799,2680]` 在蒙层**之后**，所以只有它能点。

日志（改前）：点照片后 `latent.log` 无任何 `project: open` / `materials:` 行 —— 事件根本没进业务层。

## §3 根因（代码行）

`app/entry/src/main/ets/components/EdgeFade.ets`（v0.34.5）：

```ts
Column() {
  Column().width('100%').height(edgeFadeTopHeight()).linearGradient({...})   // HitTestMode.Default
  Blank()                                                                   // HitTestMode.Default
}
.width('100%').height('100%')
.hitTestBehavior(HitTestMode.None)   // 只关自己，不递归 → 子节点照常吃触摸
```

- `HitTestMode.None` **不递归**：外层 `None` 挡不住子节点 `Default` 参与命中测试。
- 外层 `width/height 100%` → 蒙层 = 整页，无死角。
- 使用方 7 页全中招：`S1Home.ets:1655-1656`、`S7Market.ets:1471-1472`、`S6Settings.ets:902-903`、`S8Storage.ets:488-489`、`AboutPage.ets:219-220`、`SampleMatrixPage.ets:400-401`、`EditorGuidePage.ets:661`。
- **`S2Editor.ets` 不 import EdgeFade**（全仓 grep 确认）→ 编辑器里没有第二处锁；用户说的「点图片/滑胶片没反应」是**入口被首页蒙层挡死**，不是编辑器坏了。
- 渲染锁成对性核对（本次未改）：`EditorVM.ets:327 beginRender()` 唯一入口且首句 `canEnterRender(engineState==='done', mock)` 不过就 `markUnsupported()`；`EditorVM.ets:342 endRender()` 唯一出口走 `endStateFor()`，永不返回 `'render'`；`RENDER_WATCHDOG_MS = 8000` 兜底；`S2Editor.ets:4107` 的 Block 只在 `renderState==='render'` 时存在，且是照片 Stack 的子节点（`S2Editor.ets:4082`），尺寸=照片。

## §4 修复

`components/EdgeFade.ets` 两个 Builder：**每一层**都 `.hitTestBehavior(HitTestMode.None)`，去掉 `Blank()`，改用 `justifyContent(FlexAlign.Start / End)` 定位；文件头补 ★ 注释说明「`None` 不递归」这个坑。

另：`app/AppScope/app.json5` → `versionCode 3406` / `versionName "0.34.6"`。

## §5 改前 / 改后（五项）

| # | 动作 | 改前 | 改后（0.34.6，`qa_tmp/v346-*.json`） |
| --- | --- | --- | --- |
| a | 页签「印相」`412 2700` | 参数区不动 | dump 出现 `曝光 [56,2127][148,2180]`、`相对中性`、chips `曝光/M 滤镜/Y 滤镜/预闪/局部对比` |
| b | chip「M 滤镜」`385 2536` | 无反应 | 读数行 `曝光 … ×` → `M 滤镜 … CC` |
| c | 胶片卡 Portra 160 `665 2330` | 无反应 | `latent.log`：`materials: film=kodak_portra_160 print=kodak_portra_endura` → `history: push shoot/胶片 depth=1` → `render: end full -> full`；画面切「原图 / 成品」分屏 |
| d | 照片 `638 1142` | 无反应（进不了编辑器） | 进全屏层（`点按退出` + 倍率钮 `2.5×`）；全屏内点倍率钮 `1164 2736` → 徽标 `2.5×`→`1×`（zoom 变化） |
| e | 胶片行横滑 `1100 2330 → 250 2330` | 无反应 | `Portra 400 / Portra 160 / Gold 200` → `Gold 200 / Ektar 100 / Portra 800 / UltraMax 400` |

旁证：首页「＋」弹出「导入照片」面板（从图库/从文件/相机原始格式）；市场点行进「材料详情」；设置可滚动、可拨「模拟渲染（仅调试）」（设备端 `latent_debug` 里 `mock_render` `true`→`false`→`true`）。

unsupported 态解锁验证：关掉模拟渲染后 `latent.log` 记 `spk_engine_create: FAILED stage=create error=Vulkan math probe differs from exact product residual at index 3 (got 9.14767638e-41, want -1.50680535e-08)`，照片区显示「当前设备不支持引擎渲染」+ 重试/查看诊断，此时点「印相」仍生效（`qa_tmp/ed8.json` 出现 `曝光/相对中性/1.00 ×`）。

## §6 门禁

- `build-hap.sh --app --abi x86_64 --rebuild-engine` → `dist/LATENT-v0.34.6-x86_64-sign.hap`（27 395 957 B，sha256 `7c405140…`，SPIR-V 44/44）
- `build-hap.sh --app --abi arm64 --rebuild-engine` → `dist/LATENT-v0.34.6-arm64-sign.hap`（27 250 941 B，sha256 `63d5b2be…`，`libs/arm64-v8a/liblatent.so` 1 396 288 B）
- 注释补全后按 `--app`（不重建引擎）重新出过一轮包，装的是这一版；再跑 a/b/c/e 四项烟测：`曝光` → `M 滤镜 … CC`、`materials: film=kodak_portra_160`、卡片行变 `Gold 200 / Ektar 100 / Portra 800`（`qa_tmp/f1–f4.json`、`qa_tmp/latent-final.log`）
- `verify-release.sh LATENT-v0.34.6-arm64-sign.hap` → **RESULT: PASS**（SPIR-V 44、profiles 34、字体 5、versionName 0.34.6、versionCode 3406、权限 2 项、arm64 符号 4/4 齐、封面 27/27+7/7+10、无不可见字符、FR 表可解析、签名验签通过）
- `verify-release.sh LATENT-v0.34.6-x86_64-sign.hap` → 5 FAIL（`没有 arm64-v8a` + 4 个 arm64 符号缺失）——**预期**，该脚本是 arm64 发布门禁，x86_64 包只用于模拟器
- `python engine-ohos/scripts/check-invisibles.py .` → 「没有不可见字符」，exit 0
- `python engine-ohos/scripts/check-fr-table.py` → 「检查 103 个引用，问题 0 个」

## §7 未验证

1. **双击缩放的真手势**：`uitest uiInput doubleClick` 合成不出 ArkUI 的 `TapGesture({count:2})`（两次 click 间隔不可控），改用全屏层右下倍率钮取证（与双击共用 `toggleZoom()`/`zoom`）。真机手指双击需人工确认。
2. **捏合缩放 / 长按对比 / 双指拖动**：同上，uitest 无法合成多指与长按+移动组合；已于 v0.34.3 真机验收覆盖，本轮不改代码。
3. 其它 EdgeFade 页（`S8Storage` / `AboutPage` / `SampleMatrixPage` / `EditorGuidePage`）只做了代码层同构修复，未逐页点测；首页/市场/设置/编辑器已实测。
4. 编辑器 unsupported 态下 `loadingLabel()` 的「准备中」文字（`S2Editor.ets:270`）与不支持卡片有 1 处文字层重叠（观感），未在本次修复范围。
