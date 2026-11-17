# 06 · 最小权限与 ACL 核验（提审自证材料）

> 适用版本：`com.latentfilm.app` 0.34.0（`versionCode 3400`）
> 结论先行：**本应用只声明 2 项普通权限 —— `ohos.permission.VIBRATE`（触感反馈）与 `ohos.permission.DETECT_GESTURE`（自动握持检测）。**
> 两者都是 `system_grant` + `normal`，安装即授予、**没有运行时弹窗**，也**不在 ACL 清单**里；profile 的 `allowed-acls` 仍为 **0 条**。
> 除此之外的系统能力（相册读写、相机、网络、定位、麦克风等）依旧**一项不申请**：所有需要系统托管的入口都走系统选择器 / 安全控件。

---

## 1. 三个层级，别混

| 层 | 位置 | 本应用状态 |
|---|---|---|
| 权限声明 | `app/entry/src/main/module.json5` 的 `module.requestPermissions` | **2 项**（见下表，均带 `reason`） |
| 权限等级 APL | 由 AGC Profile 的 `bundle-info.apl` 决定 | `normal`（未申请提升） |
| ACL（受限权限白名单） | AGC Profile 的 `acls.allowed-acls`（由 AGC 签发，不能手改） | **空**（0 条） |

### 1.1 声明的两项权限

| 权限 | 用途 | 授权级别 / 来源 | 运行期弹窗 | ACL |
|---|---|---|---|---|
| `ohos.permission.VIBRATE` | 快门与参数调节的触感反馈（`@ohos.vibrator` 的 `@permission` 标注要求声明） | `system_grant` / `normal`（`toolchains/lib/PermissionDefinitions.json`） | 无（安装即授予） | 不需要 |
| `ohos.permission.DETECT_GESTURE` | `motion.on('holdingHandChanged')` 自动握持检测（v0.30.7） | `system_grant` / `normal`（同上） | 无（安装即授予） | 不需要 |

- 两项的 `reason` 都写在 `module.json5`，分别指向 `$string:permission_reason_vibrate` 与
  `$string:permission_reason_detect_gesture`（中文文案在
  `app/entry/src/main/resources/base/element/string.json`）。
- 因为都是 `system_grant`，**源码里不调用 `requestPermissionsFromUser`**：声明完由系统在安装时授予。
- 因为都是 `normal` 且非受限权限，**AGC 侧不需要「APP ID 权限」申请，profile 里也不需要 acls**。
- 白名单只允许这两项；出现第三项（例如 `ohos.permission.INTERNET`）时
  `verify-release.sh` 直接 FAIL，必须先改脚本、本文件与 `02-权限说明.md`。

> 报错对照：`9568289 install failed due to grant request permissions failed` = 声明的权限高于 APL 且 profile 里没有对应 ACL。
> 本应用两项都是 `normal`，不会踩到；一旦有人加受限权限又忘了 acls，这条门禁会先红。

## 2. 为什么这两项之外「不声明」也能读写相册

| 功能 | 走的通道 | 为什么不需权限 |
|---|---|---|
| 导入照片 | `PhotoViewPicker`（`@kit.MediaLibraryKit`） | 系统选择器托管，只把用户勾选的 URI 交给应用 |
| 长按导入 RAW/DNG | `DocumentViewPicker` + `fileSuffixFilters` | 同上，文件选择器托管 |
| 保存到相册 | `SaveButton` 安全控件 + `photoAccessHelper.createAsset` | 安全控件的点击本身携带**一次性临时授权**，窗口只覆盖那一次点击 |
| 从图库分享进来 / 打开方式 | `skills: sendData / viewData`（`general.image` 等） | 系统把已授权文件交给应用 |
| 分享成片 | `ShareController`（`@kit.ShareKit`） | 系统面板代发 |
| 应用自己的文件 | `context.filesDir / cacheDir` | 沙箱内读写不需要权限 |
| 计算 | 本机 GPU（Vulkan compute） | 无网络、无账号、无云 |

因此 `WRITE_IMAGEVIDEO / READ_IMAGEVIDEO / READ_MEDIA / INTERNET / CAMERA / LOCATION / MICROPHONE / READ_PASTEBOARD` 全部**不申请**。
`VIBRATE` 与 `DETECT_GESTURE` 是仅有的两项例外，且都不接触用户数据。

## 3. 审核问询可直接引用的两句话

> 应用仅申请两项普通权限：`ohos.permission.VIBRATE` 用于操作触感反馈、`ohos.permission.DETECT_GESTURE` 用于自动握持检测。两者均为 system_grant / normal，安装即授予、无运行时弹窗，也不涉及用户数据；照片仅在用户通过系统选择器主动选择后读入应用沙箱，保存到相册使用系统 `SaveButton` 安全控件的一次性临时授权，不申请 `WRITE_IMAGEVIDEO`。

> 应用无 `ohos.permission.INTERNET`，不存在任何数据出境路径；全部图像计算在本机 GPU 完成。

## 4. 自动核验（每次出包都跑）

```bash
# 提审模式：profile 必须是 release 类型、bundle 必须匹配、acls 必须 0 条
bash engine-ohos/scripts/verify-release.sh <hap> --submit
```

期望输出里这几行必须是 `ok`（顺序与 `module.json5` 一致）：

```
  ok   权限 ohos.permission.DETECT_GESTURE：system_grant / normal（自动握持检测，安装即授予，无弹窗）
       reason: $string:permission_reason_detect_gesture（自动握持检测：横置手机时自动进入拍摄界面，仅在本机识别姿态，不采集或上传任何数据。）
  ok   权限 ohos.permission.VIBRATE：system_grant / normal（触感反馈，安装即授予，无弹窗）
       reason: $string:permission_reason_vibrate（用于快门与参数调节的触感反馈；可在系统设置中关闭，不涉及任何个人数据。）
       requestPermissions 2 项（白名单上限 2 项，逐项见上）
  ok   源码无运行期权限申请
       profile type=release bundle=com.latentfilm.app acls=0 项
  ok   profile 类型 release
```

出现白名单之外的权限（例如 `ohos.permission.INTERNET`）会变成：

```
  FAIL 白名单之外的权限 ohos.permission.INTERNET（见 doc/06-上架材料/06-零权限与ACL核验.md）
  FAIL module.json 出现白名单外的权限字样 ohos.permission.INTERNET
```

**先按下一节判断是不是必须加**，不要直接改脚本放行。

手工复核（不依赖脚本）：

```bash
# 1) 清单里到底声明了什么（期望：2 项，均带 reason）
unzip -p <hap> module.json | python -c "import json,sys;[print(p['name'], p.get('reason')) for p in json.load(sys.stdin)['module'].get('requestPermissions') or []]"

# 2) 源码里有没有绕过清单的运行期申请（期望：无输出）
grep -rn "requestPermissionsFromUser\|abilityAccessCtrl.createAtManager" app/entry/src/main/ets

# 3) 提交包里的 profile 有没有偷偷带 ACL（期望：acls=0 / 无该字段）
java -jar "$OHOS_SDK_HOME/toolchains/lib/hap-sign-tool.jar" verify-app \
  -inFile <hap> -outCertChain /tmp/c.cer -outProfile /tmp/p.p7b
java -jar "$OHOS_SDK_HOME/toolchains/lib/hap-sign-tool.jar" verify-profile \
  -inFile /tmp/p.p7b -outFile /tmp/p.json && grep -o '"type": *"[a-z]*"' /tmp/p.json
```

## 5. 万一将来真的要加权限（照抄模板）

**先判断能不能不加**：鸿蒙的系统选择器 / `SaveButton` / `ShareController` 已经覆盖了「读写任选图片」「存一张图」「分享」这三类诉求，加权限只会增加审核成本。

确实要加时，四处必须同步，缺一处就是「装得上但运行时报 201」或「提审被拒」：

1. 声明（`module.json5`，`reason` 必须是 `$string:` 资源，市场会展示这段文案）：

```json5
"requestPermissions": [
  {
    "name": "ohos.permission.EXAMPLE",
    "reason": "$string:reason_example",
    "usedScene": { "abilities": ["EntryAbility"], "when": "inuse" }
  }
]
```

2. 字符串资源（`resources/base/element/string.json`）：`reason` 指向的 `reason_example` 必须存在，否则打包报错。

3. 若是**受限权限**（如 `ohos.permission.READ_IMAGEVIDEO` 之外的敏感项）：
   AGC →「APP ID 管理 → 权限管理」提交使用场景申请 → 审批通过后，AGC 生成/更新 Profile 时会自动写入：

```json
"acls": { "allowed-acls": ["ohos.permission.EXAMPLE"] }
```

   这段 JSON 只能由 AGC 产出，**手改 `.p7b` 会导致验签失败**。重新下载 `app/signing/latent-release.p7b` 覆盖即可。

4. 运行期申请（只有 `user_grant` 类需要）：`abilityAccessCtrl.createAtManager().requestPermissionsFromUser()`，
   并且必须处理「拒绝」分支，不能静默失败。

做完再跑 `verify-release.sh --submit`：新权限不在白名单里会 **FAIL**，
此时**不要**直接改脚本放行，而是把这个文档的结论段改成「申请 X 权限，理由 Y，ACL 已批准」，同步
`02-权限说明.md`、`01-隐私政策.md`、市场表单的「系统能力」勾选，再在
`engine-ohos/scripts/verify-release.sh` 的 3.6 节把该权限加入白名单并写清授权级别。

## 6. 与其它材料的关系

- `02-权限说明.md`：逐功能对照表（审核用话术）
- `01-隐私政策.md`：无网络权限 ⇒ 无数据出境章节的依据
- `05-发布证书与签名流程.md`：PROFILE 从哪来、为什么 `acls` 必须空
- 检查清单：`04-上架检查清单.md` A 区「权限声明」行
