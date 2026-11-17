# LATENT v0.36.0 邀测包发布报告

生成：2026-11-06 19:22 · 执行者：发布子代理（单趟，不依赖其它代理）
仓库根：`D:/12423/Documents/project/SpektraLab-oh`

---

## §1 删除项清单（文件:行）

### 1.1 设置页调试项

上一轮子代理已经把「调试」分组连同 `SettingsRow`/`Toggle` 本体删掉了（本轮开工时 `app/entry/src/main/ets/pages/S6Settings.ets`
里已无任何 `mockRender` 的读写代码，只剩一条残留注释），本轮清掉残留：

| 文件:行 | 改动 |
|---|---|
| `app/entry/src/main/ets/pages/S6Settings.ets:791` | 注释 `// v0.36.0 起「调试」组整组删除（原本只有「模拟渲染（仅调试）」一个开关）：` → `// v0.36.0 起「调试」组整组删除（原来组里只有一个仅调试的开关）：`（保留语义、去掉已删除控件名） |

验证：
```
$ grep -c "模拟渲染" app/entry/src/main/ets/pages/S6Settings.ets
0
$ grep -n -i "mock" app/entry/src/main/ets/pages/S6Settings.ets
792:          // 邀测/上架版本不暴露调试开关，自动化仍可用 EntryAbility 的 --ps mockRender true。
```
（`:792` 只提到自动化入口 `--ps mockRender`，无 UI 开关、无 AppStorage 写入、无 `onChange`；「调试」组当时已整组不存在，无空标题。）

### 1.2 编辑器里指向已删开关的文案

| 文件:行 | 原文 | 现在 |
|---|---|---|
| `app/entry/src/main/ets/pages/S2Editor.ets:810` | `// 模拟渲染开关是在 S6 里改的：回到编辑器时如果还停在失败态，用新开关重跑一次。` | `// 自动化 mock 标志（--ps mockRender）可能刚被改过：回到编辑器时如果还停在失败态，重跑一次。` |
| `app/entry/src/main/ets/pages/S2Editor.ets:4318` | `Text('设置 › 调试 › 模拟渲染（仅调试）')` | `Text('模拟器与部分设备缺少 Vulkan 驱动，无法出图')` |
| `app/entry/src/main/ets/pages/S2Editor.ets:4369` | `return '当前设备不支持引擎渲染（缺少 Vulkan）· 设置 › 调试 › 模拟渲染';` | `return '当前设备不支持引擎渲染（缺少 Vulkan）';` |

`grep -c "模拟渲染" app/entry/src/main/ets/pages/S2Editor.ets` → **0**。

### 1.3 导出面板的估算后缀

| 文件:行 | 改动 |
|---|---|
| `app/entry/src/main/ets/components/ExportPanel.ets:634` | `Text(this.estimate() + (this.vm.mock ? ' · 模拟渲染' : ''))` → `Text(this.estimate() + (this.vm.mock ? ' · 估算' : ''))` |

`grep -c "模拟渲染" app/entry/src/main/ets/components/ExportPanel.ets` → **0**。

### 1.4 保留项（按要求未动）

- `app/entry/src/main/ets/entryability/EntryAbility.ets:118-130` `applyDebugFlags()`：`--ps mockRender true` 自动化入口保留，
  注释已写「仅自动化，无 UI 入口（v0.36.0 起设置页的…开关已删除）」。
- `app/entry/src/main/ets/services/debugService.ets` 的 `simulated_render` 持久化键保留（旧设备偏好仍生效，自动化仍可写）。
- 顺带同步 1 处文档（`doc/**` 属允许改动范围）：`doc/06-上架材料/05-发布证书与签名流程.md:116`
  原「上架前把「模拟渲染（仅调试）」开关**关掉**」已不可能执行，改为「v0.36.0 起开关已删除，无需再手动关」。

---

## §2 版本与门禁原始输出

### 2.1 版本号

`app/AppScope/app.json5`：
```json
    "versionCode": 3600,
    "versionName": "0.36.0",
```

### 2.2 `bash engine-ohos/scripts/build-hap.sh --app`（arm64 调试自检包）

```
> hvigor Finished :latent:default@CompileArkTS... after 13 s 283 ms
> hvigor Finished :latent:default@PackageHap... after 566 ms
> hvigor Finished :latent:default@SignHap... after 2 s 476 ms
> hvigor BUILD SUCCESSFUL in 22 s 360 ms
==> 签名 HAP
==> 使用 hvigor 产物（DevEco 自动签名的 profile）: latent-default-signed.hap
==> verify-app
11-06 19:20:31.993  INFO - verify: Verify success
11-06 19:20:31.993  INFO - verify-app success
  profile 白名单包含当前设备 491DA6214BB9CB85…
==> 产物
  dist/LATENT-v0.36.0-arm64-unsigned.hap                 27262999  4cebd56a 27M
  dist/LATENT-v0.36.0-arm64-sign.hap                     27374156  471bf901 27M
  HAP 内 .spv: 44（期望 44）
```
> 注意：该调试签名的 `dist/LATENT-v0.36.0-arm64-sign.hap` 随后被 §3 的 release 签名覆盖
> （脚本 `build-app-release.sh` 用同一个输出文件名），现在 dist 里那份是 release 签名的 24721436 B 包，
> 调试自检包已不在 dist 留存（`app/entry/build/default/outputs/` 下的 hvigor 产物仍在）。

### 2.3 `bash engine-ohos/scripts/verify-release.sh engine-ohos/dist/LATENT-v0.36.0-arm64-sign.hap`

```
==> engine-ohos/dist/LATENT-v0.36.0-arm64-sign.hap
       大小 27374156 B
  ok   SPIR-V 44 个（与 build-verify 一致）
  ok   profiles 34 个（≥34）
  ok   字体 5 个（≥5）
  ok   光谱 blob 9450196 B
  ok   versionName 0.36.0（与 app.json5 一致）
  ok   bundleName com.latentfilm.app
       versionCode 3600
  ok   权限解析自检 5/5（坏输入 3 个报错 · 空数组/单项放行）
  ok   权限 ohos.permission.DETECT_GESTURE：system_grant / normal
  ok   权限 ohos.permission.VIBRATE：system_grant / normal
       requestPermissions 2 项（白名单上限 2 项，逐项见上）
  ok   源码无运行期权限申请
  ok   含 arm64-v8a
       lib: libs/arm64-v8a/liblatent.so
  ok   符号 spk_overscan_canvas / spk_overscan_light / spk_mask_reduce / spk_scene_latitude
       covers: 胶片 27/27 · 相纸 7/7 · 相框 10
       profiles: 胶片 27/27 有对应 json
  ok   材料封面图齐全
  ok   rawfile 引用齐全
  ok   源码与文档无不可见字符
  ok   FR 对照表实现位置可解析
  ok   签名验签通过（hap-sign-tool verify-app）
       profile type=debug bundle=com.latentfilm.app acls=0 项
       profile 是 debug（仅调试装机可用；提审用 --submit 检查）
  ok   带签名且证书链可验（LATENT-v0.36.0-arm64-sign.hap）

RESULT: PASS
```
（该次跑的是调试自检包，所以 profile 是 debug；release 包的 `--submit` 结果见 §3。）

### 2.4 `python engine-ohos/scripts/check-invisibles.py .`

```
 没有不可见字符
EXIT=0
```

### 2.5 `python engine-ohos/scripts/check-fr-table.py`

```
  FR 表实现位置：检查 128 个引用，问题 0 个
EXIT=0
```

### 2.6 `bash engine-ohos/tests/arkts/run.sh`

```
9. unsupported 不进 render（模拟器无 Vulkan）
  ok   unsupported 终态就是 unsupported（有帧也一样）
  ok   unsupported 不是 render/failed
  ok   模拟器路径：引擎失败 + 未开模拟 → 进不了 render
10. 排队期也算显影中（v0.34.8 P0-1）
  ok   保险丝是 4 s：长于防抖 180 ms，短于 8 s 看门狗
PASS 55/55
```

---

## §3 `.app` 产物

### 3.1 一键出包（`bash engine-ohos/scripts/build-app-release.sh`）关键输出

```
> hvigor WARN: No signingConfig found for product release
> hvigor Finished :latent:default@SignHap... after 2 ms
> hvigor Finished ::PackageApp... after 919 ms
> hvigor BUILD SUCCESSFUL in 4 s 781 ms
    inner hap: latent-default.hap (23.6 MB)  条目 3 个
==> 签整包（hap-sign-tool sign-app）
==> 产物 /d/12423/Documents/project/SpektraLab-oh/engine-ohos/dist/LATENT-v0.36.0.app
    14M  sha256 5825f7adef4d7b2c9c768a9c2170af81f43b3529476112b5d7be7a998b860843
    versionCode 3503 -> 3600（递增，OK）
==> verify-release --submit
  ...
  ok   versionName 0.36.0（与 app.json5 一致）
  ok   bundleName com.latentfilm.app
       versionCode 3600
  ok   签名验签通过（hap-sign-tool verify-app）
       profile type=release bundle=com.latentfilm.app acls=0 项
  ok   profile 类型 release
  ok   带签名且证书链可验（LATENT-v0.36.0-arm64-sign.hap）
RESULT: PASS
```
profile 预检（脚本 §2 步）：`type=release  bundle=com.latentfilm.app  acls=0 项`。

### 3.2 产物清单

```
-rw-r--r-- 1 jiulee 197121 14246396 Nov  6 19:21 engine-ohos/dist/LATENT-v0.36.0.app
-rw-r--r-- 1 jiulee 197121 24721436 Nov  6 19:21 engine-ohos/dist/LATENT-v0.36.0-arm64-sign.hap
5825f7adef4d7b2c9c768a9c2170af81f43b3529476112b5d7be7a998b860843 *engine-ohos/dist/LATENT-v0.36.0.app
```

`.app` = 14246396 B（13.6 MiB）· sha256 `5825f7ad…b860843`

### 3.3 `unzip -l engine-ohos/dist/LATENT-v0.36.0.app`

```
  Length      Date    Time    Name
---------  ---------- -----   ----
 24721436  2026-11-06 19:21   latent-default.hap
       36  2026-11-06 19:21   pac.json
      789  2026-11-06 19:21   pack.info
---------                     -------
 24722261                     3 files
```

- `pac.json`：`{"dataProcess":[],"specialAPIs":[]}`（与零权限/零数据处理一致）
- `pack.info` 摘要：`bundleName com.latentfilm.app` · `version {code: 3600, name: 0.36.0, build: 1}` ·
  module `latent` / `latent-default` · `deviceType ["phone"]` · `apiVersion {compatible 23, target 24, Release}`
- 内层 hap 与 dist 里的 release 签名 hap 逐字节相同：
  `sha256(inner.hap) = sha256(LATENT-v0.36.0-arm64-sign.hap) = 55a4b9f0341a5f4122789e864d1b82af96ceff8d6ea729dfc8dad561ac849962`
- 内层 hap `module.json`：`bundleName com.latentfilm.app` · `versionCode 3600` · `versionName 0.36.0` ·
  `minAPIVersion 60100023` / `targetAPIVersion 60101024` · **`debug False`**（确认是 release 构建，不是调试包）

### 3.4 `hap-sign-tool verify-app`（对 `.app`）

```
certificate #1 … CN=Huawei CBG Developer Relations CA G2   (chain: Root CA G2 → Developer Relations CA G2 → Release)
certificate #2 … CN=Huawei CBG Root CA G2
              Validity: 2026-11-05 10:00:11 ~ 2029-11-05 10:00:11
              SerialNumber: 9fd4f9c9d52c439ae6bb5fe8cb1
version is: 2, number of block is: 1
Digest verify result: true, DigestAlgorithm: SHA-256
verify: Verify success
verify-app success
EXIT=0
```
解出的内层 profile（`verify-profile` 后）：`type=release` · `bundle-name=com.latentfilm.app` ·
`developer-id=10086000023418293` · `issuer=app_gallery` · `acls` 缺省（0 项）· 无 `device-ids`（release profile 正常）。

---

## §4 用户上传 AGC 邀测还差什么（逐条）

包本身已经可提交（`bundleName=com.latentfilm.app` / `versionCode=3600` / release 证书链 / 内层 hap 已签）。
剩下的**全部是 AGC 账号侧动作**，本机做不了：

1. **应用是否已创建**：AGC「我的应用」里必须有 `com.latentfilm.app`（包名一旦创建不可改）。
   从 profile 的 `developer-id=10086000023418293` + `issuer=app_gallery` 看，APP ID 与 release profile 确实已在 AGC 上生成过，
   但「应用卡片」是否建好、分类/语言是否填完，需要登录后台确认。
2. **证书是否已上传**：已上传并签发（`app/signing/latent-release.cer` 有效期 2026-11-05 → 2029-11-05，SN `9fd4f9c9…`，
   链 `Root CA G2 → Developer Relations CA G2 → Release`）。**上传时 AGC 会用同一张证书校验包签名**——
   不要换证书，换了两者就对不上。
3. **profile 里的 device 白名单**：release profile **本来就没有 `device-ids`**（本包就是如此），所以不用管；
   邀测/开放式测试的设备名单在 **AGC「测试用户」**里维护（华为账号列表或公开测试链接），不写进 profile。
   若要走真机内测分发（非市场邀测），才需要 debug profile + UDID 白名单。
4. **`build-profile.json5` 的 release signingConfig**：当前 `products.release` **故意不写 `signingConfig`**
   （hvigor 的 SignHap 只认 DevEco 加密口令，明文必报 00303116），未签名 hap 由脚本用 `hap-sign-tool localSign` 签，
   指向 `app/signing/latent-release.{p12,cer,p7b}` + `keystore.pass`。**这条不需要改**，属于设计如此；
   只有当你想在 DevEco GUI 里直接出签名包时，才需要在 Project Structure 填一次签名并在 `products.release` 补 `"signingConfig": "release"`。
5. **上传与填表**：AGC → 分发 → 上传 `engine-ohos/dist/LATENT-v0.36.0.app` → 版本号填 `0.36.0 (3600)`
   （必须大于线上版本的 versionCode，否则拒收）→ 隐私声明表单逐项按 `doc/06-上架材料/02-权限说明.md` 选「否」→
   内容分级（摄影类、无敏感内容）→ 设备类型只勾**手机**（平板未适配）。
6. **合规材料（外部依赖）**：
   - 隐私政策**可访问 URL**（正文已有 `doc/06-上架材料/01-隐私政策.md` / `07-隐私声明-AGC版.md`，需自行发布外链）；
   - GPL-3.0-or-later 源码提供地址（仓库公开或源码下载链接，并在「关于」页给链接）；
   - 软著/备案号（国内上架通常要求，个人开发者可先提交后补）。
7. **邀测名单**：AGC 邀测需填测试用户华为账号（或生成公开测试链接），并写测试说明（首启隐私确认 → 选图 → 显影 → 导出）。
8. **真机回归**：见 §6，本轮未跑；邀测前建议至少过一遍首启/出图/导出保存/连续失败安全模式。

---

## §5 为编译通过做的临时改动

**无**。`build-hap.sh --app` 与 `build-app-release.sh` 的两次 hvigor 编译均一次通过
（`BUILD SUCCESSFUL in 22 s 360 ms` / `BUILD SUCCESSFUL in 4 s 781 ms`），没有出现「别的代理残留半成品」导致的编译错误，
未改动 `viewmodels/**`、`model/geometryParams.ets`、`cpp/**`、`upstream/**` 中的任何一行。

---

## §6 未验证

- **未真机/模拟器安装运行**：`.app` 只做了签名与结构校验，没有 `hdc install` 实机验证；首启、出图、导出、安全模式全未跑。
- **未在 AGC 实传**：无账号，`.app` 是否能一次过 AGC 的包校验（尤其是版本号递增、证书/APP ID 绑定）未实证。
- **`S2Editor.ets` 的 unsupported 观感未回归**：`:4318` 那行说明文字改成「模拟器与部分设备缺少 Vulkan 驱动，无法出图」，
  排版上仍在 `maxLines(2)` 内，但未在模拟器上目视确认换行/截断。
- **`ExportPanel.ets:634` 的「· 估算」后缀**未在 mock 导出界面上目视确认不换行（`maxLines(1)` + 省略号，风险低）。
- **`app/entry/src/main/ets/pages/AboutDetailPage.ets:15` 注释已过期**（仍写「开关（模拟渲染）留在一级页的「调试」组」），
  该文件不在本次允许改动范围，未改，建议后续清理（纯注释，不影响运行）。
- **`doc/06-上架材料/04-上架检查清单.md` 的版本号仍是 0.16.1 / v0.27.0 等历史值**，未整体刷新（超出本次范围）。

---

## 摘要（12 行）

1. 任务 A 完成：`S6Settings.ets` 已无「调试」组与开关，本轮清掉最后一处注释，`grep -c 模拟渲染` = 0。
2. `S2Editor.ets:810/4318/4369` 三处改写，不再引导用户去已删除的「设置 › 调试 › 模拟渲染」。
3. `ExportPanel.ets:634` 后缀改为 ` · 估算`，`模拟渲染` 在该文件计数 = 0。
4. `EntryAbility.ets` 的 `--ps mockRender true` 自动化入口保留，注释写明「仅自动化，无 UI 入口」。
5. 版本已升：`versionCode 3600` / `versionName 0.36.0`（原 3503 / 0.35.3）。
6. 门禁全绿：`build-hap.sh --app` BUILD SUCCESSFUL；`verify-release.sh` **RESULT: PASS**。
7. `check-invisibles.py` exit 0；`check-fr-table.py` 128 引用 / 0 问题；ArkTS 测试 **PASS 55/55**。
8. `build-app-release.sh` 一次跑通：profile 预检 release + bundle 匹配 + acls=0，`versionCode 3503 -> 3600（递增，OK）`。
9. 产物 `engine-ohos/dist/LATENT-v0.36.0.app`，14246396 B，sha256 `5825f7ad…b860843`，内含 1 个已签 `latent-default.hap`（24721436 B）+ `pac.json` + `pack.info`。
10. `verify-app` 通过（证书链 Root CA G2 → Developer Relations CA G2 → Release，Digest verify true）；`pack.info`/`module.json` 均为 `com.latentfilm.app` / `3600` / `0.36.0`，`debug=False`。
11. 提审侧 `verify-release.sh --submit` 也 PASS（profile type=release、acls=0）。
12. 无临时编译改动；剩余全部是 AGC 账号侧动作（建应用/确认证书/测试用户名单/隐私政策外链/GPL 源码地址/真机回归），见 §4、§6。
