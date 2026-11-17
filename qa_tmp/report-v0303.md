# v0.30.3 底部胶囊区不沉浸 — 应用层修复报告

真机 `2NP0224A10015764`，1260×2844 px，密度 3.375 px/vp。
版本：`versionCode 3003` / `versionName "0.30.3"`（设置页已显示 `v0.30.3 (3003)`）。

## §1 三页差别（v0.30.2 真机实测）

用户原话（m13585）：「这里怎么沉浸式，设置界面就不是这样的，你学习一下」——截图圈的是市场页胶囊及其下方到屏幕底。

| 页面 | 列表/Scroll 底边 | 最后一行内容底边 | 胶囊顶 | 胶囊底 | 屏高 |
|---|---:|---:|---:|---:|---:|
| 首页（8 张，顶部态） | 2844 | 911（网格第二行） | 2506 | 2695 | 2844 |
| 市场（滚到最底） | 2844 | 2498（Kodak 2393 行） | 2506 | 2695 | 2844 |
| 设置（滚到最底） | 2844 | 2463（品牌页脚文字）/ 2360（最后卡片） | 2506 | 2695 | 2844 |

结论（数字）：
1. **三页的 List/Scroll 容器都到 2844**，胶囊也都在 `[123,2506][1136,2695]`，位置完全一致；不存在“某页容器没延伸”的问题。
2. 市场最后一行底边 2498，离胶囊顶只剩 **8 px**；设置品牌页脚底边 2463，离胶囊顶 **43 px**。差的 35 px 就是“收尾呼吸”。
3. 市场底部是 `TAB_BAR_RESERVE = 88vp` 的空 padding（实际让出 346 px）；设置底部虽然也是 88vp padding，但最后一项是 **品牌页脚 Text**（约 103 px 高），所以看起来“有收尾”。
4. 两页胶囊下方 `2695–2844` 都没有内容绘制，都是纯黑；设置只是靠页脚文字把视线在胶囊上方收住。
5. 中间态（设置页滚动中）内容确实从胶囊下方连续穿过，说明 HDS 胶囊和 TabContent 都没有不透明遮罩；死黑只发生在“列表到底、后面只剩 padding”时。

## §2 改法（只改 app/）

新组件 `app/entry/src/main/ets/components/GlassBottomTail.ets`：
- 高度 `GLASS_TAIL_HEIGHT = 108vp`（= 8vp 呼吸 + 56 胶囊 + 44 下沿），正好把最后一行停在胶囊顶上方 8vp。
- 尾巴里放一行 `潜影 · SPEKTRA FILM ENGINE`（`TYPE.microSize` / `DARK.textTertiary` / 居中 / 字距 1.0），文字底边在屏底 −`safeBottomInset()`（本机 28vp，手势条之上，胶囊下沿之下）。
- 作用：把原来的“纯空 padding”换成等高的可见内容，滚到底时胶囊下方不是死黑。

接入：
- `S7Market.ets`：`marketList` / `configList` 去掉 `.padding({bottom: TAB_BAR_RESERVE})`，末尾各加 `ListItem() { GlassBottomTail() }`。
- `S6Settings.ets`：末尾品牌 Text 换成 `GlassBottomTail()`，内容列 bottom padding 改 0（尾巴自带让位）。
- `S1Home.ets`：原来的 `Row().height(TAB_BAR_RESERVE + 64)` 换成“弹性间距 + 44vp FAB 让位 + `GlassBottomTail()`”；弹性间距 = `scrollH − gridH − 108 − 8 − 44`，照片少时把尾巴钉到屏幕底，照片多时为 0（保留 44vp 给右下角导入按钮）。

未改：`MainPage.ets` 的胶囊位置、`GlassTopBar.ets` 的安全区、`doc/`、`design/`、`engine-ohos/`。

## §3 证据（v0.30.3 真机）

截图：
- 首页：`qa_tmp/v303-home-final.jpeg`
- 市场中态：`qa_tmp/v303-market-mid.jpeg`（内容从胶囊下连续穿过）
- 市场到底：`qa_tmp/v303-market-final.jpeg`
- 设置中态：`qa_tmp/v303-set-mid.jpeg`
- 设置到底：`qa_tmp/v303-set-final.jpeg`

`uitest dumpLayout` 数字：

| 页面 | 列表/Scroll 底边 | 最后一行底边 | 胶囊顶 | 胶囊底 | 屏高 |
|---|---:|---:|---:|---:|---:|
| 首页 | 2844 | 911（8 张，网格不滚） | 2506 | 2695 | 2844 |
| 市场 | 2844 | 2480（ListItem `[0,2156][1260,2480]`） | 2506 | 2695 | 2844 |
| 设置 | 2844 | 2481（最后卡片 `[54,2207][1206,2481]`） | 2506 | 2695 | 2844 |

- 品牌尾巴三页都在 `[..,2707][..,2751]`，胶囊底 2695 → 文字顶 2707，留 12 px；文字底 2751，手势条 2790。
- 最后一行 ≤ 胶囊顶 −8（2498）：市场 2480 ✓、设置 2481 ✓、首页 911 ✓。
- 胶囊下方区域 `y 2695–2844`（149 px）像素统计：三页一致，平均亮度 8.29，无内容行仅 10/149 = **6.7%**（<20%），其余行有品牌字/胶囊边缘/手势条。
- 市场中态截图里，列表卡片在胶囊下方仍继续（Kodak Verita / Fujifilm C200 等），无横向断层。
- 首页 8 张时尾巴被钉到屏幕底（`2707–2751`），不再停留在网格下方。

## §4 门禁

| 项 | 结果 |
|---|---|
| `engine-ohos/scripts/build-hap.sh --app` | BUILD SUCCESSFUL；`engine-ohos/dist/LATENT-v0.30.3-arm64-sign.hap`，25,783,063 B，sha256 `d2048781…`（最后一次构建） |
| 安装/启动 | `hdc -t 2NP0224A10015764 install -r` → install bundle successfully；`aa start -a EntryAbility -b com.latentfilm.app` → success |
| `python engine-ohos/scripts/check-invisibles.py .` | 没有不可见字符 |
| `python engine-ohos/scripts/check-fr-table.py` | 检查 80 个引用，问题 0 个 |
| `python engine-ohos/scripts/check-market-data.py` | RESULT: PASS（films 27/27、papers 7/7、frames 10/10） |
| `run.sh` | 仓库内不存在该脚本（`find` 只找到 `engine-ohos/tests/**/run.sh`）；用上面的 `hdc install` + `aa start` 完成等价安装启动 |

## §5 未验证 / 风险

1. 首页项目数 >8、需要真正滚动时未在真机造数据验证；44vp FAB 让位是按旧 `TAB_BAR_RESERVE+64` 反推的，算术上最后一行会停在 2331，FAB 顶 2358，留 27 px。
2. 市场「配置」页（configList）只做了代码接入，未滚到底截图；它的末尾是 `configFooter + GlassBottomTail`，理论上多出 108vp。
3. 设置压栈页（`SettingsPage`，`showHeader:false`）未单独验证；该页没有胶囊，尾巴仍会显示品牌行。
4. 胶囊正下方（2506–2695）仍是尾巴的空白区，只有品牌字在胶囊下沿之外；如果要求“胶囊材质下必须有图”，还需要再给尾巴加渐变/水印。
5. 模拟器未复测（真机在线，优先真机）。
