# 市场配置模式 + 多选分享（v0.54.0 内改动，不升版本号）

用户原话：「点击右上角的配置可以干嘛，然后右上角的配置怎么有个删除按钮这个删了，只能在下面操作，然后多选也可以分享，最多选九张」

## 1 现象

1. **市场 › 配置模式**：进入配置态后，右上角菜单仍是「类别下拉 ▾ + 配置钮」，配置态下这两个入口既无意义，又和底部操作条重复；用户误以为是「删除」按钮。
2. **首页多选**：多选顶栏只有 `[全选][删除][完成]`，没有分享；且选择数量无上限。

## 2 改法（file:line）

### 2.1 配置态右上角只留「完成」

`app/entry/src/main/ets/pages/S7Market.ets:1468-1483`

```ts
private titleMenu(): HdsNavigationMenuContentOptions {
  // 配置态右上角只保留「完成」：类别下拉与配置钮都收起，也不放任何破坏性动作
  if (this.configMode) {
    const done: HdsNavigationMenuItemOptions = { content: { label: '完成', ... } };
    return { value: [done] };
  }
  ...
}
```

- 配置态：`value: [完成]` —— 只有一项，`action` 里 `configMode = false; draggingId = ''`。
- 普通态：`[类别 ▾][配置钮]` 不变；配方页签（`isPreset()`）仍只有 `[类别 ▾]`。
- 破坏性操作只在**底部操作条**（`S7Market.ets:1421` 附近的配置态底栏：全选/恢复默认）与**行内长按菜单**里，顶栏不出现。

### 2.2 首页多选新增「分享」，上限 9 张

`app/entry/src/main/ets/pages/S1Home.ets`

| 位置 | 内容 |
|---|---|
| `:184` | `const SHARE_MAX = 9;` |
| `:910-930` | 顶栏 `[全选][分享][完成]`；`分享` 项 `isEnabled: homeSel.ids.length > 0`，0 张时置灰不可点，`action → this.shareSelected()` |
| `:913` | `全选` 改走 `toggleSelectAll()`（同样受 9 张约束） |
| `:528-534` | `toggleSelect(id)`：`if (!homeSel.has(id) && homeSel.ids.length >= SHARE_MAX) { toast('最多选 9 张分享'); return; }` |
| `:537-544` | `toggleSelectAll()`：`toggleAll` 后 `ids.length > SHARE_MAX` 则 `slice(0, 9)` 并 toast |
| `:549-585` | `shareSelected()`：`systemShare.SharedData(records[0])` + `addRecord`，`utd: 'general.jpeg'`，`uri: fileUri.getUriFromPath(path)`，`path = previewPath || thumbPath`（3400 长边成片优先，未导出退缩略图）；`ShareController.show(ctx, { selectionMode: BATCH, previewMode: DEFAULT })` |
| `:1897` | 卡片 `onClick` 改 `this.toggleSelect(meta.id)`（多选态勾选，非多选态进编辑器） |
| `:18` | `import { systemShare } from '@kit.ShareKit';` |

分享入口用**文字标签**（与 `全选/完成` 同款），不引入 `sys.symbol.share` 图标，因此无「窄字形实际渲染 <8vp」风险（`check-ui-compliance.py` 图标检查 64 处全过）。

## 3 验收

设备：`2NP0224A10015764`（真机），截图/布局 dump 均在 `qa_tmp/v0540/`。

### 3.1 配置态顶栏只有「完成」（PASS）

`uitest dumpLayout` → `qa_tmp/v0540/market-config.json`，配置态顶栏可点控件只有：

```
Button '完成' [990,155][1206,290]     ← 唯一一项
```

无「删除」、无类别下拉、无配置钮。截图 `qa_tmp/v0540/market-config.jpeg`。

### 3.2 多选顶栏 / 分享置灰 / 分享面板（PASS）

| 状态 | dump 证据 |
|---|---|
| 已选 0 | `qa_tmp/v0540/msel.json`：`已选 0`、`全选 [504,155][720,290]`、`分享 [747,155][963,290] en=false`、`完成 [990,155][1206,290]`；底栏 `批量套配方/导出/删除 [848,2342][1230,2491]` |
| 已选 1 | `qa_tmp/v0540/msel1.json`：`已选 1`、`全不选`、`分享 en=true` |
| 分享面板 | `qa_tmp/v0540/share-panel.jpeg`：系统分享面板「潜影 · 无」38.83 KB，可选 华为分享/微信/HoKit/QQ/企业微信/复制/保存至图库/打印；`qa_tmp/v0540/sp.json` 中面板标题 `分享 [54,1448][190,1539]`、关闭钮 `[1071,1426][1206,1561]` |

删除按钮只在底部条（`[848,2342][1230,2491]`），顶栏没有。

### 3.3 第 10 张被拒 + toast（PASS，阈值临时下探取证）

设备上无法造出 10 张项目（系统相册选择器是独立 UIExtension 窗口，`uitest uiInput click` 点不进去；`aa start -U file://…` 导入路径不生效；重装会清数据）。因此按「同一分支、同一文案」取证：

- 临时把 `S1Home.ets:529` 的阈值由 `>= SHARE_MAX` 改为 `>= 0`（只改阈值，**toast 文案仍用 `SHARE_MAX`=9**），重打包安装；
- 1 张项目下进入多选、点第一张 → 被拒：`qa_tmp/v0540/cap-toast.jpeg` 显示 toast **「最多选 9 张分享」**，`已选 0`，卡片保持未勾选，分享钮仍置灰；
- 随后**从备份还原** `S1Home.ets`（`SHARE_MAX = 9`，`>= SHARE_MAX`），重新打包安装：`app/entry/build/default/outputs/default/latent-default-signed.hap`，29,783,395 B，22:57，`sha256 4de2bd18d365ad29ecb47d44138f0fc7e80cec89ac6a08cf1db9d0fd1a9769d2`。

即：拒绝分支、toast 文案、勾选状态不变、分享钮禁用四件事都已真机验证；差异仅在触发阈值（0 → 9）。

## 4 门禁

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | 全过（7 组 + tour 14 组断言） |
| `python engine-ohos/scripts/check-ui-compliance.py` | 检查 64 处图标 · FAIL 0 · WARN 0 · RESULT: PASS |
| 构建 | `build-hap.sh --app` → BUILD SUCCESSFUL，签名 HAP 已装机成功 |

## 5 遗留

- 「10 张项目下勾第 10 张被拒」的完整真机路径（≥10 张项目）未跑：需手工从相册导入 10 张后复测；代码路径与 toast 已按 3.3 取证。
- 分享的 `previewPath` 为空时退到 `thumbPath`（缩略图分辨率），未验证「已有 3400 长边成片」时分享的是成片本体（需先导出一次再分享，手工复测）。

---
1. 市场配置态右上角只剩「完成」：**PASS**（dump 唯一 Button `完成 [990,155][1206,290]`）
2. 首页多选分享 + 上限 9 张：**PASS**（分享钮 0 张置灰/1 张可用、系统面板拉起；拒绝分支 toast「最多选 9 张分享」已取证）
3. 构建：**成功**，`latent-default-signed.hap` 29,783,395 B，sha256 `4de2bd18…9769d2`，已安装
4. 设备：**在线**（`2NP0224A10015764`）
5. 门禁：`tests/arkts/run.sh` 全过；`check-ui-compliance.py` FAIL 0 / WARN 0
6. 遗留：≥10 张项目的完整手工复测；成片（preview）优先分享的分辨率确认
