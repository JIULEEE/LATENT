# deckIcon() 补映射 —— 编辑器 chip 图标不再全变日历

分支：小组件映射表补齐（真机离线：代码 + 编译交付）。
改动文件：**只有** `app/entry/src/main/ets/pages/S2Editor.ets`（`deckIcon()` 一段，+16 行，
4014 → 4030 行）。未改：`pages/EditorGuidePage.ets`（另一支在处理磨砂结构）、
`model/editorGuide.ets`（符号来源，只读参照）、版本号（仍 `0.33.0`，`app/AppScope/app.json5:6`）。
依据：`qa_tmp/report-guide-polish.md` §1.3（10 条补丁）+ §6.3（遗留项）。

---

## §1 补丁（11 条 label → symbol）

### 1.1 diff（插入在 `滚降` 那行之后、兜底 return 之前）

```diff
     if (label === '滚降') return $r('sys.symbol.rays');
+    // 以下 10 条补的是原先落默认分支（全变 calendar）的 label，符号与 editorGuide 的
+    // GUIDE_VISUALS 逐字同源。注意「局部对比范围」在 chip 上的字面量是 '范围'（见 deckLabels），
+    // 按全名写条目会是死条目。
+    if (label === '范围') return $r('sys.symbol.circle_dashed');
+    if (label === '眩光') return $r('sys.symbol.sun_max');
+    if (label === '扫描虚化') return $r('sys.symbol.circle_dashed');
+    if (label === '白点校正') return $r('sys.symbol.sun_max');
+    if (label === '黑点校正') return $r('sys.symbol.moon');
+    if (label === '光晕扩散') return $r('sys.symbol.sun_min');
+    if (label === '去防光晕层') return $r('sys.symbol.moon');
+    if (label === '曝光补偿') return $r('sys.symbol.sun_max');
+    if (label === '显影伽马') return $r('sys.symbol.circle_grid_2x2');
+    if (label === '镜头虚化') return $r('sys.symbol.camera');
+    // 背印 = 画幅/背印层，calendar 就是它的真实语义（GUIDE_VISUALS 里也是 calendar），
+    // 写成显式一条，默认分支才真正只剩「未知 label」。
+    if (label === '背印') return $r('sys.symbol.calendar');
     return $r('sys.symbol.calendar');
```

落位：`app/entry/src/main/ets/pages/S2Editor.ets:2928-2944`（兜底仍是 `:2944`，一行未改）。

### 1.2 11 行映射表（label → symbol → 同源依据）

| # | chip label | 补的 symbol | `GUIDE_VISUALS` 同源条目（`model/editorGuide.ets`） |
|---|---|---|---|
| 1 | `范围` | `circle_dashed` | `vis('局部对比范围', …, circle_dashed)` |
| 2 | `眩光` | `sun_max` | `vis('眩光', VISUAL_SLIDER, sun_max)` |
| 3 | `扫描虚化` | `circle_dashed` | `vis('扫描虚化', VISUAL_SLIDER, circle_dashed)` |
| 4 | `白点校正` | `sun_max` | `vis('白点校正', VISUAL_SWITCH, sun_max)` |
| 5 | `黑点校正` | `moon` | `vis('黑点校正', VISUAL_SWITCH, moon)` |
| 6 | `光晕扩散` | `sun_min` | `vis('光晕扩散', VISUAL_SLIDER, sun_min)` |
| 7 | `去防光晕层` | `moon` | `vis('去防光晕层', VISUAL_SWITCH, moon)` |
| 8 | `曝光补偿` | `sun_max` | `vis('曝光补偿', VISUAL_SLIDER, sun_max)` |
| 9 | `显影伽马` | `circle_grid_2x2` | `vis('显影伽马', VISUAL_SLIDER, circle_grid_2x2)` |
| 10 | `镜头虚化` | `camera` | `vis('镜头虚化', VISUAL_SLIDER, camera)`（`editorGuide.ets:575`） |
| 11 | `背印` | `calendar`（**语义正确，显式化**） | `GUIDE_VISUALS` 里也是 `calendar` |

★ `'范围'` 是「局部对比范围」在 chip 上的**实际字面量**（`S2Editor.ets:2232`
`prints.push('高光提亮', '阴影压暗', '保护范围', '范围')`；全名见 `model/printParams.ets:170`），
按全名写 `'局部对比范围'` 会是死条目，故按 chip 字面量写。

### 1.3 符号存在性（不是「编译过了所以对」）

`$r('sys.symbol.…')` 在 ArkTS 里是字符串资源，拼错不会编译失败、只会在运行时空图标。
所以按**仓内已用**核对新出现的 6 个符号：

```
$ grep -rno "sys\.symbol\.[a-z_0-9]*" --include=*.ets app/entry/src/main/ets | sed 's/.*sys.symbol.//' | sort | uniq -c
     14 circle_grid_2x2
     10 moon
      6 sun_min
      6 circle_dashed
      4 camera_filters
      4 camera
```

其中 `camera` 是本函数**首次**使用，仓内另有 3 处同义用法：
`model/editorGuide.ets:575`（`vis('镜头虚化', … , camera)`，同一语义）、
`pages/S1Home.ets:1345`、`pages/S2Editor.ets:1919`。

---

## §2 覆盖核对（脚本对账，非估）

脚本：`qa_tmp/check-deckicon.py`（字符级状态机解析，跳过 `//`、`/* */` 与 `'…'`，
不用正则猜括号；只取含中文的字面量，`grain_active` 这类取值键天然被排除）。

```
$ PYTHONIOENCODING=utf-8 python qa_tmp/check-deckicon.py ; echo exit=$?
chip label 总数 31 / 命中映射 31 / 落默认 0
LABELS(31): 曝光 | M 滤镜 | Y 滤镜 | 预闪 | 局部对比 | 高光提亮 | 阴影压暗 | 保护范围 | 范围 |
            眩光 | 扫描虚化 | 白点校正 | 黑点校正 | 颗粒 | 颗粒量 | 分层颗粒 | 光晕 | 光晕量 |
            光晕提升 | 光晕扩散 | 去防光晕层 | 耦合 | 耦合量 | 宽容度 | 高光收容 | 阴影提升 | 滚降 |
            曝光补偿 | 显影伽马 | 镜头虚化 | 背印
MAPPED(33): 相纸 | 曝光 | 预闪 | M 滤镜 | Y 滤镜 | 局部对比 | 高光提亮 | 阴影压暗 | 保护范围 |
            颗粒 | 光晕 | 耦合 | 宽容度 | 边框 | 颗粒量 | 分层颗粒 | 光晕量 | 光晕提升 | 耦合量 |
            高光收容 | 阴影提升 | 滚降 | 范围 | 眩光 | 扫描虚化 | 白点校正 | 黑点校正 | 光晕扩散 |
            去防光晕层 | 曝光补偿 | 显影伽马 | 镜头虚化 | 背印
DEFAULT(0): (空)
DEADKEY(2): 相纸 | 边框
exit=0
```

- **「chip label 总数 31 / 命中映射 31 / 落默认 0」** —— 验收 2 达标：业务 label 已无一条命中兜底。
- `DEADKEY(2) = 相纸 | 边框`：**预先存在**的条目（不是本轮加的）。这两项 v0.33.x 已提到
  「胶囊上方的常驻行」，不在 chip 行里出现（`deckLabels()` 注释：`边框已提到胶囊上方的常驻行`、
  `相纸已提到胶囊上方的常驻行`），所以目前无人命中。**本轮故意不删**：常驻行将来若复用
  `deckIcon()` 就直接可用，删了反而留坑；也不改它们的符号（与 `GUIDE_VISUALS` 一致）。
- 兜底 `return $r('sys.symbol.calendar')` 保留在 `:2944`，现在只剩「未知 label」能到（当前为 0 条）。
- tab0（胶片）的 label 来自 `openFilms()`（非字面量），且 tab0/边框/相纸的 `deckChips()`
  高度为 0、**根本不调** `deckIcon()`（`S2Editor.ets:3021-3027` 的 0 高分支），故不参与对账。

---

## §3 门禁

```
$ bash engine-ohos/scripts/build-hap.sh --app
  hvigor BUILD SUCCESSFUL in 3 s 710 ms                       exit=0
  Digest verify result: true / verify: Verify success
  dist/LATENT-v0.33.0-arm64-sign.hap   27,165,618 B   sha256 c86b98a3   26M
  HAP 内 .spv: 44（期望 44）
  产物时间 2026-11-06 11:07

$ ls -l app/entry/build/default/intermediates/loader_out/default/ets/modules.abc
  1708580  11:07      （与我改完的时间同分钟 → CompileArkTS 真重编过，不是 UP-TO-DATE）

$ bash engine-ohos/tests/arkts/run.sh
  PASS 29/29                                                  exit=0

$ python engine-ohos/scripts/check-invisibles.py .
  没有不可见字符                                              exit=0

$ python engine-ohos/scripts/check-fr-table.py .
  检查 88 个引用，问题 0 个                                   exit=0
```

防回退核对：

| 约束 | 结果 |
|---|---|
| 只改 `pages/S2Editor.ets` 的 `deckIcon()` | ✅ 唯一编辑（+16 行：3 行注释 + 10 条映射 + 2 行注释 + 1 条 `背印`） |
| `pages/EditorGuidePage.ets` 零改动 | ✅ 608 行原样（另一支正在改磨砂结构，未触碰） |
| `model/editorGuide.ets` 零改动 | ✅ 只读参照，符号逐字同源 |
| 不升版本号 | ✅ `app/AppScope/app.json5:6` 仍 `0.33.0` |
| 参数区 84vp / 胶囊 57vp / 卡片行无空带 | ✅ 未碰任何尺寸与 `deckLabels()` / `deckChips()` 结构，chip 行仍是 `height(0)` 的 tab0 分支 |
| 已有映射未改语义 | ✅ 22 条旧条目逐字保留（含 `背印` 之外的 `局部对比`→`circle_grid_2x2`） |

---

## §4 未验证

1. **真机 0 台**：10 个新图标在 14pt 圆底里的实际视觉重量（尤其 `camera` / `circle_grid_2x2`
   这类细线条在 30vp 圆内是否糊成一团）未看；只有编译与符号存在性证据。
2. **`sun_min` / `sun_max` 的辨识度**：`光晕扩散`（`sun_min`）与 `眩光`/`白点校正`/`曝光补偿`
   （`sun_max`）在同一屏并排时，用户能否一眼区分（说明页 `GUIDE_VISUALS` 用的是同一对，属
   一致性优先的取舍，不是新引入的问题）。
3. `DEADKEY(2) = 相纸 | 边框` 的存废属结构决策（常驻行是否复用 `deckIcon()`），本轮按
   「最小改动」保留，需 owner 定。

---

## 摘要（6 行）

1. 只改 `app/entry/src/main/ets/pages/S2Editor.ets` 的 `deckIcon()`：`:2928-2943` 插入 10 条映射
   + 1 条显式 `背印`，兜底 `calendar` 仍在 `:2944`（+16 行，4014 → 4030）。
2. 符号全部与 `model/editorGuide.ets` 的 `GUIDE_VISUALS` 逐字同源：范围/扫描虚化→`circle_dashed`、
   眩光/白点校正/曝光补偿→`sun_max`、黑点校正/去防光晕层→`moon`、光晕扩散→`sun_min`、
   显影伽马→`circle_grid_2x2`、镜头虚化→`camera`、背印→`calendar`。
3. 「局部对比范围」按 chip 实际字面量 `'范围'` 写（`S2Editor.ets:2232`），按全名写会是死条目。
4. `camera` 是本函数首次使用，已核仓内 3 处同义用法（`editorGuide.ets:575`、`S1Home.ets:1345`、
   `S2Editor.ets:1919`），排除「拼错的 symbol 只会在运行时空图标」这一类静默失败。
5. 覆盖核对（`qa_tmp/check-deckicon.py`）：**chip label 总数 31 / 命中映射 31 / 落默认 0**；
   `DEADKEY(2) = 相纸 | 边框` 为预先存在、现无人命中的条目，故意保留。
6. 门禁全绿：`build-hap.sh --app` exit=0（sha256 `c86b98a3`、`.spv` 44/44、`modules.abc` 11:07 重编）、
   `tests/arkts/run.sh` PASS 29/29、`check-invisibles.py` 0、`check-fr-table.py` 88 引用 0 问题；
   真机观感（图标辨识度）未验证。
