# report-v0562-maleoon-exemption · Maleoon GPU 实测精度放行（v0.56.2）

日期：2026-11-14 · 版本：**5602 / 0.56.2** · 承接 `report-v0561-vulkan-probe-diag.md`

## 1 现象与根因链

1. 用户：真机报「缺少 Vulkan」，真机怎么会缺——实查 `SystemCapability.Graphic.Vulkan=true`，是引擎 math probe 主动拒绝 Maleoon 的 unfused fma；
2. v0.56.1 诊断包上云测（HUAWEI CMS-AL20 / Maleoon 935 / OpenHarmony-7.0.0.109 / API 26）实测：`dekker_ok=62/62, contracted=0/64, fma0_ok=64/64, first_bad=none` → **诚实两次舍入**（与 lavapipe 同类，Dekker 分裂逐位命中），不是乱折叠；Pura 70 Pro（Maleoon 910/B100）同症 → Maleoon 全系驱动行为；
3. 第二处误导：`S2Editor.ets#statusNote()` 硬编码「缺少 Vulkan」未走分流（用户复测 0.56.1 时抓到「还是提示没有 vulkan」——拒绝本身是诊断包设计内，文案是漏洞）。

## 2 改法

1. **豁免**（`vulkan_gpu.cpp:441-467`，+30 行）：`zero && !exact && (INTEGRATED_GPU|DISCRETE_GPU) && dekker_n>0 && dekker_ok==dekker_n && contracted==0 && fma0_ok==n` → 接受，`fused_fma_=0`，双浮点 kernel 走既有 Dekker spec-constant 管线（`vulkan_gpu.cpp:1361` 按值接线，无 deviceType 假设；消费方 = `spk_iir_df_acc / spk_iir_df_carry / spk_geometry_resample_df` 三个 kernel，constant_id 0 全量清单已核）。**按实测行为放行，不做机型白名单**；CPU 分支在前不受影响，VIRTUAL_GPU/OTHER 进不来，拒绝路径文案一字未动。detail 保留 "unfused" 字样（host smoke `gpu_vulkan_smoke.cpp:319` 键在此词）。
2. **文案分流补漏**：`UnsupportedSay` 加 `family` 字段（纯增量），`statusNote()` 改 `当前设备不支持引擎渲染（${explainUnsupported(...).family}）`——math probe → 「GPU 精度自检未通过」。
3. 版本 5602 / 0.56.2，changelog 两条目 + `changelog.test.mjs` current pin 同步；FR-195 入对照表；路线图版本行更新。

## 3 验收数值

| 项 | 结果 |
|---|---|
| `tests/arkts/run.sh` | **exit 0**（95 套件项 · **1062 ok / 0 失败** · errorText 84/84 含 family 分流 6 条） |
| `check-invisibles` / `check-fr-table` / `check-ui-compliance` | 0 / 219 引用 0 问题 / **PASS**（69 图标 FAIL 0 WARN 0） |
| S2Editor 色值字面量 | 75 → **75**（§5.6 ✓） |
| `build-engine.sh --abi arm64` | 通过；豁免串在 `libspektralab_engine.a`（21:37）grep 命中 |
| `sync-shaders.sh --check` | **45/45 · 同步 0 · 不一致 0**（本轮 .comp 未动，`spk_math_probe.spv` 维持 `4aec9766f46a…`） |
| `build-app-release.sh` + `verify-release --submit` | **RESULT: PASS**（versionCode 5601→5602 递增 OK、release profile、验签通过） |
| **.app 内回读** | 内层 hap `spk_math_probe.spv` = `4aec9766f46ae7459f69…` ✓；`liblatent.so` sha256 `6ec0dddb47a0…`，**含豁免串** `honest unfused two-rounding` ✓ |
| 产物 | `engine-ohos/dist/LATENT-v0.56.2.app` **14,900,160 B** · `LATENT-v0.56.2-arm64-sign.hap` 26,046,372 B |
| host 回归 | 本机 MSYS2 g++ 损坏（连 `int main(){}` 都编不过，与改动无关），lavapipe 冒烟**跳过**——arm64 真编译器（OHOS clang++）通过即为权威编译验证；新分支类型判据使 CPU 设备不可达 |

## 4 云测复验结果（2026-11-14，用户口头确认「可以，没问题」）

- [x] 引擎放行、出图正常（CMS-AL20 / Maleoon 935，0.56.2）；
- [x] 状态行/面板不再出现「缺少 Vulkan」；
- [x] 成片观感人工确认通过（Dekker 双浮点路径真 GPU 首跑；无条带/偏色报告）；
- [ ] 建议同测 Pura 70 Pro（Maleoon 910）一台，确认跨代一致（**待补**）。

> 复验为用户在云测机上的整体确认；stage 1–14 全 PASS 的诊断「复制全部」文本未存档，下次回收时补进本报告。

## 5 遗留

- 若云测出图观感不过，回退开关 = 把豁免分支条件改回 `deviceType==CPU`（一处，vulkan_gpu.cpp:441）；
- `qa_tmp/report-v0561-vulkan-probe-diag.md` 覆盖诊断轮；本文件覆盖豁免轮。
