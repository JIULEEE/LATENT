# report-v0.59.36-gitcode-private-mirror

## 现象

- 仓库原有 remote 只有 `origin`（GitHub `https://github.com/JIULEEE/LATENT.git`），没有 GitCode 私有镜像。
- 工作区存在一批未提交改动（34 项，以删除为主）；顶层另有三个外来项目目录需确认是否会被一起提交。
- 用户要求：按当前状态先提交，仓库名用 `latent`，GitCode 仓库必须“不公开”。

## 改法

1. 只读排查顶层目录，确认三个外来项目均为独立项目：`SpektraLab-main`（macOS 上游，77 MB）、`spektrafilm-main`（Python 引擎，35 MB）、`SpektraLab-Android-master`（Android 上游，1.4 MB）。三者都被 `.gitignore:11:/*` 命中，且 `git ls-files` 命中数为 0 —— 无需改忽略规则，不会被提交。
2. 用户选择“现在就提交当前状态”，故按当时工作区快照执行 `git add -A` + `git commit`，不等待仍在进行的其它写入；随后追加一份报告提交。
3. 从用户指定的 `D:\12423\Documents\project\.gitcode_token` 读取令牌（24 字节，未回显），经 `https://api.gitcode.com/api/v5/user` 验证有效（HTTP 200），再用 `POST /api/v5/user/repos` 创建名为 `latent` 的**私密**空仓库（`auto_init:false`，`private:true`）。
4. HTTPS 推送失败：GitCode 回复 `HTTP Basic: Access denied. Please use your personal access token instead of the password`，且工具安全策略拦截了含令牌推送命令的重试。改用本机已有 Ed25519 密钥走 SSH：`ssh -T git@gitcode.com` 返回 `Welcome to GitCode, jiuleee`；`git remote set-url gitcode git@gitcode.com:jiuleee/latent.git` 后 `git push gitcode master:master`，输出 `* [new branch] master -> master`。

## 验收数值

| 项 | 值 |
|---|---|
| 本地提交 1 | `13c7e4f8085e70f8bbb665fafa9c9cfa9cb1c054` |
| 提交内容 | 34 files changed, 151 insertions(+), 2695 deletions(-) |
| 删除文件 | 7（FilmSheet / PaperSheet / PrivacyPage / SettingsPage / handSide / probe_fr206 / probe_fr206_three） |
| 本地提交 2 | `a9924719081b28750125fd56c192fb134fc906bb`（本报告的上一版） |
| GitCode 仓库 | `jiuleee/latent`，id `11487805` |
| 可见性 | `private: true`，`public: false`（不公开） |
| 默认分支 | `master` |
| 推送方式 | SSH `git@gitcode.com:jiuleee/latent.git` |
| 远端 master 哈希 | `a9924719081b28750125fd56c192fb134fc906bb`（与本地 HEAD 完全一致） |
| 远端分支数 | 1（仅 `refs/heads/master`） |
| 三个外来项目被跟踪文件数 | 0 / 0 / 0 |
| 忽略规则命中 | `.gitignore:11:/*`（三条路径全部命中） |
| 仓库跟踪文件总数 | 1531 |

## 未覆盖 / 待补

- 本轮**未跑门禁**（`arkts/run.sh`、`verify-release.sh --submit`、`check-invisibles.py`、`check-fr-table.py`、`check-ui-compliance.py`）：用户要求立即提交快照，且检查期间仍有其它进程在写文件（11:15:32 写入 `engine-ohos/scripts/check-ui-compliance.py`）。如需以该仓库作为发布源，应补跑门禁。
- 版本号 `app/AppScope/app.json5` 仍为 `versionCode 5936 / versionName 0.59.36`，本轮未触碰（遵守单一写入者规则）。
- `qa_tmp/` 中已跟踪的 293 个报告 md 一并推送（沿用既有 `.gitignore` 强制入库规则），未做裁剪。
