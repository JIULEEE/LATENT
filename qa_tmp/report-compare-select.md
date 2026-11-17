# 对比选片（多帧 B 前半）· 验收报告

- 时间：2026-11-09 18:01 → 18:53
- 版本：**0.53.0**（未升版本号）
- 包：`engine-ohos/dist/LATENT-v0.53.0-x86_64-unsigned.hap`（x86_64，29,534,209 B，sha256 `efe60fdd…`）
  - 模拟器装的是用 `app/signing/latent-release.{p12,cer,p7b}` 重签的 `qa_tmp/compare/latent-compare-x86-signed.hap`（hvigor 当前无 signingConfig，`--no-sign` 出包后本地签名）
- 设备：DevEco 模拟器 Pura 80 Ultra（x86_64 / API 24 / 1280×2832），`hdc list targets` = `127.0.0.1:5555`
- 结论：**功能通过（模拟器验收，真机待补）**；引擎渲染无 Vulkan，编辑器的成片区域不可判定。

---

## 1. 分组规则（可解释）

双轨，模型在 `app/entry/src/main/ets/model/photoGroups.ets`：

1. **有拍摄时间**（JPEG EXIF `DateTimeOriginal`/`DateTime`）：
   - 按 `shotAt` 升序排序，**相邻两张 ≤ 3000 ms 即同组**（链式：2.5s + 2.5s 的三张也同组，`photoGroups.ets:110`）。
   - 组键 `shot:<组内首张 shotAt>`；组间按最近一张时间倒序。
   - 拍摄时间来源：`projectStore.metaOf()` 从 `recipe.sourceExif.dateTime` 解析，写入 `ProjectMeta.shotAt`（`services/projectStore.ets:485`，字段声明 `:124`，解析 `photoGroups.ets:68`）。TIFF/RAW/老项目没有该值 → `shotAt = 0`。
2. **无拍摄时间**：按导入时间「同一天同一小时」分桶，组键 `import:YYYY-MM-DD-HH`（本地时区，`photoGroups.ets:130-152`）。
3. 两条轨**互不混合**：同一小时内，有拍摄时间的照片和无拍摄时间的照片各自成组（单测 §4 覆盖）。
4. 只有组内 **≥2 张** 才写 `groupOfId` 并显示徽标；单张组无徽标（`groupBadges`，`photoGroups.ets:165`）。

UI 文案如实说明来源：
- 拍摄轨：`同一次拍摄 · N 张`
- 导入轨：`同一小时导入 · N 张`（`pages/S1Home.ets:1511-1513`）

---

## 2. 代码位置

| 内容 | 文件:行 |
|---|---|
| 分组模型 / 3 秒阈值 / 导入小时桶 / 徽标 Map | `app/entry/src/main/ets/model/photoGroups.ets:16,110,130,165` |
| `ProjectMeta.shotAt` 与 EXIF 解析 | `app/entry/src/main/ets/services/projectStore.ets:124,485` |
| 首页重算分组 | `app/entry/src/main/ets/pages/S1Home.ets:390` |
| 徽标组大小（0=不显示） | `app/entry/src/main/ets/pages/S1Home.ets:410` |
| 卡片右下角 ×N 徽标（44×44 热区，视觉 22vp） | `app/entry/src/main/ets/pages/S1Home.ets:1753-1774` |
| 打开对比面板 / 点选 / 长按删除 | `app/entry/src/main/ets/pages/S1Home.ets:1494,1521,1530` |
| `bindSheet` 锚点（FIT_CONTENT） | `app/entry/src/main/ets/pages/S1Home.ets:2647` |
| 面板：2 格 / 4 格、翻页、序号、时间、长按 400ms | `app/entry/src/main/ets/components/CompareSelectSheet.ets:32-142,218-245` |
| 缩略图只用 `thumb.jpg` + `syncLoad(false)` | `app/entry/src/main/ets/components/CompareSelectSheet.ets:106-113`，取路径 `S1Home.ets:1504` |

实现细节：
- 对比面板 `bindSheet(SheetSize.FIT_CONTENT)`，不新开 `@Entry` 页。
- 2 格一行两张；4 格 2×2。末页不足时补空槽，**最后一张不会横跨整行**（4 格末页截图 29）。
- 组内多于格数：底部分页「第 x / y 页」，左右箭头热区 44×44。
- 点格：关面板 → `openEditor(id)`；长按：关面板 → 260ms 后复用现有 `actionSheet` 的 `confirmDelete` 二次确认（与批量结果页同款，避免两个 sheet 抢窗口）。
- 徽标热区 44×44（`.responseRegion` 等价的外层 Stack），不挡整卡点击；`accessibilityText` = 「同组 N 张，打开对比选片」。

### 2.1 过程中发现并修复的真实缺陷

**LazyForEach 复用旧行导致徽标停留在 ×4**：第 5 张导入后，4 张旧卡的徽标仍是 ×4，只有新卡 ×5（截图 `18-home4.jpeg`）。
根因：行键/项键只拼 `id:updatedAt`，分组变化不触发重建，`groupCount()` 不是可观察值。
修法：行键与项键都追加组大小（`S1Home.ets:1829,1836-1843`）。修复后 5 张全部 ×5（`20-home-fixed.jpeg`）。

---

## 3. 离线单测

命令：

```bash
bash engine-ohos/tests/arkts/run.sh
```

`run.sh` 新增：

```bash
cp "${SRC}/photoGroups.ets" "${BUILD}/photoGroups.ts"
...
echo "==> node ${BUILD}/photoGroups.ts"
node --experimental-strip-types --no-warnings photoGroups.test.mjs
```

`engine-ohos/tests/arkts/photoGroups.test.mjs` 共 **22 条断言，PASS 22/22**，覆盖：

1. `parseExifDateTime`：标准时间、undefined、空串、垃圾串、非法月份、1899 年 → 6 条
2. 3 秒阈值：正好 3000ms 同组、3001ms 两组、链式 2.5s+2.5s 三张同组、乱序重排、组键 = 首张毫秒
3. 导入兜底：同小时同组、跨小时两组、23:59→次日 00:01 两组
4. 双轨互不污染：同小时「有拍摄时间 2 张 / 无拍摄时间 2 张」→ 两组；单张各成一组
5. 徽标：单张组无徽标、组内每张 `{key,count,index}` 正确、全单张返回空 Map
6. 边界：空输入、不修改入参数组、同拍摄时间按 id 稳定、`groupTimeLabel(0)==''` 与 `MM-DD HH:mm`

关键断言原文：

```js
assert.equal(G.parseExifDateTime('2026:11:09 18:01:04'),
             new Date(2026, 10, 9, 18, 1, 4).getTime());
const groups = G.groupPhotos([shot('a', t0), shot('b', t0 + 3000)]);
assert.equal(groups.length, 1);
assert.deepEqual(groups[0].items.map((x) => x.id), ['a', 'b']);
assert.equal(G.groupPhotos([shot('a', t0), shot('b', t0 + 3001)]).length, 2);
assert.deepEqual(G.groupPhotos([shot('a', t0), shot('b', t0 + 2500),
                               shot('c', t0 + 5000)])[0].items.map((x) => x.id),
                 ['a', 'b', 'c']);
assert.equal(G.groupPhotos([imported('a', t0),
    imported('b', t0 + 60 * 60 * 1000)]).length, 2);
assert.equal(G.groupBadges([shot('a', t0), shot('b', t0 + 1000),
    shot('solo', t0 + 100000)]).size, 2);
```

**全脚本结果：`56 passed, 2 failed`。**
两个失败**不在本任务文件**，是并行的 A（透视）代理改了 `engine-ohos/upstream/engine/src/core/params.cpp` 后，旧断言仍按 8 个 geometry 键校验：
- `FAIL params.cpp 里正好 8 个 geometry 键`
- `FAIL GEOMETRY_KEY_NAMES 与 params.cpp 顺序/拼写完全一致`

UI 静态门禁 `python engine-ohos/scripts/check-ui-compliance.py`：**PASS**（111 个 .ets，60 处图标，FAIL 0 / WARN 0）。

---

## 4. 模拟器实操（真实路径）

测试数据：先 `bm clean -d -n com.latentfilm.app` → 首启「使用指南」点「跳过」→ 空态点「用示例照片试试」1 次（自动进编辑器后返回）→ 再用「＋ → 从图库」导入图库中同一张系统图片 4 次。5 张均无 EXIF 拍摄时间，因此全部落在**同一小时导入轨**，形成 1 组 5 张。

| 验收项 | 结果 | 证据 |
|---|---|---|
| 4 张同组照片 → 卡片徽标 | **PASS**：5 张卡右下角均为 `×5` | `qa_tmp/compare/20-home-fixed.jpeg`；`dump` 文本 `×5` bounds `[229,554][327,631]`（第 1 张），44×44 热区 |
| 点徽标 → 2 格对比 | **PASS**：标题「同一小时导入 · 5 张」，左右两张，序号 1/2，时间「导入 11-09 18:39 / 18:42」，页「第 1 / 3 页」 | `20` 后 `21-compare-2up.jpeg`、`30-compare-2up-final.jpeg` |
| 切 4 格 | **PASS**：2×2，序号 1–4，时间行齐全，页变「第 1 / 2 页」 | `22-compare-4up.jpeg`、`31-compare-4up-final.jpeg` |
| 翻页到组内其余照片 | **PASS**：第 2 页仅第 5 张，占左半格（右侧补空槽），「第 2 / 2 页」 | `29-compare-page2-fixed.jpeg` |
| 点选一格 → 进编辑器 | **PASS**：点第 5 张后出现编辑器（胶片/边框/相纸/材料/印相/前期/调色 + Vulkan 提示） | `25-picked-editor.jpeg` |
| 长按一格 → 删除确认 | **PASS**：长按 1.5s 弹出「删除这张照片？」「原件、缩略图、配方和成片将一起删除，且无法恢复」+「取消 / 删除」 | `27-longpress.jpeg`（随后点「取消」，未删数据） |
| 只加载 `thumb.jpg` | **PASS（代码级）**：`openCompare` 传 `meta.thumbPath`；`CompareSelectSheet` 无 `previewPath` 引用，`Image(...).syncLoad(false)` | `S1Home.ets:1504`、`CompareSelectSheet.ets:106-113` |

### 4.1 内存（4 格）

口径：`hdc shell hidumper --mem <pid>` 的 `Total Pss`，冷启首页静止 → 打开面板并切 4 格后 3 s 再读。

| 状态 | Total Pss |
|---|---|
| 首页静止（冷启后） | 75,284 kB |
| 4 格对比面板 | 79,915 kB |
| **增量** | **4,631 kB ≈ 4.52 MiB**（预算 ≤12 MB，**PASS**） |

> 模拟器为 x86_64 软渲染，PSS 只用于「没有按 preview 解码」的横向对比，不代表真机绝对值。

### 4.2 构建

- `build-hap.sh --app --abi x86_64 --no-sign` → `BUILD SUCCESSFUL`，`CompileArkTS` 实际重编（非缓存），HAP 内 `.spv` 45/45。
- 安装 `install -r` 覆盖，**项目数据保留**，5 张照片与分组仍在。
- 打包日志：`qa_tmp/build-compare2.log`、`qa_tmp/build-compare3.log`。

---

## 5. 遗留 / 未做

1. **RAW 白平衡重解码**：按任务要求本轮不做。
2. **真机未测**：所有截图均来自模拟器（无 Vulkan），进入编辑器后的真实成片、触感、转场时长不作判定 → 标注「模拟器验收，真机待补」。
3. **拍摄时间分组只在单测覆盖**：模拟器相册里的测试图没有 EXIF，设备侧走的是「同一小时导入」轨；拍摄轨（3 秒阈值）由 22 条纯函数单测保证。若要真机验证，需要相机拍摄的连拍 JPEG。
4. **导入轨的语义边界**：同一小时内导入的无关照片也会被归为一组（方案规定如此）。UI 已用「同一小时导入」而非「同一次拍摄」区分，避免误导。
5. `run.sh` 的 2 条 geometry 断言失败来自并行改动的 `params.cpp`（新增 keystone 键），本任务未触碰；需由 A 部分代理同步更新断言。
6. 4 格末页补空槽是为保持 2 列节奏的视觉处理；若产品希望最后一张居中放大，可另议。
