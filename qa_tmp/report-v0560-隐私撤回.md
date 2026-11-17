# 报告 · v0.56.0 代码提交与隐私撤回（2026-11-14）

## 1 现象

| 项 | 位置 | 状态 |
|---|---|---|
| 本机签名材料（Windows 用户名、`.ohos/config/*.cer/.p7b/.p12` 路径、`keyAlias`、`keyPassword`/`storePassword` 加密串） | `app/build-profile.json5`（DevEco 自动写回） | **未提交、未推送**；若直接 `git add -A` 会首次入库 |
| 真实 QQ 邮箱 `2804701514@qq.com` | 4 个已推送提交的 author + committer（4c46c6e / 9c8e9c4 / 7c1550b / c67c7bc） | 已在远程历史 |
| 内部文档路径与编号 | 105 个文件 / 219 处（`doc/05-开发文档/…`、`doc/06-上架材料/…`、`qa_tmp/report-…`、`AGENTS.md`、`design/…`） | 已在远程历史；文档本体从未入库 |
| 发布证书命名 | `engine-ohos/scripts/build-app-release.sh` 16 处 | 已在远程历史；不含真实证书与口令 |

仓库可见性：匿名访问 GitHub 页面与 API 均 404，带凭据的 `git ls-remote` 正常 ⇒ 当时为**私有仓库**，泄露尚未对外，但一旦转公开即全部可见。

排除项（经核查不构成隐私）：无私钥 / token / AK / UDID / 手机号；README 截图与样例图无人物、账号、位置；测试 DNG 仅有相机型号 `Canon EOS 350D` 与 Adobe 版权串，无 GPS / 序列号；新增 39 张缩略图无 EXIF；顶层内部文档、真机日志、QA 报告、AI 协作记录均被 `.gitignore` 拦截，从未进入版本库。

## 2 改法

1. **先提交、后撤回**：`git add -A` 后 `git restore --staged app/build-profile.json5`，其余 199 个文件提交为 `a50836b`（+20524 / −2101），提交身份临时用 `JIULEEE <jiulee@users.noreply.github.com>`。本地文件原样保留，不影响 DevEco 出包。
2. **本地防复发**：新增 `.git/hooks/pre-commit`（不入库），拦截暂存区里的本机路径、`certpath`/`keyPassword`/`storePassword`、私钥、GitHub/云 AK 以及证书类文件名；实测把签名配置加入暂存区时拒绝提交（退出码 1）。本地 `user.name` / `user.email` 同时改为脱敏值。
3. **备份**：`.git/privacy-backup-20261114.bundle`（22 MB，`--all` 全历史，含旧隐私，**不得外传**）；`.git/build-profile.local.json5` 保存本机签名配置。
4. **重写历史**：`git filter-branch --tree-filter`（`.git/scrub-privacy.py` 全历史文本替换内部路径为「设计文档 / 测试报告 / 项目约定」）+ `--env-filter`（4 个提交的 author/committer 改 noreply），作用于 `-- master`，保留 6 个提交的结构。重写后 `master = ba0f58f`。
5. **覆盖远程**：`git push --force-with-lease origin master:master`（基准 `c67c7bc` 与远程实测一致），`c67c7bc → ba0f58f (forced update)`。随后 `git reflog expire --expire=now --all && git gc --prune=now` 清理本地旧对象，旧提交 `c67c7bc` 已不可达。
6. **副作用修正**：全历史中性化误伤了 3 处脚本输出目录、若干报告文案与第三方 `stb_image.h` 注释 URL。按 `176266f` 修正：默认输出目录改为 `.qa-out/acc-*`（device-acceptance.sh）、`.qa-out/device-regress/*`（device-regression.sh）、`shots/`（shot-app.sh），三者均由脚本自行 `mkdir -p`；`stb_image.h` 两条 netpbm 链接恢复原文；报告文案改为准确的产物文件名。`bash -n` ×3 与 `py_compile` ×4 全过。普通 push 到 `176266f`。

## 3 验收数值

| 检查 | 结果 |
|---|---|
| 提交总数 / 逐提交敏感内容扫描 | 7 个提交，**0 个文件命中** |
| 提交元数据异常（含真实邮箱或非 noreply） | **0 行** |
| 当前工作区敏感残留（排除本地签名配置） | **0 处 / 0 文件** |
| 本次提交暂存区敏感复检（两次） | 均 **0 命中** |
| 本地 HEAD / origin/master / 远程实际 HEAD | 三者均为 `176266f7574bcfb6cd1b71133f2c703208803a48` |
| 工作区剩余改动 | 仅 `app/build-profile.json5`（本机签名配置，未入库） |
| 语法校验 | `bash -n` 3/3 通过；`py_compile` 4/4 通过 |
| 防护钩子 | `.git/hooks/pre-commit` 可执行，实测拦截成功 |
| 备份 | `.git/privacy-backup-20261114.bundle` 22 MB，可 `git clone <bundle> <dir>` 还原旧历史 |

## 4 保留项与残留风险

- `build-app-release.sh` 仍有 10 行 `latent-release.p12/.cer/.p7b` 与 `keyAlias=latent_release`：这是脚本实际读写的**占位文件名**，替换会破坏本地签名流程；其中不含真实证书、口令、账号或设备标识，故保留。若仍要清除，需同步改成变量化配置。
- 强推只改写了 refs。**GitHub 服务端可能仍缓存旧 commit 对象**（私有仓库，仅授权协作者可见）；如需彻底清除，须联系 GitHub Support 执行 GC，或删除后重建仓库。
- 任何在强推前克隆过仓库的副本仍持有旧历史（含真实邮箱），且旧 hash 分叉。
- 备份 bundle 与 `.git/build-profile.local.json5` 含旧隐私内容，仅存本地，不要上传或分享。

## 5 公开化与旧对象处置（2026-11-14 追加）

### 5.1 现象：强推不等于服务端对象消失

- 公开前扫描：干净远程副本 864 个文本文件、1025 个跟踪文件，**真实 QQ 邮箱 / 本机用户目录 / 私钥 / Token / 签名口令 / UDID / 内部文档路径全部 0 命中**；7 个提交元数据 0 异常；远程版 `app/build-profile.json5` 为 `signingConfigs: []`。
- 带认证 API 查询强推前 6 个旧 SHA（`a50836b1` / `c67c7bce` / `7c1550b7` / `9c8e9c4a` / `4c46c6e0` / `e6c92f30`）：**6/6 仍可访问**，证实 §4 的残留风险为实。
- 首次把可见性改为 `public` 后，匿名 `GET /repos/JIULEEE/SpektraLab-oh/commits/<旧SHA>` 返回 **HTTP 200**，响应里直接读出 `author.email=2804701514@qq.com`（`c67c7bce`、`4c46c6e0` 实测）。即真实邮箱已经对外可读。
- 立即改回 `private=true` 止血；带 `Cache-Control: no-cache` 复验，仓库与旧提交匿名均 **404**（此前 200 是 GitHub CDN 可见性缓存）。

### 5.2 改法：改名腾位 + 同名重建公开库

1. 旧库 `gh repo rename SpektraLab-oh-archive`，保持私有（含旧对象，不再对外）。
2. `POST /user/repos` 新建同名 `JIULEEE/SpektraLab-oh`，`private=false`，沿用原描述 / has_issues / has_projects / has_wiki。
3. `git push -u origin master:master` 只推干净的 7 个提交（本地 `git show-ref` 确认仅 `master` + `origin/master`，无 `refs/original`、无旧引用）。
4. 默认分支 `main → master`，topics 恢复 4 个，GPL-3.0 由 LICENSE 自动识别。

### 5.3 验收数值（全部匿名，带 no-cache）

| 项 | 结果 |
|---|---|
| 仓库 API | HTTP 200，`private=false`、`visibility=public`、`default_branch=master` |
| 文件树 | 1145 条目 / **1025 个 blob**，`truncated=false`，与本地 `git ls-files` 一致 |
| 提交列表 | **7 个**，HEAD `176266f7574b…`；author/committer 全部 `jiulee@users.noreply.github.com`，真实邮箱 **0 命中** |
| 6 个旧 SHA | 全部 **HTTP 422 `No commit found for SHA`**（响应体不含任何邮箱/隐私内容） |
| `build-profile.json5`（raw） | 开源版 `signingConfigs: []` |
| 旧库 `SpektraLab-oh-archive` | 匿名 **404**，仍私有 |
| 本地 / 远程 HEAD | 均为 `176266f7574bcfb6cd1b71133f2c703208803a48` |
| 工作区 | 仅 `app/build-profile.json5`（本机签名配置，未入库） |

### 5.4 代价与遗留

- URL `https://github.com/JIULEEE/SpektraLab-oh` 保持不变，但仓库对象全新：`stars 1 → 0`、`forks 0`、`created_at 2026-11-09 → 2026-11-14`。
- 旧库 `JIULEEE/SpektraLab-oh-archive` 仍存在且**私有**，内含那 6 个带真实邮箱的旧提交。当前 token scopes 为 `gist/read:org/repo/workflow`，**无 `delete_repo`**，故未删除；如需彻底抹除，须在 GitHub 网页删除该库或临时授权 `delete_repo`。切勿把它改成公开。
- `.git/privacy-backup-20261114.bundle`（22 MB）仍含旧隐私，仅本地保存。
- `size=0` 为 GitHub 异步统计延迟，文件树 1025 blob 已确认内容完整。

## 6. 仓库改名（2026-11-14 19:05）

用户要求仓库名改为「LATENT · 潜影」。GitHub 仓库名（URL 段）只允许 `[A-Za-z0-9._-]`，空格、`·`、中文均不可用，用户拍板退而用 `LATENT`。

- `PATCH /repos/JIULEEE/SpektraLab-oh` → `name=LATENT`，公开属性、描述、默认分支、topics、GPL-3.0 均不变；中文全称继续放在 About 描述与 README 标题。
- 本地 `origin` 改为 `https://github.com/JIULEEE/LATENT.git`；旧 URL `.../SpektraLab-oh` 实测 301/302 重定向到新地址（HTTP 200）。
- 同步提交 `056dd0f`：README.md:191 与 README.en.md:200 的 Issues 链接改为 `JIULEEE/LATENT/issues`。源码注释/补丁里 8 处 `(SpektraLab-oh)` 是上游 P-01/P-02/P-03e 的历史标记，非链接，保留不动。
- 匿名验收（带 `Cache-Control: no-cache`）：新库 200/public/master；8 个提交身份全为 `jiulee@users.noreply.github.com`（真实邮箱 0）；6 个旧 SHA 全 422；README 两个链接均已更新；archive 库匿名 404；本地/远程 HEAD 同为 `056dd0f`。
- 提醒：GitHub 改名会释放旧名 `SpektraLab-oh`，若被他人注册，旧 URL 的重定向会失效，建议尽快更新对外分享的链接。
