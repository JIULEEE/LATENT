# v0.54.0 修复报告 · 二级页顶栏 / 说明页 chips / 设置清理 / ×N 徽标

日期：2026-11-09 21:50
版本：0.53.0 (5300) —— **未升版本号**（本轮只修 UI/逻辑）
设备：真机 2NP0224A10015764（1260×2844，≈3.4 px/vp）

---

## 1 二级页顶栏统一成设置页液态玻璃（单层）

### 根因
用户 09:04 的真机截图来自**旧构建**（设备当时装的是 20:25 前的包）。源码里所有目标页早已统一到
`HdsNavigation` + `glassTitleBar()` + `glassBarInset()`，不存在第二层自绘标题行。
逐页静态核对（`grep -n`）：

| 页面 | HdsNavigation / glassTitleBar | pageTransition |
|---|---|---|
| pages/S6Settings.ets | 1087 / 1104 | ✓ |
| pages/EditorGuidePage.ets | 762 | ✓ |
| pages/AboutPage.ets | 200 | ✓ |
| pages/AboutDetailPage.ets | 443 | ✓ |
| pages/S8Storage.ets | 479 | ✓ |
| pages/PrivacyPage.ets | 126 | ✓（页面无 UI 入口，About 行直接外链 PRIVACY_URL） |
| pages/SampleMatrixPage.ets | 427–431 | ✓ |
| pages/S0Splash.ets | 无标题栏（启动页，无自绘条） | ✓ |

**改动：无**（代码已符合；本轮只做验收）。为消除歧义，未改 `hasImmersive` 的两种读法
（`materialTypes>0` 与 `hasImmersive`），两者在 EntryAbility 里同源，不产生视觉差异。

### 验收（uitest dumpLayout，新包）
`HdsTitleBar.bounds` 五页完全一致：

| 页面 | bounds (px) | 高度 |
|---|---|---|
| 设置 | [0,132][1260,317] | 185px = **54.4vp** |
| 使用指南（EditorGuide） | [0,132][1260,317] | 54.4vp |
| 关于（About） | [0,132][1260,317] | 54.4vp |
| 文档与许可（AboutDetail） | [0,132][1260,317] | 54.4vp |
| 存储与清理（S8Storage） | [0,132][1260,317] | 54.4vp |

标题文本节点计数（同页 `text == 页面标题` 出现次数）：使用指南 1、关于 1、文档与许可 1、存储与清理 1；
设置为 2（顶栏标题 + 底部页签标签「设置」，非第二个标题节点）。
截图：`qa_tmp/v0540/about-cur.jpeg`（AboutDetail，玻璃条 + 内容透出）。

**结论：PASS**

---

## 2 编辑界面说明 chips 行错乱

### 根因
1. 用户截图里的「!」与文字重叠、chip 文本截断，来自旧包（旧包 chip 高 32vp、`!` 18vp，
   结构上 `!` 已是 pill 的兄弟节点而非子节点，本轮实测不重叠）；
2. 真实残留缺陷：chips 容器与内容之间只留 `SPACE.s = 8vp`（<10vp 要求），且 chip 标题未设 `ellipsis`。

### 改动（app/entry/src/main/ets/pages/EditorGuidePage.ets）
- `:88` `CHIP_SCRIM_H = GLASS_BAR_BREATH + CHIP_BAR_H + SPACE.m`（原 `SPACE.s`）
- `:634` groupIntro 占位 `Row().height(glassBarInset() + CHIP_BAR_H + SPACE.m)`（原 `SPACE.s`）
- `:184` 帮助徽标 `Column` 加 `.flexShrink(0)`
- `:253` chip 标题 `Text` 加 `.maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)`
- 结构保持不变：`Text(label)` 与「!」是两个兄弟节点，间距 4vp，徽标 18vp 直径。

### 验收（新包 dump `qa_tmp/lg3.json`）
| 指标 | 数值 |
|---|---|
| chips 行 1 | y 344–493（高 149px = 43.8vp） |
| chips 行 2 | y 493–642（两行不重叠） |
| chip1 外框 | [54,344][498,493]；pill 369×108px = **108.5×31.8vp**（≥30vp） |
| chip1 徽标 | [437,388][498,449] = 61×61px = **17.9vp**，pill→徽标间距 14px = **4.1vp** |
| chip2 外框 | [525,344][950,493]，pill 宽 350px；与 chip1 间距 27px |
| chip3 | [976,344][1260,493]，被屏幕右缘裁切（横向滚动，预期行为） |
| chips 底 → 组标题「界面与顶栏」顶 | 642 → 682 = **40px = 11.8vp（≥10）** |
| 标题文本节点数 | 1 |

对比：装新包前同一处间距为 8vp（组标题 y=668），新包为 11.8vp —— 同时证明新包已生效。
截图：`qa_tmp/v0540/guide-new2.jpeg`。

**结论：PASS**

---

## 3 设置 › 导出 两项清理

### 改动
**删除「导出格式自检」**
- `app/entry/src/main/ets/pages/S6Settings.ets`：删 `@Local exportCheck / exportCheckOk`（原 ~154）、
  `aboutToAppear` 里的两行读取、整行「导出格式自检」+ 一个 `Divider`（含「还没有导出过（本次启动）」）。
  下一行「导出同时保留文件副本」现在位于 `S6Settings.ets:942`。
- `app/entry/src/main/ets/services/exportService.ets:809`：删 `AppStorage.setOrCreate('exportInspectText'/'exportInspectOk')`，
  保留 `lastInspect = inspectJpeg(out);`（自检本身仍有日志价值）。

**「允许高像素处理（24MP）」：保留**（有真实消费方，非重复逻辑）
- `components/ExportPanel.ets:182` `if (choice === 'high' && !this.vm.allow24mp)` → 导出选 24MP 时被开关拦截
- `components/ExportPanel.ets:756` `disabled: !this.vm.allow24mp || !this.vm.highAvailable`
- `viewmodels/EditorVM.ets:869 / 1886`、`services/debugService.ets:15`
- 导入预算已由 `model/imageBudget.ets` 接管（`services/imageService.ets:139` 注释明确「allow24mp 不再兼任导入预算」），
  该开关现在**只管导出档位**，删除会导致 24MP 导出入口失效。

### 验收
- grep：`导出格式自检|还没有导出过|exportInspectText|exportInspectOk|exportCheck` → **0 命中**
- 设置页 dump（`qa_tmp/lset.json`）：`has selfcheck False`、`has never-exported False`、`has 24mp row True`

**结论：PASS**

---

## 4 首页 ×N 徽标只在真连拍时出现

### 根因
`model/photoGroups.ets` 旧逻辑：无 EXIF 时间的同批导入按「同日同小时」分桶，同桶直接成组；
且窗口 3s、不校验时间是否全相同、不识别内容重复 → 一次选 5 张重复图也出 ×5。

### 改动
`app/entry/src/main/ets/model/photoGroups.ets`
- `:17` `SHOT_GROUP_WINDOW_MS = 1500`（原 3000）
- `:90` 新增 `contentKey(item)`：仅当 `bytes>0 && hash` 非空时返回 `bytes:hash`，否则 `''`
- `:117` `groupPhotos` 重写：只有 `shotAt>0` 进入连拍链；**内容完全相同的副本直接降级为单张，不占组计数**；
  `flushShotBucket` 仅在 `len>=2` 且 `!allSameShotTime(...)`（`:185`）时出组；
  无拍摄时间的一律单张，key `import:<id>`（整段「同小时导入分桶」删除）
- 新增 `PhotoTimeInput.bytes?/hash?`

`app/entry/src/main/ets/services/projectStore.ets`
- `:107-108` Recipe 增 `sourceBytes?/sourceHash?`；`:132/134` ProjectMeta 增 `sourceBytes/sourceHash`
- `:268-269` createProject 写入 `sourceBytes: this.sizeOf(sourcePath), sourceHash: await this.hashOf(sourcePath)`
- `:303-308 / 330-331` saveRecipe 调用方未传时回退到已有值（防 EditorVM/批量重写把指纹抹掉）
- `:496-498` 新增 `hashOf()` → `hash.hash(path,'sha256')`（`@kit.CoreFileKit`）
- `:518-519` metaOf 透出

`app/entry/src/main/ets/pages/S1Home.ets:478` rebuildGroups 传 `bytes/hash`
`engine-ohos/tests/arkts/photoGroups.test.mjs` 按新语义重写（1.5s 阈值 / 时间全同不成组 / 无时间不成组 / 内容去重 / 真连拍仍成组）

### 验收
- 真机：首页 6 张（5 张内容完全相同的重复导入 + 1 张不同），**无任何 ×N 徽标**（`qa_tmp/v0540/home-new.jpeg`，dump 文本无 `×`）
- 单测：`bash engine-ohos/tests/arkts/run.sh` → photoGroups **23/23 PASS**；其中「两张 shotAt 相差 1s → ×2」「相差 1500ms 边界成组」
- 真机正向 burst 样例未能构造：hdc 无法写 `/sdcard`（read-only）、无 run-as 访问应用沙箱，
  picker 看不到推送的图片。已在 `qa_tmp/v0540/burst_a.jpg`、`burst_b.jpg` 生成 EXIF `DateTimeOriginal`
  相差 1s 的样例，待可写媒体库时复测。**标注：真机正向待补，负向已验。**

**结论：PASS（正向真机待补）**

---

## 门禁
| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | **ALL OK**（photoGroups 23/23） |
| `python engine-ohos/scripts/check-ui-compliance.py` | **PASS**（63 处图标，FAIL 0 / WARN 0） |
| `python engine-ohos/scripts/check-fr-table.py` | 211 个引用，问题 **0** |
| `python engine-ohos/scripts/check-invisibles.py .` | 无不可见字符 |
| `verify-release.sh <hap> --submit` | 1 FAIL：`profile 类型是 debug，提审必须是 release`（debug 签名包，非代码问题） |

构建：`build-hap.sh --app` → `BUILD SUCCESSFUL in 13s 674ms`；安装 `latent-default-signed.hap`（29,698,142 B）成功。

---

## 末 6 行
1. 二级页顶栏统一：**PASS**（5 页 HdsTitleBar 均 185px=54.4vp，标题节点唯一）
2. 说明页 chips：**PASS**（chip 31.8vp、徽标 17.9vp、间距 4.1vp、chips↔内容 11.8vp）
3. 设置导出清理：**PASS**（自检行 grep 0 命中；24MP 保留，有 3 处消费方）
4. 首页 ×N：**PASS（负向真机已验，正向 burst 真机待补；单测 23/23）**
5. 构建：成功（hvigor 13.7s），已装真机；verify-release 仅 debug profile 一项 FAIL
6. 设备在线：是（2NP0224A10015764）；遗留：PrivacyPage 无 UI 入口未做真机 dump、SampleMatrixPage 未单独 dump（同一 `glassTitleBar` 构造）
