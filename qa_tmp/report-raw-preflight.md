# RAW 预判与文案兜底（有损 DNG / X-Trans / 半尺寸）

版本：未升版本号（按任务要求）。  
范围：`services/imageService.ets`、`raw_source.{h,cpp}`、`napi_init.cpp`、宿主单测。  
未改：`pages/S1Home.ets`、`pages/S2Editor.ets`、`services/exportService.ets`、`services/batchService.ets`、`model/**`（`rawGuard.ets` / `xtrans.ets` / `types.ets` 均未碰）。

## 1. 判定依据（tag / 代码位置）

| 类别 | 判定依据 | 代码 |
|---|---|---|
| Adobe 有损 DNG | TIFF/DNG IFD `Compression(259)` = `34892`（DNG 1.4 的 lossy JPEG；**没有独立的 `LossyCompression` tag**，规范里是概念名）。同时读 `DNGVersion(50706)` 用于日志/文案，并兜底看 LibRaw `unpacker_data.tiff_compress`。 | `app/entry/src/main/cpp/raw_source.cpp:104`（`read_dng_header`）、`:165`（Compression）、`:169`（DNGVersion）、`:205`（`is_lossy_dng`）、`:363`（probe 先读头）、`:370-375`（open 失败仍返回 lossy 状态）；`raw_source.h:53-54` |
| X-Trans | LibRaw `filters == 9`；或 IFD `CFARepeatPatternDim(33421)` = 6×6；或 `CFAPattern(33422)` 长度 ≥36。机型白名单只作旧版本兜底（未改 `model/xtrans.ets`）。 | `app/entry/src/main/cpp/raw_source.cpp:190`（`header_says_xtrans`）、`:198`（`is_xtrans`）、`:404`；`app/entry/src/main/ets/services/imageService.ets:582` |
| 半尺寸 | 以 native `report.halfSize==1` 为准；提示用 `probe.rawWidth/rawHeight → report.width/height`，并给预算原因。 | `app/entry/src/main/ets/services/imageService.ets:534`（`rawHalfSizeNote`）、`:627-632`（日志与文案） |
| 结果字段 | probe JSON 新增 `xtrans` / `compression` / `dngVersion` / `lossyDng`；即使 open 失败也返回这些字段。导入结果 `PreparedImage` 新增 `warning`，与 `scaledNote` 同值。 | `app/entry/src/main/cpp/napi_init.cpp:1036-1049`、`:1050`（成功 JSON）；`app/entry/src/main/ets/services/imageService.ets:69`、`:646-647` |

> 任务文字里写的“`raw_pixels > 2×max_pixels`”与当前 native 实现不一致：宿主单测显示触发线是 **`raw_pixels > max_pixels`**（正好 24 MP 不降，24 MP+1 降，45.4 MP 降）。本次未改阈值，文案只在 `report.halfSize==1` 时出现。

## 2. 三类文案原文

有损 DNG（阻断导入）：
```
这张 DNG 用了有损压缩（iPhone ProRAW / compression 34892）· LibRaw 解不了，请用相机原始 DNG 或导出 TIFF 再导入
```
代码：`services/imageService.ets:519-521`

X-Trans（不阻断）：
```
X-Trans 传感器按 Bayer 近似解码 · 颗粒与锐度会与相机直出差一点
```
代码：`services/imageService.ets:522-523`

半尺寸（不阻断，带实际尺寸）：
```
原图 {rawW}×{rawH} 超过 {MP} MP 内存预算 · 已按半尺寸解码为 {decodedW}×{decodedH}
```
代码：`services/imageService.ets:534-542`

日志：
- `raw: lossy-dng path=... reason=compression=34892 dngVersion=...`
- `raw: xtrans make=... model=... cfa=... filters=... reason=bayer-approx note=...`
- `raw: half-size raw=WxH budget=N out=WxH reason=pixel-budget`

## 3. 实测证据

### 3.1 宿主单测（97 项，0 失败）

命令：
```bash
bash app/entry/src/main/cpp/tests/run.sh 2>&1 | grep -E "preflight:|RAF probe|项检查"
```
输出：
```
[ok]   preflight: 无损 DNG probe 成功
[ok]   preflight: 无损 DNG Compression(259)=1
[ok]   preflight: DNGVersion(50706)=1.2.0.0
[ok]   preflight: 无损 Bayer DNG 不误报
[ok]   preflight: 造出 Compression=34892 的 DNG 样本
[ok]   preflight: 有损 DNG 仍能 open_file（判定不依赖 unpack）
[ok]   preflight: 34892 在导入前被判为有损 DNG
[ok]   preflight: 头部 Compression 实测=34892
[ok]   preflight: 伪造样本 DNGVersion=1.4.0.0
[ok]   preflight: 有损 DNG decode 被拦下且原因带 34892
       RAF probe: ok=1 make=Fujifilm model=S5Pro cfa=unknown xtrans=0 reason=
[ok]   preflight: 未知/残缺 RAF 不被误报成 X-Trans
[ok]   preflight: 造出 CFARepeatPatternDim=6x6 的 DNG 样本
[ok]   preflight: X-Trans DNG probe 成功
[ok]   preflight: CFARepeatPatternDim 6x6 被判为 X-Trans
[ok]   preflight: X-Trans 的 cfa 不是 2x2 Bayer
[ok]   preflight: X-Trans 不被误报成有损 DNG
== 97 项检查，0 项失败 ==
```

样本造法：
- 有损 DNG：复制 `sample-raw.dng`，只把已有 `Compression(259)` 的值从 `1` 改成 `34892`，并把 `DNGVersion` 从 `1.2.0.0` 改成 `1.4.0.0`；不重排 IFD、不动像素数据。
- X-Trans DNG：把 `Software(0x132)` 改写成 `CFARepeatPatternDim(33421)=6,6`。LibRaw `tiff.cpp:785` 看到 6,6 会把 `filters` 置 9，文件头解析器也认 6×6。

IFD 实际值（Python 读取）：
```
sample-raw.dng    tag 259=1       tag 50706=[1,2,0,0]
lossy-34892.dng   tag 259=34892   tag 50706=[1,4,0,0]
xtrans-6x6.dng    tag 259=1       tag 33421=(6,6)   tag 50706=[1,2,0,0]
```

### 3.2 半尺寸文案带尺寸

用 Node 直接执行 `rawHalfSizeNote` 源码（去类型标注）：
```
原图 8256×5504 超过 24 MP 内存预算 · 已按半尺寸解码为 4128×2752
原图 4000×2000 超过 4 MP 内存预算 · 已按半尺寸解码为 2000×1000
原图 3474×2314 超过 24 MP 内存预算 · 已按半尺寸解码为 1737×1157
```

RSS 对照（同一次 `run.sh`）：
```
45.4MP(8256×5504): 全解 1306.6MB / 半尺寸 461.2MB（0.353）
8.04MP 真样张:      全解  221.7MB / 半尺寸  71.9MB（0.324）
```

### 3.3 门禁静态检查

```bash
python engine-ohos/scripts/check-ui-compliance.py   # PASS：58 处图标 FAIL 0 WARN 0
python engine-ohos/scripts/check-invisibles.py .     # 无不可见字符（exit 0）
python engine-ohos/scripts/check-fr-table.py         # 198 个引用，问题 0
bash engine-ohos/tests/arkts/run.sh                  # exit 0，613 条 ok，tour 10 组断言全过
```

## 4. 未实测 / 说明

1. **没有真实 iPhone ProRAW / Adobe 有损 DNG 样本**：34892 样本是改 tag 伪造的。判定读的是文件头 `Compression`，与样本来源无关；但没有真机 `unpack` 报错文本可供对照。
2. **没有真实 X-Trans RAF**：仓库里的 `engine-ohos/tests/fixtures/FujiFilm.raf` 是 38KB 截断样本，LibRaw 识别为 `S5Pro / filters=0`，不是 X-Trans，所以只能证明“不误报”，不能证明真实 X-Trans RAF 的端到端导入。X-Trans 判定用伪造 6×6 DNG 验证了 `filters==9` 与头部 33421 两条路径。
3. **没有跑模拟器/真机 UI**：未抓 `[IMPORT]` hilog，未用 `uitest` 验证 toast 只弹一次。`pages/S1Home.ets`（本任务禁止修改）的 RAW 选择器/单张相册导入会 toast 一次 `scaledNote`；但相册多选路径（`S1Home.ets:959-964`）只在单张分支显示 `halfNote`，多选分支只显示「已导入 N 张」，X-Trans / 半尺寸提示会被丢掉。这是本任务范围外的集成缺口，需要 S1Home 的持有代理补；本次只保证 `scaledNote`/`warning` 有值且单张可见。
4. **未打包 arm64 / 未升版本号**（按任务要求）。
5. `LossyCompression` 不是 DNG 的独立 tag；有损判定是 `Compression(259)=34892` + `DNGVersion(50706)`，文档里已按这个口径写清。
