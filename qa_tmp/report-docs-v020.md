# 文档回填 · M7（FR-19，v0.19.0 / v0.20.0）— 摘要

1. **新建** `doc/05-开发文档/77-M7-45MP分块导出.md`（24 KB，7 节）：§1 为何「分块执行器本来就有」仍导不出 45MP（12 stage 里 5 类整帧点 + overscan 与 striped 互斥，附 `pipeline.cpp:2172-2187`/`:919`/`:972`）；§2 12 行可分块表 + overlap；§3 S1/S2/S3 改动点、为什么、最小回滚面（S3 五步，顺序 4→2→3→1）；§4 内存账；§5 证据；§6 未验证；§7 下一步。
2. `45-FR实现对照表.md`：**FR-19 → ✅**（三切片实现位置 + 宿主证据 + 「45MP 边框仍需真机内存数据才能抬 `BORDER_PIXELS`」）；「FR-14~FR-20 空号」历史说明改为指下文「后续版本」表。
3. `doc/00-项目总览与路线图.md`：版本头 → **v0.20.0**；新增 v0.19.0（S1 去零累加器 + S2 grain/glare bandable）与 v0.20.0（S3 overscan × striped 解封）各一句；交付包改 `LATENT-v0.20.0-arm64-sign.hap`（24,549,764 B）；文档地图加 77（顺序 76→77）；§4.2 **M7 → ✅**（注明实际未加 `spk_render_region`）。
4. `design/11-v1.1-v2-规划.md`：M7 行 → 「✅ S1+S2+S3 已交付 v0.20.0；应用层 `BORDER_PIXELS` 待真机内存」，手段列注明走三切片；新增 **M7 实测** blockquote；§3.7 顶部加状态注（旧 `overscan.cpp:513-515` 拒绝已删，改按画布行分带 `:2259-2265`）。

## 内存账（77 §4）
whole 段 45MP **2048 / 3128 MiB**（帧 512.25 + 画布 781.9 + 转置 + 回读）vs band 段 3×140 = **420 / 654 MiB**。**分块本身不降峰值**——峰值由「最大整帧/整画布平面 + 暂存」决定，须去掉整帧 stage 才降；S1 在 24MP 只省 274.7 MiB，不够「≥400 MiB」判据，需叠加 S2。

## 证据 / 校验
宿主 RTX 3060 Ti：strip 0/1024/256 sha1 全等（1200×800、4000×2681）；4000×2681 池峰值 1163→1109 MiB（总内存 1592→1421 MB）；45MP 不分带 `VkResult -2` vs 分带 `1fdfd704…` 3.3 s；模型 139,008 / 98,304 点逐位相同（负对照 73,680 处不同）。
`check-fr-table.py` → 53 引用 / 问题 0 / **EXIT 0**；`check-invisibles.py` → **EXIT 0**。未跑 build。

## 未验证（77 §6）
真机渲染、真机内存（`hdc list targets` 空）、ARM64 布局哈希、`date_imprint` date-only 分支 0 像素（S3 未碰该分支，待查非回归）、Metal 未编译、`overscan_geometry()` 宿主导出表缺失、探针钉死值推导。

## 下一步
`BORDER_PIXELS`（`imageService.ets:74`，12MP）抬升只缺一份真机内存数据：45MP 分带导出时 `spk_memory_report` 池峰值 vs OEM 限额；`imageService.ets:60-73` 仅留 `TODO(v0.21)`，不预填数字。
