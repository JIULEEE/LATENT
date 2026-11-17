# 门禁口径修复报告（LATENT v0.34.0 / 3400）

> 范围：只修两条**口径/同步** FAIL，不改业务逻辑、页面布局、引擎源码，不升版本号。
> 产物：`engine-ohos/dist/LATENT-v0.34.0-arm64-sign.hap`（27,185,772 B）。
> 原始日志：`qa_tmp/gate-fix/build.log`、`qa_tmp/gate-fix/verify-release.log`、
> `qa_tmp/gate-fix/arkts-tests.log`；脚本 diff：`qa_tmp/gate-fix/verify-release.diff`。

---

## §1 A. 权限口径：零权限 → 最小权限白名单

### 1.1 `engine-ohos/scripts/verify-release.sh`（3.6 节）

旧口径：`requestPermissions == 0`，且 module.json 里出现任何 `ohos.permission` 字样即 FAIL。
新口径：**白名单**只允许两项，出现第三项仍 FAIL；逐项打印授权级别与 `reason`。

关键实现（详见 diff）：

- 解析 `module.json` 的 `requestPermissions`，输出 `P<TAB>name<TAB>reason`；
  同时用 `re.findall(r'ohos\.permission\.[A-Za-z_]+')` 扫整份 `module.json`，输出 `T<TAB>token`，
  防止权限字样出现在 `requestPermissions` 之外。
- `reason` 若为 `$string:xxx`，从
  `app/entry/src/main/resources/base/element/string.json` 解析出中文一起打印；
  缺 `reason` 判 FAIL。
- 白名单分支：

```bash
case "${_name}" in
  ohos.permission.VIBRATE)
    ok "权限 ${_name}：system_grant / normal（触感反馈，安装即授予，无弹窗）" ;;
  ohos.permission.DETECT_GESTURE)
    ok "权限 ${_name}：system_grant / normal（自动握持检测，安装即授予，无弹窗）" ;;
  *)
    bad "白名单之外的权限 ${_name}（见 doc/06-上架材料/06-零权限与ACL核验.md）" ;;
esac
```

- `profile` 的 `allowed-acls == 0` 断言**保持不变**（两项都是 system_grant/normal，不需要 ACL）。
- 源码侧 `requestPermissionsFromUser` 断言保持不变；顺带修了 `APP_ETS` 路径：
  `${ROOT}/../app/...` → `${ROOT}/app/...`。旧路径指向仓库外，目录不存在时该检查会**静默通过**（空洞 PASS）。

### 1.2 新输出（`verify-release.sh`，签名 HAP）

```
  ok   权限 ohos.permission.DETECT_GESTURE：system_grant / normal（自动握持检测，安装即授予，无弹窗）
       reason: $string:permission_reason_detect_gesture（自动握持检测：横置手机时自动进入拍摄界面，仅在本机识别姿态，不采集或上传任何数据。）
  ok   权限 ohos.permission.VIBRATE：system_grant / normal（触感反馈，安装即授予，无弹窗）
       reason: $string:permission_reason_vibrate（用于快门与参数调节的触感反馈；可在系统设置中关闭，不涉及任何个人数据。）
       requestPermissions 2 项（白名单上限 2 项，逐项见上）
  ok   源码无运行期权限申请
...
RESULT: PASS
```

### 1.3 `module.json5` 与 `reason` 资源

两项权限都补了 `reason`（此前只有 `name`）：

```json5
{ "name": "ohos.permission.DETECT_GESTURE", "reason": "$string:permission_reason_detect_gesture" },
{ "name": "ohos.permission.VIBRATE",        "reason": "$string:permission_reason_vibrate" }
```

`reason` 按 SDK schema 必须是 `$string:` 资源（`toolchains/modulecheck/module.json` 的正则
`^[$]string:[0-9a-zA-Z_.]+`），因此新增两个字符串资源
`app/entry/src/main/resources/base/element/string.json`：`permission_reason_detect_gesture` /
`permission_reason_vibrate`。打包后 HAP 内 `module.json` 回读为：

```
{'reason': '$string:permission_reason_detect_gesture', 'reasonId': 16777227, 'name': 'ohos.permission.DETECT_GESTURE'}
{'reason': '$string:permission_reason_vibrate', 'reasonId': 16777228, 'name': 'ohos.permission.VIBRATE'}
```

### 1.4 白名单负例（静态判断依据，未改 `module.json5`）

若加入 `ohos.permission.INTERNET`：

1. `requestPermissions` 循环会命中 `case` 的 `*)` 分支 → `FAIL 白名单之外的权限 ohos.permission.INTERNET`；
2. 整份 `module.json` 的 token 扫描会再报 → `FAIL module.json 出现白名单外的权限字样 ohos.permission.INTERNET`；
3. `fail` 计数 +2，末行变 `RESULT: 2 FAIL`，`exit 1`。

`INTERNET` 是 `user_grant`（运行期需 `requestPermissionsFromUser`），还会让人工检查的第 3.7 步
（源码无运行期权限申请）与文档口径同时失效；因此脚本挡它是对的，不应临时放行。

### 1.5 文档同步

- `doc/06-上架材料/06-零权限与ACL核验.md`：标题改为「**最小权限与 ACL 核验**」；结论、三层层级表、
  权限明细表、审核话术、自动核验期望输出、加权限模板全部改为 2 项白名单口径，并写明
  「system_grant/normal ⇒ 安装即授予、无弹窗、不需要 ACL」。
- `doc/05-开发文档/42-离线回归与发货检查.md`：§2 检查表从 6 类扩为 7 类，新增权限白名单行 +
  口径说明；§2.16 第 3 行预期输出补「2 项白名单权限」。

---

## §2 B. 市场数据同步（以代码事实为准）

真源判定：`gen-market-data.py` 由 `design/10-材料市场-数据.json` 生成
`app/entry/src/main/ets/model/marketData.ets`，所以**只改 JSON**，再生成 `.ets`。

改动（`design/10-材料市场-数据.json`）：

- 21 支胶片 `available: false → true`：
  `kodak_portra_800`、`kodak_ultramax_400`、`kodak_verita_200d`、`fujifilm_c200`、`fujifilm_xtra_400`、
  `fujifilm_pro_400h`、`kodak_portra_800_push1`、`kodak_portra_800_push2`、`ilford_hp5_plus_400`、
  `kodak_tmax_100`、`fujifilm_neopan_acros_100_ii`、`kodak_ektachrome_100`、`kodak_kodachrome_64`、
  `fujifilm_velvia_100`、`fujifilm_provia_100f`、`kodak_vision3_50d`、`kodak_vision3_250d`、
  `kodak_vision3_200t`、`kodak_vision3_500t`、`kodak_2383`、`kodak_2393`。
- 同时删除这 21 条 `desc` 末尾的「v1.1 开放。」/「v1.2 开放。」（与 `materials.ets` 的
  `available: true` 一致；不再显示「未开放」）。
- 相纸按代码核对：`MVP_PAPERS` 3 支 `available: true`、`OTHER_PAPERS` 4 支 `available: false`
  且 `reason: 'v1.1 开放'` —— JSON 原本就一致，**未改**（4 条相纸仍保留「v1.1 开放」）。
- 边框 10 条无 `available` 字段，id 集合一致，未改。

核对结果（脚本解析 `materials.ets` 与 JSON 逐条比对）：

```
films code 27 json 27 diffs []
papers code 7 json 7 diffs []
films available code/json: 27 27
marketData.ets available true: 30 false: 4   # 27 胶片 + 3 相纸；4 未开放相纸
```

生成与门禁：

```
$ python engine-ohos/scripts/gen-market-data.py
wrote app\entry\src\main\ets\model\marketData.ets (27 films / 7 papers / 10 frames)

$ python engine-ohos/scripts/gen-market-data.py --check
RESULT: PASS（marketData.ets 与设计稿 JSON 同步）

$ python engine-ohos/scripts/check-market-data.py .
films: 数据 27 / 代码 27
papers: 数据 7 / 代码 7
frames: 数据 10 / 代码 10
RESULT: PASS（市场文案与材料表逐条对齐）
```

`marketData.ets` 是生成物，未手改；文件头保留「不要手改」提示。

---

## §3 重新构建与回读

因为 `.ets` 变了（`marketData.ets` 重新生成），按 B4 重新出包：

```
$ bash engine-ohos/scripts/build-hap.sh --app
CompileArkTS        5 s 663 ms
PackageHap            468 ms
SignHap             2 s 281 ms
BUILD SUCCESSFUL in 13 s 300 ms
verify-app success
```

| 文件 | 大小 (B) | sha256 |
|---|---|---|
| `engine-ohos/dist/LATENT-v0.34.0-arm64-sign.hap` | **27,185,772** | `ac84f8f30df7a1a8cbe9265fd267993f3fb3429a2341ecb8a6e5e1df7e7c0c2e` |
| `engine-ohos/dist/LATENT-v0.34.0-arm64-unsigned.hap` | 27,067,248 | `95fbccf36f83e391fd47b9c04b4deb7b528d99963c1e0b0ca6d8b954792eaec7` |

对比修复前（`doc/05-开发文档/93-v0.34.0-发布门禁.md` §2）：签名包 27,185,597 B →
27,185,772 B（**+175 B**，`reason`/`reasonId` 与资源字符串）；未签名包 27,066,930 →
27,067,248（+318 B）。

`modules.abc` 回读（从签名 HAP 解出，**1,721,192 B**；修复前 1,721,364 B，−172 B，
与 21 条胶片描述各删约 8 字节一致）：

| 关键词 | 命中 |
|---|---|
| `Portra 800` | 5 |
| `Vision3 500T` | 2 |
| `Kodachrome 64` | 1 |
| `T-Max 100` | 1 |
| `HP5 Plus 400` | 1 |

命令：`unzip -o -q <hap> 'ets/modules.abc' 'module.json' -d qa_tmp/gate-fix/readback` +
`grep -a -o '<keyword>' .../ets/modules.abc | wc -l`。新开放胶片名已真实进包，不是「改了没编」。

---

## §4 门禁复跑

| # | 命令 | 结果 |
|---|---|---|
| 1 | `bash engine-ohos/scripts/verify-release.sh engine-ohos/dist/LATENT-v0.34.0-arm64-sign.hap` | **RESULT: PASS**，打印 2 项权限 + reason，`acls=0 项`，`exit 0` |
| 2 | `python engine-ohos/scripts/gen-market-data.py --check` | `RESULT: PASS（marketData.ets 与设计稿 JSON 同步）`，`exit 0` |
| 3 | `python engine-ohos/scripts/check-market-data.py .` | `films 27/27 · papers 7/7 · frames 10/10 · RESULT: PASS`，`exit 0` |
| 4 | `bash engine-ohos/tests/arkts/run.sh` | 末行 `PASS 29/29`，`exit 0`（所有套件通过） |
| 5 | `python engine-ohos/scripts/check-invisibles.py .` | `没有不可见字符`，`exit 0` |
| 6 | `python engine-ohos/scripts/check-fr-table.py` | `检查 102 个引用，问题 0 个`，`exit 0` |

`verify-release.sh` 完整 PASS 还包含：SPIR-V 44 个、profiles 34、字体 5、blob 9,450,196 B、
versionName 0.34.0 / versionCode 3400、bundleName `com.latentfilm.app`、arm64、4 个引擎符号、
封面图 27/27 + 7/7 + 10、rawfile 无匹配 0、不可见字符 0、FR 表 0 问题、签名验签通过。
`profile type=debug`（DevEco 自动签名），因此未用 `--submit`（提审模式会要求 release profile，
签名流程不在本次允许改动范围内）。

---

## §5 未验证 / 不在本次范围

- **真机未验**：`hdc list targets` 未参与；触感是否真的振、握持检测在真机上的行为、以及新开放
  21 支胶片在 UI 中的可选/可出图，均**未装机验证**。
- **提审未跑**：本轮 profile 是 debug，未跑 `verify-release.sh --submit`，也未重新生成 release
  profile；`acls=0` 由 debug profile 回读确认。
- **白名单负例是静态推理**：按验收要求没有真改 `module.json5` 做 `INTERNET` 实验；依据是 §1.4 的
  两处 `case`/token 扫描分支。
- **设计稿未重新渲染**：`design/10-材料市场-高保真稿/index.html` 读同一份 JSON，数据已同步，
  但未在浏览器里逐条点开核对。
- **相纸仍 4 支未开放**：这是代码事实（`OTHER_PAPERS.available = false`），不是漏改。
- `doc/05-开发文档/93-v0.34.0-发布门禁.md` 保留为**修复前**的门禁记录，未改写其「不可签收」结论；
  本报告是其修复后的对照。
- 未新增/修改任何业务逻辑、页面布局、引擎源码；版本仍 `0.34.0` / `3400`。

---

## 摘要（末 10 行）

1. `verify-release.sh` 3.6 节从「零权限」改为 2 项白名单（VIBRATE / DETECT_GESTURE），白名单外 FAIL。
2. 脚本逐项打印授权级别与解析后的 `reason`；profile `acls` 必须为 0 的断言保持不变。
3. 顺带修复 `APP_ETS` 路径少一级导致的源码权限检查空洞 PASS（`${ROOT}/../app` → `${ROOT}/app`）。
4. `module.json5` 两项权限补 `reason`，新增 `permission_reason_*` 字符串资源，打包回读含 `reasonId`。
5. `design/10-材料市场-数据.json` 21 支胶片 `available` 改为 true 并删「v1.1/v1.2 开放」尾句。
6. 重新生成 `marketData.ets`；`gen-market-data.py --check` 与 `check-market-data.py` 均 PASS。
7. 重新构建：签名 HAP 27,185,772 B / sha256 `ac84f8f3…7c0c2e`，`modules.abc` 1,721,192 B。
8. `modules.abc` 回读到 Portra 800 / Vision3 500T / Kodachrome 64 / T-Max 100 / HP5 Plus 400。
9. `verify-release.sh` 现为 `RESULT: PASS`（2 项权限说明齐全，acls=0），arkts/invisibles/FR 表全绿。
10. 真机行为、`--submit` 提审模式、INTERNET 负例实跑均未验证；业务逻辑与版本号未动。
