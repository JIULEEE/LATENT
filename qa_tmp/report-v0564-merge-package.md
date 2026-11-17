# report-v0564-merge-package

## 现象/背景
0.56.3（versionCode 5603，22:33 出包 `LATENT-v0.56.3-arm64-sign.hap`）之后 app 源文件无任何改动；本轮为**纯版本合并升点重打包**：0.56.4 = 与 0.56.3 功能完全一致，QQ 链接改动文案并入本版，changelog 不新增条目只改版本号，引擎与 shader 未动。

## 改法（逐文件）
1. `app/AppScope/app.json5`：versionCode 5604、versionName 0.56.4。
2. `app/entry/src/main/ets/model/changelog.ets`：RELEASE_NOTES[0].version 0.56.3→0.56.4，date 2026-11-14 / current:true / items 三条原样。
3. `engine-ohos/tests/arkts/.build/changelog.ts` + `changelog.test.mjs`：测试镜像与 current 断言同步 0.56.4。
4. `doc/00-项目总览与路线图.md` 第 3 行：`v0.56.4（2026-11-14）`、`版本 **5604 / 0.56.4**`，注明合并重打包，门禁句改 0.56.4。
5. `doc/05-开发文档/45-FR实现对照表.md` FR-194 行：验收列两处活引用改 0.56.4。

## 验收数值
- 产物（engine-ohos/dist/，旧 0.56.3 文件未动）：
  - `LATENT-v0.56.4-arm64-sign.hap` 26,045,747 B sha256 `949c5e9f68371af48adf21ae23452d64cef2bcfdfee2cf8c692caa8e215715d1`
  - `LATENT-v0.56.4.app` 14,900,177 B sha256 `a66420ab1daa727895fcebf8f4e058e11e5f77207785b732fa44386c9fc33224`
- HAP 内 module.json：`"versionCode":5604` `"versionName":"0.56.4"`；.app 内 pack.info：`{'code': 5604, 'name': '0.56.4', 'build': '1'}`
- `ets/modules.abc`：`0.56.4` 命中 1，`0.56.3` 命中 0
- verify-release --submit：RESULT: PASS（22 项 ok；FAIL 0 · WARN 0）
- `spk_math_probe.spv` rawfile 与 build-verify/arm64 一致 = `4aec9766f46ae7459f6939c30cf0ec3acca8767656ff99b85bf8874393fec388`
- S2Editor 色值字面量 前 75 / 后 75（未触碰）

## 门禁结果
- `bash engine-ohos/tests/arkts/run.sh` — exit 0，全部套件绿
- `check-invisibles.py .` — exit 0，「没有不可见字符」
- `check-fr-table.py` — exit 0，「检查 218 个引用，问题 0 个」
- `check-ui-compliance.py` — exit 0，「检查 69 处图标 · FAIL 0 · WARN 0」

## 遗留
- 真机安装复验未做（内容与 0.56.3 一致，沿用 0.56.3 轮真机结论）。
- 工作树含 0.56.3 轮未提交的改动，提交收口由主会话决定。
