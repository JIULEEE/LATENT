# report · v0.50.0 合并出包

- 根：`D:/12423/Documents/project/SpektraLab-oh` · 日期：2026-11-09
- 范围：合并 v0.49.1 修复 + v0.49.2 首帧提速 A/F/C + 隐私托管 + 挖孔避让 + 导出可诊断化，出 arm64 真机包与 `.app`
- 约束遵守：未安装到设备（`hdc` 不可用 / 设备掉线）；`app/AppScope/app.json5` 仅本轮写入 5000 / 0.50.0

---

## 1. 编译错误清单

**0 处 ArkTS 编译错误。** 五批改动合并后第一次 `hvigor` 编译即 `BUILD SUCCESSFUL`：

```
> hvigor Finished :latent:default@CompileArkTS... after 3 s 683 ms
> hvigor Finished :latent:default@AssembleHap... 
> hvigor BUILD SUCCESSFUL in 10 s 224 ms
```

- 备注：`qa_tmp/report-export-di-fix.md` 曾记录 `GlassTopBar.ets:197/203` 有 4 条
  `arkts-no-untyped-obj-literals` / `PaddingOptions.top` 错误；在合并态编译已不存在（应为该批
  后续已随挖孔改动一并修正），本轮无需再改。
- **1 处测试断言修正**（非编译错误，属合并语义冲突）：`engine-ohos/tests/arkts/export_di.test.mjs`
  断言旧 toast 字面量 `'会话未建立，先等首帧渲染完再导出 DI'`，而导出可诊断化批次已把文案改为
  `'引擎会话未建立，请等首帧渲染完再导出'`，导致 `run.sh` EXIT=1（`fail=-1`）。已把测试期望更新为新文案；
  断言意图（报错晚于 `await this.rebuildShoot()`）不变。修后 `run.sh` EXIT=0。

## 2. 构建步骤与关键输出

### 2.1 版本号
`app/AppScope/app.json5`：`versionCode 4901 → 5000`，`versionName 0.49.1 → 0.50.0`。

### 2.2 HAP（`build-hap.sh --app --rebuild-engine`）

```
==> build-engine (arm64)
[3/5] Building CXX .../engine/src/pipeline/engine.cpp.o
[4/5] Linking CXX static library engine/libspektralab_engine.a
(spv 清单逐一打印，44 个)
...
==> 签名 HAP
==> verify-app  verify: Verify success
==> 产物
  dist/LATENT-v0.50.0-arm64-unsigned.hap   28658863  1543d0de 28M
  dist/LATENT-v0.50.0-arm64-sign.hap       28778231  57e18235 28M
  HAP 内 .spv: 44（期望 44）
```

`grep -E "ERROR|undefined symbol|BUILD FAILED"` → 无命中（`spk_trim_pool` 符号在 `--rebuild-engine`
重编后已解决，无链接期 undefined symbol）。

### 2.3 `.app`（`build-app-release.sh`，release 证书）

```
==> 产物 .../dist/LATENT-v0.50.0-arm64-sign.hap   25M sha256 334f8763aa43e...
==> 产物 .../dist/LATENT-v0.50.0.app              14M sha256 7e9eb746a6db...
RESULT: PASS
```

release 构建覆盖了 debug 签名的 sign.hap（最终 sign.hap 为 release 签名，25,267,272 B `334f8763`）。

## 3. 门禁（原文摘录）

| 命令 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | **EXIT=0**；`28 passed, 0 failed ALL OK`（halfFrame）、`3 passed, 0 failed ALL OK`（export_di）、geometryParams 52、gradeParams 83、compat 6、normalize 4、input 4、xtrans 2、batch 8、paramsContract 8、printui 31 |
| `bash engine-ohos/scripts/verify-release.sh <sign.hap> --submit` | **EXIT=0 / RESULT: PASS** |
| `python .../check-ui-compliance.py --strict .` | **EXIT=0**：`扫描 98 个 .ets`、`检查 48 处图标 · FAIL 0 · WARN 0 · RESULT: PASS`、12 个 @Entry 全 PASS |
| `python .../check-invisibles.py .` | **EXIT=0**，无不可见字符 |
| `python .../check-fr-table.py` | **EXIT=0**：`FR 表实现位置：检查 183 个引用，问题 0 个` |
| `python .../check-market-data.py` | **EXIT=0**：`films 28/28 · papers 7/7 · frames 10/10`，`RESULT: PASS` |

> `check-ui-compliance.py` 无 `--all` 参数（支持 `--strict`），按更严格的 `--strict` 执行。

## 4. 包信息 / 包内回读

| 产物 | 大小 (B) | sha256 |
|---|---|---|
| `LATENT-v0.50.0-arm64-sign.hap` | 25,267,272 | `334f8763aa43e52888be6c9d1792ef2ec5c17943905d373135c084a2b8044354` |
| `LATENT-v0.50.0-arm64-unsigned.hap` | 28,658,863 | `1543d0dedf995dca62249c5f64397e210431c69ef352cd82b572de86480a7eba` |
| `LATENT-v0.50.0.app` | 14,490,991 | `7e9eb746a6db29da3ed85c34a40c950fdd486488e8f6957d2bf1ad93bbb30abc` |

- `.spv` 数：`unzip -l sign.hap | grep -c "\.spv"` = **44**。
- `liblatent.so` trim：`grep -a -o "trim"` = **5** 处，含符号 `spk_trim_pool`（C 池保留在包里）。
- manifest：`versionCode=5000`、`versionName=0.50.0`、`debug=False`、`bundleName=com.latentfilm.app`、profile `type=release`。
- 启动链：`S0Splash.ets` 中 `PrivacyPage` 引用 = **0**，`const target = loadOnboardingSeen(context) ? 'pages/MainPage' : 'pages/OnboardingPage'`；`main_pages.json` 仍列 `pages/PrivacyPage` 但无任何路由入口；`grep privacy_agreed|requestAppPrivacyConsent` in ets = **0**。

## 5. 文档

- `doc/00-项目总览与路线图.md`：顶部新增 v0.50.0 版本行。
- 新建 `doc/05-开发文档/146-v0.50.0-合并发布.md`（五批改动 + 本轮修测 + 门禁表 + 包信息 + 未验项）。

## 6. 未验项

1. 真机零验收（设备掉线）：`uitest dumpLayout`（图标 bounds / 挖孔标题 top）、`hilog`（cutout / export）。
2. 首帧提速真机收益（`alloc_ms` / `fill_ms`、重开 −950ms 量级）。
3. 16bit TIFF 在 API 26 的失败分支与相册→应用目录兜底。
4. 隐私托管真机首装只弹一次（AGC 后台需启用托管）。
5. 半格双帧/关双帧/16bit 混排批量真机复测。

---

- HAP：`engine-ohos/dist/LATENT-v0.50.0-arm64-sign.hap` · 25,267,272 B · sha256 `334f8763aa43e52888be6c9d1792ef2ec5c17943905d373135c084a2b8044354`
- .app：`engine-ohos/dist/LATENT-v0.50.0.app` · 14,490,991 B · sha256 `7e9eb746a6db29da3ed85c34a40c950fdd486488e8f6957d2bf1ad93bbb30abc`
- 门禁：run.sh EXIT=0（28/28, 3/3） · verify-release PASS · ui-compliance --strict PASS（48 图标 FAIL0） · invisibles 0 · fr-table 183/0 · market-data PASS
- SPIR-V：44 / 44；`liblatent.so` 含 `spk_trim_pool`
- manifest：5000 / 0.50.0 / debug=false
- 编译错误：修 0 处 ArkTS；修 1 处测试断言（export_di 文案同步）；遗留：真机全项待补（设备掉线）
