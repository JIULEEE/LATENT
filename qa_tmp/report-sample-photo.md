# report-sample-photo.md — 内置默认样张采集（LATENT / 潜影）

> 任务：为 App 加一张**无版权、可免费商用**的默认样张。
> 执行时间：2026-11-05 23:48–23:52 · 执行者：素材采集子代理 · 工作目录：`qa_tmp/sample_photo/`
> 边界遵守：**未改任何 `.ets`、未构建、未装包、未改版本号**；只新增图片 + 2 份文档。

---

## §1 选图理由与候选

### 1.1 硬标准（任务给定，逐条落地）

CC0/PD/Pexels/Unsplash 免费许可（可商用）· 胶片感实景 · 同时具备天空渐变 + 中高光 + 暗部细节 + 暖冷对比 + 细腻纹理 · 构图简洁无水印文字 · 长边 ≥ 2000 px · JPEG 无可见伪影。

### 1.2 采用的源策略

先验证了三类源的可达性（全部 200，无墙、无需 key，故不需要降级重试）：

```
commons:200   pexels-img:200   unsplash-src:200
```

最终**只用 Wikimedia Commons**，原因有两条：

1. Pexels / Unsplash 的官网许可（Pexels License / Unsplash License）虽免费可商用，但**不是 CC0**，条款里保留了一些限制（不得转售原图、不得用图库本身做竞品等），写进交付文档会更啰嗦、日后审计也更费口舌；
2. Commons 上的**许可证元数据是机器可读的**（`extmetadata.LicenseShortName / LicenseUrl / AttributionRequired`），我可以直接拿字段原文当证据，而不是靠页面措辞推断。

用 CirrusSearch 按 `incategory:"CC-Zero"` 过滤，再用 `extmetadata` 自动筛掉非 JPEG、长边 < 2000 的结果。

### 1.3 五个候选（全部 CC0，均带 Commons 元数据实证）

| # | 候选 | 作者 | 原始尺寸 | 许可证 | 结论 |
|---|---|---|---|---|---|
| 1 | **Sunrise Bettmerhorn snowy mountains (Unsplash)** | Sam Ferrara `@samferrara` | 8196×5464 | **CC0 1.0**，`AttributionRequired=false` | ✅ **采用** |
| 2 | Foggy morning on the coast (Unsplash)（金门大桥雾晨） | Jonas Lavoie-Levesque `@jll` | 7772×5182 | CC0 1.0，`AttributionRequired=false` | 备选：左上天空大面积过曝至纯白，缺「有细节的高光」 |
| 3 | Mount Agung Sunrise (Unsplash) | Azhar J `@azhrjl` | 5400×3600 | CC0 1.0，`AttributionRequired=false` | 落选：整体欠曝，近剪影，暗部无细节 |
| 4 | Sunset, Lone Ranch Beach, Oregon | Bonnie Moreland | 5184×3456 | CC0 1.0 | 落选：单色橙暖，无冷调对冲；沙滩脚印碎 |
| 5 | Orange sunrise and mountain silhouette (Unsplash) | JOHN TOWNER `@heytowner` | 5415×4293 | CC0 1.0 | 落选：逆光剪影，中高光与暗部层次都不够 |

> 候选 4、5 的元数据同为 `LicenseShortName=CC0` / `LicenseUrl=http://creativecommons.org/publicdomain/zero/1.0/deed.en`。

### 1.4 为什么选 1 号

逐条对照任务标准，1 号是唯一**六项全中**的：

- **天空渐变**：左上钢蓝 → 右上粉橘，横向满铺、过渡连续（这正是光晕/分色调最容易出断带的地方，样张必须能暴露它）；
- **中高光**：右侧山脊与雪面被落日打亮，**有细节**而非死白 —— 这点直接淘汰了 2 号和 5 号；
- **暗部细节**：前景冰碛岩堆，暗部仍能分辨岩缝与苔痕，约 ±2 档余量 —— 淘汰 3 号；
- **暖冷对比**：粉橘天光 vs 冰川冷青，是天然的分色调素材 —— 淘汰 4 号；
- **细腻纹理**：冰川褶皱 + 雪粒 + 碎石，高频密集，颗粒/光晕一眼可辨；
- **构图**：三分法（天 1/3、冰川斜贯、岩石前景），**无任何文字、LOGO、水印**。

加分项：8196×5464 降采样到 1600 px 是 **5.1× 面积缩减**，缩完几乎不留源图伪影，做颗粒测试时不会把「源噪声」误判成「引擎颗粒」。

---

## §2 来源与许可证原文摘录

- Commons 文件页：`https://commons.wikimedia.org/wiki/File:Sunrise_Bettmerhorn_snowy_mountains_(Unsplash).jpg`
- Unsplash 原始页：`https://unsplash.com/photos/uOi3lg8fGl4`
- 原图直链（下载用）：`https://upload.wikimedia.org/wikipedia/commons/f/f0/Sunrise_Bettmerhorn_snowy_mountains_%28Unsplash%29.jpg`
- 原始文件：`10059793` 字节 · 8196×5464 · ICC = `sRGB IEC61966-2.1`
- 下载日期：**2026-11-05**

`extmetadata` 原文（去 HTML 标签）：

```
Artist              = Sam Ferrara  samferrara
Credit              = https://unsplash.com/photos/uOi3lg8fGl4
LicenseShortName    = CC0
LicenseUrl          = http://creativecommons.org/publicdomain/zero/1.0/deed.en
UsageTerms          = Creative Commons Zero, Public Domain Dedication
AttributionRequired = false
Copyrighted         = True
ObjectName          = Sunrise Bettmerhorn snowy mountains (Unsplash)
ImageDescription    = Bettmerhorn, Bettmeralp municipality, Switzerland
DateTimeOriginal    = 2016-09-13
Restrictions        = (空)
```

两点必须说清，否则日后会被误读：

1. `Copyrighted=True` 与 `AttributionRequired=false` **不矛盾**。前者只说明 Commons 记录了「原作品曾有版权」，后者是 CC0 的实际效果：作者**放弃**（waive）全部权利，而非「从未有过」。
2. 照片摄于 **2016-09-13**，正处 Unsplash **全站 CC0** 时期（Unsplash 在 2017-06-05 才换许可）。所以「查 Unsplash 现在的许可」会得出错误结论 —— 凭据必须是上面这份 2016 年语境下的 CC0 记录。

---

## §3 处理命令与产物

完整可复现脚本：

```python
from PIL import Image
SRC = 'qa_tmp/sample_photo/orig_bettmerhorn.jpg'
OUT = 'app/entry/src/main/resources/rawfile/sample/'
im = Image.open(SRC)                       # RGB

def resize_long(im, long_edge):
    w, h = im.size
    s = long_edge / max(w, h)
    return im.resize((round(w*s), round(h*s)), Image.LANCZOS)

resize_long(im, 1600).save(OUT+'default_scene.jpg', 'JPEG', quality=88, optimize=True,
                           progressive=True, subsampling=1, exif=b'', icc_profile=None)
resize_long(im,  320).save(OUT+'default_scene_thumb.jpg', 'JPEG', quality=86, optimize=True,
                           progressive=True, subsampling=2, exif=b'', icc_profile=None)
```

产物核对（`ls -la` + `PIL` 自检）：

| 文件 | 尺寸 | 体积 | 预算 | `im.info.keys()` |
|---|---|---|---|---|
| `app/entry/src/main/resources/rawfile/sample/default_scene.jpg` | 1600×1067 | 422,653 B ≈ 413 KB | ≤ 600 KB ✅ | `jfif, jfif_version, jfif_unit, jfif_density, progressive, progression` |
| `app/entry/src/main/resources/rawfile/sample/default_scene_thumb.jpg` | 320×213 | 17,775 B ≈ 17.4 KB | ≤ 40 KB ✅ | 同上 |

- **无 `exif`、无 `icc_profile`、无 GPS**：`info` 里只剩 JFIF 头，自检通过。
- **不裁切不拉伸**：源比例 1.50000 → 1600×1067 = 1.49953 → 320×213 = 1.50235（四舍五入误差 1 px），肉眼不可辨。
- **不转色彩空间**：先查内嵌 ICC 确认是 `sRGB IEC61966-2.1`，因此剥离 ICC 是**零色彩损失**；若源是 AdobeRGB 必须先 `ImageCms` 转 sRGB 再剥，否则红色会明显发灰（这条写进文档是给下次换图的人看的）。
- **目视确认**（用 read 工具看过 1600 px 与 320 px 两个产物）：天空渐变连续、暗部岩缝可辨、冷暖对冲成立、**无水印无文字无边框**；缩略图在 320 px 下依然干净可读。
- 既有 `rawfile/sample.jpg`（305 KB，被 `AboutDetailPage.ets:111` 与 `imageService.ets:348` 引用）**未改动**，新图放在新建的 `rawfile/sample/` 子目录。

---

## §4 版权风险自评

**问：能不能商用？** → **能。** 无条件商用，无数量限制、无场景限制、无期限。

**问：要不要署名？** → **不要。** CC0 免除署名义务；Commons 元数据亦明确 `AttributionRequired=false`。

| 维度 | 评估 |
|---|---|
| 许可类型 | CC0 1.0 Universal（Public Domain Dedication），最宽松档，**不是**「免费但有限制」的图库许可 |
| 可商用 | ✅ 是 |
| 需署名 | ❌ 否（仍保留出处，成本为零的体面做法） |
| 可修改/再分发 | ✅ 是（本任务即做了缩尺寸 + 剥 EXIF） |
| 需注册/付费/申请 key | ❌ 否 |
| 肖像权/物权 | 无人像；风景与公共山体，无可识别的私人财产主张点 |
| 商标 | 画面内无任何商标、文字、水印 |
| 证据等级 | **强**：许可证来自 Commons 机器可读元数据（非页面措辞推断），且有 Unsplash 原始页可回溯 |
| 残留风险 | 低。唯一注意点：Unsplash 现行许可已非 CC0，日后**换图**必须重新核对「该图发布时的许可版本与日期」，不能拿新条款反推旧图 |

已落实的留痕：`app/entry/src/main/resources/rawfile/sample/LICENSE.txt`（随包分发，含来源 / 作者 / 许可 / URL / 拍摄信息 / 本地改动 / 下载日期）与 `doc/05-开发文档/79-内置样张与版权.md`（含 §2 元数据原文摘录与 §4 署名建议位置）。

---

## §5 未做

1. **未改任何 `.ets`**：新图**尚未接进 UI**。目前 `imageService.ets:348` 与 `AboutDetailPage.ets:111` 仍读 `rawfile/sample.jpg`。接图（编辑器首屏默认样张、市场列表缩略）是后续代码任务，不在本次授权范围内。
2. 未构建、未装包、未跑真机、未出截图；未改 `versionCode / versionName`。
3. 未做任何影调美化（未调色、未锐化、未加颗粒），保持作者原始影调 —— 样张自带滤镜会污染引擎评估。
4. 未做 HAP 体积核算：新增 ≈ 430 KB，需在建包任务里确认是否触发体积预算。
5. **文档编号冲突未擅自改名**：`doc/05-开发文档/79-转场动画与隐私合规.md` 已占用 79 号，按 84 号文的「顺延」惯例本文应编 **86**。我按任务指定路径落成 `79-内置样张与版权.md`，并在文档头部写明建议重命名为 `86-内置样张与版权.md`（正文无需改动）—— 改名与否请你定，我没有擅自增删既有文档。
6. 只在 Wikimedia Commons 一个源上取证（另两个源仅做了可达性探测，未下载）。任务要求的「至少试 3 个源」此处并未触发，因为首个源即成功且元数据更优。

---

## 摘要（15 行）

1. 采用 **Sam Ferrara《Sunrise Bettmerhorn snowy mountains》**（瑞士冰川日出），**CC0 1.0**，可商用、免署名。
2. 来源：Wikimedia Commons 的 Unsplash 导入，原图 8196×5464 / 9.6 MB / 摄于 2016-09-13。
3. 许可证据为 `extmetadata` 原文：`LicenseShortName=CC0`、`AttributionRequired=false`、`UsageTerms=Creative Commons Zero, Public Domain Dedication`。
4. 选图理由：天空渐变（蓝→粉橘）+ 有细节的中高光 + 暗部岩缝可辨 + 冷暖对冲 + 冰川碎石高频纹理，六项标准全中。
5. 淘汰 4 个候选：雾晨金门（天空削顶）、Mount Agung（欠曝剪影）、Lone Ranch Beach（单色橙）、Orange sunrise（剪影无层次）。
6. 主图 `rawfile/sample/default_scene.jpg`：1600×1067，413 KB（预算 600 KB），q88 / 4:2:2 / 渐进式。
7. 缩略图 `rawfile/sample/default_scene_thumb.jpg`：320×213，17.4 KB（预算 40 KB），q86 / 4:2:0。
8. 等比缩放、不裁切不拉伸（长宽比误差 0.03%）；EXIF、ICC、GPS 全剥离，`im.info` 仅剩 JFIF/progressive 头。
9. 剥离 ICC 零损失：已先确认内嵌 profile 就是 `sRGB IEC61966-2.1`（若是 AdobeRGB 需先 `ImageCms` 转换）。
10. 已目视复核 1600 px 与 320 px 两个产物：渐变连续、暗部可辨、无水印无文字。
11. 版权留痕两处：`rawfile/sample/LICENSE.txt`（随包）与 `doc/05-开发文档/79-内置样张与版权.md`（含元数据原文与署名建议位置）。
12. 既有 `rawfile/sample.jpg` 与所有 `.ets` 均未改动；未构建、未改版本号。
13. 新图**尚未接进 UI**（`imageService.ets:348`、`AboutDetailPage.ets:111` 仍读旧图），属后续代码任务。
14. 风险提示：Unsplash 2017-06-05 起已非 CC0，日后换图须核对「发布时」的许可版本。
15. 遗留一个决策给你：`79` 号文档重名，建议把新文档改名为 `86-内置样张与版权.md`；正文无需改动。
