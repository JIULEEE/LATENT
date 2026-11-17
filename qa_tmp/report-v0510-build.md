# report-v0510-build · v0.51.0 合并出包

日期：2026-11-09　根：`D:/12423/Documents/project/SpektraLab-oh`
范围：三批并行改动（局部调整 UI / 市场·配方 / 导出保存位置）合并、修编译、出 HAP + `.app`、全门禁。
未安装（`hdc list targets` 为空）。

## 1 版本号

`app/AppScope/app.json5`：

```json5
"versionCode": 5100,
"versionName": "0.51.0",
```

## 2 编译修复

命令：`cd app && "$HVIGORW" assembleHap --no-daemon`

第一次失败输出（原文摘录）：

```
1 ERROR: 10605038 ArkTS Compiler Error
Object literal must correspond to some explicitly declared class or interface
(arkts-no-untyped-obj-literals) At File: .../services/presetService.ets:348:13

2 ERROR: 10605038 ArkTS Compiler Error
Object literal must correspond to some explicitly declared class or interface
(arkts-no-untyped-obj-literals) At File: .../services/presetService.ets:377:13

3 ERROR: 10605999 ArkTS Compiler Error
Argument of type 'ShootParams | undefined' is not assignable to parameter of type 'ShootParams'.
  Type 'undefined' is not assignable to type 'ShootParams'.
At File: .../services/presetPreviewService.ets:276:48

COMPILE RESULT:FAIL {ERROR:4 WARN:380}
```

说明：任务描述为「已知 6 个编译错误」（另一份报告提到 `S7Market.ets:248/249`），
但本次全量 CompileArkTS 只复现 **3 个**；`S7Market.ets` 已能编译，release 打包也通过。
重复计数（同一错误被聚合两次）解释 ERROR:4。

| # | file:line | 原因 | 修法 |
|---|---|---|---|
| 1 | `app/entry/src/main/ets/services/presetService.ets:348` | `JSON.stringify({ meta: { id, name }, body })` 的 `meta` 是匿名对象字面量，违反 `arkts-no-untyped-obj-literals` | 新增私有 `metaForBody(name, body): PresetMeta`（id/name/createdAt/updatedAt/filmId/paperId/frameId/thumbPath 全字段），用它替换内联字面量 |
| 2 | `app/entry/src/main/ets/services/presetService.ets:377` | 同上，`fileForBodyShare()` 内联 `meta` | 同上 |
| 3 | `app/entry/src/main/ets/services/presetPreviewService.ets:276` | `body.shoot` 为可选字段，直接传给 `normalizeShoot(raw: ShootParams)` | `normalizeShoot(body.shoot ?? NEUTRAL_SHOOT)`，并补 `NEUTRAL_SHOOT` import |

附带必要修正：`engine-ohos/scripts/build-hap.sh:78` `EXPECTED_SPV=44 → 45`
（本版新增 `spk_local_mask_apply.spv`；`build-engine.sh` 已按 45 断言）。

第二次：`BUILD SUCCESSFUL in 12 s 885 ms`。

## 3 出包

### 3.1 HAP（调试签名，真机安装用）

```
bash engine-ohos/scripts/build-hap.sh --app --rebuild-engine
```

关键输出：

```
SPIR-V: rawfile 45 / 构建产物 45，本次同步 0，不一致 0，缺失 0，多余 0
hvigor BUILD SUCCESSFUL
verify: Verify success
dist/LATENT-v0.51.0-arm64-unsigned.hap  28966424
dist/LATENT-v0.51.0-arm64-sign.hap      29085147
HAP 内 .spv: 45（期望 45）
```

> 注：`dist` 中后来被 `build-app-release.sh` 覆盖了同名 HAP（release 签名），
> 下方最终 sha/大小以覆盖后的 release HAP 为准。

### 3.2 `.app`（AGC 提审用）

```
bash engine-ohos/scripts/build-app-release.sh
```

输出：`BUILD SUCCESSFUL`；`versionCode 5000 -> 5100（递增，OK）`；
内置 `verify-release --submit` **RESULT: PASS**。

## 4 门禁（逐项原文）

| # | 命令 | 结果 |
|---|---|---|
| 1 | `hvigorw assembleHap --no-daemon` | BUILD SUCCESSFUL（WARN 380，ERROR 0） |
| 2 | `bash engine-ohos/scripts/verify-release.sh engine-ohos/dist/LATENT-v0.51.0-arm64-sign.hap --submit` | `RESULT: PASS`；SPIR-V 45；版本 0.51.0/5100；签名验签成功；profile type=release |
| 3 | `python engine-ohos/scripts/check-ui-compliance.py` | `检查 53 处图标 · FAIL 0 · WARN 0 · RESULT: PASS`（12 个 `@Entry` 均 PASS） |
| 4 | `python engine-ohos/scripts/check-invisibles.py .` | 0 处不可见字符 |
| 5 | `python engine-ohos/scripts/check-fr-table.py` | 检查 187 个引用，问题 0 个 |
| 6 | `python engine-ohos/scripts/check-market-data.py` | films 28/28 · papers 7/7 · frames 10/10，`RESULT: PASS` |
| 7 | `bash engine-ohos/tests/arkts/run.sh` | rc=0，全部套件 ALL OK（gradeParams 83、geometryParams 52、half_frame 28、localAdjust 11、saveOutcome 7 等） |

注：`check-ui-compliance.py` 当前用法是 `[--strict] [repo_root]`，**没有 `--all` 参数**；
按要求以默认全量模式执行（等价覆盖全部 `.ets`）。

## 5 包内回读

```
$ unzip -l LATENT-v0.51.0-arm64-sign.hap | grep -c '\.spv$'
45

$ unzip -l LATENT-v0.51.0-arm64-sign.hap | grep presets/
   8621  2026-11-09 12:02   resources/rawfile/presets/official.json

$ unzip -p .../ets/modules.abc | grep -a -o 'presetPreviewService' | wc -l
4
$ ... saveDialog | wc -l        -> 3
$ ... officialPresetService | wc -l -> 3
```

`module.json` / `pack.info`：

```
versionCode 5100
versionName 0.51.0
debug false
bundleName com.latentfilm.app
buildMode release
```

## 6 产物

| 文件 | 大小 | sha256 |
|---|---|---|
| `engine-ohos/dist/LATENT-v0.51.0-arm64-sign.hap` | 25,385,723 B | `552dabf559847852c3d5816e277c6740afe31a94996b80c0dd7346453f42b3da` |
| `engine-ohos/dist/LATENT-v0.51.0-arm64-unsigned.hap` | 28,966,424 B | `f4ddeba3264d53f467533fd4eb8f3049270174de442e61c31a1113b08fb498c9` |
| `engine-ohos/dist/LATENT-v0.51.0.app` | 14,535,827 B | `b8f5487d02c43d5b2235c67035e88cf015ee2af3a7f9b274eeada20874ab38be` |

（调试签名的原始 HAP 为 `29085147 B / cab32435…`，已被 release 同名 HAP 覆盖；
未签名的 `28966424 B / f4ddeba3…` 保持 `build-hap.sh` 产物。）

## 7 文档

- `doc/00-项目总览与路线图.md`：新增 v0.51.0 版本行。
- `doc/05-开发文档/149-v0.51.0-局部调整与市场配方.md`：三批改动 + 门禁表 + 包信息 + 未验项。

## 8 遗留

1. 真机未安装 / 未验收（设备 `[Empty]`）：局部调整渲染、市场四页签、picker 导入导出均待真机。
2. 官方配方 7 张缩略图串行渲染的首屏耗时未测。
3. 部分机型 `DocumentViewPicker` URI 写权限差异未验证。
4. 局部蒙版图上拖拽 / 可视化 / 画笔未实现。
5. `S7Market.ets:248/249` 的 2 个历史错误本次未复现，未再改动该文件。

---

HAP：`engine-ohos/dist/LATENT-v0.51.0-arm64-sign.hap` · 25,385,723 B · sha256 `552dabf559847852c3d5816e277c6740afe31a94996b80c0dd7346453f42b3da`
APP：`engine-ohos/dist/LATENT-v0.51.0.app` · 14,535,827 B · sha256 `b8f5487d02c43d5b2235c67035e88cf015ee2af3a7f9b274eeada20874ab38be`
门禁：assembleHap PASS / verify-release --submit PASS / ui-compliance 53·0·0 PASS / invisibles 0 / fr-table 187·0 / market-data 28·7·10 PASS / run.sh ALL OK
SPIR-V：45/45（HAP 内 45，与 build-verify 一致）
manifest：versionCode 5100 · versionName 0.51.0 · debug=false（bundle com.latentfilm.app / release）
遗留：真机未装未验；官方缩略图首屏耗时、picker URI 权限、局部蒙版拖拽可视化待补
