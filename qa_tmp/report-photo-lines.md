# 编辑器照片区「多余三条线」修复报告

版本：**本轮不改版本号**（未触碰 `app/AppScope/app.json5`）
构建：`hvigorw assembleHap --no-daemon`（x86_64，模拟器联调包，未出发布包）
验收环境：HarmonyOS 模拟器 `127.0.0.1:5555`（`aa start --ps mockRender true`）

---

## 1. 三条线各自的真实来源

| 线 | 来源 | 结论 |
|---|---|---|
| ① 照片顶边琥珀横线 | `app/entry/src/main/ets/viewmodels/EditorVM.ets` `mockFrame()`（改前 `markY = reprint ? 0.12 : 0.08` 分支） | **不是 UI 浮层**，是模拟器 mock 合成帧**烧进像素**的标记线色值 `(232,163,61)` = `#E8A33D` |
| ② 左上→右下的斜线 | 同函数 `mockFrame()`（改前 `const diag = Math.abs(y * width - x * height)` 分支） | **不是九宫格/分屏线**，是 mock 帧的对角线标记（+24/+20/+14） |
| ③ 白色竖线 | `pages/S2Editor.ets` `CanvasStage` 的分屏中线（`splitMode && !cropActive`） | **正常**，保留；裁切态自动隐藏 |

### 为什么排除 `CropOverlay`
- 挂载条件（`app/entry/src/main/ets/pages/S2Editor.ets:2348-2350`）：
  ```ts
  private showCropOverlay(): boolean {
    return this.activeTab === 2 && this.deckChip === CHIP_CROP;
  }
  ```
  挂载点 `S2Editor.ets:2233-2249`（内层 Stack 最后一个子节点，`zIndex(9)`）。
- 现象截图 `qa_tmp/emu0510/14_editor.jpeg` 处于**材料页（activeTab=0）**，`deckChip=''`（`launch()` 在 `S2Editor.ets:1563-1583` 每次切页都重设），`CropOverlay` 根本不会挂载。
- 旧布局 dump 里也没有裁切节点：
  `qa_tmp/emu0510/layout_14_editor.json` / `layout_16_local.json` → `Crop`/`GridLine`/`CornerHandle` 命中数均为 **0**。
- 琥珀线色值与 `mockFrame` 的 `(232,163,61)` 完全一致，且线在照片像素内、随 mock 帧一起被渐变包裹，不是矢量描边。
- `CanvasStage` 在非裁切态只画分屏竖线（`S2Editor.ets:439` 起，`splitMode && !comparing && !cropActive`），不画横线/斜线。

> mock 帧只在**模拟器/无 Vulkan** 路径生效；真机走引擎，像素里本来就没有这两条线。

---

## 2. 修改点（2 处，同一函数）

文件：`app/entry/src/main/ets/viewmodels/EditorVM.ets`

1. 删除对角线绘制：
   ```ts
   // 改前
   const diag = Math.abs(y * width - x * height);
   if (diag < width * 1.4) { r += 24; g += 20; b += 14; }
   ```
2. 删除琥珀标记线绘制：
   ```ts
   // 改前
   const markY = reprint ? 0.12 : 0.08;
   if (Math.abs(v - markY) < 1.2 / height) { r = 232; g = 163; b = 61; }
   ```
3. 保留 `reprint` 语义：重印帧改 `r += 1`（肉眼不可见、sha256 不同），仍可证明「这是新帧」。
   横向渐变随曝光/M/Y 偏色/预闪变化，参数可见性不受影响。

**没有改**：`CropOverlay` 挂载条件、裁切交互、分屏线、层级（裁切浮层仍是内层 Stack 最后子节点 + `zIndex(9)`，浮钮 `zIndex(10)`）。
文档见 `doc/05-开发文档/111-裁切浮层跟手修复.md` 末尾新增「挂载条件」小节。

---

## 3. 验收（模拟器实测）

### 3.1 改前 vs 改后：琥珀线像素统计
照片区域取 `(57,720)-(1219,1494)`（与 `layout_*` 的 Canvas Stage 11 Stack 一致），统计 `R>200 ∧ 140≤G≤195 ∧ B<120 ∧ R-B>100` 的行：

| 截图 | 照片区内命中行 | 每行像素数 |
|---|---|---|
| 改前 `qa_tmp/emu0510/14_editor.jpeg` | **y=781/782/783** | 937 / 949 / 941 |
| 改后 `qa_tmp/emu0510/photo_clean.jpeg` | **无**（照片区内 0 行；y≥2347 属于下方胶片卡） | 0 |

### 3.2 对角线
同区域改前/改后逐像素差（阈值 >12）：`qa_tmp/emu0510/14_editor.jpeg` vs `photo_clean.jpeg`
- 差异像素 93165；
- 其中落在对角线带 `|y·W − x·H| < 3W` 的 **2857 px** —— 正是被删除的斜线；
- 其余差异集中在 y=60–64（琥珀线）与照片圆角边缘 0–4 行。

### 3.3 三种状态截图（均实测）
| 截图 | 状态 | 照片区内容 |
|---|---|---|
| `qa_tmp/emu0510/photo_clean.jpeg` | 材料页非裁切 | **只有分屏竖线**；无琥珀横线、无斜线 |
| `qa_tmp/emu0510/crop_active2.jpeg` | 前期 › 裁切 | 白色裁切框 + 3×3 九宫格 + 四角 L 手柄齐全；分屏线隐藏（`cropActive`） |
| `qa_tmp/emu0510/crop_exit4.jpeg` | 切到「局部」退出裁切 | 浮层消失，**回到只有分屏竖线** |

### 3.4 层级
裁切浮层仍是内层 Stack 最后一个子节点（`S2Editor.ets:2233`，`zIndex(9)`），直方图/分屏浮钮 `zIndex(10)` 在其上，裁切态两者均可见可点（`crop_active2.jpeg` 左上/右上圆钮正常显示，未被九宫格压住）。

### 3.5 编译
`hvigorw assembleHap --no-daemon` → **BUILD SUCCESSFUL**（x86_64 临时改 `abiFilters`，构建后已还原 arm64-v8a）。

---

## 4. 备注
- 报告里所有坐标均为模拟器物理像素（1276×2848）。
- 模拟器验收完成；真机路径不受此改动影响（真机不经过 `mockFrame`）。
- 未构建发布包、未改 `app.json5` 版本号。
