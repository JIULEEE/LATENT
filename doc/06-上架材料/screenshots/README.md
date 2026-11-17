# screenshots —— 截图、介绍图、宣传图

市场规则（2026-10 官方《素材规范》）：**竖向截图 3–10 张、9:16、1080×1920、PNG/JPG ≤5 MB**。
文案规矩：口语，像跟朋友说话；别写书面语和术语，一节不超过两行。

## 文件全貌

| 文件 | 是什么 | 用在哪 |
|---|---|---|
| **`film/0N-*.png`** | **胶片条式介绍图 1080×1920（主用）** | 市场截图位：每张 = 一格底片（左右齿孔 + 竖排边字 + 帧号 + 文案） |
| `film-banner.png` / `film-banner-1080.png` | 1600×1000 / 1080×675 横版宣传图，上下跑齿孔 | 市场「预览」首图、官网、公众号 |
| `plain/0N-*.png` | 纯截图 1080×1920（裁掉状态栏） | 备用（审核若要求无文字纯截图） |
| `framed/0N-*.png` | 模糊底 + 圆角卡片 + 画面内配文 | 同样能传，更有设计感 |
| `banner.png` / `banner-1080.png` | 旧版米白横版宣传图（竞品同款版式，已弃用） | 留档 |
| `story.png` | 1080×7628 介绍长图（文案 + 4 张截图） | 详情页长图（小米/OPPO/官网） |
| `film.md` | film/ 卡片与 banner 的文案源（`编号|标题|正文|截图名`） | 改文案只动这个 |
| `story-card-01…04.png` | 每节一张 1080×1920 卡片 | 只收竖图的地方 |
| `hero.png` | 1080×1920 竖版宣传图（深底） | 备选 |
| `raw/` | 真机原图（1260×2844，HBN-AL00，v0.55.0，2026-11-11 重拍） | 输入，别删 |
| `PHOTO-CREDITS.md` | 截图里出现的照片（全部 CC0）的来源 | 审核/侵权投诉时出示 |
| `_archive-2026-11-05/` | 上一版截图（含 Kodak 包装那张），留档 | 别上传 |
| `story.md` | 介绍长图/卡片的文案源 | 改文案只动这个 |
| `captions.txt` | framed 版的画面内配文 | 改配文只动这个 |

## 三条产出命令

```bash
python engine-ohos/scripts/shot-post.py --status-bar 150   # plain/ + framed/ + hero.png
python engine-ohos/scripts/shot-story.py                   # story.png + story-card-0N.png
python engine-ohos/scripts/shot-film.py                    # film/ + film-banner.png（主用）
python engine-ohos/scripts/shot-banner.py                  # banner.png + banner-1080.png
python engine-ohos/scripts/shot-banner.py --phone 05-边框特写 --title2 "洗成胶片。"
```

`--status-bar 150` 是这台机器状态栏高度（1260 宽下）。换机器要按截图重设，否则时间/信号图标
会留在图里 —— 审核明确要求"去除状态栏通知图标"。

## 版式为什么是这样

竞品的截图是「米白底 + 居中大标题 + 手机」——谁都能套。我们把 **App 自己的边框语言**搬进来：
整张图就是一格片基（左右齿孔贯穿全高）、边字竖排旋转（`LATENT 27 FILM  135  SAFETY FILM`）、
帧号 `FRAME 01A · EXPOSED`、琥珀色只用在编号上。用户一眼看到的不是海报，是"一张显影出来的底片"，
和我们 App 里那 10 种画框是同一套语法。

## 为什么截图不是"裁成 9:16"

真机 1260×2844（约 9:20.3），市场只认 9:16。直接居中裁会把 `LATENT` 标题和底部导航切掉；
剪黑行（`--fit smart`）对内容满屏的编辑器页也救不回来。默认 `--fit height`：等比缩到高 1920、
左右补 91 px 应用底色（`#0B0B0C`），一个 UI 元素都不丢，也不变形。

`story.md` 语法：

```
# 标题|副标题          ← 长图顶部
## 小节标题            ← 每节一张卡片
正文（一行一段，写口语）
[img: 02-编辑器]       ← 对应 plain/ 下的文件名
> 页脚一行
// 注释
```

## 版权（2026-11-11 重拍）

- 截图里的照片全部换成 Wikimedia Commons 的 CC0 照片，清单在 `PHOTO-CREDITS.md`。
- 原来的 `03-胶片库`（有 Kodak 包装图和商标）不再用，换成了 `03-画幅市场`（边框列表，缩略图是 App 自己画的）。
- `01-它做一件事` 的胶片条和 `04-片子和纸` 的状态行里，还能看到 Portra / Gold / Ektar / Endura 这些胶片名。只是文字，没有 Logo 或包装图。审核如果连名字都不让出现，就把这两张换掉。
