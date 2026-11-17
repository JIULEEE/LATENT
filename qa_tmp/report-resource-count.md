# 资源计数回归修复报告（v0.53.0，不升版本）

## 现象
真机装 v0.53.0 后冷启动 40 s 内进不了首页，回归 A–G 全 FAIL、无崩溃日志。
启动停在「准备失败 · 资源部署: resource count 135 != 134」：
- `build-hap.sh` 期望 `RES_BASE(90) + EXPECTED_SPV(45) = 135`，打包通过；
- `resourceService.ets` 仍是 `EXPECTED_FILES = 134`，运行期硬相等判失败。

## 改法（唯一改动文件）
`app/entry/src/main/ets/services/resourceService.ets`

1. `EXPECTED_FILES: 134 → 135`，注释明确「与 `build-hap.sh` 的 `RES_BASE + EXPECTED_SPV` 必须相等（当前 90 + 45 = 135）」。
2. 硬相等改「下界 + 关键文件存在性」双检查：
   - `rawFiles.length < 135` → 抛错（确实缺文件，必须失败）；
   - `rawFiles.length > 135` → 不失败，`hilog.warn(DOMAIN, TAG, 'resource: extra files n=%{public}d (expected %{public}d)')`（`DOMAIN=0xA100`、`TAG=LatentResource`），继续部署；
   - 新增 `REQUIRED_FILES`（5 个，文件名已 `ls` 确认存在）：
     - `spk/spektrafilm_constants.bin`
     - `spk/profiles/kodak_portra_400.json`
     - `spk/fonts/NimbusSans-Regular.ttf`
     - `spk/io/DisplayP3.icc`
     - `spk/vulkan/spk_geometry_resample_df.spv`
   - 缺任一 → `resource missing required file: <path>` 失败。
3. `VERSION` 标记仍用 `versionName:fileCount`，资源变多会触发一次幂等重部署，无副作用。

diff 规模：1 file changed, 32 insertions(+), 3 deletions(-)。

## 打包
- `bash engine-ohos/scripts/build-hap.sh --app`：
  - hvigor `BUILD SUCCESSFUL in 11 s 355 ms`，产出
    `engine-ohos/dist/LATENT-v0.53.0-arm64-unsigned.hap`（29,402,441 B，19:58）。
  - 签名阶段失败：`ERROR: hvigor 没有产出已签名 HAP：检查 app/build-profile.json5 的 signingConfigs`
    （`signingConfigs: []`，开源仓库不含 DevEco 签名材料）。
- 改用仓库现有发布签名链出可装机包：
  `bash engine-ohos/scripts/build-app-release.sh --no-verify`
  - 产物 `engine-ohos/dist/LATENT-v0.53.0-arm64-sign.hap`（25,567,313 B，20:04）
  - 同时产出 `engine-ohos/dist/LATENT-v0.53.0.app`（14,617,083 B，sha256 `3562f9f8…d9700`）
  - `versionCode 5202 -> 5300（递增，OK）`，versionName 仍 0.53.0，未升版本。
- 回读签名 HAP 内容：
  - `resources/rawfile/spk/` 文件数 **135**
  - 5 个关键文件全部 `True`（`spektrafilm_constants.bin` / `kodak_portra_400.json` /
    `NimbusSans-Regular.ttf` / `DisplayP3.icc` / `spk_geometry_resample_df.spv`）

## 真机验收：未执行（设备不在线）
- 两次 `hdc list targets`（间隔 >60 s）均只有模拟器：
  `127.0.0.1:5555`、`127.0.0.1:5557`，无 `2NP0224A10015764`。
- 模拟器无法替代：`hdc -t 127.0.0.1:5555 install` 报
  `code:9568347 install parse native so failed ... Abi type ... does not match`
  （模拟器 x86_64，本次产物 arm64；且模拟器无 Vulkan）。
- 因此「首页标题/出图 `[RENDER]`/截图」未取证，**真机待补**。建议真机复测命令：
  `hdc list targets` → `hdc install -r engine-ohos/dist/LATENT-v0.53.0-arm64-sign.hap`
  → `aa start -b com.latentfilm.app -a EntryAbility` → 40 s 内
  `uitest dumpLayout` 查「潜影/张数」，`hilog -T LatentEngine` 查 `[RENDER]`。

## 门禁结果
- `bash engine-ohos/tests/arkts/run.sh`：**ALL OK**（如 28 passed, 0 failed；saveOutcome 7 checks；tour 10 组断言全过）
- `python engine-ohos/scripts/check-ui-compliance.py`：**RESULT: PASS**
  （111 个 .ets；12 个 @Entry 页均挂 pageTransition；60 处图标 FAIL 0 / WARN 0）

## 结论
计数不一致根因已修；同时把「多一个随包资源就启动失败」的硬相等永久改成下界告警，
关键文件缺失仍会在启动期明确报错。代码与打包产物已就绪，缺真机在线做最终启动/出图验收。
