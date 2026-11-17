# LATENT v0.44.4 真机功能验收（子代理）

- 设备：2NP0224A10015764（HBN-AL00，API 26）
- 时间：2026-11-07 20:41 起
- 证据目录：qa_tmp/v0444-dev/

## 0 安装
- `hdc install -r engine-ohos/dist/LATENT-v0.44.4-arm64-sign.hap` → **FAILED**
  `error: failed to install bundle. code:9568322 error: signature verification failed due to not trusted app source.`
  （release 证书未被本机信任；设备上不能直接装 release 包）
- `bm dump` 显示机器上**已经装有 0.44.4 / 4404**（2026-11-07 20:35 由构建子代理装的 debug 签名包
  `app/entry/build/default/outputs/default/latent-default-signed.hap`，appProvisionType=debug）。
  → 直接按 0.44.4 代码验收，不再重装。
- `aa start -a EntryAbility -b com.latentfilm.app` → start ability successfully；冷启动**无隐私页/引导页**。

## 1 七项功能验证

### 1 HSL 生效且可控 — PASS
- 调色 → HSL → 红带：色相 0→+30°、饱和 0→+96、明度 0→+98（拖标尺）。
- 成片橙色带明显变浓/变亮（s03 前 / s08 后）；依次点「归零」三项全部回 0（d13/d14/d15），
  画面回到与 before 一致（s10）。
- 证据：s03-hsl-before.jpeg、s08-hsl-allmax.jpeg、s10-hsl-reset-all.jpeg、d12.txt、d13.txt、d15.txt

### 2 LGG 落盘 — PASS
- LGG → Lift R 推到 +98（s11），返回首页再进同一张，值仍为 +98（d20）。
- recipe.json：`"lgg":{"liftR":0.245,"liftG":0,"liftB":0,...}`
  路径 `/data/app/el2/100/base/com.latentfilm.app/haps/latent/files/projects/<id>/recipe.json`
- 证据：s11-lgg-lift.jpeg、d20.txt、recipe-after-lgg.json

### 3 对比基准跟旋转 — PASS
- 构图 → 旋转·翻转 → 右转 90°：图片区从 [55,352][1206,2070]（竖）变为 [55,825][1206,1595]（横），
  左「原图」与右「成品」同向同尺寸（s14）。
- 拖动分屏圆钮到 x≈350：左右两侧仍同向、接缝处浪花连续（s15）。
- 证据：s14-rot90.jpeg、s15-split-moved.jpeg、d29.txt

### 4 裁切手势 — **FAIL（FR-111 复现）**
- 裁切框白边**会**跟着拖动改变（BR 拖动后 crop 节点 [55,825][939,1340]），
- 但**九宫格线、四角手柄不跟**：grid 仍在 [439]、[822]（整幅三分线），
  四角手柄仍在 [55,825][129,899] / [1132,825][1206,899] / [55,1520][129,1595] / [1132,1520][1206,1595]，
  即「手柄不动」老 bug 仍在（d36/d39）。
- 「应用裁切」OK：成片收窄，LIVE 1074→825，recipe crop 更新（s20，recipe x0.164 w0.516）。
- 「取消」OK：恢复到已应用状态（crop 不变，s22）。
- 证据：s19-crop-handle-test.jpeg、s21-crop-before-cancel.jpeg、d36.txt、d39.txt、s20-crop-applied.jpeg、s22-crop-cancelled.jpeg

### 5 旋转正确性 — PASS
- 原图竖构图（海在上/沙滩在下 + 竖排日期）：
  - 90°（s14）：横构图，海在上、沙滩在下；日期在右上斜。
  - 180°（s23）：竖构图倒置，沙滩在左上、海在右下，日期镜像竖排。
  - 270°（s24）：横构图，沙滩在上、海在下（与 90° 相反）。
- 三次旋转画面边长/角落朝向均符合 90° 递进，无镜像错位。
- 证据：s14-rot90.jpeg、s23-rot180.jpeg、s24-rot270.jpeg、d41.txt、d42.txt

### 6 16bit TIFF 导出落盘 — PASS
- 导出 → 16bit TIFF（显示参考）→ 导出 16bit TIFF。
- 文件：`.../haps/latent/files/exports/latent_20261107_205900268_kodak_gold_200_di16.tif`
  大小 **28,198,824 B ≈ 26.9 MB > 10 MB**；头 `II*\0`（小端 TIFF）。
- `/storage/media/100/local/files/Docs/Download` 无新文件（导出落 App 沙箱 exports/，未进公共 Download）。
- 证据：s25-export-sheet.jpeg、s26-after-export.jpeg（hilog `render di:srgb 4636ms`）

### 7 引擎日志可见 — PASS
- `hilog -x | grep LatentEngine`：
  - `params {"geometry_quarter_turns":1} layer=shoot`、`params {"geometry_crop_y":...} layer=shoot`
  - `render render:live 133ms`、`render di:srgb 4636ms`
- 证据：见本文件 1.7 段；原文已抓取在会话中（20:49–20:59 多条）。

## 2 顺手确认

### a. 首页删除仍二次确认 — PASS
- 长按缩略图出现 分享/保存/删除 面板；点「删除」→ 弹「删除这张照片？/原图、缩略图、配方和成片会一起删掉，不能恢复。」+ 取消/删除。
- 点 X 关闭，返回后仍显示「1 张」，未误删。
- 证据：s29-delete-confirm.jpeg、s30-dialog.jpeg、d53.txt

### b. 清缓存后胶片卡片不空白 — PASS
- 设置 → 存储与清理 → 预览缓存「清理」→ 确认清理（45 KB）。
- 回首页重进同一张 → 材料：Portra 400 / Portra 160 / Gold 200 / Ektar 100 卡片缩略图均有图，非空白。
- 证据：s31-cache-cleared.jpeg、s33-filmcards-after-cache-clear.jpeg、d62.txt

### c. 关于页 — PASS
- 无本应用的官网/源码链接（「源码随包提供」为文字说明；列出的 github.com 链接均为 LibRaw/volk/stb/spektrafilm 上游署名）。
- 有 GPL-3.0-or-later 声明与 CC BY-SA 4.0 声明（另有 AGPL-3.0 字体、LGPL-2.1 LibRaw）。
- 证据：s34-about.jpeg、d64.txt、d65.txt

### d. 冷启动不再弹隐私页 — PASS
- `aa force-stop` → `aa start`，5 s 后 dump 直接是首页（潜影 / 1 张 / 首页·市场·设置），无隐私弹窗。
- 证据：d66.txt

## 3 结论摘要（12 行）
1. 安装：FAIL — release 包 `9568322 not trusted app source`；设备已有 0.44.4/4404（debug 签名，20:35 装好），按此验收。
2. HSL 生效且可控：PASS — s03/s08/s10，d12/d13/d15
3. LGG 落盘：PASS — recipe `liftR:0.245`，s11、d20、recipe-after-lgg.json
4. 对比基准跟旋转 + 分屏同步：PASS — s14、s15、d29
5. 裁切手势：**FAIL** — 白框跟随但九宫格与四角手柄不动（FR-111 复现），s19/s21、d36/d39
6. 应用裁切 / 取消：PASS — s20、s22
7. 旋转 90/180/270 正确：PASS — s14/s23/s24、d41/d42
8. 16bit TIFF 落盘：PASS — 28,198,824 B（26.9 MB）> 10 MB，exports/latent_20261107_205900268_kodak_gold_200_di16.tif
9. 引擎日志可见 logParams/logRender：PASS — hilog-LatentEngine.txt
10. 删除二次确认：PASS — s29/s30；清缓存后胶片卡片正常：PASS — s33
11. 关于页：PASS — 无自有官网/源码链接，有 GPL-3.0 与 CC BY-SA 4.0 — s34
12. 冷启动无隐私页：PASS — d66
