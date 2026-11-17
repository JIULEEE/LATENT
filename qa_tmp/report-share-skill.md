# 报告：LATENT 不进「打开方式」/「分享」面板 —— 根因与补丁级方案

- 日期：2026-11-05
- 只读调研，未改代码、未跑构建
- 结论一句话：**skills 里每条 `uris` 都没写 `scheme`，而图库分享/文件管理器打开都必然带 `uri`；按隐式匹配规则，`s_uri.scheme` 为空且 `w_uri` 非空 = 直接判失败。** 再加上 `type` 只写了 UTD 字符串（`general.*`），而匹配规则里 type 只做「相等 / 通配符前缀」，不做 MIME↔UTD 转换，于是两条入口一条都匹配不上。

---

## 0 现状核对（先确认不是「没装上新包」）

| 事实 | 证据 |
|---|---|
| 源码里三条 skill 确实存在（home / sendData / viewData） | `app/entry/src/main/module.json5:21-50` |
| 打包产物里也确实是这三条（不是旧包） | `unzip -p engine-ohos/dist/LATENT-v0.26.0-arm64-sign.hap module.json` → `abilities[0].skills` 三条，`versionCode 2600` / `versionName 0.26.0`；与 `app/AppScope/app.json5:5-6` 一致 |
| `exported` 已为 true（隐式拉起的前提） | `app/entry/src/main/module.json5:20`；`aa-tool.md`（start 命令章节）明确「目标组件相应配置文件中的 exported 标签不能配置为 false」 |
| 接收端解析、冷/热启动、AppStorage 传递都已实现 | `app/entry/src/main/ets/services/intentService.ets:45`（`parseIncoming`）、`app/entry/src/main/ets/entryability/EntryAbility.ets:101`（`applyIncoming`）、`app/entry/src/main/ets/pages/S1Home.ets:366`（`consumePendingImage`） |

所以缺的不是代码，是**清单里那几行字段**。

---

## 1 skills 片段（可直接粘贴，替换 `module.json5:21-50` 整块）

```json5
"skills": [
  // 0) 桌面图标，保持不变
  {
    "entities": [ "entity.system.home" ],
    "actions": [ "ohos.want.action.home" ]
  },

  // 1) 图库「分享」：scheme 必填，否则带 uri 的 want 一条都匹配不上
  {
    "entities": [ "entity.system.default" ],
    "actions": [ "ohos.want.action.sendData" ],
    "uris": [
      { "scheme": "file", "utd": "general.image", "maxFileSupported": 9 },
      { "scheme": "file", "utd": "general.jpeg", "maxFileSupported": 9 },
      { "scheme": "file", "utd": "general.png", "maxFileSupported": 9 },
      { "scheme": "file", "utd": "general.tiff", "maxFileSupported": 9 },
      { "scheme": "file", "type": "image/*", "maxFileSupported": 9 }
    ]
  },

  // 2) 部分图库多选发的是 sendMultipleData（action 与 sendData 不同，单列一条）
  {
    "entities": [ "entity.system.default" ],
    "actions": [ "ohos.want.action.sendMultipleData" ],
    "uris": [
      { "scheme": "file", "utd": "general.image", "maxFileSupported": 9 },
      { "scheme": "file", "type": "image/*", "maxFileSupported": 9 }
    ]
  },

  // 3) 「打开方式」，带 linkFeature=FileOpen（官方目标方示例就要求它）
  {
    "entities": [ "entity.system.default", "entity.system.browsable" ],
    "actions": [ "ohos.want.action.viewData" ],
    "uris": [
      { "scheme": "file", "type": "image/*", "linkFeature": "FileOpen", "maxFileSupported": 1 },
      { "scheme": "file", "utd": "general.image", "linkFeature": "FileOpen", "maxFileSupported": 1 }
    ]
  },

  // 4) 「打开方式」，不带 linkFeature：debug 包/上架审核前 linkFeature 不生效时的兜底
  {
    "entities": [ "entity.system.default", "entity.system.browsable" ],
    "actions": [ "ohos.want.action.viewData" ],
    "uris": [
      { "scheme": "file", "type": "image/*", "maxFileSupported": 1 },
      { "scheme": "file", "utd": "general.image", "maxFileSupported": 1 }
    ]
  }
]
```

要点（每条都对应 §2 的依据）：

1. **每个 `uris` 元素都要有 `scheme`**。文档说「uris 中仅配置 type 时可以缺省 scheme」，但那种元素只对 `w_uri` 为空的 want 生效；图库分享、文件管理器打开都带 uri，所以必须 `scheme: "file"`。
2. **`type` 和 `utd` 要分成两个元素写**。匹配时 `type` 只按字符串/通配符比，`utd` 只按标准化类型比，**同一个元素里两个都写会互相拖累**（任一项不匹配该元素就废）。
3. `type: "image/*"` 是唯一能覆盖「调用方给 `image/jpeg` / `image/png` / 只给后缀由系统推 MIME」的通配写法；`image/*` 不会命中 `text/*` 等其它域。
4. `maxFileSupported: 9` 只对多选分享的候选过滤有意义（官方标注「需要与 utd 配合使用」），单文件打开写 1。
5. `general.heif` **删掉**：本机 SDK 的 `UniformDataType` 里没有 heif（`D:/Software/DevEco Studio/sdk/default/openharmony/ets/api/@ohos.data.uniformTypeDescriptor.d.ts` 全文无 heif），是个不存在的值。HEIF 由 `general.image` 的层级关系覆盖，且 `type: "image/*"` 也能兜住。
6. 想兼容 `datashare://` 来源（个别应用分享给的是 datashare uri）时，再加**两条独立 skill**（文档明确「一个 skill 中不建议配置多个 action」）：
   ```json5
   { "entities": [ "entity.system.default" ],
     "actions": [ "ohos.want.action.sendData" ],
     "uris": [ { "scheme": "datashare", "type": "image/*" }, { "scheme": "datashare", "utd": "general.image", "maxFileSupported": 9 } ] },
   { "entities": [ "entity.system.default" ],
     "actions": [ "ohos.want.action.viewData" ],
     "uris": [ { "scheme": "datashare", "type": "image/*" } ] }
   ```

---

## 2 依据：为什么「不写 scheme」必然不出现

隐式匹配规则（OpenHarmony docs，`zh-cn/application-dev/application-models/explicit-implicit-want-mappings.md`，
https://gitee.com/openharmony/docs/blob/master/zh-cn/application-dev/application-models/explicit-implicit-want-mappings.md#want参数的uri和type匹配规则 ）：

| 规则 | 原文（raw md 行号） | 对本案的含义 |
|---|---|---|
| 四条属性全过才进选择器 | L59「只有当 action、entities、uri 和 type 四个属性均匹配通过时，此应用才会被应用选择器展示给用户进行选择」 | 缺一不可 |
| uri 匹配：`s_uri.scheme` 为空 | **L144「如果 s_uri 的 scheme 为空，当 w_uri 为空时匹配成功，否则匹配失败」** | 当前 `module.json5:32-37 / 43-48` 都没有 scheme ⇒ 带 uri 的 want 100% 匹配失败（**主因**） |
| uri 非空、type 为空 | L114「如果前两条均匹配失败，并且传入的 uri 为文件路径 uri，则根据文件后缀获取文件的 MIME 类型，如果该类型与 skills 文件中配置的 type 相匹配，则匹配成功」 | 后缀推出来的也是 **MIME**，跟 `general.image` 不相等 ⇒ 仍然失败 |
| type 匹配 | L184「如果 s_type 为空，则匹配失败」；L188「如果 s_type 最后一个字符为通配符 `*`，如 `prefixType/*`，则当 w_type 包含 `prefixType/` 时匹配成功」 | 只认「相等」和「前缀通配」，**规则里没有任何 MIME↔UTD 互转** ⇒ `s_type="general.image"` 对 `w_type="image/jpeg"` 失败 |
| entities | L91「skills 配置中的 entities 不为空且**包含**调用方传入的 entities，则 entities 匹配成功」 | 我们在 skill 侧多声明 entity 无害（是超集判定）；少声明才失败 |

字段语义（`zh-cn/application-dev/quick-start/module-configuration-file.md#uris标签`，
https://gitee.com/openharmony/docs/blob/master/zh-cn/application-dev/quick-start/module-configuration-file.md ）：

- L421：`scheme` ——「uris 中仅配置 type 时可以缺省，缺省值为空，**否则不可缺省**」。
- L425：`type` ——「使用 **MIME** 类型规范和 **UniformDataType** 类型规范。可以与 scheme 同时配置，也可以单独配置」。
- L426：`utd` ——「标识与 Want 相匹配的标准化数据类型，**适用于分享等场景**」。
- L427：`maxFileSupported` ——「标识一次能接收或打开的最大数量，**适用于分享等场景，需要与 utd 配合使用**」，缺省 0。

「打开方式」官方目标方配置（`zh-cn/application-dev/application-models/file-processing-apps-startup.md#目标方接入步骤`，
https://gitee.com/openharmony/docs/blob/master/zh-cn/application-dev/application-models/file-processing-apps-startup.md ）：

```json
"uris": [
  {
    "scheme": "file",              // 必填，声明协议类型为文件            (L155)
    "type": "general.plain-text",  // 必填，表示支持打开的文件类型        (L156)
    "linkFeature": "FileOpen"      // 必填且大小写敏感，表示此 URI 的功能 (L157)
  }
]
```
注意该示例**整段没有 `entities`**；我们保留 `entity.system.default` + 加 `entity.system.browsable` 是超集，安全（依据上表 L91）。

`linkFeature` 补充（`zh-cn/application-dev/application-models/app-uri-config.md#linkfeature标签说明`）：`FileOpen`「指示打开处理文件的功能」，且「应用**通过上架审核后**」才享受相应识别/免弹框待遇 ⇒ **debug 包上带不带 linkFeature 都试，所以 §1 保留第 4 条不带 linkFeature 的 skill**。

`sendData` / `sendMultipleData` 取值（本机 SDK）：`D:/Software/DevEco Studio/sdk/default/openharmony/ets/api/@ohos.ability.wantConstant.d.ts`（deprecated 模块）`ACTION_SEND_DATA = 'ohos.want.action.sendData'`、`ACTION_SEND_MULTIPLE_DATA = 'ohos.want.action.sendMultipleData'`、`ACTION_VIEW_DATA = 'ohos.want.action.viewData'`。
非 deprecated 的 `@ohos.app.ability.wantConstant.d.ts` 里只有 `PARAMS_STREAM`(:174) 与 `Flags`，**没有 Actions 枚举**，所以业务代码继续硬编码字符串是对的（`intentService.ets:12` 已如此）。
UTD 取值：`@ohos.data.uniformTypeDescriptor.d.ts:437 IMAGE='general.image'`、`:444 JPEG`、`:451 PNG`、`:465 TIFF`、`:458 RAW_IMAGE`。
Schema 层面（`D:/Software/DevEco Studio/sdk/default/openharmony/toolchains/modulecheck/module.json`，`skills.items.properties.uris.items.anyOf`）：分支①`required: ["scheme"]` + 允许 `scheme/host/port/path*/type/utd/maxFileSupported/linkFeature`；分支②只允许 `{ "type": ... }` 单键。⇒ §1 的写法都合法。

---

## 3 接收端：读 uri / 读多图 / 权限

### 3.1 现有解析已够用（无需改）

- 单图：`want.uri` —— `intentService.ets:57-59`。
- 多图：`want.parameters['ability.params.stream']`（string[]，偶尔单 string）—— `intentService.ets:68` + `firstString`(:72)；字段语义见 `D:/Software/DevEco Studio/sdk/default/openharmony/ets/api/@ohos.app.ability.Want.d.ts:266`「The value is a file URI array of the string type」。
- 判 action → `share` / `open` —— `intentService.ets:53`。

多选若想真的都导：在 `intentService.ets:57` 旁加一个 `pickAllUris(want): string[]`（同样读 `PARAMS_STREAM`，`Array.isArray` 时全取），调用侧上限截到 3 张（24MP 逐张解码的既有预算见 `imageService.ets:183 prepareImage`）。

### 3.2 沙箱外 uri 怎么读

**不需要 `fileUri` 转路径，也不需要 `ohos.permission.READ_IMAGEVIDEO`**：
`fs.openSync` 自 API 12 起支持直接传 file URI —— `D:/Software/DevEco Studio/sdk/default/openharmony/ets/api/@ohos.file.fs.d.ts:5406`「This API supports the use of a URI」「path - Application sandbox path or file URI」，签名在 `:5456`。
可读性来自调用方 want 上的 `FLAG_AUTH_READ_URI_PERMISSION` 授权（官方目标方示例即 `fileIo.openSync(uri, ...)`，`file-processing-apps-startup.md` 目标方第 2 步）。

本应用当前**零权限**（`app/entry/src/main/module.json5` 全文无 `requestPermissions`，`app/entry/src/main/ets/pages/PrivacyPage.ets:12` 把这句写成了产品承诺）。**不要为了这个入口加权限** —— 授权是临时/进程级的，越早读越稳，策略应是「收到就把字节拷进 cacheDir」。

### 3.3 最小可用骨架（新增约 45 行，建议放 `app/entry/src/main/ets/services/incomingService.ets`）

```ts
// 做什么：把外部入口（分享/打开方式）给的 uri 立刻拷进 cacheDir，返回沙箱路径。
// 为什么：① 跨应用 uri 的读授权是临时的，早拷早安全；② native TIFF 解码器只认沙箱路径
// （见 imageService.ets:205-210 的同类注释）。
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';

/** 失败返回 ''（绝不抛：onCreate 里抛会变成"启动即闪退"）。 */
export function stageIncoming(context: common.UIAbilityContext, uri: string): string {
  const dest = `${context.cacheDir}/incoming_${Date.now()}${extOf(uri)}`;
  let src: fs.File | null = null;
  let out: fs.File | null = null;
  try {
    src = fs.openSync(uri, fs.OpenMode.READ_ONLY);   // uri 直接可用：@ohos.file.fs.d.ts:5406
    const size = fs.statSync(src.fd).size;
    if (size <= 0) return '';
    const buf = new ArrayBuffer(size);
    fs.readSync(src.fd, buf);
    out = fs.openSync(dest, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    fs.writeSync(out.fd, buf);
    return dest;
  } catch (e) {
    return '';
  } finally {
    if (src !== null) fs.closeSync(src);
    if (out !== null) fs.closeSync(out);
  }
}

/** 只用来决定缓存文件后缀（TIFF 判定靠它：S1Home.ets:274 isTiffUri 只看后缀）。 */
function extOf(uri: string): string {
  const lower = uri.toLowerCase().split('?')[0];
  const dot = lower.lastIndexOf('.');
  if (dot < 0) return '';
  const ext = lower.substring(dot);
  return ext.length > 1 && ext.length <= 6 ? ext : '';
}
```

调用点（推荐放在**页面层**，见 §4）：`S1Home.importExternal` 拿到 uri 后先 `stageIncoming`，成功就用返回的沙箱路径走原有 `decodeOne`（`S1Home.ets:281`），失败则 toast「无法打开这张图片」。
注意 TIFF 分支已自带 `stageTiff`（`imageService.ets:211`）；若这里已经拷过，`decodeOne` 里可用沙箱路径跳过二次拷贝（`stageTiff` 入参既接受 uri 也接受普通路径）。

---

## 4 触发后行为：插在哪、冷/热怎么分

**结论：解析仍在 `EntryAbility`，解码/落盘仍在 `S1Home`，中间只换「传什么」。**

| 环节 | 位置 | 说明 |
|---|---|---|
| 解析 want | `EntryAbility.ets:101 applyIncoming` | 已有；建议**顺手多打一行诊断**（`want.type` + uri/stream 是否存在 + 条数，**不打印 uri 本身**），否则永远不知道图库发的到底是什么 type |
| 冷启动 | `EntryAbility.ets:33 onCreate` → `applyIncoming(want, false)` (:74) | 只写 AppStorage 键，不跳页（窗口未起，`router.pushUrl` 会丢） |
| 热启动 | `EntryAbility.ets:81 onNewWant` → `applyIncoming(want, true)` (:83) | `launchType` 缺省 `singleton`（`module-configuration-file.md` L293），后台再次分享必走 `onNewWant` |
| 唤醒信号 | `MainPage.ets:47-48 onPageShow` → `homeToken = Date.now()` → `S1Home({ reloadToken })`（`MainPage.ets:119`）→ `S1Home.ets:103-110 @Monitor('reloadToken')` | **真正生效的唤醒链是这个** |
| ⚠️ 死代码 | `EntryAbility.ets:30/118` 写 `pendingImageTick`，全仓无读取方（`grep -rn pendingImageTick` 只有 2 处命中） | 要么让 `MainPage.onPageShow` 读它、要么删掉，免得误以为热启动靠它 |
| 消费 | `S1Home.ets:366 consumePendingImage` → `:375 importExternal` → `:281 decodeOne` → `createFrom` → `openEditor` | 与相册导入同一条漏斗，单张直接进编辑器 |

**为什么不在 `EntryAbility.onCreate` 里拷文件**：首启会先走隐私页（`services/privacyService.ets:61 loadConsent`），在用户同意前读取其照片属于隐私违规。所以：

- 默认：在 `S1Home.importExternal`（此时一定已过隐私门）里 `stageIncoming`。
- 若真机出现「授权过期 → 13900012 Permission denied」，再退化为：`EntryAbility.onCreate` 里 `if (loadConsent(this.context)) stageIncoming(...)`，只对已同意用户提前拷贝。

**AppStorage 键名不用改**（`pendingImageUri` / `pendingImageSource`，`EntryAbility.ets:28-30`），只是值从「跨应用 uri」变成「自家 cacheDir 路径」；`S1Home` 侧不用改一行。

---

## 5 验证手段（设备当前 `hdc list targets` 为空 = 离线，以下命令待真机执行）

```bash
HDC="D:/Software/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe"
$HDC list targets                     # 空 = 离线，后面都跑不了

# 5.1 装新包（沿用项目既有方式）
$HDC shell bm install -r -p /data/local/tmp/latent.hap     # 见 doc/05-开发文档/00-构建与打包.md:623

# 5.2 看"系统登记了什么"（匹配的真实依据，不是源码）
$HDC shell bm dump -n com.latentfilm.app > bm-latent.txt
grep -n -i -E "skill|scheme|utd|maxFileSupported|linkFeature|image/" bm-latent.txt
# 期望：每条 uri 元素都带 scheme（值 file）与 utd 或 type；
# 若完全没有 skills 段 ⇒ 装的是旧包，回到 5.1。

# 5.3 造一次「打开方式」（隐式启动，会走系统匹配/选择器）
$HDC shell aa start -A ohos.want.action.viewData -U file://media/Photo/1/1.jpg -t image/jpeg
# 语法见 OpenHarmony aa-tool.md「启动命令（start）」：[-U <URI>] [-t <type>] [-A <action>] [-e <entity>]
# 成功 = 弹出含 LATENT 的选择器；失败常见 "10103101 Failed to find a matching application
#        for implicit launch." = 没匹配上（还是 skills 问题）
# 变体（只给 uri 不给 type，走后缀推 MIME 那条规则）：
$HDC shell aa start -A ohos.want.action.viewData -U file://media/Photo/1/1.jpg
# 变体（模拟分享动作）：
$HDC shell aa start -A ohos.want.action.sendData -U file://media/Photo/1/1.jpg -t image/jpeg

# 5.4 只验「收得到、解得开」（显式启动，绕开匹配）
$HDC shell aa start -a EntryAbility -b com.latentfilm.app -A ohos.want.action.viewData \
  -U file://media/Photo/1/1.jpg -t image/jpeg
$HDC shell hilog -x | grep -E "LatentM1|incoming"

# 5.5 冷/热起动区分
$HDC shell aa start -a EntryAbility -b com.latentfilm.app -W   # -W 打印 StartMode Cold/Hot（API 20+）
```

图库侧替代验证（设备在时）：

```bash
# 看系统相册自己声明了什么（判断它有没有把 uri 放进 params.stream 的线索）
$HDC shell bm dump -n com.huawei.hmos.photos > bm-photos.txt
grep -n -i -E "sendData|sendMultipleData|image/|general.image" bm-photos.txt

# 真正的验收只能手点：图库开一张图 → 分享 → 找 LATENT；文件管理器长按 jpg → 打开方式 → 找 LATENT。
# 点完立刻抓我们自己的 hilog，把图库实际发的 want 形态记下来（配合 §4 建议加的那行诊断日志）。
$HDC shell hilog -x | grep -i "incoming"
```
没有「替图库发起分享」的官方命令（`aa start -a com.huawei.hmos.photos...` 是显式启动相册，不会产生分享意图）；图库的分享 Want 是它内部构造的，只能靠 §4 的诊断日志反推。

离线也能做的两项检查：

```bash
unzip -p app/entry/build/default/outputs/default/latent-default-signed.hap module.json \
  | python -c "import json,sys;print(json.dumps(json.load(sys.stdin)['module']['abilities'][0]['skills'],indent=1))"
# 只证明"打进包里了"，不证明"匹配得上"
```

---

## 6 风险

1. **`image/*` 会不会抢「默认看图」入口**：不会自动抢，系统交给选择器由用户选；但用户若勾「始终」，LATENT 就成为该类型默认打开方 —— 所有图片类应用都如此，清单层面规避不了。**绝对不要写 `type: "*/*"`**（会匹配所有文件，属明显过度声明）。
2. **`image/*` 会把解不了的格式也领进来**（gif/heic/avif…）：走既有失败路径 toast「无法打开这张图片」（`S1Home.importExternal` 的 catch），不会崩。要更保守就换显式 MIME 列表（`image/jpeg`、`image/png`、`image/tiff`、`image/heic`、`image/webp`），代价是漏掉只给通配 type 的来源。
3. **`linkFeature: "FileOpen"` 在 debug 包上可能不生效**（文档：需「通过上架审核后」）。所以 §1 必须同时保留不带 linkFeature 的 skill 4；两条并存不冲突（各自独立匹配）。
4. **上架审核**：`exported: true` 本身是必需的（否则隐式匹配排除、`aa start` 也拉不起来），不额外触发人工审核；`linkFeature` 会被审核（同一 Bundle ≤150 个）。`skills` 声明本身不需要单独申请权限。
5. **零权限承诺**：本入口靠调用方的临时读授权就够。**不要加 `ohos.permission.READ_IMAGEVIDEO`** —— 一旦加上，`PrivacyPage.ets:12` 的文案、`doc/06-上架材料/01-隐私政策.md`、`doc/06-上架材料/02-权限说明.md` 全要同步改，且 user_grant 会让首启多一次弹窗。
6. **uri 授权时长未知**（文档未承诺具体时长）：真机若出现 `13900012 Permission denied`，按 §4 的「已同意则提前拷贝」退化方案处理。
7. **`entities` 是超集判定**：若抓到图库 want 带了我们没声明的 entity，仍会失败 —— 用 §4 诊断日志确认后补声明。
8. **`scheme: "file"` 会排除非 file 来源**（`datashare://` 等）：需要时按 §1 第 6 点加独立 skill；`datashare` 是否被 skills 允许**待核实**。

---

## 7 待核实清单（真机才知）

| # | 项 | 判定方式 |
|---|---|---|
| 1 | 图库分享发的 action 是 `sendData` 还是 `sendMultipleData` | §4 诊断日志 / `hilog` |
| 2 | 图库分享的 `type` 实际取值（UTD / MIME / 空） | 同上 |
| 3 | 多图时是放 `want.uri` 还是只有 `ability.params.stream` | 同上 |
| 4 | 文件管理器「打开方式」是否带 `parameters.linkFeature=FileOpen` | 同上（决定 skill 4 是否必要） |
| 5 | 实际出现的 `entity.system.*` 集合 | 同上 |
| 6 | `datashare` scheme 是否可用于 skills | 加 skill 后跑 §5.3 变体 |
| 7 | 跨应用 uri 读授权时长 | 交互后延迟 30s 再触发，看是否 13900012 |

---

## 8 一句话根因 / 一句话修法

**根因**：`app/entry/src/main/module.json5:32-37` 与 `:43-48` 的每个 `uris` 元素都只有 `type`、没有 `scheme`；而图库分享与文件管理器打开都会带 `uri`，按 `explicit-implicit-want-mappings.md` L144「s_uri.scheme 为空且 w_uri 非空 → 匹配失败」，一条都匹配不上；同时 `type` 写的是 UTD（`general.image` 等），而 type 匹配只做相等/通配（L184-190），后缀回退得到的又是 MIME（L114），两条路都断了。

**修法**：每个 `uris` 元素补 `scheme: "file"`，并把「MIME 通配 `image/*`」与「UTD `general.image`」拆成两个元素；分享侧补 `maxFileSupported: 9`，打开方式侧补 `linkFeature: "FileOpen"`（并保留一条不带的兜底）；删掉不存在的 `general.heif`。接收端与页面接入点均已存在，无需改动逻辑，只在 `S1Home.importExternal` 前加一次「拷进 cacheDir」。
