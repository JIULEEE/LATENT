# report · v0.49.0 合并出包

> 范围：135 半格双帧 A 档 + 0.48.3 小修四件 + 源图 EXIF 保留 + 审查修复（2 阻断 + 10 重要 + 4 建议）。
> 本轮只做版本号 / 构建 / 门禁 / 产物核对；**未安装真机或模拟器**（真机被验收代理占用）。
> 构建日志：`qa_tmp/v0490/`（`build-arm64.log`、`build-x86.log`、`build-release.log`、`build-log.txt`）。

## 0. 版本号

`app/AppScope/app.json5`：`versionCode 4802 → 4900`、`versionName 0.48.2 → 0.49.0`（本轮唯一写入者）。

## 1. 构建

| 命令 | 结果 | 产物 |
|---|---|---|
| `bash engine-ohos/scripts/build-hap.sh --app --rebuild-engine` | PASS（verify-app success） | `engine-ohos/dist/LATENT-v0.49.0-arm64-sign.hap` |
| `bash engine-ohos/scripts/build-hap.sh --app --abi x86_64 --rebuild-engine` | PASS | `engine-ohos/dist/LATENT-v0.49.0-x86_64-sign.hap` |
| `bash engine-ohos/scripts/build-app-release.sh` | PASS（verify-release --submit RESULT: PASS） | `engine-ohos/dist/LATENT-v0.49.0.app` |

**构建期修复（1 处编译错误）**：`app/entry/src/main/ets/services/imageService.ets:526` 调用
`isXTransModel` 但漏 import → `Cannot find name 'isXTransModel'`（ArkTS Compiler Error）。
补 `import { isXTransModel } from '../model/xtrans';`（`:22` 之后）后三包全过。

## 2. 产物与校验

| 产物 | 大小(B) | sha256 前 8 位 |
|---|---|---|
| `LATENT-v0.49.0-arm64-sign.hap` | 25,251,656 | `cbd44375` |
| `LATENT-v0.49.0-x86_64-sign.hap` | 28,895,235 | `e4c3d33e` |
| `LATENT-v0.49.0.app` | 14,486,890 | `a8d35cbf` |

`.app` 内 `latent-default.hap/module.json` 核对：
`bundleName=com.latentfilm.app` · `versionCode=4900` · `versionName=0.49.0` · `debug=false` · `buildMode=release`；
`pack.info` 同值（code 4900 / name 0.49.0）。

## 3. 门禁逐条

| 门禁 | 结果 | 关键数值 |
|---|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | **PASS**（EXIT 0） | ALL OK；17 套件计数 331 项（32/21/9/13/18/10/8/31/8/52/83/8/6/4/4/2/22）+ 3 套件 `all passed`（rawGuard / splitMath / pageMotionMath） |
| `bash engine-ohos/scripts/verify-release.sh engine-ohos/dist/LATENT-v0.49.0-arm64-sign.hap --submit` | **PASS**（EXIT 0） | SPIR-V 44、profiles 34、字体 5、光谱 blob 9,450,196 B、权限 2 项、profile type=release |
| `python engine-ohos/scripts/check-ui-compliance.py` | **PASS** | 检查 47 处图标 · FAIL 0 · WARN 0 · 13 个 @Entry |
| `python engine-ohos/scripts/check-invisibles.py .` | **PASS** | 无不可见字符 |
| `python engine-ohos/scripts/check-fr-table.py` | **PASS** | 180 个引用，问题 0 |
| `python engine-ohos/scripts/check-market-data.py` | **PASS** | films 28/28 · papers 7/7 · frames 10/10 |
| `python engine-ohos/scripts/gen-market-data.py --check` | **PASS** | `marketData.ets` 与 JSON 同步 |

> 注：`check-invisibles` / `check-market-data` 的控制台中文因 MINGW 代码页显示为乱码，EXIT 0 与脚本自身
> `PASS` 标记为准。

## 4. 交付文档

- 新建 `doc/05-开发文档/141-v0.49.0-半格双帧与EXIF.md`（三块内容 + 审查修复清单 + 待真机项）。
- `doc/00-项目总览与路线图.md` 版本行改为 **v0.49.0**。

## 5. 遗留项（真机待补）

1. 半格双帧实拍：两格完整性、1 mm 缝无渗色、逐窗背印位置；
2. 双帧 + 16bit（单格提示）/ 双帧 + 批量（拼版尺寸、缝宽）；
3. 源图 EXIF 真机回读（Make/Model/LensModel/光圈/快门/ISO/拍摄时间）；
4. X-Trans 白名单真机 RAF（X-T5 / X100V / GFX 100S 命中，X-T100 不误拦）；
5. FR-141 真机软键盘「完成」提交、负数/逗号/越界；
6. 转场与图标本轮未改，沿用 v0.48.x 真机结论，未回归。

## 6. 末行

版本 **4900 / 0.49.0** · 门禁 **7/7 PASS** · 产物 `LATENT-v0.49.0.app` 14,486,890 B（`a8d35cbf`）· 遗留 **真机验收待补（6 项）**
