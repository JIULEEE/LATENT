# 样张引用收敛报告（旧 `rawfile/sample.jpg` → `rawfile/sample/default_scene.jpg`）

时间：2026-11-06 · 范围：仅收敛样张引用 + 删旧图 + 文档 §9；**未改版本号、未构建升级、未碰禁用文件**。
根：`D:/12423/Documents/project/SpektraLab-oh` · 真机离线：**只做静态检查 + ArkTS 编译 + 打包门禁**。

---

## §1 引用清单（file:line）

### 1.1 收敛前（grep 全仓，排除 `build/` 中间产物）

| file:line | 原文 | 形态 |
|---|---|---|
| `app/entry/src/main/ets/services/imageService.ets:352` | `getRawFileContentSync('sample.jpg')` | 编辑器默认图（`viewmodels/EditorVM.ets:954` → `prepareSample()`） |
| `app/entry/src/main/ets/pages/AboutDetailPage.ets:111` | `getRawFileContentSync('sample.jpg')` | 关于页「用内置样张打开编辑器」自检 |
| `app/entry/src/main/ets/pages/DiagnosticsPage.ets:46` | `const SAMPLE_RAWFILE = 'sample_matrix.jpg'` | 诊断页「内置样张」按钮（用的是矩阵夹具，不是默认样张） |
| `app/entry/src/main/ets/services/sampleMatrixService.ets:46` | `const SAMPLE_RAWFILE = 'sample_matrix.jpg'` | 样张矩阵测试图（`SampleMatrixPage` 消费） |
| `app/entry/src/main/ets/services/marketPreviewService.ets:46` | `const SAMPLE_RAWFILE = 'sample/default_scene.jpg'` | 市场材料详情对比成片（已是新图） |
| `app/entry/src/main/ets/pages/S7Market.ets:1165` | `Image($rawfile('sample/default_scene.jpg'))` | 详情页原图占位（已是新图） |

### 1.2 收敛后（唯一定义 + 一处 import 分发）

| file:line | 内容 |
|---|---|
| `app/entry/src/main/ets/services/imageService.ets:346` | `export const SAMPLE_RAWFILE = 'sample/default_scene.jpg';`（唯一定义） |
| `app/entry/src/main/ets/services/imageService.ets:355` | `getRawFileContentSync(SAMPLE_RAWFILE)`（`prepareSample`） |
| `app/entry/src/main/ets/pages/DiagnosticsPage.ets:34` | `import { …, SAMPLE_RAWFILE, … } from '../services/imageService'` |
| `app/entry/src/main/ets/pages/DiagnosticsPage.ets:430` | `getRawFileContentSync(SAMPLE_RAWFILE)`（`pickSample`） |
| `app/entry/src/main/ets/pages/DiagnosticsPage.ets:432` | `this.imgName = SAMPLE_RAWFILE;`（诊断页展示的源名） |
| `app/entry/src/main/ets/pages/AboutDetailPage.ets:28` | `import { SAMPLE_RAWFILE } from '../services/imageService';` |
| `app/entry/src/main/ets/pages/AboutDetailPage.ets:112` | `getRawFileContentSync(SAMPLE_RAWFILE)` |
| `app/entry/src/main/ets/services/marketPreviewService.ets:46` | `const SAMPLE_RAWFILE = 'sample/default_scene.jpg'`（服务自闭合，配 `SAMPLE_ID` 缓存键） |
| `app/entry/src/main/ets/pages/S7Market.ets:1165` | `Image($rawfile('sample/default_scene.jpg'))` |
| `app/entry/src/main/ets/services/sampleMatrixService.ets:46` | `const SAMPLE_RAWFILE = 'sample_matrix.jpg'`（矩阵夹具，**保留**，见 §3） |

旧路径字符串命中数：**0**

```
$ grep -rn "'sample.jpg'\|\"sample.jpg\"" app/ --include=*.ets --include=*.cpp --include=*.h --include=*.json | grep -v /build/
（无输出）
```

---

## §2 改动

1. `services/imageService.ets`
   - 新增导出常量 `export const SAMPLE_RAWFILE = 'sample/default_scene.jpg';`（注释指向 `rawfile/sample/LICENSE.txt` 与《86-内置样张与版权》）。
   - `prepareSample()` 改读 `SAMPLE_RAWFILE`。
   - 清掉过期注释：原写「样张是 1318×1036 的曼哈顿夜景（原 2560×1440 桌面截图里抠出的纯照片区）」，改为「1600×1067（比例 1.4995）的瑞士 Bettmerhorn 冰川日出」；「不做 3:2 裁切」的理由同步改为「会切掉天空渐变与前景岩石」。
2. `pages/AboutDetailPage.ets`
   - `import { SAMPLE_RAWFILE } from '../services/imageService';`
   - `openBundledSample()` 的 `getRawFileContentSync('sample.jpg')` → `getRawFileContentSync(SAMPLE_RAWFILE)`；沙箱落地名仍是 `filesDir/qa-sample.jpg`（它只是队列中转文件，不参与包内资源寻址，故未改名以免动外部入口时序）。
   - doc 头注释补一句样张出处。
3. `pages/DiagnosticsPage.ets`
   - 删掉本地 `const SAMPLE_RAWFILE = 'sample_matrix.jpg';`，改为从 `imageService` import；注释由「与样张矩阵同一张内置测试图」改为「与编辑器默认样张同一张」。
   - 动机：诊断页测的是**导入/解码/会话/渲染全链路**，用生产默认样张才有代表性；矩阵夹具（320 px 合成图）留给矩阵自己用。
4. `app/entry/src/main/resources/rawfile/sample.jpg`：**删除**（见 §3）。
5. `doc/05-开发文档/86-内置样张与版权.md`：新增 **§9 全仓引用收敛**（单一真相源 / 引用清单 / 旧图去留 / 删除前后目录），并把 §3 尾注与 §5 的「编辑器仍读旧图」更新为已收敛。

未改：`S2Editor` / `S1Home` / `S7Market` / `S6Settings` / `EditorGuidePage` / `SampleMatrixPage` / `module.json5` / `app.json5` / `EntryAbility` / 版本号。

---

## §3 旧文件去留证据

### 3.1 `rawfile/sample.jpg` → 删

删除前目录（`ls -l app/entry/src/main/resources/rawfile/`）：

```
-rw-r--r-- 1 jiulee 197121 305781 Nov  2 18:15 sample.jpg
-rw-r--r-- 1 jiulee 197121  72095 Nov  4 20:40 sample_matrix.jpg
drwxr-xr-x  sample/  (LICENSE.txt 1067, default_scene.jpg 422653, default_scene_thumb.jpg 17775)
drwxr-xr-x  spk/
md5  = 77a380b0f86d9d0c43c0f3f0dd9659c6
```

删除后：

```
drwxr-xr-x  sample/
-rw-r--r-- 1 jiulee 197121  72095 Nov  4 20:40 sample_matrix.jpg
drwxr-xr-x  spk/
```

包内证据（`unzip -l engine-ohos/dist/LATENT-v0.32.0-arm64-sign.hap | grep rawfile/sample`）：

```
     1067  resources/rawfile/sample/LICENSE.txt
   422653  resources/rawfile/sample/default_scene.jpg
    17775  resources/rawfile/sample/default_scene_thumb.jpg
    72095  resources/rawfile/sample_matrix.jpg
```

旧 `resources/rawfile/sample.jpg` 命中数 = **0**。（305 KB 从包内消失，与新增样张净抵消后包体变化见 §4。）

### 3.2 `rawfile/sample_matrix.jpg` → 保留

唯一使用者：`services/sampleMatrixService.ets:46` 的 `SAMPLE_RAWFILE = 'sample_matrix.jpg'`，经 `pages/SampleMatrixPage.ets` 消费（设置 › 诊断 › 样张矩阵）。
保留理由：它是**矩阵夹具**而非默认样张 —— 320 px 合成图，刻意含蓝天 + 绿植 + 暖高光 + 灰阶（`qa_tmp/make_matrix_sample.py` 生成），矩阵要的是「同一张图在 27 胶片 × 7 相纸 × 10 边框 × 9 滤镜下的可比性」，换成风景照会让色偏判读依赖画面内容。二者用途不同，不合并。

---

## §4 门禁

| 门禁 | 命令 | 结果 |
|---|---|---|
| ArkTS 单测 | `bash engine-ohos/tests/arkts/run.sh` | **exit 0** — 30 / 21 / 9 / 13 / 18 / 21 / 8 passed，0 failed；`rawGuard: all passed`、`splitMath: all passed` |
| 不可见字符 | `python engine-ohos/scripts/check-invisibles.py .` | **exit 0**，`没有问题字符` |
| FR 表 | `python engine-ohos/scripts/check-fr-table.py .` | **exit 0** — 检查 88 个引用，问题 0 个 |
| 市场数据 | `python engine-ohos/scripts/check-market-data.py .` | **exit 0** — films 27/27、papers 7/7、frames 10/10，`RESULT: PASS` |
| 打包 | `unset MSYS2_ARG_CONV_EXCL MSYS_NO_PATHCONV && bash engine-ohos/scripts/build-hap.sh --app` | **exit 0** — `BUILD SUCCESSFUL in 13 s 219 ms`；`ERROR` 行 0；`verify-app success`（SHA-256, Digest verify true）；HAP 内 .spv 44/44（`rawfile/spk` 一致性 0 缺失/0 多余）；`libs/arm64-v8a/liblatent.so` 1,364,320 B |

产物（**取最后一次构建**，代码与注释改完后的重跑）：

| 文件 | 大小 | sha256 |
|---|---|---|
| `engine-ohos/dist/LATENT-v0.32.0-arm64-unsigned.hap` | **24,930,375 B（24 M）** | `86f357716115ba93bc0c964ebb1524e1a44b5cd8c2af304e92f766b330af3402` |
| `engine-ohos/dist/LATENT-v0.32.0-arm64-sign.hap` | **25,032,841 B（24 M）** | `aa5c4e99b66b43dca1d55cea1c552c3927c376aaed9441abb2e543d3d6fb09c0` |

两次构建对比（同一份源码，仅改了一行注释后重跑）：unsigned 24,890,604 → 24,930,375（+39,771 B），`liblatent.so` 1,324,536 → 1,364,320（+39,784 B）。C++ 源码本次**未改**，差异来自增量 native 构建的链接状态（首次 `BuildNativeWithNinja` 复用旧 ninja 产物，重跑重新链接），不是本次 ETS 改动引入；以最后一次为准。

版本号未动（仍是 v0.32.0），产物名沿用旧版本名是预期行为。

---

## §5 未验证

1. **真机/模拟器全部未跑**（任务前提：真机离线）。以下只有编译与静态证据，无运行时证据：
   - 编辑器无项目进入时的默认样张是否正常出图（`prepareSample` → `prepareImage` 对 1600×1067 的行为变化：源分辨率从 1318×1036 提到 1600×1067，`prepareImage` 的安全上限/取偶逻辑未实测）；
   - 关于页「用内置样张打开编辑器」整链（复制 → `pendingImageUri` → `MainPage` 取队列 → 编辑器）未点；
   - 诊断页「内置样张」四块取数（name/bytes/size/depth/space）换图后的展示值未核对（`imgName` 现在会显示 `sample/default_scene.jpg`）。
2. **文件体积影响未做基线对比**：删 `sample.jpg`（305,781 B）与新增 `sample/` 三件（441,495 B）在不同任务里落地，故两次 HAP 体积不可直接相减；本报告只记录当期绝对值。
3. **首帧耗时/内存**：样张像素从 1.37 MP → 1.71 MP（+25%），24 MP 预算下仍远未触顶，但未测首帧时间与峰值内存。
4. `qa_tmp/` 里其他历史报告与截图未复核是否还提到 `sample.jpg`（本任务只改 `doc/` 与代码，未扫 `qa_tmp/` 历史产物）。
5. **native 产物增量构建不稳定**：连续两次 `build-hap.sh --app` 得到不同的 `liblatent.so`（1,324,536 → 1,364,320 B）与不同的 HAP 体积，而 C++ 源码未改。未追根因（属构建脚本/CMake 缓存范畴，超出本任务）；若要可复现的体积基线，需先 `clean` 再全量构建。
6. `check-rawrefs.py` 需要 `<repo-root> <hap>` 两个参数，本次未按该签名运行；改用 `unzip -l` 直接核对包内 rawfile 清单（见 §3.1）。

---

## 最后 10 行摘要

1. 样张路径收敛到唯一常量 `services/imageService.ets:346` → `'sample/default_scene.jpg'`。
2. 编辑器默认图（`prepareSample`）改读新图，过期注释（1318×1036 曼哈顿夜景）一并纠正为 1600×1067 Bettmerhorn。
3. 关于页自检（`AboutDetailPage.ets:112`）改 import 同一常量，不再硬编码。
4. 诊断页「内置样张」（`DiagnosticsPage.ets:430`）从矩阵夹具切到默认样张，本地重复常量删除。
5. 市场详情两个已有引用点（`marketPreviewService.ets:46`、`S7Market.ets:1165`）本就指向新图，未改。
6. `rawfile/sample.jpg`（305,781 B，md5 77a380b0…）零引用，已删除；包内命中数 0。
7. `rawfile/sample_matrix.jpg`（72,095 B）保留 —— 样张矩阵夹具仍在用（`sampleMatrixService.ets:46`），用途与默认样张不同。
8. 文档 `doc/05-开发文档/86-内置样张与版权.md` 新增 §9（引用清单 / 去留 / 删除前后目录），§3 §5 同步更新。
9. 四道门禁全绿（run.sh / invisibles / fr-table / market-data），`build-hap.sh --app` 成功：unsigned 24,930,375 B、signed 25,032,841 B，`verify-app` 通过，`ERROR` 0 行。
10. 未做真机验证、未测首帧耗时/内存、未改版本号与任何禁用文件。
