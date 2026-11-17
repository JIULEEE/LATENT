# report-acc-script · 真机验收脚本交付报告

日期：2026-11-06
交付物：`engine-ohos/scripts/device-acceptance.sh`（新增）、`doc/05-开发文档/94-真机验收自动化.md`（新增）
范围约束：未改任何源码、未构建、未升版本；只新增上述两文件 + `qa_tmp/**` 自检产物。

---

## §1 覆盖矩阵

### 1.1 条目数与任务书的差异

任务书写「§15.33 29 条 + §15.34 25 条 = 54 条」，清单实际是 **29 + 27 = 56 条**（§15.34 的标题本身就写「27 条」）。脚本按真实编号全量映射，`summary.md` 里每一条都能对上清单编号。

### 1.2 判定分布

| 节 | 清单条数 | AUTO | MANUAL | SKIP |
| --- | --- | --- | --- | --- |
| §15.33 | 29（1–29） | 8 | 15 | 6 |
| §15.34 | 27（1–27） | 9 | 18 | 0 |
| EXTRA（启动/底栏/二级页/编辑器/导出/版本） | 6 | 5 | 1 | 0 |
| INSTALL（安装 + 版本号记录） | 1 | 1 | 0 | 0 |
| **合计** | **63 行记录** | **23** | **34** | **6** |

SKIP 6 条：33-04 / 33-05 / 33-06 / 33-07（v0.32.2 注「只作为历史记录保留，不再执行」）、33-24（被 34-14 取代）、33-26（被 34-21 取代，41 条 → 57 条）。

### 1.3 任务书点名的自动项 → 落地位置

| 要求 | 脚本位置 | 判据 |
| --- | --- | --- |
| 启动到首页 | EX-01 | 冷启 40s 内 dump 出现底栏「首页」 |
| 底栏三项 | EX-01 | 首页/市场/设置 三节点都有 bounds |
| 市场三段切换 | 33-08 | 顶栏 `▾` 菜单里三段齐 → 逐段切换后顶栏文案变 `<段> ▾` |
| 设置 8 个二级页可达 | EX-02 | 使用指南 / 编辑界面说明 / 存储与清理 / 关于 / 文档与许可 / 引擎诊断 / 样张矩阵 / 隐私政策行，逐个 dump 校验标题 |
| 编辑器加载完成后「照片区以外可点」 | EX-03 + 33-17 | 从「关于 → 用内置样张打开编辑器」进；显影锁消失后点 chip 再点「+」，参数行文本必须变化；锁 bounds 底 < 参数行底/页签顶 |
| 显影中遮罩只盖照片区 | 33-17 | `显影中，照片区暂不可操作` 的 bounds 与页签/参数行 bounds 比对 |
| 导出面板三档 | EX-04 | `分享 3400` / `标准 原尺寸` / `高像素 24MP` |
| 关于页版本号与构建号 | EX-05 | `bm dump` 的 versionName/versionCode 必须出现在关于页文本里 |
| 市场详情覆盖层 | 34-13 + 34-14 | 关闭钮/系统返回两种关法；分屏间隙 14–45px（8vp≈27px） |
| 说明页 6 组 chip | 34-22 | 界面与顶栏/胶片/印相/前期/边框/相纸 全在 + 点「前期」自居中 |
| 隐私页可打开 | EX-06 | 只验「隐私政策」行在位并给 bounds；点击会跳系统浏览器 → **MANUAL** |

### 1.4 编号对齐（grep 实测）

```
$ grep -cE '^33-[0-9]{2}\|' engine-ohos/scripts/device-acceptance.sh
29
$ grep -cE '^34-[0-9]{2}\|' engine-ohos/scripts/device-acceptance.sh
27
$ grep -cE '^EX-[0-9]{2}\|' engine-ohos/scripts/device-acceptance.sh
6
```

---

## §2 用法

```bash
# 默认（hap 写死 v0.34.5；不存在则 exit 3 并列出 dist 现有包）
bash engine-ohos/scripts/device-acceptance.sh

# 指定包 / 输出 / 串号（多设备必须给串号）
bash engine-ohos/scripts/device-acceptance.sh \
  --apk engine-ohos/dist/LATENT-v0.34.5-arm64-sign.hap \
  --out qa_tmp/acc-0345 \
  --serial 2NP0224A10015764

# 清数据重装（bm uninstall → install）
bash engine-ohos/scripts/device-acceptance.sh --fresh

bash engine-ohos/scripts/device-acceptance.sh --help
```

- hdc 自动定位：`$HDC` > `PATH` > `D:/Software/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe` > `C:/Program Files/Huawei/...`；都没有 → `exit 5`。
- 脚本自查顺序：**先探设备**（空 → `exit 2`，早于 hap 检查，也早于建目录）→ 查 hap（`exit 3`）→ 建 `$OUT` → 安装（`exit 4`）。
- 退出码：`0` 无 FAIL / `1` 有 FAIL / `2` 无设备 / `3` 无 hap / `4` 安装失败 / `5` hdc 不可用。
- 产物：`$OUT/summary.md`（环境 + 汇总表 + 人工清单 + 每条证据）、`rows.tsv`（机读）、`dumps/*.json`、`shots/*.jpeg`、`evidence/<编号>.txt`。

---

## §3 自检输出

### 3.1 语法

```
$ bash -n engine-ohos/scripts/device-acceptance.sh
rc=0            # 无输出
```

### 3.2 `--help`

```
$ bash engine-ohos/scripts/device-acceptance.sh --help
用法: device-acceptance.sh [选项]

  --apk <hap 路径>    要装的包（默认: engine-ohos/dist/LATENT-v0.34.5-arm64-sign.hap）
  --out <目录>        输出目录（默认: qa_tmp/acc-<YYYYmmdd-HHMMSS>）
  --serial <串号>     设备串号（默认: hdc list targets 第一行）
  --fresh             先 bm uninstall 清数据再装（项目/偏好全清）
  --keep              结束后不 force-stop（默认也不停，占位用于对称）
  -h, --help          打印本帮助

产出（在 --out 下）：
  summary.md          56+6 条汇总表 + 证据明细
  dumps/*.json        uitest dumpLayout 原始布局
```

### 3.3 无设备实跑（当前 `hdc list targets` = `[Empty]`）

```
$ rm -rf qa_tmp/acc-dry
$ bash engine-ohos/scripts/device-acceptance.sh --out qa_tmp/acc-dry
没有设备：hdc list targets = [Empty]
  接上真机后先确认 `hdc list targets` 有串号，再重跑本脚本。
$ echo $?
2
$ ls -d qa_tmp/acc-dry
ls: cannot access 'qa_tmp/acc-dry': No such file or directory
```

`exit 2` + 目录未被创建 ⇒ 无设备时不留半截 summary。原因：设备探测在建目录之前。

### 3.4 解析器对真实 dump 的单元验证（v0.30.7 真机 dump `qa_tmp/l.json`，1276×2848）

```
bar()     → 0 137 1276 346          # 玻璃顶栏，宽=屏宽、高 209
photo()   → 60 601 1216 1369        # 画布，不是整页 root
icons()   → (945,208,1012,275) (1120,208,1187,275)   # 去重后 2 个，左＝多选、右＝＋
rowval()  → 曝光 | 相对中性 | 1.00   # 以 × 为锚点的参数行
```

### 3.5 假 hdc 全流程（机器流程验证，不代表真机结论）

`qa_tmp/mockhd/bin/hdc` 是 bash 假 hdc（`list targets`→`MOCK0001`、`install`→success、`dumpLayout`/`snapshot_display` 拷静态文件、`bm dump` 输出 0.34.5/3405），配 `qa_tmp/mockdump.json` + `qa_tmp/mockstage_shot.png`：

```
$ bash engine-ohos/scripts/device-acceptance.sh --apk qa_tmp/v306-mine.hap --out qa_tmp/acc-mock
...
汇总: .../qa_tmp/acc-mock/summary.md
PASS 7 · FAIL 10 · MANUAL 40 · SKIP 6 （213s）
$ echo $?
1
```

- 63 行记录全部产出，`summary.md` / `rows.tsv` / `dumps` / `shots` / `evidence` 齐全，无崩溃、无 `unbound variable`。
- `exit 1` 是**预期**：静态假 dump 缺很多标记（锁、图标形状、`57 条`、版本串等），正好证明 FAIL 分支会亮、并且不中断后续条目。
- 这轮跑通暴露并修掉的真 bug：dump 路径 `/d/...` 喂给原生 python 会 `FileNotFoundError`（加 `wpath()` 转 Windows 路径）；`if…then…}` 语法错；`icons()` 去重方向反了保留容器而不是叶子；`to_settings` 的 `设置` 命中底栏导致误判（改 `指南与显示偏好`）；`photo()` 曾返回整页 root。

### 3.6 不可见字符检查

```
$ python engine-ohos/scripts/check-invisibles.py .
      没有不可见字符
$ echo $?
0
```

---

## §4 人工项清单（34 条）

分四类，都是「脚本能采到证据、但判不了」的。

### A. 视觉与质感（13 条）

33-02 玻璃穿透（条带灰度 std 已自动量，需人眼看是不是真磨砂）、33-13 素材卡外观（17 张封面一致性/XPAN 齿孔）、33-14 胶片卡与边框卡宽度、33-16 内置样张（EXIF/ICC 工具读不到 rawfile）、33-19 日期背印四维、33-20 背印不改构图、33-27 说明页折行与吸顶、34-04 15 页玻璃扫一遍（脚本采 bounds+截图）、34-06 软边观感、34-07 软边与悬浮胶囊叠压、34-11 详情文案与市场逐字一致、34-15 边框成片不裁齿孔、34-23 图标与事实校订（抽 5 条字形）。

### B. 时序 / 录屏 / 手感（8 条）

34-16 出图瞬间不跳比例、34-17 转场时长分档（220/250/300ms ±20）、34-18 转场无位移、34-19 滚动边缘弹簧、34-20 触感（本轮**预期无振动**）、33-22 样张矩阵满量稳定性（OOM/黑格/耗时）、34-26 后台 + 存储不足文案、34-25 连点换片 A→B→A 的「跳过重建」。

### C. 系统 UI 不可注入（5 条）

33-28 导入来源选择、33-29 导入失败文案（取消 / txt 改名 jpg / 超 24MP）、EX-06 隐私页（点「隐私政策」会拉起系统浏览器，脚本不点，避免把浏览器留在前台）、34-03 无材质兜底条图标（需要特定机型或改构建开关）、33-09 圆钮不遮勾选列（配置态勾选热区需人点验证）。

### D. 日志因果 / 需要人操作配合（8 条）

34-24 渲染中离开再回来（hilog 无并发 render）、34-27 20 次换片内存告警（`hilog` mem 行 growth 不得单调上涨）、33-25 详情换材料不串图（快速连点）、34-08 软边不吃点击、34-12 详情大图回退链（三种状态）、33-10 参数区固定高（橡皮筋需手感）、33-11 「曝光」标签不裁（取决于实际字号）、33-15 边框卡回退素材（需替换包内 rawfile，脚本不动源码）。

> 人工项的取证已经落盘：`evidence/<编号>.txt` 里有 dump 关键行与 bounds，`shots/` 有截图，`dumps/` 有原始树。人只需看图/点两下，就能在 `summary.md` 上把 MANUAL 改成 PASS/FAIL。

---

## 摘要

1. 新增 `engine-ohos/scripts/device-acceptance.sh`：一条命令跑完安装、56 条清单项 + 6 条冒烟项。
2. 判定分布 23 自动 / 34 人工 / 6 跳过（跳过全按清单原文的作废说明）。
3. 清单实际 56 条（29+27），任务书写的 54 条系 §15.34 条数笔误，脚本按真实编号全量映射。
4. 自动项靠 `uitest dumpLayout` 的文本 + bounds，图像只做辅助（图标亮度 p95、玻璃条带 std）。
5. 无设备时 `exit 2` 且不建输出目录 —— 因为设备探测排在 hap 检查与建目录之前。
6. 退出码 0/1/2/3/4/5 分工明确，FAIL 才有 `exit 1`，人工项不影响退出码。
7. 假 hdc 全流程跑通：63 行记录、213s、`PASS 7 · FAIL 10 · MANUAL 40 · SKIP 6`，暴露并修掉 5 个真 bug。
8. `doc/05-开发文档/94-真机验收自动化.md` 给出用法、56+6 映射表、判据原理、10 条已知限制。
9. 自检全绿：`bash -n` 无输出、`--help` 正常、无设备 `exit 2`、编号 grep 29/27/6、`check-invisibles.py` exit 0。
10. 真机到手后：手动过一次首启授权弹窗，再跑 `--apk <实际包> --out qa_tmp/acc-<版本>`。
