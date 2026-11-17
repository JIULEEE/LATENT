# 开源准备与首次推送（v0.52.2，2026-11-09）

## 目标
把当前工作区里属于 LATENT 应用层的内容整理成可公开的仓库并推送 GitHub。
用户决策：① 只开源 app/ 应用层；② 排除一切 AI 协作产物（AGENTS.md、qa_tmp/、doc/、design/）；
③ 先建 private 仓库；④ 隐私与密钥全部脱敏。

## 工作区盘点（未进仓库的部分）
| 路径 | 体积 | 处置 |
|---|---|---|
| qa_tmp/ | 2.8G | 排除（AI 协作产物/构建日志/HAP 快照） |
| engine-ohos/ | 2.6G | 排除（引擎内核、dist 1.8G HAP、build-verify） |
| doc/ 26M、design/ 51M | — | 排除（内部文档/高保真稿，含个人邮箱 `1242340420@qq.com`） |
| SpektraLab-main、spektrafilm-main、SpektraLab-Android-master | 113M | 排除（上游 GPL-3 源码树，不再二次分发） |
| 根目录零字节乱码文件（`（新，73`、`鐒cc*.o` 等） | — | 排除（白名单 .gitignore） |

## 改法
1. `.gitignore` 采用**白名单模式**：`/*` 只放行 `/.gitignore` `/LICENSE` `/README.md` `/app/`，
   app/ 内再排除 `.idea/ .hvigor/ build/ oh_modules/ signing/ entry/build/ entry/.cxx/ *.hap *.so *.bak *.log`。
2. `app/build-profile.json5`：`signingConfigs` 置空（原为真实 certpath / keyPassword / storePassword / storePath 指向 `C:\Users\...`），
   default product 去掉 `"signingConfig": "default"`；release product 与注释原样保留。
3. 新增 `LICENSE`（GPL-3.0 全文，与上游 SpektraLab/SpektraFilm 一致）、`README.md`（范围/构建/签名/隐私/许可）。

## 验收数值
- `git ls-files | wc -l` = **399**（ets 114 / cpp 84 / png 50 / spv 45 / json 42 / h 26 / json5 9 / ttf 5 / jpg 3 / sh 2）
- 仓库 `.git` 体积 **15M**，最大单文件 `spektrafilm_constants.bin` 9.0MB（< GitHub 100MB 限制）
- 敏感信息扫描（对 399 个待提交文件 grep `C:\Users|/c/Users/|12423|@qq.com|BEGIN PRIVATE KEY|sk-…|Bearer …`）：**0 命中**
- `app/build-profile.json5` 中 `keyPassword|storePassword|C:\Users|certpath|storeFile|{{SECRET`：**0 命中**
- 远端树校验：顶层仅 `.gitignore / LICENSE / README.md / app/`；含 `.p12/.cer/.p7b/.csr/signing/secret/.hap` 的路径 **0 条**
- 远端仓库：`https://github.com/JIULEEE/SpektraLab-oh`，visibility = **PRIVATE**，分支 `master`，commit 399 files / 320,023 insertions

## 已知限制（需在 README 中已声明）
- 只发应用层 ⇒ 单独检出**不能直接出包**：`app/entry/src/main/cpp/CMakeLists.txt` 需要
  `engine-ohos/build-verify/<abi>/engine/libspektralab_engine.a` 等预编译静态库与 `engine-ohos/upstream/engine` 头文件。
- 转 public 前建议再人工过一遍 `git log -p` 与 `app/entry/src/main/resources/rawfile/spk/profiles/`（胶片 profile 数据来源需确认可再分发）。

## 追加：引擎移植层一并开源（m00119 / m00215）

**目标**：把 `engine-ohos/`（引擎源码 + 移植脚本 + 补丁 + 测试）纳入仓库；README 重写为「基于什么做的 / 功能特性 / 许可证」的完整版。

**改法**
1. `.gitignore` 顶层白名单加 `!/engine-ohos/`，排除 `/engine-ohos/{build,build-verify,dist,hap,tmp}/`、`tests/stress/logs/`、`**/__pycache__/`、`*.pyc`、`*.a/*.so/*.hap`。
2. 新建 `engine-ohos/upstream/license/{LICENSE,SPEKTRAFILM_LICENSE.txt}`（`engine-ohos/upstream/engine/CMakeLists.txt:215-217` 的 WIN32 分支需要）。
3. `engine-ohos/tests/jpeg444/run.sh:36` 去掉本机绝对路径：`for p in python python3 py; do`。
4. README 重写（182 行）：项目简介（SpektraLab 的 HarmonyOS NEXT 版本）、相关仓库表（JamesQiu2005/SpektraLab、SpektraLab_library、andreavolpato/spektrafilm、SAINTTaiYi/SpektraLab-Android、LibRaw）、功能特性（导入 / 34 款 profile / 材料·印相·前期·调色四页签 / 10 种画幅 / 边框背印 / 配方 / 三档导出与批印 / 系统集成）、技术架构、目录、构建三步骤、签名、隐私、GPL-3.0 与第三方许可、致谢。

**验收数值**
- 远端 blob 数 **919**（首次 399 + engine-ohos **520**）；`git/trees/master?recursive=1` 实测。
- 远端顶层 = `.gitignore` / `LICENSE` / `README.md` / `app/` / `engine-ohos/`（5 项）。
- license 副本 sha256 成对一致：`3972dc97…36986`（LICENSE）、`76d6295…14b24e9`（SPEKTRAFILM_LICENSE.txt）。
- 暂存区 PII/密钥扫描（`@qq.com|12423|/c/Users/|C:\Users|BEGIN *PRIVATE KEY|ghp_`）**0 命中**；暂存区无 `.p12/.cer/.p7b/.csr/.so/.a/.hap/.pyc`。
- 推送：`e6c92f3..4c46c6e master -> master`（github.com:443 直连被阻断，代理开启后成功；期间用 REST API 兜底脚本 `qa_tmp/api-push/push.py` 未最终需要）。

**注意事项**
- 并发代理正在改 `app/`（batch 导出相关 5 个文件），本轮提交**刻意只含** `.gitignore` / `README.md` / `engine-ohos/`。
- 转 public 前仍需人工确认 `app/entry/src/main/resources/rawfile/spk/{profiles,fonts}` 的再分发授权。
