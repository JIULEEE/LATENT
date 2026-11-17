# report-v0580-close（0.58.0 收口：透视 + 导出取消加固 + 市场页玻璃）

> 收口时间：2026-11-16 14:30 · versionCode **5800** / versionName **0.58.0**
> 合并：0.57.2（浮层主题化，5d）与 0.57.3（材料页品牌行，fc）之后的 0.58.0 增量；「无」胶片中性度试验**未发布**。

## 1 本轮包含

| 项 | 报告 |
|---|---|
| 透视 / 梯形校正（App 侧全链） | `qa_tmp/report-v0580-perspective.md`（FR-203） |
| 导出取消竞态与资源泄漏加固 | `qa_tmp/report-v0580-export-cancel-hardening.md`（FR-204） |
| 市场页浮层玻璃单一来源 | `qa_tmp/report-v0580-glass.md`（FR-205） |
| 「无」胶片中性度调查（回退，不进包） | `qa_tmp/report-v0580-nofilm-investigation.md`（FR-206） |

## 2 版本写入（单一写入者：本轮收口）

- `app/AppScope/app.json5`：5703 → **5800**，`0.57.3` → **`0.58.0`**
- `model/changelog.ets`：最前插 0.58.0 五条（透视 ×3、导出取消、市场浮层），0.57.3 的 `current` 改 `false`
- `engine-ohos/tests/arkts/changelog.test.mjs`：current 断言 → `0.58.0`

## 3 门禁（收口时复跑）

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | **EXIT 0**；44 / 170 / 150 / 49 四套件全 0 失败（含 `perspective` 35、`changelog` 含 0.58.0 断言） |
| `check-ui-compliance.py` | **PASS**，69 处图标 · FAIL 0 · WARN 0 |
| `check-fr-table.py` | **248 引用 / 0 问题** |
| `check-invisibles.py .` | **0** |
| 编辑器页色值字面量 | **22 → 22**（本轮 0 新增） |

## 4 打包（`build-app-release.sh`，唯一一次）

```
==> 产物 dist/LATENT-v0.58.0.app
    15M  sha256 ad07815a57c21e4680211856f153f3620fff344f34618edd6239212283c4bf2d
    versionCode 5702 -> 5800（递增，OK）
==> verify-release --submit
RESULT: PASS
```

| 产物 | 大小 | sha256 |
|---|---|---|
| `dist/LATENT-v0.58.0-arm64-sign.hap` | **26,132,709 B** | `09bb39ae709477a045dd84922c36055c0dd43480683e3c0f1b3a6a7a90ab255b` |
| `dist/LATENT-v0.58.0.app` | **14,933,148 B** | `ad07815a57c21e4680211856f153f3620fff344f34618edd6239212283c4bf2d` |

拆包核验：`.spv` **45/45**；`libs/` 仅 `arm64-v8a`（`libc++_shared.so` / `liblatent.so` / `libraw.so`），`x86_64` 命中 **0**；`module.json` = 0.58.0 / 5800；签名 profile type=release、bundle `com.latentfilm.app`、证书链验签通过；权限 2 项（DETECT_GESTURE / VIBRATE），无运行期申请。

证明引擎未改：`pipeline.cpp` / `pipeline.hpp` 为 HEAD（`grep bake_bypass_inverse_curve` = 0/0），工作区 `liblatent.so` 沿用 2026-11-14 21:37 的构建产物；`.spv` 45 个与 `build-verify` 一致。

> 独立复核（fc，2026-11-16）：大小 / sha256 / `verify-release --submit` PASS / `.spv` 45/45 / x86_64 0 / `modules.abc` 命中 0.57.3 条目，与上表逐项一致。

## 5 文档同步

- `doc/00`：v0.58.0 版本行（含透视语义、取消加固、玻璃收口、无胶片调查结论）
- `doc/05/161-v0.58.0-透视与导出加固.md`：实现细节、已知限制、门禁与产物
- `doc/05/45-FR实现对照表.md`：FR-203 / 204 / 205 / 206
- `design/27-v0.58.0-差异说明.md`：透视模式视觉与交互差异
- `doc/06/上架材料/03-应用市场文案.md`：0.58.0 更新说明
- `README.md` / `README.en.md`：当前版本 0.58.0

## 6 真机待验

`qa_tmp/device-checklist-v0580.md`：A–E 浮层主题化 15 项（0.57.2）、F 透视 8 项、G 导出取消 6 项、H 材料页布局 4 项（0.57.3）。模拟器无 Vulkan / 无 warp，下列只能真机判定：浅色玻璃在 HDS 材质下的 tint、纸色浮层压亮照片的边界、透视 warp 观感与黑角。

## 7 遗留

1. 「无」胶片中性度：口径待用户裁决（完全旁路印相 vs 三通道 + 端点约束中性直印），先修宿主验收脚本 `run_host_bypass.py` 的握手失败。
2. `jobInFlight` 无超时兜底；取消不释放 full-tier 会话缓存。
3. 市场页仍有 1 处 `.shadow()` 与遮罩类 `rgba(0,0,0,…)`，属颜色 / 阴影 token 专项。
4. 相机边框（机型边框）按用户要求暂缓。
