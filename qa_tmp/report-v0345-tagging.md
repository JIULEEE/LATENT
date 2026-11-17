# v0.34.5 · 导出选项：TIFF 色彩标签（线性 / 显示参考）

> 根：`D:/12423/Documents/project/SpektraLab-oh` · 版本 **0.34.5 / 3405**
> 输入：`qa_tmp/report-v0344-cpp.md` 的 M3 遗留项——C++ 侧已打「线性 DI」标签并留了 `Tagging` 枚举
> （含 `kSrgbLegacy` 保住旧字节），但**导出 UI 没有暴露这个选择**。
> 改动面：`app/entry/src/main/ets/pages/S2Editor.ets`（导出下拉）、`services/exportService.ets`、
> `viewmodels/EditorVM.ets`（仅 DI 调用）、`app/AppScope/app.json5`、`doc/**`
> **未动**：`engine-ohos/upstream/**`、`app/entry/src/main/cpp/**`、`pages/S1Home.ets`、`pages/S7Market.ets`、`components/**`

---

## §1 现状（改之前）

### 1.1 C++ 侧已经是对的，只差一个入口

`di_writer.h:47` 有枚举，`napi_init.cpp#RenderDI` 第 5 参是 `tagging`：

```cpp
// di_writer.h:47
enum class Tagging : uint8_t { kLinearDi = 0, kSrgbLegacy = 1 };
// napi_init.cpp:1424-1427
latent_di::Tagging tagging = latent_di::Tagging::kLinearDi;
if (argc >= 5 && get_string_arg(env, args[4]) == "srgb") {
    tagging = latent_di::Tagging::kSrgbLegacy;
}
```

即 NAPI 只认 `linear` / `srgb` 两个词，缺省 `linear`。`engineService.ets` 早已透传：

```ts
// services/engineService.ets:363-367
export function renderDiTask(token, tiffPath, logPath, meta, tagging: string = 'linear'): string
export async function renderDigitalIntermediate(..., tagging: string = 'linear')
```

### 1.2 断点在哪

- `services/exportService.ets#exportDiTiff` 有 `tagging: DiTagging = 'linear'` 形参，但**全树只有一个调用方**
  `viewmodels/EditorVM.ets#exportDI`，它**不传第 7 参** → 永远走默认 `linear`。
- 导出 UI 在 `pages/S2Editor.ets#exportDrop`（右上角下拉）：5 项档位 + `diMode()` 分支按钮，
  第 4 项文案硬编码 `'16bit TIFF（线性，无 ICC）'`——**线性是唯一可能**，用户无法选「显示参考」。
- 也**没有任何 preferences 键**记住这类导出选项（`allow24mp` / `cardOnExport` 分别落在
  `services/debugService.ets` 与 `services/cardService.ets` 各自的 store 里）。

### 1.3 为什么需要这个开关

同一份像素码值（Cineon DI）在两种软件里读出来不一样：

| 选 | 写进 TIFF 的标签 | 给谁 | 现象 |
| --- | --- | --- | --- |
| 线性（默认） | `TransferFunction(301)=1` + `Exif ColorSpace(40961)=0xFFFF` | DaVinci / Resolve / Nuke（按线性光解释输入） | 中间调正确 |
| 显示参考 | `ColorSpace=1`、无 301（= v0.33.0 字节，`kSrgbLegacy`） | Photoshop / 看图软件（把码值当显示值） | 不做输入变换也不会暗 1.6 倍 |

---

## §2 改动

### 2.1 `services/exportService.ets`（偏好 + 语义映射 + 日志）

新增（`import { preferences } from '@kit.ArkData';`）：

```ts
export type DiTagMode = 'linear' | 'display';       // 面板语义
const DI_TAGGING_STORE = 'latent_export';
export const DI_TAGGING_KEY = 'di_tagging';          // preferences 键
export function loadDiTagging(context): DiTagMode    // 只认 'display'，其余（空/脏值/读失败）→ 'linear'
export function saveDiTagging(context, mode): void   // putSync + flush
export function engineTaggingOf(mode): DiTagging     // 'display' → 'srgb'，映射只做一次
```

`exportDiTiff` 第 7 参类型由 `DiTagging` 改为 **`DiTagMode = 'linear'`**，进来先 `const engineTag = engineTaggingOf(tagging)`
再交给 `renderDigitalIntermediate`；`DiExportResult.tagging` 仍是 `DiTagging`（写进文件的语义），
日志改成 `... paper=... di_tagging=${tagging} tagging=${result.tagging} ms=... path=...`（失败分支同样带 `engineTag`）。

### 2.2 `viewmodels/EditorVM.ets`（仅 DI 调用）

```ts
// EditorVM.ets:2252-2255
const tagging = loadDiTagging(context);
const result = await exportDiTiff(context, this.token, this.selectedFilmId, this.logPath,
  this.selectedPaperId, frameLabelFor(this.frame.overscan_format), tagging);
```

**导出那一刻读偏好**（不是 VM 常驻状态）：面板里改完立刻生效，也不怕两个页面实例的本地副本不同步。

### 2.3 `pages/S2Editor.ets`（导出下拉两行）

- 状态：`@Local private diTagging: DiTagMode = 'linear';`，`aboutToAppear` 里 `loadDiTagging(getContext(this))`。
- 常量（模块级，紧跟 `ChipId`）：`DI_TAG_ROWS = [{mode:'linear',title:'线性',sub:'给调色软件'}, {mode:'display',title:'显示参考',sub:'给看图软件'}]`
  ——副标题就是说明文案（每行 ≤ 12 字），没有新造弹窗/视觉。
- `exportDrop()` 里 **仅当 `exportMode === 3`（16bit TIFF）** 时，在档位列表后插入
  `Text('TIFF 色彩标签')` + 两行 `ForEach(DI_TAG_ROWS)`，行样式照抄上面的档位行
  （8vp 圆点 + 主标题 + 副标题，高 40），点击走既有 `tapAllowed('diTag:<mode>')` 节流后 `pickDiTagging()`。
- `pickDiTagging(mode)`：`this.diTagging = mode; saveDiTagging(getContext(this), mode);` → 关面板/重启都保留。
- 第 4 项档位文案随选择变：`` `16bit TIFF（${this.diTagging === 'display' ? '显示参考' : '线性'}，无 ICC）` ``，
  否则用户选了「显示参考」而列表还写「线性」。

### 2.4 版本与文档

| 文件 | 改动 |
| --- | --- |
| `app/AppScope/app.json5` | `versionCode 3404→3405`、`versionName 0.34.4→0.34.5` |
| `doc/05-开发文档/45-FR实现对照表.md` | FR-103 说明补「v0.34.5 起导出 UI 已提供 线性/显示参考 切换（`di_tagging`）」；实现位置补 `exportDiTiff`(`DiTagMode`)/`#loadDiTagging`/`#saveDiTagging`、`EditorVM#exportDI`、`S2Editor#exportDrop` |
| `doc/05-开发文档/74-M5-数字中间片导出.md` | 新增 §6.1「色彩标签：线性 / 显示参考（v0.34.5）」，4 行说明 |
| `doc/00-项目总览与路线图.md` | 版本行 → v0.34.5 + 交付包数字；新增 v0.34.5 一句话条目 |

---

## §3 验收输出

### 3.1 代码级：`di_tagging` 命中（8 处，≥3 要求）

```
$ grep -n "di_tagging" app/entry/src/main/ets/**/*.ets
app/entry/src/main/ets/pages/S2Editor.ets:543:   *  选中即写 preferences 的 `di_tagging`，关面板 / 重启都保留，下次导出生效。 */
app/entry/src/main/ets/pages/S2Editor.ets:2861:  /** v0.34.5 / FR-103：点选色彩标签 → 记内存 + 写 `di_tagging`（下次导出/重启都生效）。 */
app/entry/src/main/ets/services/exportService.ets:858: * 存 preferences 的 `di_tagging`：关掉面板 / 重启 App 都保留，下次导出直接生效。
app/entry/src/main/ets/services/exportService.ets:862:/** 导出偏好的 preferences 文件名与键名（`di_tagging` 同时是排查日志里的字段名）。 */
app/entry/src/main/ets/services/exportService.ets:864:export const DI_TAGGING_KEY = 'di_tagging';
app/entry/src/main/ets/services/exportService.ets:956: * `display` 在 NAPI 边界译成 `srgb`（= 写 `Tagging::kSrgbLegacy`），日志打 `di_tagging=`。
app/entry/src/main/ets/services/exportService.ets:994:      `primaries=${result.primaries} paper=${result.paper} di_tagging=${tagging} ` +
app/entry/src/main/ets/viewmodels/EditorVM.ets:2250:      // v0.34.5 / FR-103：TIFF 色彩标签由导出面板的偏好驱动（`di_tagging`），
```

**关键三处（读 / 写 / 传参）**：

| 角色 | 行号 | 代码 |
| --- | --- | --- |
| 读偏好（键名） | `services/exportService.ets:864` | `export const DI_TAGGING_KEY = 'di_tagging';`（`loadDiTagging` 在 `:874`） |
| 写偏好 | `pages/S2Editor.ets:2864` | `saveDiTagging(getContext(this) as common.UIAbilityContext, mode);`（`saveDiTagging` 定义在 `exportService.ets:884`） |
| 传参 | `viewmodels/EditorVM.ets:2252-2255` | `const tagging = loadDiTagging(context);` → `exportDiTiff(..., tagging)`；`exportService.ets:969` `const engineTag = engineTaggingOf(tagging);` |

### 3.2 构建（必须 `--rebuild-engine`）

```
$ bash engine-ohos/scripts/build-hap.sh --app --rebuild-engine
> hvigor BUILD SUCCESSFUL in 16 s 400 ms
==> 签名 HAP
==> 使用 hvigor 产物（DevEco 自动签名的 profile）: latent-default-signed.hap
==> verify-app
11-06 13:31:36.490  INFO - Digest verify result: true, DigestAlgorithm: SHA-256
11-06 13:31:36.497  INFO - verify-app success
==> 产物
  dist/LATENT-v0.34.5-arm64-unsigned.hap                 27140324  69931682 26M
  dist/LATENT-v0.34.5-arm64-sign.hap                     27250567  3e9a476b 26M
  HAP 内 .spv: 44（期望 44）
  1396288  2026-11-06 13:31   libs/arm64-v8a/liblatent.so
```

| 产物 | 大小(B) | sha256 |
| --- | --- | --- |
| `LATENT-v0.34.5-arm64-sign.hap` | **27,250,567** | `3e9a476b6335864bea31901fe9245ae20ae58073544cf81cf79ae202d8c70754` |
| `LATENT-v0.34.5-arm64-unsigned.hap` | 27,140,324 | `69931682ef5c1f8a06f55f7208c6ed96a7e70bf7a2ba5de8edfe0ab1f8b9efcd` |

`.spv` **44**（期望 44）；`liblatent.so` 1,396,288 B（C++ 未改，与 v0.34.4 同尺寸）。

ArkTS 编译期告警仍是既有那些（`getContext`/`pushUrl` deprecated、`S2Editor.ets:1837` 重复 `@Builder`——
那是 `infoRow()` 上方历史遗留的双 `@Builder`，本轮未触碰），**无新增告警、无 error**。

### 3.3 门禁

```
$ bash engine-ohos/scripts/verify-release.sh engine-ohos/dist/LATENT-v0.34.5-arm64-sign.hap
       versionCode 3405
  ok   符号 spk_overscan_canvas / spk_overscan_light / spk_mask_reduce / spk_scene_latitude
  ok   材料封面图齐全 · rawfile 引用齐全 · 源码与文档无不可见字符 · FR 对照表实现位置可解析
  ok   签名验签通过（hap-sign-tool verify-app）
RESULT: PASS

$ python engine-ohos/scripts/check-invisibles.py .
       （无不可见字符）  exit=0

$ python engine-ohos/scripts/check-fr-table.py
  FR 表实现位置：检查 103 个引用，问题 0 个   exit=0
```

---

## §4 未验证 / 遗留

1. **真机未验**（`hdc list targets` 为空）：下拉两行的实际排版（第 4 项文案变长后是否换行/挤压按钮区
   未在设备上看过）、点选圆点是否跟随、`preferences` 在真机上的落盘与重启保留。
2. **`display` 分支的文件级证据只有 v0.34.4 的宿主断言**（`di_encode_kernel` 对 `kSrgbLegacy` 断言
   `ColorSpace=1` / 无 301 / sha256 等于 v0.33.0），本轮没有新增真机导出的 TIFF 头 dump——
   设备可用时应 `hdc file recv` 一张 display 导出的 `.tif` 并 `xxd` 前 0xC0 字节确认。
3. `loadDiTagging` 在 `aboutToAppear` 里读一次；若用户在导出面板打开期间从别处（不存在）改偏好，
   不会刷新——目前无第二个写入口，接受。
4. `preferences` store 名 `latent_export` 是新文件（与 `latent_card` / debug 的 store 分开）：
   卸载前不会迁移，属新增而非改写，无兼容问题。
5. 导出下拉总高增加 2 行（≈96vp，仅在选中 TIFF 时），小屏（≤ 640vp 高）上是否覆盖按钮未实测。

---

## 摘要（10 行）

1. v0.34.5 / 3405：把 v0.34.4 已在 C++ 侧做对的 `Tagging`（线性 DI vs `kSrgbLegacy`）接到导出 UI，只改 ArkTS 与文档。
2. 现状断点很窄：`exportDiTiff` 早有 `tagging` 形参，但唯一调用方 `EditorVM#exportDI` 不传第 7 参 → 永远 `linear`。
3. 偏好：`services/exportService.ets` 新增 `DiTagMode('linear'|'display')` + `loadDiTagging`/`saveDiTagging`（store `latent_export`，键 `di_tagging`，默认线性）。
4. UI：`pages/S2Editor.ets#exportDrop` 仅在选到「16bit TIFF」时多出「TIFF 色彩标签」两行——**线性·给调色软件** / **显示参考·给看图软件**，行样式照抄档位行，无新视觉。
5. 持久化：点选即 `saveDiTagging` → 关面板/重启保留；档位第 4 项文案跟着变（`16bit TIFF（显示参考，无 ICC）`）。
6. 传参：`EditorVM#exportDI` 导出那一刻 `loadDiTagging(context)` → `exportDiTiff(..., tagging)` → `engineTaggingOf()` 把 `display` 译成 `srgb`（= `kSrgbLegacy`）。
7. 日志：`DI OK ... di_tagging=linear|display tagging=linear|srgb ...`，两种写法的像素码值不变（都是 Cineon DI），只差标签。
8. 构建：`build-hap.sh --app --rebuild-engine` 通过，signed **27,250,567 B / `3e9a476b…0754`**、unsigned 27,140,324 B、`.spv` **44**、`liblatent.so` 1,396,288 B。
9. 门禁：`verify-release.sh` **RESULT: PASS**、`check-invisibles.py` exit 0、`check-fr-table.py` 103 引用 0 问题；FR-103 补句、`74-…md` §6.1 四行、`doc/00` → v0.34.5。
10. 未验证：真机排版与偏好落盘、`display` 导出文件的 TIFF 头 dump、小屏下拉高度；C++ / `upstream/**` / 三个禁改页面未触碰。
