# report · v0.49.1 出包

- 根：`D:/12423/Documents/project/SpektraLab-oh`
- 版本：**4901 / 0.49.1**
- 引擎：arm64 `--rebuild-engine`（首轮 `build-hap.sh --app --rebuild-engine` 已重编引擎，
  随后在 ArkTS 编译阶段失败；修类型后 `--app` 复用同一引擎产物）
- **未安装真机/模拟器**

---

## 1. 版本号

```
app/AppScope/app.json5
  "versionCode": 4901,
  "versionName": "0.49.1",
```

## 2. 构建 arm64 HAP

```
bash engine-ohos/scripts/build-hap.sh --app --rebuild-engine
```

首轮结果：`BUILD FAILED`（环境/引擎正常，ArkTS 编译报错）：

```
ERROR 10605038 ArkTS Compiler Error
Object literal must correspond to some explicitly declared class or interface
 (arkts-no-untyped-obj-literals)
 At File: app/entry/src/main/ets/services/batchExport.ets:275:31
 At File: app/entry/src/main/ets/viewmodels/EditorVM.ets:3041:29
COMPILE RESULT:FAIL {ERROR:3 WARN:347}
```

**编译阻断修复（仅类型标注，无行为变化）**：

- `app/entry/src/main/ets/services/batchExport.ets:275`
  `recipe.geometry = {...}` → 先 `const nextGeometry: GeometryParams = {...}`，并把
  `halfGateCrop()` 的 `HalfCropRect` 显式转为 `CropRect`。
- `app/entry/src/main/ets/viewmodels/EditorVM.ets:3041`
  对象字面量 → `withGeometry(this.geometry, { crop: gate })`，同样显式转 `CropRect`。

重跑：

```
bash engine-ohos/scripts/build-hap.sh --app
...
> hvigor BUILD SUCCESSFUL in 10 s 944 ms
==> verify-app ... verify-app success
==> 产物
  dist/LATENT-v0.49.1-arm64-unsigned.hap   28652849  2fd1ab5b
  dist/LATENT-v0.49.1-arm64-sign.hap       28777889  5125e1df
  HAP 内 .spv: 44（期望 44）
  1471248  libs/arm64-v8a/liblatent.so
```

（签名 HAP 最终以 release 构建为准，见 §3。）

## 3. 出正式 .app

```
bash engine-ohos/scripts/build-app-release.sh
```

关键输出：

```
==> 产物 engine-ohos/dist/LATENT-v0.49.1.app
    14M  sha256 2decf7a2de4642e7c98ab138756176a586969654be9c9ad3e1d0fdba22191d0b
    versionCode 4900 -> 4901（递增，OK）
==> verify-release --submit
  ok   SPIR-V 44 个（与 build-verify 一致）
  ok   versionName 0.49.1（与 app.json5 一致）
  ok   bundleName com.latentfilm.app
       versionCode 4901
  ok   profile type=release bundle=com.latentfilm.app acls=0 项
RESULT: PASS
```

## 4. 门禁结果

| 门禁命令 | 结果 | 关键输出 |
|---|---|---|
| `bash engine-ohos/scripts/verify-release.sh engine-ohos/dist/LATENT-v0.49.1-arm64-sign.hap --submit` | **PASS**（EXIT=0） | SPIR-V 44、符号 4/4、covers 28/28·7/7·10、权限 5/5、release profile、验签通过 |
| `python3 engine-ohos/scripts/check-ui-compliance.py --strict .` | **PASS**（EXIT=0） | 47 处图标 · FAIL 0 · WARN 0；12 个 @Entry 页均挂 pageTransition |
| `python3 engine-ohos/scripts/check-invisibles.py .` | **0**（EXIT=0） | 无不可见字符 |
| `python3 engine-ohos/scripts/check-fr-table.py` | **0 问题**（EXIT=0） | 183 个引用 |
| `python3 engine-ohos/scripts/check-market-data.py` | **PASS**（EXIT=0） | films 28/28 · papers 7/7 · frames 10/10 |
| `bash engine-ohos/tests/arkts/run.sh` | **ALL OK**（EXIT=0） | half_frame **28 passed, 0 failed**（含 v0.49.1 六条回归） |

日志：`qa_tmp/gate-v0491-{verify,ui,invis,fr,market,tests}.log`

## 5. 包内回读证明

```
unzip -l LATENT-v0.49.1-arm64-sign.hap | grep -c '\.spv$'   -> 44
.app 内嵌 latent-default.hap 内 .spv 计数                    -> 44
unzip -p <hap> libs/arm64-v8a/liblatent.so | grep -a -c overscan_pair   -> 2
unzip -p <hap> libs/arm64-v8a/liblatent.so | grep -a -c spk_overscan_canvas -> 1
unzip -p <hap> libs/arm64-v8a/liblatent.so | grep -a -c spk_overscan_light  -> 1
unzip -p <hap> ets/modules.abc | grep -a -c composePairPrepared              -> 1
unzip -p <hap> ets/modules.abc | grep -a -c refreshThumb                     -> 2
```

`.app` 内 manifest（`latent-default.hap!/module.json`）：

```json
{"app":{"debug":false,"buildMode":"release","versionName":"0.49.1",
 "versionCode":4901,"bundleName":"com.latentfilm.app","bundleType":"app"}}
```

`pack.info`：

```json
{"summary":{"app":{"bundleName":"com.latentfilm.app","bundleType":"app",
 "version":{"code":4901,"name":"0.49.1","build":"1"}}}}
```

## 6. 产物指纹

| 文件 | 大小 (B) | sha256 |
|---|---|---|
| `engine-ohos/dist/LATENT-v0.49.1-arm64-sign.hap` | 25,254,379 | `2366d55bf654133504bb85fdea005c80dee9f3ae5b54de4107bc656c56becb13` |
| `engine-ohos/dist/LATENT-v0.49.1-arm64-unsigned.hap` | 28,652,849 | `2fd1ab5b9f5690162f9057527eb336b08c8106d4cad9d0fe9836ba626ba4326a` |
| `engine-ohos/dist/LATENT-v0.49.1.app` | 14,488,310 | `2decf7a2de4642e7c98ab138756176a586969654be9c9ad3e1d0fdba22191d0b` |

## 7. 文档

- `doc/00-项目总览与路线图.md`：新增 v0.49.1 版本行。
- `doc/05-开发文档/140-135半格双帧.md`：追加 §8.1「v0.49.1 出包复核」。
- `doc/05-开发文档/142-v0.49.1-验收修复.md`：新建（修复项 / 编译阻断 / 门禁 / 回读 / 遗留）。

---

HAP: engine-ohos/dist/LATENT-v0.49.1-arm64-sign.hap · 25,254,379 B · sha256 2366d55bf654133504bb85fdea005c80dee9f3ae5b54de4107bc656c56becb13
APP: engine-ohos/dist/LATENT-v0.49.1.app · 14,488,310 B · sha256 2decf7a2de4642e7c98ab138756176a586969654be9c9ad3e1d0fdba22191d0b
门禁: run.sh ALL OK / verify-release --submit PASS / check-ui-compliance --strict PASS / check-invisibles 0 / check-fr-table 0 / check-market-data PASS
SPV: 44（HAP 与 .app 内嵌 HAP 均为 44）
Manifest: bundleName=com.latentfilm.app · versionCode=4901 · versionName=0.49.1 · debug=false · buildMode=release
遗留: 未安装真机（F1–F5 待验收代理）；F1 若要求 JPEG 本体 37:24 需导出侧裁片基（产品决策）；编译期只修了 2 处类型标注（见 §2），无行为变化
