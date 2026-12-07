# 0.59.21 · 皮肤专属强调色（校样 A 蓝晒靛 / 灯箱 C 青碧）

> 版本：**0.59.21 / 5921（与审核三项修复同批）**。该批原写 0.59.20，随后发现 0.59.20 已被
> 「HSL / 平衡标题行」那轮占用并出包（`app.json5` 曾到 5920），按「不插空版本」规则顺延到 **0.59.21**；
> `app.json5` / `changelog.ets` 由本轮收口代理写入（见 `qa_tmp/report-0.59.21-review-fixes.md`）。
> 日期 2026-11-18。设备：离线（`hdc list targets` = 空），**真机未验**。

---

## 1 现象

用户 2026-11-18 截图圈出「设置 › 外观」里的**校样 / 灯箱**两枚色块：两颗都是深棕点，并排时分不开。

根因：四套皮肤里三套共用琥珀 `#E8A33D`，而选择器圆点读的是 `accentInk`（带过对比度的深色版）——
校样 `#7C4E0C` 与灯箱 `#8A5A10` **色相只差 5°、明度差 2 LSB**，肉眼几乎同色。0.59.18 只把暗袋分出去，没动这两档。

（用户在同一次反馈里还提了"选中后白字看不清"：按生成 HTML 核对，四档选中时的名字色是
负片 `#EDEDEF`/暗袋 `#EDE6DC`（浅压深底）、校样 `#1B1A16`/灯箱 `#131A23`（深压浅底），**四档都可读，没有白字**。
该项未改动，待用户确认看到的是哪一块。）

## 2 改法

用户在 `qa_tmp/skin-accent-preview.html`（可交互预览，四枚圆点 + 设置页 + 编辑器 + 对比度表实时联动）
里看完 A/B/C/现状后选定：**校样 A、灯箱 C**。

| 皮肤 | 旧 | 新 |
|---|---|---|
| 校样 `accent` / `accentPressed` / `accentGhost` | `#E8A33D` / `#C98528` / `rgba(232,163,61,.22)` | **`#7FB3EA` / `#5F96D4` / `rgba(127,179,234,.22)`** |
| 校样 `accentInk` | `#7C4E0C` | **`#1B4B8F`**（`onAccent` 不变 `#0B0B0C`） |
| 灯箱 `accent` / `accentPressed` / `accentGhost` | `#E8A33D` / `#C98528` / `rgba(232,163,61,.22)` | **`#68C7B4` / `#4AAC99` / `rgba(104,199,180,.22)`** |
| 灯箱 `accentInk` | `#8A5A10` | **`#0B6055`**（`onAccent` 不变 `#0B0B0C`） |
| 负片 / 暗袋 | 琥珀 / 安全灯红 | **不动** |

只改 `PROOF` / `LIGHTBOX` 各 4 个字段（`onAccent` 无需动）。**页面、组件、引擎零改动。**

## 3 验收数值

### 3.1 数据契约门禁（`engine-ohos/tests/arkts/palette.test.mjs`）

```
结果：49 项通过，0 项失败（对比度 24 条，ColorTokens 26 字段）
```
（测试里的配对是通用的 `accentInk/bgBase`、`onAccent/accent`，没有写死琥珀 → **本项无需改测试文件**。）

### 3.2 对比度镜像（`qa_tmp/theme-contrast.py`）

```
共 164 组，FAIL 0 组 · ALL PASS
```

| 配对（门槛 4.5） | 校样 A | 灯箱 C |
|---|---|---|
| `accentInk / bgBase` | 7.07 | 6.28 |
| `accentInk / bgRaised` | 8.29 | 7.31 |
| `onAccent / accent` | 8.94 | 9.76 |
| 盘 / 照片浮钮板（门槛 3.0） | **3.28** | **3.58** |
| 盘 / bgRaised（填充可见性，无门槛） | 2.13 | 1.98 |

按下态与 ghost 底（只升不降）：

| | onAccent / pressed | ink 压 ghost(浮层) | ink 压 ghost(底) | pressed / 浮层 |
|---|---|---|---|---|
| 校样 A | 6.37 | 7.09 | 6.23 | 2.99 |
| 灯箱 C | 7.17 | 6.33 | 5.59 | 2.69 |

### 3.3 静态门禁

```
bash engine-ohos/tests/arkts/run.sh     → EXIT=0（0 条失败，1464 条 ok；日志 qa_tmp/runsh-05920.log）
check-ui-compliance.py ：检查 69 处图标 · FAIL 0 · WARN 0 · RESULT: PASS（徽标环 12 组 ≥2.0）
check-fr-table.py     ：检查 755 个引用，问题 0 个
check-invisibles.py   ：干净
```

### 3.4 为什么填充必须亮（不能直接上深靛）

照片上三颗浮钮/徽标用**四皮肤共用的固定深板**（`stage #0F0F11 @0.70`），压纯白照片合成 `#575758`：

| accent | 盘 vs 白照片板 |
|---|---|
| 琥珀 `#E8A33D` | 3.35 |
| 深靛 `#1B4B8F` | **1.19（❌ 等于看不见）** |
| 亮靛 `#7FB3EA`（本轮采用） | **3.28** |

所以浅色档维持"**accent = 亮填充、accentInk = 深墨**"两层结构，深色只允许出现在文字/图标/圆点上。
**代价**：照片上那颗选中盘比现在的琥珀浅一档。用户选定 A/C 时即已知此约束（预览页 §4/§5 有说明）。

## 4 未验 / 待办

1. **真机未验**：本项做代码与门禁时设备离线（`hdc list targets` = 空）。上机后补三帧：
   校样与灯箱皮肤下的**设置页**（看圆点四色、选中描边）、**编辑器**（滑杆填充、脏值、页签、浮钮选中盘）、
   **市场页**（配方卡）。取帧路径建议 `qa_tmp/device-05920/`。
2. **横屏**：同属 0.59.18 的遗留项（暗袋横屏两帧），设备回连时一并补。
3. **版本与 changelog**：已收口 —— `app.json5` 5921 / 0.59.21，`changelog.ets` 顶部新增 0.59.21 条（含本项）。
4. `check-ui-compliance.py` 的 `SELFTEST_PALETTES` 常量里仍是旧校样/灯箱值 —— 那是 `--selftest` 的合成夹具，
   不是生产镜像（rule 17/21 运行时都从 `palettes.ets` 现读），**故意不改**。

## 5 改动文件

| 文件 | 改动 |
|---|---|
| `app/entry/src/main/ets/theme/palettes.ets` | `PROOF` / `LIGHTBOX` 各 4 字段换色 + 注释记录来源；暗袋注释里的"负片/校样/灯箱共用琥珀"改为"校样蓝晒靛、灯箱青碧各自独立" |
| `qa_tmp/theme-contrast.py` | 校样/灯箱 accentInk 三组、onAccent 对、ACRYLIC_FG 的 accent |
| `design/18-UI硬约束与单一来源.md` | §1.5 校样/灯箱强调策略行 + 新增 v0.59.21 例外说明 |
| `design/35-v0.59.21-皮肤专属强调色.md` | **新增**：现象、方案与选择、数值、约束、改动面 |
| `doc/05-开发文档/45-FR实现对照表.md` | 新增 `v0.59.21 追加` 节 + **FR-228** |
| `qa_tmp/skin-accent-preview.html` | 默认选中改为 **校样 A / 灯箱 C**（与落地一致） |
| `qa_tmp/report-0.59.21-skin-accents-proposal.md` | 追加"已定稿"记录 |

未改：`theme/tokens.ets`、`theme/glass.ets`、任何页面、任何引擎代码、`app.json5`、`changelog.ets`。

## 6 收口文本（供收口代理取用）

```
0.59.21 · 四套皮肤各自专属强调色
- 校样改蓝晒靛：亮填充 #7FB3EA、深墨 #1B4B8F
- 灯箱改青碧：亮填充 #68C7B4、深墨 #0B6055
- 负片琥珀、暗袋安全灯红不动；选择器四枚圆点排成温度色相轴
```
