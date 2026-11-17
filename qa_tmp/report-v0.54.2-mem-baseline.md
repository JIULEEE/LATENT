# v0.54.2 · B5 快帧不污染内存泄漏基线

## 1 为什么改

v0.54.1 的 B5 让冷开先出 800 长边快帧，正式帧是 1600。`EditorVM.trackMemory()` 的基线
「取本次打开的第一帧」——第一帧现在是 800 那帧（`total=108 MB`），正式帧 `235 MB`，
于是每次开图必报：

```
mem: rebuild=1 total=235 MB base=108 MB peak=235 MB growth=127 MB
mem: PEAK GROWTH 127 MB > budget 64 MB after 1 rebuilds
```

这是**假警报**：127 MB 是 800→1600 换档时池子正常扩容（快帧那一跑只按 800 分配）。
假警报比没有警报更糟——泄漏盯梢从此没人看。

## 2 怎么改

`app/entry/src/main/ets/viewmodels/EditorVM.ets`：

- 基线带长边标签：`private memBaseEdge: number = 0;`（替换原「首帧即基线」）。
- `recordMemory(bytes, edge)`：
  - `if (edge > 0 && edge < this.memBaseEdge) return;` —— `memoryReportAsync()` 是异步的，
    快帧那份报告可能晚到；晚到的小帧属于本次打开的旧基线，直接丢。
  - `if (this.memBaselineBytes === 0 || edge > this.memBaseEdge) { 基线 = bytes; 峰值 = bytes; 长边 = edge; }`
    —— 换到更大的档位（800 → 1600、live → preview）合法扩容，基线跟着上移。
- `trackMemory(edge: number)` 由 `publishFrame()` 传入 `width > height ? width : height`。
- `openNegative` 的重置段把 `memBaseEdge` 清 0。

判据是「长边」而不是「第几帧」：拖滑杆重印、换胶片都还在同一档，不会重置基线，
真泄漏照样能被 `memoryGrowthExceeded` 抓到。

## 3 真机证据（2NP0224A10015764）

改前（t3）：
```
frame: quick 800x533 edge=800 wall_ms=539
mem: rebuild=0 total=108 MB base=108 MB peak=108 MB growth=0 MB
frame: pixelmap 1600x1067 via=memory reprint=0 elapsed_ms=675.0
mem: rebuild=1 total=235 MB base=108 MB peak=235 MB growth=127 MB
mem: PEAK GROWTH 127 MB > budget 64 MB after 1 rebuilds
```
改后（t4）：
```
frame: quick 800x533 edge=800 wall_ms=583
mem: rebuild=0 total=108 MB base=108 MB peak=108 MB growth=0 MB
frame: pixelmap 1600x1067 via=memory reprint=0 elapsed_ms=650.8
mem: rebuild=1 total=235 MB base=235 MB peak=235 MB growth=0 MB
```
`PEAK GROWTH` 行消失，首帧可见时长不变。

## 4 门禁

- `bash engine-ohos/tests/arkts/run.sh` → 全绿（v0541 17/17，新增第 17 条
  「B5 快帧不污染内存泄漏基线」；`round2Fixes` P3 的 `trackMemory(): void` 断言同步改名）
- `check-invisibles.py .` → 无不可见字符
- `check-fr-table.py` → 213 引用，问题 0
- `check-ui-compliance.py` → 62 处图标 FAIL 0 WARN 0 PASS
- `build-app-release.sh` → `verify-release --submit` RESULT: PASS（release profile）

## 5 产物

- `engine-ohos/dist/LATENT-v0.54.2-arm64-sign.hap` 25,954,370 B
  `3ed4c937cb1bfd7a62b4bfabc579f7464abd55449d2f654e70f82ad0543103c0`
- `engine-ohos/dist/LATENT-v0.54.2.app` 14,860,948 B
  `bf5d2b0e9044d9b3bde847b1cd6c7d9dc486bab14b4c4e7f7b46b13b3e039776`
- 版本 **5402 / 0.54.2**；引擎未改（SPIR-V 45/45）。

## 6 教训

- 改了「第一帧是什么」，就要同时检查所有拿第一帧当基准的诊断量（这里就是内存基线）。
- 写 `.ets` 时用 Python 文本模式 `open(..., 'w')` 会把换行改成 CRLF，静态门禁里
  `;\n` 的正则会静默失效（`draft.test.mjs` 当场抓到）。改源码一律 `newline=''`。
- 顺手确认 B7/B8 不值得做：`spk_engine_create` 已有 `warm_up_ms≈350–690`（管线预热），
  冷/温进程首帧几乎一致 → VkPipelineCache 落盘无收益；profile JSON 仅 207 KB，
  解析不可能占 openSession 的三百毫秒 → profile 解析缓存无收益。
