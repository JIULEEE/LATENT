# 审核驳回修复 A：长按 800ms 无响应 + 图标 7×14vp

- 日期：2026-11-09
- 版本：v0.52.2（**未升版本号**，未打包 arm64）
- 范围：`app/entry/src/main/ets/components/PrintSlider.ets`、`app/entry/src/main/ets/pages/S1Home.ets`、
  同类窄字形页面、`engine-ohos/scripts/check-ui-compliance.py`
- 验收设备：模拟器 `127.0.0.1:5555`（1276×2848，密度 3.5 px/vp）

---

## 驳回一：长按超过 800ms 无响应

### 根因（file:line）

- 控件是调色页参数行右侧读数 `Text`（`PrintSlider.readout()`），审核坐标
  `[[961,1971,1085,2030]]` 与实测 bounds `[953,2040][1086,2103]`（38×18vp @3.5）一致。
- `components/PrintSlider.ets:280-286`：读数注册了 `LongPressGesture(duration: 600)`，
  `onAction` 调 `this.zero()`。
- `components/PrintSlider.ets:211-215`：`zero()` 第一行
  `if (Math.abs(this.value - this.neutralUi) < 1e-9) return;`
  —— 参数已在中性值（截图里就是 `0`）时**直接 return，没有任何画面变化/声音**。
  长按手势本身已经触发（600ms），但用户看到的是一块"死"控件 ⇒ 审核判「长按无响应」。
- 同一份代码里 `zeroLabel()`（`PrintSlider.ets:302`，文字「归零」）也是直接 `zero()`，
  同样在中性值下静默。

### 改法

`PrintSlider.ets:217-235` 新增 `paramLabel()` + `zeroWithFeedback()`：

```ts
private zeroWithFeedback(): void {
  if (Math.abs(this.value - this.neutralUi) < 1e-9) {
    hapticTick();
    promptAction.showToast({ message: `${this.paramLabel()}已是中性值` });
    return;
  }
  this.zero();
  promptAction.showToast({ message: `已归零 · ${this.paramLabel()}` });
}
```

- 长按读数（`PrintSlider.ets:280`）、非行模式读数（`:470`）、点「归零」（`:311`）
  全部改调 `zeroWithFeedback()`。
- 语义保持：单击读数 = 数字输入，长按读数 = 归零；区别在于**长按无论值是否变化都有
  触感 + toast**，且文案随状态不同（`温度已是中性值` / `已归零 · 温度`）。

### 同类排查（全仓 `LongPressGesture`）

| 位置 | 长按 onAction 行为 | 是否有可见反馈 |
|---|---|---|
| `components/PrintSlider.ets:280` | `zeroWithFeedback()` | ✅ 本次修复（toast+触感） |
| `components/PrintSlider.ets:470` | `zeroWithFeedback()` | ✅ 本次修复 |
| `components/PresetSheet.ets:609` | `menuId = meta.id` 打开卡片菜单 | ✅ 原有 |
| `pages/S1Home.ets:1507` | `actionVisible = true` 打开动作面板 | ✅ 原有 |
| `pages/S2Editor.ets:803` | `onCompareStart/End` 原图对比覆盖层 | ✅ 原有 |
| `pages/S7Market.ets:2153` | `menuCardKey = card.key` 打开菜单 | ✅ 原有 |

全仓 `Text(...)` 上带 `.gesture(LongPressGesture` 的只有 PrintSlider 两处，均已修复。

### 实测证据（模拟器）

`uitest uiInput longClick 1019 2071`（读数中心），命令墙钟耗时 **1.713 s**（>800ms）：

```
1794208535.087125500        # 开始
No Error
1794208536.801319800        # 结束 → 1.713s
```

截图 `qa_tmp/reject-toast.jpeg`：toast「**温度已是中性值**」（值本来就 0）。
先点 3 次「+」把参数改成 dirty，再长按 1.7s，截图 `qa_tmp/reject-toast2.jpeg`：
toast「**已归零 · 温度**」，同时状态行显示「参数已改 · 松手后重印（不重跑负片）」。
两条路径都有可见反馈，不再静默。

---

## 驳回二：SymbolGlyph 实际 7×14vp

### 根因（file:line）

- `pages/S1Home.ets:1458-1462`（空态示例卡右侧箭头）：
  `SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(14)`，外面虽然包了
  `Stack().width(16).height(16)`，但**审核量的是 SymbolGlyph 自身 bounds**：
  chevron 窄字形实宽 ≈0.5×14 = 7vp，高 14vp ⇒ 正是驳回的 `7*14vp`。
- 旧版静态检查把「外层 16×16 容器」直接判 PASS，所以本轮前脚本也是 FAIL 0，
  没能拦住这一类。

### 改法

1. `pages/S1Home.ets:1456-1467`：`fontSize(14)` → `fontSize(18)`，并给 SymbolGlyph
   自身显式 `.width(16).height(16)`。
2. 全仓同类（`chevron_*` / `arrow_*` 且字号 <18fp）一并对齐，全部给图标自身
   16×16（不再只靠外层容器）：
   - `pages/S2Editor.ets:704`、`:712`（12fp chevron_left/right）
   - `pages/AboutDetailPage.ets:173`（16fp chevron_right）
   - `pages/EditorGuidePage.ets:529`（16fp chevron_right）
   - `pages/OnboardingPage.ets:303`（16fp arrowshape_up_to_line）
   - `pages/S6Settings.ets:343`（16fp chevron_right）
3. `engine-ohos/scripts/check-ui-compliance.py` 收紧图标规则：
   `box_ok`（`:346`）对窄字形额外要求 `0.5*fontSize >= 8`（即 ≥16fp）才允许用外层容器兜底；
   否则继续按字号估宽判 FAIL。文档头同步说明原因（审核读 SymbolGlyph 自身 bounds）。

### 实测证据（模拟器）

空态首页 `uitest dumpLayout`（`qa_tmp/l-empty2.json`）中该箭头：

```
SymbolGlyph [1062,1612][1118,1668]   → 56 × 56 px
```

同一 dump 里读数 `Text`（代码 38×18vp）为 `133×63 px` ⇒ 密度 3.5 px/vp；
`56 / 3.5 = 16`，即 **16×16vp，宽高均 ≥8vp**（原 7×14vp）。
截图 `qa_tmp/reject-empty2.jpeg`：箭头正常居中显示，未被裁切。
（AGENTS §2.5：模拟器验收，真机待补。）

---

## 静态门禁

### `python engine-ohos/scripts/check-ui-compliance.py`

原文（末尾）：

```
检查 57 处图标 · FAIL 0 · WARN 0 · RESULT: PASS
exit=0
```

新增的长按规则（`check_longpress`，脚本 `:510`）：

```
每个 LongPressGesture( 之后 20 行内必须出现 .onAction(，否则 WARN。
```

为什么只能 WARN：`onAction` 允许抽到方法/Builder 或通过封装的手势对象间接绑定，
静态看不到运行期绑定；且"回调里有没有可见反馈"是语义判断（是否 toast / 弹层 /
状态变化），脚本无法证实。因此该条只提示人工复核，不阻断发布。
本仓当前 `LongPressGesture` 6 处全部带 `onAction`，WARN 0。

自检（`--selftest`）新增 3 例，全部通过：

```
SELFTEST 2 icon_wrapped_ok              PASS  (18fp + 16×16 容器)
SELFTEST 3 icon_narrow_wrapped_fail     PASS  (14fp + 16×16 容器 → icon_fail 1)
SELFTEST 7 longpress_without_action     PASS  (longpress_warn 1)
SELFTEST 8 longpress_with_action        PASS  (longpress_warn 0)
SELFTEST 8/8
exit=0
```

### 其余门禁

```
bash engine-ohos/tests/arkts/run.sh          → all 7 checks passed / tour 10 组断言全部通过
python engine-ohos/scripts/check-invisibles.py .  → exit=0（没有不可见字符）
python engine-ohos/scripts/check-fr-table.py      → 检查 198 个引用，问题 0 个，exit=0
bash engine-ohos/scripts/build-hap.sh --app --abi x86_64
  → BUILD SUCCESSFUL，sign + verify-app success
  → dist/LATENT-v0.52.2-x86_64-sign.hap sha256 a5733f59，HAP 内 .spv 45（期望 45）
```

未升 `versionCode` / `versionName`（仍为 5202 / 0.52.2），未打包 arm64。

## 产物

- `qa_tmp/reject-home.jpeg`、`qa_tmp/reject-empty2.jpeg`、`qa_tmp/reject-editor2.jpeg`
- `qa_tmp/reject-toast.jpeg`（已是中性值 → toast）
- `qa_tmp/reject-toast2.jpeg`（dirty → 已归零 toast）
- `qa_tmp/l-empty2.json`（箭头 bounds）、`qa_tmp/l-editor2.json` / `l-editor3.json`（读数 bounds）
