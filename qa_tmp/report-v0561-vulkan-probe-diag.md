# report-v0561-vulkan-probe-diag · Pura/CMS Maleoon 拒绝诊断轮（v0.56.1）

日期：2026-11-14 · 版本：**5601 / 0.56.1**（版本行与另一会话的 QQ 群反馈改动同轮发布）

## 1 现象

真机报「当前设备不支持引擎渲染 · 缺少 Vulkan」，用户质疑：真机怎么会缺 Vulkan。

- `latent (1).log`（App 自有日志）：`render: engine unsupported: Vulkan math probe: fma is not fused on a GPU device (fast or contracted math?)`，stage=create；
- 诊断页「复制全部」当时**没有任何机型/GPU 信息**（caps 取不到 = 全「未提供」），无法远程定案；
- 实查设备（hdc param）：`const.SystemCapability.Graphic.Vulkan = true` —— **Vulkan 驱动存在**，拒绝来自引擎启动自检 `check_math_mode()`（`vulkan_gpu.cpp:350`），能走到探针说明物理设备枚举、vkCreateDevice、command pool、dispatch、readback 全部成功。「缺少 Vulkan」是 UI 把所有 init 失败统一冠名（`S2Editor.ets` unsupportedNotice）造成的误导。

## 2 改法（诊断增强，门禁行为不变）

1. **探针 kernel 扩 4 slot**（`spk_math_probe.comp`，kernel 名/bindings 数不变，dst 64→256 float）：
   - slot0 = 原门禁（`precise fma(a,b,-rounded)`），接受/拒绝判定**一字未动**；
   - slot1 = 纯乘加 Dekker 分裂低字（无 fma）；slot2 = 收缩探针（两个独立 `precise` 乘积之差，期望恒 0）；slot3 = `fma(a,b,0)` 对照。
   - 目的：把「全 0 残差」拆成可判读的三种病因证据——诚实两次舍入（可 Dekker 豁免）vs 折叠/contracted（不可信）。
2. **detail 串富化**（`vulkan_gpu.cpp` `append_diag`）：设备名/type/vendor/driver/api + `dekker_ok=x/y, contracted=x/64, fma0_ok=x/64, first_bad[...]`，单行 ASCII，<508 字节预算（napi 512B 截断史）。
3. **UI 文案分流**：unsupported 面板按错误族显示「GPU 精度自检未通过 / 缺少 Vulkan / 引擎初始化失败」（`errorText.ets#explainUnsupported` 纯函数 + 30 条断言）；`errorText` math-probe 族 action 改为可执行引导。
4. **诊断「复制全部」加头部**：`app=<name>(<code>) / device=<brand> <model> / os=<osFullName> api=<n> / time=`。

## 3 验收数值

- 门禁：`tests/arkts/run.sh` exit 0（**88 套件项 · errorText 78/78 · 1051 ok / 0 失败**）；`check-invisibles` 0；`check-fr-table` 219 引用 0 问题；`check-ui-compliance` 69 图标 FAIL 0 WARN 0；hvigor release BUILD SUCCESSFUL；`verify-release.sh --submit` **RESULT: PASS**。
- S2Editor 色值字面量 `grep -cE "#[0-9A-Fa-f]{6}|rgba\("`：**75 → 75**（§5.6 只减不增 ✓）。
- SPIR-V：arm64 重编 45/45，本轮实际变更仅 `spk_math_probe.spv` `1338762a…` → **`4aec9766f46a…`**；sync-shaders 同步后 HAP 与 **.app 内回读**均为 `4aec9766f46ae7459f69` ✓；包内 `liblatent.so` sha256 `26433b0e0f0b…`（含 `dekker_ok` 诊断串 ✓）。
- 产物：`engine-ohos/dist/LATENT-v0.56.1.app` 14,899,774 B · `LATENT-v0.56.1-arm64-sign.hap` 26,046,981 B（unsigned hap 系同步前旧物，已移 dist/archive/）。

## 4 云测回传与判读（真机实据）

设备 **HUAWEI CMS-AL20**（OpenHarmony-7.0.0.109 / API 26），`engine: ok=false stage=create`，新 detail 全量回传：

```
device="Maleoon 935" type=INTEGRATED_GPU vendor=0x19e5 driver=0x4fbccf1f api=1.3.309
| dekker_ok=62/62, contracted=0/64, fma0_ok=64/64, first_bad=none
```

判读：**诚实的两次舍入设备**（与桌面 lavapipe 同类）——乘/加正确舍入到最近（62/62 逐位命中精确 binary64 残差），`precise` 被遵守（收缩探针全 0、fma0 全等普通乘积），Dekker 分裂路径在 GPU 上数学成立 → 可豁免。此前 Pura 70 Pro（`latent (1).log` + hilog `glVersion: Maleoon.B100`）与本台 Maleoon 935 证明是 **Maleoon 全系驱动行为**，非单机故障。自检 stage 2/3/12 PASS、1/4–11/13/14 均因 init 拒绝级联 FAIL（预期内）。

## 5 下一步（进行中）

`check_math_mode` 豁免条件从 `deviceType == CPU` 扩展为「GPU 且 dekker 全中 ∧ contracted=0 ∧ fma0 全过 ∧ dekker_n>0」（按实测行为、**不做机型白名单**），走已有 `fused_fma_=0` Dekker spec-constant 管线；出 0.56.2 云测包。验收点：同机 `engine: ok=true`、stage 1–14 全 PASS，**重点 stage 5 整帧渲染**（Dekker 路径首次真 GPU 出图），成片观感真机人工确认。

## 6 遗留

- FR-102 面板与 errorText 的 dumpLayout bounds 本轮未重测（未动图标/热区/转场几何，check-ui-compliance 静态 PASS 兜底；真机转场/图标按 §2.5 需真机轮补）；
- 云测机无物理触控时延与观感结论，属「云测验收，真机待补」；
- `draft.test.mjs`/`round2Fixes.test.mjs` 的 CRLF 归一修复由 UI 代理顺带处理（Windows 工作区 `core.autocrlf=true` 历史问题，测试侧）。
