# 报告 · 默认样张接入（首页 / 编辑器入口）

> 日期：2026-11-09 · 范围：只接入口，不改版本号、不构建发布包、不换图。
> 用户原话：「我说的默认图片也没有加进去，就是弄一个不需要版权，不收费可以商用的图片，放进去」

## 1. 入口位置

| 入口 | file:line | 文案 / 尺寸 |
|---|---|---|
| 首页空态（新增） | `app/entry/src/main/ets/pages/S1Home.ets:1439` | 卡片：缩略图 `$rawfile('sample/default_scene_thumb.jpg')` 56×56、标题「用示例照片试试」、副标题「CC0 免费素材，可商用」；整卡 300×72vp 可点（热区 ≥44） |
| 首页空态点击处理 | `app/entry/src/main/ets/pages/S1Home.ets:760` `openBundledSample()` | 落盘后调用 `consumePendingImage()` |
| 编辑器失败态（新增） | `app/entry/src/main/ets/pages/S2Editor.ets:596` `CanvasStage` 的 `renderState === 'failed'` 分支 | 「载入示例照片」按钮，高 44vp，深底描边 |
| 编辑器按钮处理 | `app/entry/src/main/ets/pages/S2Editor.ets:7109` `loadBundledSampleFromEditor()` | 落盘 → `leaveEditor()` 回首页，由首页待导入链路接住 |
| 设置 › 关于（既有，改为复用） | `app/entry/src/main/ets/pages/AboutDetailPage.ets:122` `openBundledSample()` | 文件名仍为 `qa-sample.jpg`，行为不变 |

首页空态结构：`emptyState()` 原有「还没有照片 / 导入一张，开始显影 / 导入照片」保留，
示例卡片放在导入按钮下方；空列表时可见（`build` 中 `this.emptyState()` 仍只在项目数为 0 时挂载）。

## 2. 复用的 helper

**唯一实现**：`app/entry/src/main/ets/services/bundledSample.ets:28`

```ts
export function stageBundledSample(context: common.UIAbilityContext,
  targetName: string = 'bundled-sample.jpg'): string
```

- 读 `SAMPLE_RAWFILE`（`sample/default_scene.jpg`）→ 写 `filesDir/<targetName>`
  → 写 `AppStorage['pendingImageUri'] = 'file://…'`、`pendingImageSource = 'open'`。
- 三个入口都调用它，没有再复制写盘代码（AboutDetailPage 原私有实现已删除，改为调用）。
- 不新增解码/建项目逻辑：首页既有
  `consumePendingImage()` → `importExternalBatch()` → `createFrom()` → `openEditor()`
  完成「落盘 → 新项目 → 进编辑器」。
- 文件名按入口区分（`home-sample.jpg` / `editor-sample.jpg` / `qa-sample.jpg`），
  避免覆盖另一条链路正在读的副本。

## 3. 空态文案

- 首页：标题「用示例照片试试」，副标题「CC0 免费素材，可商用」，无障碍文本
  「用示例照片试试，CC0 免费素材，可商用」。
- 编辑器：按钮「载入示例照片」，无障碍文本「载入内置示例照片，CC0 免费素材」。

## 4. 授权核对结论

| 项 | 内容 |
|---|---|
| 作品 | *Sunrise Bettmerhorn snowy mountains* |
| 作者 | Sam Ferrara（Unsplash @samferrara） |
| Commons | https://commons.wikimedia.org/wiki/File:Sunrise_Bettmerhorn_snowy_mountains_(Unsplash).jpg |
| 原始发布 | https://unsplash.com/photos/uOi3lg8fGl4 |
| 许可 | **CC0 1.0 Universal（Public Domain Dedication）** |
| 结论 | **确认 CC0**：可商用、免署名、可修改、可再分发；包内 `rawfile/sample/LICENSE.txt` 保留出处（非义务）。 |
| 换图规则 | 日后替换须保持 CC0 或 CC BY（CC BY 需在 App 内署名），尺寸 ≥1600px；只改 `SAMPLE_RAWFILE` 与 `rawfile/sample/` 文件。 |

已同步文档：`doc/05-开发文档/86-内置样张与版权.md` 追加「§ 10 首页示例入口」
（入口位置、helper、授权核对、替换规则）。

## 5. 是否换图

**未换图。** 现有样张已是 CC0 1.0、长边 1600px，且被市场/诊断/官方配方缩略图共用；
本轮优先补齐用户可见入口，避免同时换图引入多处回归。人像/街景候选留待单独任务。

## 6. 验收与编译

- 静态合规：`python engine-ohos/scripts/check-ui-compliance.py` → `PASS`（55 处图标，FAIL 0/WARN 0）。
- 编译：`hvigorw assembleHap --no-daemon`（Debug）→ **BUILD SUCCESSFUL**；
  产物缓存确认包含新增代码：
  - `bundledSample.ts`
  - `S1Home.ts` 含「用示例照片试试」（3 处，含无障碍文本）
  - `S2Editor.ts` 含「载入示例照片」（2 处）
  - `AboutDetailPage.ts` 含 `stageBundledSample`（2 处）
- 未做：真机/模拟器点按与截图验收（本任务要求只做编译验证）；
  「首页空态是否可见」为静态路径确认（空列表分支挂载 + 卡片在 `emptyState()` 内），真机待补。
