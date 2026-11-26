# report-v0.59.36-gitcode-private-mirror

## 现象

- 仓库原有 remote 只有 `origin`（GitHub `https://github.com/JIULEEE/LATENT.git`），没有 GitCode 私有镜像。
- 工作区存在一批未提交改动（34 项，以删除为主）；顶层另有三个外来项目目录需确认是否会被一起提交。
- 用户要求：按当前状态先提交，GitCode 仓库尚未创建（新建后为“不公开/私密”）。

## 改法

1. 只读排查顶层目录，确认三个外来项目均为独立项目：`SpektraLab-main`（macOS 上游，77 MB）、`spektrafilm-main`（Python 引擎，35 MB）、`SpektraLab-Android-master`（Android 上游，1.4 MB）。三者都被 `.gitignore:11:/*` 命中，且 `git ls-files` 命中数为 0 —— 无需改忽略规则，不会被提交。
2. 用户选择“现在就提交当前状态”，故按当时工作区快照执行 `git add -A` + `git commit`，不等待仍在进行的其它写入。
3. GitCode 侧待用户在 gitcode.com 新建**私密**空仓库并提供地址；拿到地址后新增 remote 并 push。本轮不配置 remote、不推送。

## 验收数值

| 项 | 值 |
|---|---|
| 本地提交 | `13c7e4f8085e70f8bbb665fafa9c9cfa9cb1c054` |
| 提交内容 | 34 files changed, 151 insertions(+), 2695 deletions(-) |
| 删除文件 | 7（FilmSheet / PaperSheet / PrivacyPage / SettingsPage / handSide / probe_fr206 / probe_fr206_three） |
| 提交后工作区剩余改动 | 0 |
| 分支状态 | `master` 领先 `origin/master` 1 个提交 |
| 三个外来项目被跟踪文件数 | 0 / 0 / 0 |
| 忽略规则命中 | `.gitignore:11:/*`（三条路径全部命中） |
| 仓库跟踪文件总数 | 1531 |

## 未覆盖 / 待补

- 本轮**未跑门禁**（`arkts/run.sh`、`verify-release.sh --submit`、`check-invisibles.py`、`check-fr-table.py`、`check-ui-compliance.py`）：用户要求立即提交快照，且检查期间仍有其它进程在写文件（11:15:32 写入 `engine-ohos/scripts/check-ui-compliance.py`）。推送到 GitCode 前应复跑门禁。
- 版本号 `app/AppScope/app.json5` 仍为 `versionCode 5936 / versionName 0.59.36`，本轮未触碰（遵守单一写入者规则）。
- GitCode 仓库地址与私密属性待用户提供后验证。
