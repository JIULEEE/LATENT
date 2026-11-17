# v0.54.0 · B1/B2 + Round B + H6 + 死代码

日期：2026-11-10 · 设备 2NP0224A10015764（1260×2844）

## 交付物

| 文件 | 大小 | sha256 |
|---|---|---|
| `engine-ohos/dist/LATENT-v0.54.0-arm64-sign.hap` | 25,939,067 B | `f5fb65219be1eff6d5ed04ef9066d8a19b61ee14981ef84d28ba4437a4ecc35e` |
| `engine-ohos/dist/LATENT-v0.54.0.app` | 14,857,445 B | `6f218063332527b72f38cb5cc142ee4a8e69e47fee832718202b016cd0f7c6f0` |

`build-app-release.sh` → `verify-release.sh --submit`：**RESULT: PASS**（签名/证书链/profile=release/材料封面/rawfile/不可见字符/FR 表/UI 合规全过）。
版本号：`app/AppScope/app.json5` → versionCode **5400** / versionName **0.54.0**。

## 门禁

- `bash engine-ohos/tests/arkts/run.sh` → PASS 28/28，ALL OK
- `check-invisibles.py .` → 无不可见字符（EXIT=0）
- `check-fr-table.py` → 213 个引用，问题 0
- `check-ui-compliance.py` → 64 处图标 FAIL 0 WARN 0 PASS
- 真机：release 包装机、启动、进编辑器、恢复配方（`Kodak Gold 200 × Supra Endura · 重印 348 ms · 总 1244 ms`）正常出帧。

## B1 真进度条：设计被实测推翻，改走「实测时长模型」

**先说结论：不能直接把引擎的 `pct` 当百分比用。** 真机 hilog 实测一帧 live 只有 3 个节点：

```
engine_pct=0    stage=queued
engine_pct=24   stage=filming.expose.halation
engine_pct=100  stage=scanning.cctf        ← 0.5 s 内就到 100%
（此后 12 s 停在同一节点）
```

原因在引擎侧：进度单位是**节点**（`src/pipeline/timer.hpp:40` `p_->progress_->fired += 1;`，
`total_nodes` 由 `src/pipeline/pipeline.cpp:498-507` 累加），而 `scanning.cctf`
（`src/pipeline/pipeline.cpp:2116`）是**一个** GPU dispatch，内部没有更细的进度点。
拿它驱动进度条，结果恰好就是用户抱怨的「前面慢后面一下跳满」。

所以改为**实测时长模型**（`app/entry/src/main/ets/viewmodels/EditorVM.ets`）：

```ts
private static lastRenderMs: number = 0;                       // 上一帧实测总时长（EMA）
private static readonly DEFAULT_RENDER_MS: number = 2600;      // 冷首帧 2.3 s + 13% 余量
// startRealProgress(job)：每 120 ms
const frac = Math.min(0.98, (Date.now() - startedAt) / expectMs);
this.progressPct = Math.min(98, Math.max(floorPct, 45 + 53 * frac));
```

- 分母来自**同一台设备、同一档位、同一张图的上一次真实渲染**（`noteRenderMs`，
  `0.5*old + 0.5*new`，过滤 <200 ms 与 >60 s 的离群值），不是写死的时间爬；
- 单调、封顶 98，**100 只在帧真正发布时写**；
- 渲染结束 `elapsedMs = report.elapsed_ms ?? Date.now()-renderStartedAt` 回灌 EMA。

**未验证项**：本次真机上所有渲染都 <1.3 s（live 档），抓不到中间态，因此
「长渲染下进度条平滑」**没有真机证据**。下次要用 12 MP 导出/重印复现再确认。

## B2 取消在途渲染

代码路径已接：`onBackPress` → `vm.cancelRender()` → `cancelInflight()` → native `spk_cancel`
（新增 `renderProgress`/`cancelRender` 两个 NAPI，`app/entry/src/main/cpp/napi_init.cpp`）。
本次同样因为渲染太快**没做真机取消实测**。

## Round B · 编辑器顶栏玻璃

- `pages/S2Editor.ets` 顶栏底色从 `DARK.glassFallback`（#0B0B0C 不透明）改成
  `GLASS_FILL` + `glassEffect('panel')`；三个顶栏圆钮的 `backgroundBlurStyle(BlurStyle.Thin)`、
  材料徽标的 `BlurStyle.COMPONENT_THICK` + 手抄底色全部收进 `theme/glass.ets`
  （页面里不再有裸 `BlurStyle.*`）。
- **Round B-2**：顶栏进一步从「内容区第一行」挪成**根 Stack 的浮层**
  （满屏 Column 顶对齐 + `HitTestMode.Transparent` + `zIndex(5)`），照片区因此从 y=0 起。
- **如实记录差异**：横构图照片在照片区里是上下留黑居中（用户 2026-11-04 21:21 要求居中），
  所以条子底下采到的是黑底 —— 视觉上与旧的不透明色带几乎一致；竖构图/长图才会看到磨砂。
  要明显磨砂就得让照片贴顶锚定，那会推翻「居中」，需要用户定夺。

## H6 · busy 标志进 finally

`pages/S1Home.ets`：
- 多选导入尾部：`await this.reload()` 包进 `try/finally`，`busy/busyLabel` 在 finally 里放（原来 `reload()` 抛异常首页永久停在「正在导入」）；
- `saveToGallery()`：`saveImageFileToGallery` 包 `try/catch/finally`，失败也放 `busy`（原来整页被遮罩挡住）。

## 死代码（B10/B11）

`components/PresetPickerSheet.ets` 已删除（`git status` 显示 `D`），调用点在同一轮清理。

## 没做的（明确交接）

1. **英文多语言（2086 条）**：本轮未开始。
2. **顶栏真液态玻璃的视觉改造**：需要照片区穿到条下，见上。
3. **157 文档 §2 的 15 项真机待验**：本轮只覆盖了「换胶片生效 / 相纸生效 / 恢复配方」三条。
4. **性能结构项 B3–B9**：未开始。
5. **文档同步（#68）已做**：新增 `doc/05-开发文档/158-v0.54.0-真进度与顶栏玻璃.md`，
   更新 `doc/00-项目总览与路线图.md` 版本行、`doc/05-开发文档/11-真机测试清单.md` 新增 §15.52（6 条）。
6. **照片贴顶 vs 居中**：需要用户决定，决定前顶栏玻璃只能做到「深色玻璃」。
