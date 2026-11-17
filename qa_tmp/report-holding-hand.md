# 自动握持（左手/右手）— 官方 API 调研

- 调研日期：2026-11-05
- 目标机型：`HBN-AL00` / `2NP0224A10015764`（真机已连）
- 设备系统：`param get const.product.software.version` = `HBN-AL00 7.0.0.111(SP10C00E111R5P2)`，`const.ohos.apiversion` = **26**
- 编译 SDK：`D:/Software/DevEco Studio/sdk/default/openharmony/ets/oh-uni-package.json` → `apiVersion 24`、`version 6.1.1.125`
- 工程版本：`app/AppScope/app.json5:6` → `versionName 0.30.6`（握持方式目前是**手选**，见 §5）

> 一句话结论：官方**有**这个能力 —— `motion.on('holdingHandChanged')`（API 20+，权限 `ohos.permission.DETECT_GESTURE`，system_grant 免弹窗），**但没有同步 getter**（`getRecentHoldingHand()` 不存在），所以只能「订阅后等事件」，冷启动首帧必须先用持久化的旧值。

---

## §1 API 事实（签名 / 路径 / 行号 / @since）

### 1.1 导入方式

```ts
import { motion } from '@kit.MultimodalAwarenessKit';
```

- Kit 聚合文件：`D:/Software/DevEco Studio/sdk/default/openharmony/ets/kits/@kit.MultimodalAwarenessKit.d.ts:21`
  ```ts
  import motion from '@ohos.multimodalAwareness.motion';
  ```
  同文件 `:27`：`export { deviceStatus, metadataBinding, motion, onScreen, stationary, userStatus };`
- 模块 d.ts：`D:/Software/DevEco Studio/sdk/default/openharmony/ets/api/@ohos.multimodalAwareness.motion.d.ts`（187 行；`js/api/` 下有同内容的 JS 版）
- 命名空间：`@since 15`，`@syscap SystemCapability.MultimodalAwareness.Motion`（`d.ts:25-27`）

### 1.2 枚举 `HoldingHandStatus`（`@since 20`，`d.ts:61-99`）

```ts
export enum HoldingHandStatus {   // d.ts:65
    NOT_HELD = 0,          // d.ts:70  未握持
    LEFT_HAND_HELD = 1,    // d.ts:77  左手握持
    RIGHT_HAND_HELD = 2,   // d.ts:84  右手握持
    BOTH_HANDS_HELD = 3,   // d.ts:91  双手握持
    UNKNOWN_STATUS = 16    // d.ts:97  未识别
}
```

（注意 `UNKNOWN_STATUS` 是 **16**，不是 0；`NOT_HELD` 才是 0。）

### 1.3 订阅 / 退订（唯一入口）

```ts
// d.ts:168   @since 20   @permission ohos.permission.DETECT_GESTURE
function on(type: 'holdingHandChanged', callback: Callback<HoldingHandStatus>): void;

// d.ts:185   @since 20   @permission ohos.permission.DETECT_GESTURE
function off(type: 'holdingHandChanged', callback?: Callback<HoldingHandStatus>): void;
```

错误码（`d.ts:157-165` + 官方文档表）：

| 码 | 含义 | 对实现的意义 |
|---|---|---|
| `201` | Permission denied（缺 `DETECT_GESTURE`） | 权限没生效 → 降级 |
| `801` | Capability not supported（机型不开放） | **机型不支持** → 降级，这是唯一能判定「不支持」的信号 |
| `31500001` | Service exception | 服务异常 → 本次会话降级 |
| `31500002` / `31500003` | 订阅 / 退订失败 | 重试一次后降级 |

文档示例（OpenHarmony 镜像原文）：

```ts
let callback:Callback<motion.HoldingHandStatus> = (data:motion.HoldingHandStatus) => {
  console.info('callback succeeded: ' + data);
};
try { motion.on('holdingHandChanged', callback); } catch (err) { /* code */ }
```

### 1.4 **没有** `getRecentHoldingHand()` —— 本次调研最关键的一条

全 SDK 搜 `HoldingHand`，只命中 4 个文件：

```
ets/api/@ohos.multimodalAwareness.motion.d.ts
js/api/@ohos.multimodalAwareness.motion.d.ts
previewer/common/bin/libability_simulator.dll
previewer/common/bin/libace_compatible.dll
```

`motion` 命名空间里唯一的「取当前值」接口是**另一组** API（操作手 = 触控手，不是握持手）：

```ts
// d.ts:119  @since 15  @permission ACTIVITY_MOTION 或 DETECT_GESTURE
function on(type: 'operatingHandChanged', callback: Callback<OperatingHandStatus>): void;
// d.ts:137  @since 15
function off(type: 'operatingHandChanged', callback?: Callback<OperatingHandStatus>): void;
// d.ts:151  @since 15  ← 唯一的同步 getter
function getRecentOperatingHandStatus(): OperatingHandStatus;
```

`OperatingHandStatus`（`d.ts:35-58`）：`UNKNOWN_STATUS = 0` / `LEFT_HAND_OPERATED = 1` / `RIGHT_HAND_OPERATED = 2`。

**推论（重要）**：冷启动时拿不到当前握持态，`on()` 只回调「变化」。因此首帧必须用 preferences 里上一次的值，事件到了再纠正 —— 否则首帧会先摆右再跳到左（视觉抖动）。

### 1.5 其它可能路径：都查过了，没有更合适的

| 路径 | 文件 | 结论 |
|---|---|---|
| `@ohos.multimodalAwareness.deviceStatus` | `ets/api/@ohos.multimodalAwareness.deviceStatus.d.ts:27,62`（`@since 18`） | 只有 `on('steadyStandingDetect')` / `off`，是「设备静止/站立」，与握持无关 |
| `@ohos.multimodalAwareness.userStatus` | `ets/api/@ohos.multimodalAwareness.userStatus.d.ts:102`（`@since 20`） | 只有 `on('userAgeGroupDetected')`，年龄分组，无关 |
| `@ohos.sensor` | `ets/api/@ohos.sensor.d.ts` | `grep -i "grip\|hold"` 零命中；陀螺仪/加速度无法可靠区分左右手 |
| `@ohos.accessibility` | `ets/api/` 全量 grep `oneHand/singleHand/handedness` 零命中 | 无障碍模块没有暴露握持手，也没有单手模式开关 |
| 系统「单手模式」 | 同上 grep 零命中 | **没有公开 API**（系统设置里的单手模式只是把画面下移缩小，不是左右镜像） |
| `@ohos.display` | `ets/api/@ohos.display.d.ts:298,363` | 只有 `isFoldable()` / `foldStatusChange`，折叠态，与握持手无关 |

结论：**`motion.on('holdingHandChanged')` 是唯一官方接口**，没有替代实现。

### 1.6 文档出处

- 已验证（原文抓取，可直接打开）：
  `https://gitee.com/openharmony/docs/blob/master/zh-cn/application-dev/reference/apis-multimodalawareness-kit/js-apis-awareness-motion.md`
  - 对应小节：`## motion.on('holdingHandChanged') <sup>20+</sup>`、`## motion.off('holdingHandChanged') <sup>20+</sup>`、`## HoldingHandStatus<sup>20+</sup>`
  - 文档原文：「**需要权限**：ohos.permission.DETECT_GESTURE」「**系统能力**：SystemCapability.MultimodalAwareness.Motion」
  - Kit 目录：`.../apis-multimodalawareness-kit/Readme-CN.md`
- 华为站（**URL 未验证** —— 站点是 SPA，任何路径都返回 200，无法用状态码确认；下面两条是按命名规律推断）：
  - `https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-awareness-motion`
  - `https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/multimodal-awareness-motion`

---

## §2 权限与配置

### 2.1 需要什么权限

| 接口 | 权限 | 授予方式 |
|---|---|---|
| `holdingHandChanged`（本需求） | `ohos.permission.DETECT_GESTURE` | `system_grant`（安装即授予，**不弹窗**） |
| `operatingHandChanged`（降级备胎） | `ohos.permission.ACTIVITY_MOTION` **或** `DETECT_GESTURE` | `ACTIVITY_MOTION` 是 `user_grant`（要 `requestPermissionsFromUser` 弹窗） |

证据链（全部可复核）：

1. `D:/Software/DevEco Studio/sdk/default/openharmony/ets/api/permissions.d.ts:2610` → `| 'ohos.permission.DETECT_GESTURE'`，其上方 `@since 20`。
2. `D:/Software/DevEco Studio/sdk/default/openharmony/toolchains/lib/PermissionDefinitions.json:6775`：
   ```json
   { "name": "ohos.permission.DETECT_GESTURE",
     "grantMode": "system_grant",
     "availableLevel": "normal",
     "availableType": "NORMAL",
     "since": 20,
     "provisionEnable": false,
     "deviceTypes": [ "general" ] }
   ```
   → `normal` 等级 + `system_grant` + `NORMAL` 类型 = **普通应用直接可用，只需 `module.json5` 声明，无需运行时授权弹窗，也无需 ACL 审批**。
3. 对照 `ACTIVITY_MOTION`（同文件 `:4513`）：`grantMode: user_grant`、`since 7` → 走它必须弹窗，用户可能拒绝。
4. `toolchains/lib/UnsgnedDebugProfileTemplate.json` 的 `acls.allowed-acls` 是空数组、文件内 `DETECT_GESTURE` 出现 0 次 → 不在 ACL 受限清单里。

### 2.2 `module.json5` 要加什么

文件：`app/entry/src/main/module.json5`（当前**没有** `requestPermissions` 键，`grep -n requestPermissions app/entry/src/main/module.json5` 无输出）。在 `"module": {` 内、`"abilities"` 之前加：

```json5
"requestPermissions": [
  { "name": "ohos.permission.DETECT_GESTURE" }
],
```

要点：
- system_grant 不需要 `reason` / `usedScene`（写了也无害，但 `reason` 必须指向 `$string:` 资源，否则编译报错）。
- 不需要 `abilityAccessCtrl.requestPermissionsFromUser`（全工程 `grep -rn "requestPermissionsFromUser\|abilityAccessCtrl" app/entry/src/main/ets` **零命中**，目前没有任何运行时授权代码）。
- 若为降级同时声明 `ACTIVITY_MOTION`，那一个**必须**配 `reason` + `usedScene`，并且真的会弹窗。

### 2.3 版本门槛

- `holdingHandChanged` 从 API 20 起；`app/build-profile.json5:22-23` 是 `targetSdkVersion 6.1.1(24)` / `compatibleSdkVersion 6.1.0(23)` → **无需改配置**。
- `compatibleSdkVersion 23` 表示装不到 API 22 及以下设备；真机是 API 26，没问题。

---

## §3 真机能不能用（★ 唯一不确定项，需一次真机探针）

### 3.1 已从设备侧拿到的只读事实

| 命令（已执行，只读） | 输出 | 说明 |
|---|---|---|
| `hdc -t 2NP0224A10015764 shell "param get const.ohos.apiversion"` | `26` | API 26 ≥ 20，接口存在 |
| `... "param get const.product.software.version"` | `HBN-AL00 7.0.0.111(SP10C00E111R5P2)` | HarmonyOS 7.0.0.111 |
| `... "hidumper -ls"` | 只有 `MultimodalInput`、`UserStatusAwarenessService`，**没有** Motion 相关 SA | 见下方「不能据此判定」 |
| `... "sa list"` | `/bin/sh: sa: inaccessible or not found` | 该 ROM 不给 shell 用 `sa` |
| `... "ls /system/etc"`、`ls /system/etc/security` | 空 / `Permission denied` | 拿不到 syscap 与权限定义文件 |
| `... "bm dump -n com.huawei.hmos.settings \| grep -ci DETECT_GESTURE"` | `0` | `bm dump` 可用，系统应用也没声明该权限（不能说明支持与否） |

**不能据此判定「不支持」**：`hidumper -ls` 只列出对 shell 暴露的 SA，华为侧多模态实现可能在 vendor 服务/厂商进程里（HBN-AL00 是华为零售机，不是 OpenHarmony 开发板）。

`hdc shell` 侧**没有**可靠判据 → 必须用应用侧探针。

### 3.2 判据表（探针结果怎么读）

| 现象 | 判定 | 后续动作 |
|---|---|---|
| `on()` 无异常，且 60 s 内（期间改变握姿）收到 ≥1 次回调 | **支持** | 做自动握持 |
| `on()` 抛 `801` | 机型不支持 | 走 §4 降级 D3 |
| `on()` 抛 `201` | 权限没生效（没声明/被拒） | 查 `module.json5`，仍失败走降级 |
| `on()` 抛 `31500001` / `31500002` | 服务异常 / 绑定失败 | 重试 1 次，仍失败走降级 |
| `on()` 无异常但 60 s 内 0 回调 | 接口在、传感器不上报（等于不可用） | 走降级（「只在部分机型开放」的典型表现） |

### 3.3 最小探针代码（10 行内，交给实现代理贴进 `EntryAbility.onWindowStageCreate` 或首页 `aboutToAppear`）

```ts
import { motion } from '@kit.MultimodalAwarenessKit';
import { BusinessError } from '@kit.BasicServicesKit';
// 探针：支持 → 打印 HH on ok + 回调值；不支持 → code 801；没权限 → 201
const hhCb = (s: motion.HoldingHandStatus): void => { console.info('HH_EVT=' + s); };
try { motion.on('holdingHandChanged', hhCb); console.info('HH on ok'); }
catch (e) { const err = e as BusinessError; console.error('HH on fail code=' + err.code); }
```

配套观测（只读）：

```bash
HDC="/d/Software/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe"
"$HDC" -t 2NP0224A10015764 hilog | grep -E "HH_EVT|HH on"
```

跑的时候**必须**在 60 s 内做 4 个动作：左手单手握持 → 右手单手握持 → 双手握持 → 平放桌面；每次动作后 3–5 s 看日志。

### 3.4 需要同时观察的第二个量（决定 UX）

- **回调延迟**：从改变握姿到 `HH_EVT` 的间隔。若 > 800 ms，自动翻转会显得迟钝 → 加 300 ms 去抖 + 只在稳定时切换。
- **抖动**：同一握姿下是否反复上报左右手。若抖，service 里必须「连续 N 次同值才生效」。

---

## §4 降级路径与推荐顺序

| # | 方案 | 可行性 | 成本 | 缺点 |
|---|---|---|---|---|
| D1 | `motion.on('holdingHandChanged')` 自动 | 官方支持（§1），待机型验证 | 低（1 个 service + 3 处读值） | 无 getter，需等事件 |
| D2 | `motion.on('operatingHandChanged')` 当兜底 | 官方支持（API 15），语义是「哪只手在摸屏」 | 中（多一个订阅 + 可能要弹 `ACTIVITY_MOTION`） | 只在触摸时更新；误报比握持手多 |
| D3 | 记住用户最后一次**手动**选择（现有 v0.30.6 行为） | 已实现 | 0 | 不是「自动」，但永不失效 |
| D4 | 跟随系统「单手模式」 | **不可行**（§1.5：SDK 无任何 API） | — | — |
| D5 | 陀螺仪 / 加速度推断左右手 | 不可行 | 高 | 无法可靠区分、常驻采样耗电、误判会让按钮自己乱跳 |

**推荐顺序（也是实现顺序）**：

1. **D1 主路径** — `holdingHandChanged`：
   - `LEFT_HAND_HELD(1)` → `fabLeft = true`
   - `RIGHT_HAND_HELD(2)` → `fabLeft = false`
   - `BOTH_HANDS_HELD(3)` / `NOT_HELD(0)` / `UNKNOWN_STATUS(16)` → **保持当前值**（不要重置，否则手机一放下按钮就跳）
   - 去抖：同值连续 2 次或稳定 300 ms 后再落状态
2. **D2 兜底（可选，默认关）** — 仅当 D1 抛 `801` 或 60 s 无事件时才尝试 `operatingHandChanged`；它是 `user_grant`，弹窗成本高，**不要一上来就申请**（用户会为一个按钮位置被要求授权而困惑）。
3. **D3 最终兜底** — D1/D2 都不可用 → 完全退回现有手动二选一（`fab_side` preferences，默认 `right`），设置项文案注明「本机不支持自动识别」。
4. D4 / D5 **不要做**。

**关键设计约束（来自 §1.4）**：因为没有同步 getter，`fabLeft` 初值必须来自 preferences，`on()` 只能「纠正」不能「初始化」；否则冷启动首帧会先错再跳。

---

## §5 代码改动点清单（文件:行）

现状：v0.30.6 已是「手动」版本 —— `FAB_SIDE_KEY = 'fabSide'`，值 `'left' | 'right'`，设置页二选一，首页 FAB 与多选垃圾桶共用 `fabMargin()` / `fabAlign()`。

| # | 文件:行 | 现状 | 改自动握持要动什么 |
|---|---|---|---|
| 1 | `app/entry/src/main/module.json5`（无 `requestPermissions` 键） | 未声明权限 | 加 `"requestPermissions": [{ "name": "ohos.permission.DETECT_GESTURE" }]` |
| 2 | `app/entry/src/main/ets/services/debugService.ets:269` | `export const FAB_SIDE_KEY = 'fabSide';` | 增 `'auto'` 取值（注释 `:272-276` 已为此留口子）；**不要改键名**，否则老用户的 `fab_side` 作废 |
| 3 | `app/entry/src/main/ets/services/debugService.ets:277-283` | `loadFabSide`：`:280` `return (prefs.getSync(KEY_FAB_SIDE, 'right') as string) === 'left' ? 'left' : 'right';` | **必须先改**：任何非 `'left'` 都被压成 `'right'`，`'auto'` 会被静默吃掉 |
| 4 | `app/entry/src/main/ets/services/debugService.ets:286-291` | `saveFabSide`：`:289` `side === 'left' ? 'left' : 'right'` | 同上，允许写入 `'auto'` |
| 5 | 新文件 `app/entry/src/main/ets/services/holdingHand.ets` | 不存在 | 单例 service：`start()/stop()`、`on`/`off`、去抖、`801/201` 降级、把结果写 `AppStorage(FAB_SIDE_KEY)` |
| 6 | `app/entry/src/main/ets/entryability/EntryAbility.ets:97` | `AppStorage.setOrCreate<string>(FAB_SIDE_KEY, loadFabSide(this.context));` | 这里只回填持久化值；`start()` 放 `onWindowStageCreate` |
| 7 | `app/entry/src/main/ets/pages/S1Home.ets:187` | `@Local fabLeft: boolean = false;` | 接收自动结果 |
| 8 | `app/entry/src/main/ets/pages/S1Home.ets:248-253` | `refreshFabSide()`：`:250` 读 `AppStorage`，`:251` `this.fabLeft = side === 'left';` | 要读「解析后的结果」而不是 `'auto'` 本身 |
| 9 | `app/entry/src/main/ets/pages/S1Home.ets:818-821` | `fabMargin(): Margin { return this.fabLeft ? { left: SPACE.pageH } : { right: SPACE.pageH }; }` | 逻辑正确，**不用改**（只要 `fabLeft` 被自动更新） |
| 10 | `app/entry/src/main/ets/pages/S1Home.ets:823-825` | `fabAlign()` → `Start/End` | 不用改 |
| 11 | `app/entry/src/main/ets/pages/S1Home.ets:1296-1311` | 多选垃圾桶 `Row`，`:1301 .justifyContent(this.fabAlign())` | 不用改（吃 `fabLeft`） |
| 12 | `app/entry/src/main/ets/pages/S1Home.ets:1314-1321` | 导入 FAB `Row`，`:1319 .justifyContent(this.fabAlign())` | 不用改 |
| 13 | `app/entry/src/main/ets/pages/S1Home.ets:316-360` | 顶栏 `titleMenu()`（选择/全选/取消）是 HdsNavigation 菜单位（固定右侧） | **无法镜像**：SDK 不提供菜单位置控制 → 左手模式下这颗不动（写进已知限制） |
| 14 | `app/entry/src/main/ets/pages/S7Market.ets:146-153` | `aboutToAppear()` 里没有 `fabLeft`（该页根本没这个字段） | 加 `@Local fabLeft` 并从 `AppStorage` 读 |
| 15 | `app/entry/src/main/ets/pages/S7Market.ets:617` | `.justifyContent(FlexAlign.End)` | 改成 `this.fabLeft ? FlexAlign.Start : FlexAlign.End` |
| 16 | `app/entry/src/main/ets/pages/S7Market.ets:619` | `.padding({ top: glassBarInset(), right: SPACE.pageH })` | 左手时改 `left: SPACE.pageH`（`right` 置 0） |
| 17 | `app/entry/src/main/ets/pages/S7Market.ets:632` | `.padding({ left: SPACE.pageH, right: CAPSULE_W + SPACE.pageH + SPACE.s })` | 镜像成 `left: CAPSULE_W + SPACE.pageH + SPACE.s`，否则说明文字被胶囊压住 |
| 18 | `app/entry/src/main/ets/pages/S7Market.ets:678-693` | `titleMenu()`（「配置」圆钮），挂在 `:1172` | 同 #13，HdsNavigation 菜单位固定，不镜像 |
| 19 | `app/entry/src/main/ets/pages/S7Market.ets:59-71`、`:563-566`、`:589-600` | 常量 `SEG_W=62 / SEG_H=28 / SEG_PAD=6 / CAPSULE_W / CAPSULE_H` 与 `segCapsule()` | 不用改（尺寸与朝向无关） |
| 20 | `app/entry/src/main/ets/pages/S6Settings.ets:98-99` | `@Local fabLeft` / `@Local fabSideOpen` | 三态化（自动 / 左手 / 右手） |
| 21 | `app/entry/src/main/ets/pages/S6Settings.ets:160-162` | `:161 this.fabLeft = storedSide === 'left';` | 读三态；`'auto'` 时展示自动识别结果 |
| 22 | `app/entry/src/main/ets/pages/S6Settings.ets:316-325` | `chooseFabSide(left: boolean)` | 改签名 `chooseFabSide(side: 'auto'\|'left'\|'right')`，并 `holdingHand.start()/stop()` |
| 23 | `app/entry/src/main/ets/pages/S6Settings.ets:328-395` | `fabSideSheet()` 只有两项 | 加第三行「自动（跟随握持手）」；不支持时给旁注 |
| 24 | `app/entry/src/main/ets/pages/S6Settings.ets:594-604` | 设置行 `title: '握持方式'`，`:596-597` 的 `sub`/`value` 文案 | `value` 三态：自动 / 左手 / 右手 |
| 25 | `app/entry/src/main/ets/pages/S6Settings.ets:894-900` | `.bindSheet(this.fabSideOpen, this.fabSideSheet(), …)` | 不用改 |

> 说明：`fabMargin()` / `fabAlign()` 的抽象（v0.30.6）已经做对了，**自动握持的主要工作量不在 UI，而在 service + 三态持久化**（#2–#6）。市场三段胶囊是唯一需要真改布局的地方（#15–#17）。

---

## §6 未证实项（区分「查证」与「推断」）

**已查证（有文件 / 命令输出为证）**
- `motion.on('holdingHandChanged')` / `off` 的签名、`@since 20`、权限 `DETECT_GESTURE`、syscap —— `d.ts:168,185`。
- **不存在** `getRecentHoldingHand()` / `getHoldingHand()` —— 全 SDK grep 只有 4 个命中文件，2 个 d.ts 里只有 `on`/`off`。
- `DETECT_GESTURE` 是 `system_grant` + `normal` + `NORMAL` —— `PermissionDefinitions.json:6775`。
- SDK 24 / target 24 / compatible 23 / 真机 API 26，都 ≥ 20。
- SDK 内没有「握持手 / 单手模式」的其它入口（sensor、accessibility、display、deviceStatus、userStatus 全查过）。

**推断（未在真机运行验证）**
- 本机（HBN-AL00 / 7.0.0.111）**是否真的会上报** `holdingHandChanged`：`hidumper -ls` 没看到 Motion 相关 SA，但不能证伪（华为 vendor 服务不对 shell 暴露）。**必须由 §3.3 探针定论**。
- 华为侧是否额外要求「受限权限」审批：SDK 权限定义说是普通权限，但零售机实际策略以安装/调用结果为准（若安装报 `9568289` 类错误即另有门槛）。
- 回调时延、稳定性、后台/锁屏是否继续上报、是否需要亮屏：文档未写，需实测（§3.4）。
- §1.6 第二条华为文档 URL 只是按命名规律推断，未取得页面内容。
- `BOTH_HANDS_HELD` 时「保持当前值」是**产品选择**，不是 API 规定。

---

## 15 行摘要

1. 官方接口是 `motion.on('holdingHandChanged', cb)`，`@since 20`，权限 `ohos.permission.DETECT_GESTURE`（`ets/api/@ohos.multimodalAwareness.motion.d.ts:168`）。
2. 退订是 `motion.off('holdingHandChanged', cb?)`，同权限同版本（同文件 `:185`）。
3. 枚举 `HoldingHandStatus`：`NOT_HELD=0 / LEFT_HAND_HELD=1 / RIGHT_HAND_HELD=2 / BOTH_HANDS_HELD=3 / UNKNOWN_STATUS=16`（`d.ts:65-99`，UNKNOWN 是 16）。
4. **没有** `getRecentHoldingHand()`；`motion` 里唯一 getter 是 `getRecentOperatingHandStatus()`（`d.ts:151`，属「触控操作手」）。
5. 因此冷启动必须先读持久化值、再由事件纠正，否则首帧摆错侧（根因就是 `:151` 与 `:168` 的不对称）。
6. `DETECT_GESTURE` = `system_grant` + `availableLevel: normal`（`toolchains/lib/PermissionDefinitions.json:6775`）→ 只声明、不弹窗。
7. `app/entry/src/main/module.json5` 目前没有任何 `requestPermissions`，需新增一条。
8. 降级备胎 `operatingHandChanged`（`d.ts:119`）可用，但要 `ACTIVITY_MOTION`（`user_grant`，`PermissionDefinitions.json:4513`）会弹窗，不建议默认开。
9. SDK 无「单手模式」API（accessibility / sensor / display 全量 grep 零命中）→ 该降级不可行。
10. 陀螺仪推断左右手不可行（`@ohos.sensor` 无 grip/hold 接口，误判会让按钮乱跳）。
11. 真机 `HBN-AL00` / `7.0.0.111` / `api 26` 版本够；但 `hidumper -ls` 未见 Motion 服务、`sa list` 不可用 → **支持与否只能靠探针**。
12. 探针判据：`801`=不支持、`201`=权限、无异常且 60 s 内有 `HH_EVT`=支持（代码见 §3.3）。
13. UI 抽象已就绪：`S1Home.ets:818 fabMargin()` / `:823 fabAlign()`，FAB 与垃圾桶共用，自动握持**不用改这两个函数**。
14. 真正要改的是三态持久化：`debugService.ets:280` 与 `:289` 会把 `'auto'` 静默压成 `'right'`，必须先修。
15. 市场胶囊要真改布局：`S7Market.ets:617`（`FlexAlign.End`）、`:619`（`right: SPACE.pageH`）、`:632`（说明文字右侧让位）；HdsNavigation 菜单钮（`S1Home.ets:317`、`S7Market.ets:678`）位置不可镜像，属已知限制。
