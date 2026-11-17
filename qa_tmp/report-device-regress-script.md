# 真机回归自动化脚本 · 交付报告

- 日期：2026-11-09
- 交付物：
  - `engine-ohos/scripts/device-regression.sh`（新建，`bash -n` 通过）
  - `doc/05-开发文档/154-真机回归一页纸.md`（新建，52 条人工勾选）
  - 本报告
- 未改动：`app/**`、`doc/00-项目总览与路线图.md`、`doc/05-开发文档/45-FR实现对照表.md`
- 环境：Windows Git Bash，`hdc` = `D:/Software/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe`；脚本内已对 hdc 调用加 `MSYS2_ARG_CONV_EXCL="*" MSYS_NO_PATHCONV=1`。
- 真机状态：当前 `hdc list targets` 只有 `127.0.0.1:5555`（模拟器），**自动链路未在真机实跑**；拒绝分支已实测。

## 1. 脚本能力边界

### 能自动验（脚本 PASS/FAIL 有硬证据）

| 步骤 | 覆盖 | 判定证据 |
|---|---|---|
| 设备门禁 | 只允许真机，排除 `127.0.0.1` / `localhost` / `emulator` | `hdc list targets` 输出；无真机 exit 3 |
| 安装/启动 | `hdc install -r` 最新 `LATENT-*-arm64-sign.hap`，`aa start -b com.latentfilm.app -a EntryAbility` | 安装返回、`aa start` 返回、首页标题 |
| A 冷启动→首页 | 标题「潜影」、`N 张`、顶栏 ≥2 个 44×44 图标 | `dumpLayout` 文本 + bounds |
| B 示例导入→编辑器出图 | 首页「用示例照片试试」；回退设置→关于→「用内置样张打开编辑器」 | 画布 bounds、底栏四项、`显影中` 消失、`[ENGINE]/[RENDER]` 末行非 `:fail`、日志行增长 |
| C 换片耗时 | 3 支胶片 + 2 张相纸 | `LatentEngine` 的 `render render:live:reprint <ms>` 原行 |
| D 六态布局 | 材料(胶片/边框/相纸)、印相、前期、调色 | 每态 dump；画布/参数区 bounds 签名对比 |
| E 旋转/裁切撤销 | 左转 90°、1:1 应用裁切、撤销 | 撤销前后 dump 关键文本 + 画布 bounds 恢复 |
| F 应用内导出 | 导出→「分享当前成片」，绕开系统 picker | 从设备拉回 JPEG；>100KB；JPEG SOF 长边 ≥1000 |
| G 主题/清缓存 | 「沉浸全屏」开关截图差异；存储统计；一键清缓存 | 截图 sha 前 8 位、`可清理`/`清理` 文本、toast |
| H 崩溃扫描 | 全量 hilog + faultlogger | 命中 `JSCRASH` / `SIGSEGV` / `native crash` / `CPP_CRASH` / `Fault thread` 即 FAIL |

失败不中断：每步 try/catch，最后统一汇总；有 FAIL 时 exit 1。
产物：`qa_tmp/device-regress/<时间戳>/{report.md,dumps/,shots/,logs/,export/}`。

### 只能人工（脚本不计 PASS，一页纸覆盖）

- 出图观感：暗红、胶片/相纸差异、玻璃穿透、齿孔/软边、背印四维、样张矩阵黑格、说明页折行。
- 触感：是否有振动、过档手感、按压反馈、边缘回弹。
- 转场：真实 200/250/300ms 与「无位移」，首启 `replaceUrl` 兜底（录屏帧数才算数）。
- 系统弹窗：SaveButton 授权、拒绝后回退、picker 取消、永久拒绝权限。
- 分享与相册：分享面板缩略图、成片一致性、空资产、EXIF、批量导出。
- 折叠屏/多形态：折叠展开、挖孔避让、转屏、分屏拖拽、360vp、最大字号、小窗。

### 已知取舍（与旧文档不同，报告里说明）

- v0.52+ 已不再写 `files/exports` 调试副本。F 步优先找 `files/exports`，找不到则从
  `haps/*/cache/share/latent_share_*.jpg`（分享路径 `prepareShareJpeg()` 的落盘）拉取，
  再不行报 `MANUAL` 并保留截图，不伪造 PASS。
- C 步的 `reprint ms` 只做**记录与趋势对比**（同机同图），不做绝对阈值断言——冷/热缓存与
  机型差异太大，硬卡毫秒会误报。
- D 步比较「画布 + 参数区」的 bounds 签名，能抓高度跳动/塌陷；像素级视觉差异仍需人工。

## 2. `--help`

```text
$ bash engine-ohos/scripts/device-regression.sh --help
LATENT 真机回归脚本（自动可验项）

用法：
  bash engine-ohos/scripts/device-regression.sh [选项]

选项：
  --help              显示本帮助
  --dry-run           不连设备，只打印将执行的步骤与产物路径（无真机也返回 0）
  --fresh             安装前 bm uninstall（清掉项目/偏好；会删除已有项目）
  --hap <path>        指定 HAP（默认取 engine-ohos/dist 下最新的 arm64-sign.hap）
  --serial <sn>       指定真机串号（仍拒绝模拟器）
  --out <dir>         指定输出目录（默认 qa_tmp/device-regress/<时间戳>）

产物：
  report.md           汇总表 + 每步证据
  dumps/*.json        uitest dumpLayout 原始布局
  shots/*.jpeg        每步截图
  logs/*.txt          hilog 快照（LatentEngine / 全量）
  export/*.jpg        从设备拉回的导出成片（若导出步骤成功）

判定：
  PASS    自动判定通过（证据里贴了 bounds / 日志行 / 文件尺寸）
  FAIL    自动判定不通过（看证据）
  MANUAL  自动链路被系统 UI 拦住（如授权弹窗），证据已采集，需人工补
  SKIP    本机上不适用
```

## 3. `--dry-run`（无真机也 exit 0）

```text
$ bash engine-ohos/scripts/device-regression.sh --dry-run
== LATENT 真机回归 · DRY RUN ==
  根目录 : /d/12423/Documents/project/SpektraLab-oh
  hdc    : D:/Software/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe
  HAP    : /d/12423/Documents/project/SpektraLab-oh/engine-ohos/dist/LATENT-v0.53.0-arm64-sign.hap
  输出   : /d/12423/Documents/project/SpektraLab-oh/qa_tmp/device-regress/20261109-172832
  设备   : 不探测（--dry-run）；真跑时会排除 127.0.0.1:5555 等模拟器

将执行：
  01 探测真机 → 拒绝模拟器（^(127\.0\.0\.1|localhost|emulator|Emulator)）
  02 安装 + 冷启动等待首页（hdc install -r / aa start）
  03 [A] 冷启动 → 首页：标题「潜影」/「N 张」/ 顶栏 ＋ 或两枚图标
  04 [B] 导入示例照片（首页「用示例照片试试」，回退设置→用内置样张）→ 编辑器出图
  05 [C] 切 3 支胶片 + 2 张相纸，抓 LatentEngine 的 render:*:reprint <ms>
  06 [D] 材料(胶片/边框/相纸) + 印相 + 前期 + 调色 六个状态逐个 dump，比对画布/参数区 bounds
  07 [E] 旋转 90° / 裁切 1:1 各做一次 → 撤销，比对 dump 关键文本与画布 bounds
  08 [F] 导出：导出 →「分享当前成片」→ 应用内 cache/share JPEG → hdc 拉回校验尺寸
  09 [G] 沉浸全屏开关（截图差异）+ 存储与清理统计 / 一键清缓存
  10 [H] hilog 全量扫 JSCRASH / SIGSEGV / native crash / faultlogger

产物：
  .../qa_tmp/device-regress/20261109-172832/report.md · dumps/ · shots/ · logs/ · export/
```

退出码 0（已实测）。

## 4. 模拟器拒绝分支（实测）

当前机器只连了模拟器：

```text
$ bash engine-ohos/scripts/device-regression.sh
真机未连接：以下 target 都不是真机（模拟器已排除）：
    127.0.0.1:5555

本脚本拒绝在模拟器上跑「真机回归」：模拟器无 Vulkan，渲染/触感/观感结论无效。
请连真机后重试（hdc list targets 应出现非 127.0.0.1 / localhost 的串号）。
exit=3
```

## 5. 人工勾选表条数

`doc/05-开发文档/154-真机回归一页纸.md`：**52 条**，分 7 组（任务要求六组，另拆出「出图正确性/颜色」独立成组）：

| 组 | 条数 |
|---|---|
| 1 出图观感 | 13 |
| 2 出图正确性 / 颜色 | 7 |
| 3 触感 | 5 |
| 4 转场 | 7 |
| 5 系统弹窗 / 授权 | 6 |
| 6 分享与相册 | 7 |
| 7 折叠屏 / 多形态 | 7 |
| **合计** | **52** |

每条均为 `[ ]` 复选框 + 一句话判断标准 + 条目号（§15.33–§15.50）。

## 6. 备注

- 测试清单实际止于 **§15.50**，不存在 §15.51；一页纸开头已注明，后续补章按同组追加。
- 本轮无真机，脚本未产出实际回归 `report.md`；接上真机后直接：
  ```bash
  bash engine-ohos/scripts/device-regression.sh
  ```
  即可得到带截图/dump/日志的自动报告，再用 154 一页纸补人工项。
