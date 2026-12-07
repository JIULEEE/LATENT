# 0.59.23 · 市场分类条「点击后看不出选中」修复

> 版本：**0.59.23 / 5923**（`app/AppScope/app.json5` 本轮写入）。日期 2026-11-18。
> 设备：**离线**，真机待验。正式包已出（`build-app-release.sh`，见 §4.2）。
> 设计记录：`design/37 §7`；FR：`FR-233`。

---

## 1 现象

用户上线后反馈：「这个 tab 的切换没有选中效果」。

复现路径：市场 → 任一类 → 点分类条里的「黑白负片」。列表确实只剩黑白负片，
但被点的那颗胶囊**外观不变**：既没有变成实心 `pillFill`，其他胶囊也没有回到未选中样式。
换句话说筛选生效、选中态永远停在首帧。

## 2 根因

`filterChip` 的签名把选中状态**按值**传进 `@Builder`：

```ts
@Builder
filterChip(label: string, on: boolean, onTap: () => void) {
  Text(label)
    .fontColor(on ? DARK.pillText : DARK.textSecondary)
    ...
}
// 调用：this.filterChip(group, this.filterGroup === group, () => this.selectGroup(group))
```

ArkUI 的 `@Builder` 参数默认按值传递：**参数本身变化不会触发 builder 内的 UI 刷新**。
`filterGroup` 改动后，外层 `categoryStrip` 会重新求值，但 `filterChip` 生成的节点没有登记
任何状态依赖，于是继续沿用首次渲染的样式。列表没这个问题，是因为 `sections()` 在
普通 builder 里现读 `filterGroup`。

## 3 改法

| # | 位置 | 改动 |
|---|---|---|
| 1 | `pages/S7Market.ets#filterChip` | 签名 `(label, on, onTap)` → `(label, kind, onTap)`；颜色/描边/`accessibilityText` 全部改成 `this.chipOn(kind, label)` |
| 2 | `pages/S7Market.ets#chipOn` | 新增：`all` = 两个筛选都为空；`g` = `filterGroup === label`；`b` = `filterBrand === label` |
| 3 | `pages/S7Market.ets#categoryStrip` | 调用点改为传常量 `'all'` / `'g'` / `'b'`（配方页的「官方配方 / 我的配方」也是 `'g'`） |
| 4 | `pages/S7Market.ets#marketList` | 同类隐患：`sectionHeader(sec.title, sec.rows.length)` 的条数也按值传参，筛选后分组头会显示旧条数；把行数并入 section 的 `ForEach` key（`${title}_${rows.length}`） |
| 5 | `design/37 §7` | 记录规则：可选控件的外观状态一律在 builder 内读，参数只传常量或稳定回调 |

选择这个写法而不是 `$$`：`on` 是表达式（`this.filterGroup === group`），`$$` 只能包状态变量本身；
工程里已能正常工作的 `kindMenuItem(k, …)`（内部读 `this.kind`）与 `S2Editor#pillOn` 都是同一套。

## 4 验收数值

```
bash engine-ohos/tests/arkts/run.sh       → EXIT=0（1494 ok；changelog 356 / palette 49 / 其它 45 等全 0 failed；qa_tmp/runsh-05923.log）
check-ui-compliance.py --selftest         → SELFTEST 29/29
check-ui-compliance.py                    → 检查 69 处图标 · FAIL 0 · WARN 0 · RESULT: PASS
check-fr-table.py                         → 检查 778 个引用，问题 0 个
check-invisibles.py .                     → 干净
build-hap.sh --app                        → hvigor BUILD SUCCESSFUL（6.2 s）
                                            签名段按预期停在 build-profile.json5 的 signingConfigs（编译校验用）
```

### 4.2 正式包（用户要求「打个 .app」）

```
bash engine-ohos/scripts/build-app-release.sh  → EXIT=0
  LATENT-v0.59.23-arm64-sign.hap  26,505,974 B  sha256 84c7d967…05c00539
  LATENT-v0.59.23.app             15,262,242 B  sha256 2b3c0472…4a1529d7
  SPIR-V 45 个（与 build-verify 一致）
  verify-release --submit         → RESULT: PASS（profile type=release、acls 0）
  app/build-profile.json5         → 已还原（git status 干净）
  同版本 unsigned HAP（13:04 的编译产物）→ 归档 dist/archive-v0.59.23-20261118/
```

选中/未选中的可辨识度未变：`pillFill` vs `wash` 在四皮肤上的实心差 **12.73–17.39**，
文字 `pillText / pillFill` **15.80–19.67**、`textSecondary / wash` **5.53–6.79**（`design/37 §5` 复算）。

### 4.1 changelog 档位

`RELEASE_NOTES` 0.59.23 三条（测试断言 items 必须 3–6 条）：
「修复市场分类条点击后看不出选中了哪一类的问题」「选中的分类现在会变成实心胶囊，未选中是描边样式」
「筛选后分组标题的条数会立即更新」。

## 5 未验 / 待办

1. **真机待验**（设备离线）：胶片页点「黑白负片」→ 该胶囊变实心白、其余回描边、分组头计数同步；
   再点一次回「全部」；点品牌后类型胶囊自动取消；配方页「我的配方」同理。
2. 正式包已出（§4.2）：`engine-ohos/dist/LATENT-v0.59.23.app`（15,262,242 B）；市场文案见 `doc/06-上架材料/13-版本说明-0.59.23.md`。
3. 0.59.22 的真机项（四个页签分类条取帧、`dumpLayout` 读胶囊 bounds）与 0.59.21 的三项仍待补。

## 6 改动文件

```
app/AppScope/app.json5                          5922/0.59.22 → 5923/0.59.23
app/entry/src/main/ets/model/changelog.ets      新增 0.59.23 条（0.59.22 改 current:false）
app/entry/src/main/ets/pages/S7Market.ets       filterChip 内部读状态 + chipOn；section key 带行数
design/37-v0.59.22-市场分类条.md                 §7 记录按值传参规则
design/18-UI硬约束与单一来源.md                  无改动（尺寸未变）
doc/00-项目总览与路线图.md                       新增 v0.59.23 版本行
doc/05-开发文档/45-FR实现对照表.md               新增 v0.59.23 追加节 + FR-233
qa_tmp/report-0.59.23-chip-selection.md          本报告
```

## 7 收口文本

```
0.59.23 · 分类条选中态修复
- 点市场分类条里的类型/品牌，被选中的胶囊会变成实心，未选中是描边
- 筛选后分组标题的条数会立即更新
```
