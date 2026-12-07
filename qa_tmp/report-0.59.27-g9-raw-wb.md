# report · 0.59.27 —— G9 RAW 解码白平衡（收口）

- 日期：2026-11-18
- 版本：`0.59.27 / 5927`
- 产物（`engine-ohos/dist/`，主会话复核 sha256）
  | 文件 | 大小 (B) | sha256 |
  |---|---:|---|
  | `LATENT-v0.59.27-arm64-sign.hap`（release） | 26,747,179 | `0fff8aa49be43043c532a2183f65d8700a64199153ea56a2141ee28eca19182b` |
  | `LATENT-v0.59.27.app` | 15,480,972 | `359fce526630749c465c6b4f7ce2472a327351a8e7f140d6b157f2addef0d730` |
- `app/build-profile.json5` 已还原 `db0653b2…`（主会话复核）。

## 1 侦察结论

- **RAW 原始字节有保留**：`projectStore.createProject` 把导入源整份复制为 `<项目>/source.tif`（RAW 项目里装的是相机 RAW 字节），因此改 WB 可以重解，不需要新增 `rawPath` 字段。
- 采用「项目 meta 存 WB + 异步重解替换会话输入」；`sourceRaw` 只加一个标记，旧项目靠 `prepareTiff` 的按内容回退自动识别（`imageService.ets` 回退结果带 `rawSource=true`）。
- 无现成 RAW 面板：落点选 **前期 › 光学** 的二级 chip，只在 `vm.rawSource` 为真时动态追加「白平衡 / 色调」，不改共享静态类别表。

## 2 实现

### Native（`raw_source.cpp/h`、`napi_init.cpp`）

- `wb_user_mul(temp, tint, out[4])`：
  1. Kim et al. 2002 拟合 CCT→CIE xy（覆盖 1640–25000K）；
  2. xyY→XYZ→线性 sRGB，取逆光源增益 `(G/R, 1, G/B)`；
  3. **以 5500K 归一化**得相对增益；tint `mG = 2^(tint/100 × 0.5)`；
  4. 钳位 `[0.05, 20]`，`user_mul = {relR, mG, relB, mG}`（G1=G2）。
- `finish()`：拿到 `cam_mul` 后做锚定 `user_mul[i] = cam_mul[i] × rel[i]`（3 色机 G2 沿 G1）；只调色调（temp=0）时 `wb_camera_tint_mul()` 直接乘在 `cam_mul` 上。
- **向后兼容**：`wb_temp=0 && tint=0` 完全不碰 LibRaw 参数，保持 `use_camera_wb=1`。
- `PrepareRaw` 解析 `wbTemp/wbTint`，回包回显。

### ArkTS

- `model/rawGuard.ets`：`RawWb`、范围常量、`normalizeRawWb()`（夹范围/按步进取整）、`rawWbActive()`。
- `services/imageService.ets#prepareRaw` 带 WB 参数并回填 `PreparedImage.rawSource/rawWb`。
- `viewmodels/EditorVM.ets#replacePreparedForRawWb`：先 `waitRenderSettled()`，再推进 `jobSeq`/`rebuildEpoch`、清 `rebuildPending`，`closeCurrent()` 换会话，避免旧渲染回包写进新会话。
- `pages/S2Editor.ets`：动态 chip + 两支滑杆；`commitRawWb()` 400 ms 防抖，`wbSeq` 版本号在解码前后各比一次，`wbChain` 串行，离页清定时器并作废在途结果；`wbBusy` 时读数显示「解码…」。

## 3 验收数值（宿主）

| 项 | 结果 |
|---|---|
| `cpp tests/run.sh` | **128 项检查 / 0 失败** |
| 缺省路径 | `default bytes=96466032`；`temp=0/tint=0` 与缺省 `memcmp` 一致 |
| 5500K vs 相机 WB | **逐字节一致** |
| 真样张 3474×2314 增益 | 2856K：`R=0.5293 G=1.0000 B=3.1369`；8000K：`R=1.2321 G=1.0000 B=0.7120` |
| 2856K vs 8000K | **RMSE 0.172091**，方向正确（低 K 更蓝、高 K 更暖） |
| 可复现 | 2856K 重复解码逐字节一致 |
| tint-only（temp=0, tint=100） | 通道均值 `R=0.036873 G=0.068171 B=0.036000`（G 明显抬高） |
| SPIR-V 聚合哈希 | `6becd3b2…a39d22`，rawfile 与 build 输出一致，无漂移 |

## 4 门禁（主会话独立复跑）

| 门禁 | 结果 |
|---|---|
| `engine-ohos/tests/arkts/run.sh` | **45 passed / 0 failed** |
| `app/entry/src/main/cpp/tests/run.sh` | **128 项 / 0 失败** |
| `check-invisibles.py` | 0 |
| `check-fr-table.py` | **787 引用 / 0 问题** |
| `check-ui-compliance.py` | 69 图标 FAIL 0 / WARN 0 · PASS |
| `verify-release --submit` | **PASS**（SPIR-V 45/45、versionName 0.59.27、签名验签通过） |
| `S2Editor.ets` 色值字面量 | **18 → 18** |

## 5 已知口径 / 风险

1. **色温是相对锚点**：5500K = 相机白平衡（`rel=1`），UI 的 K 值表达相对冷暖偏移，不是绝对光源色温。`temp=0` 显示「相机」。
2. 换 WB 只重解会话输入；**首页缩略图 / `source.jpg` 仍是相机白平衡**（最小路径取舍）。
3. 重解使用当前 `openPixelBudget()`；若内存预算与导入时不同，可能走不同 `half_size`（与「重开项目」一致）。
4. `cam_mul` 无效的文件：temp>0 只能退回相对增益（颜色可能偏）；tint-only 直接放弃接管。
5. 端点 2000K/12000K 的色偏未与 Lightroom 逐点比对。
6. `rawWbActive()` 目前无调用方（tint-only 在 UI 上按 temp=0 处理，native 仍支持）；后续要么用起来要么删。
7. **真机未验**（设备离线）：观感、端点、缩略图/导出、内存峰值。
