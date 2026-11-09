# Nimbus Sans / Nimbus Sans Narrow / Nimbus Mono PS（字体资产）

上游 SpektraLab 的片边字码与日期背印用 **HelveticaNeue / HelveticaNeue-Bold /
HelveticaNeue-Medium / Menlo-Bold / ArialNarrow** —— macOS 系统字体，不可再分发、
HarmonyOS 设备上也不存在。这里放的是**公制等价**的开源替代：

| 文件 | 替代上游的 | 公制 |
|---|---|---|
| `NimbusSans-Regular.ttf` | HelveticaNeue | **完全一致**（URW 按 Helvetica 公制复刻） |
| `NimbusSans-Bold.ttf` | HelveticaNeue-Bold | 同上 |
| `NimbusSansNarrow-Regular.ttf` | ArialNarrow | 窄体（120 卷装边缘印字） |
| `NimbusMonoPS-Regular.ttf` | Menlo-Bold（等宽路径） | 等宽 |
| `NimbusMonoPS-Bold.ttf` | 同上（粗） | 等宽 |

## 公制核对（2026-11-03，用 fontTools 比对 `.afm` 与 `.ttf` 的 hmtx）

对 95 个可打印 ASCII 字符（0x20–0x7E）逐字比对 advance：

```
NimbusSans-Regular:      upm=2048 checked=95 diff=0
NimbusSans-Bold:         upm=2048 checked=95 diff=0
NimbusSansNarrow-Regular:upm=2048 checked=95 diff=0
NimbusMonoPS-Regular:    upm=2048 checked=95 diff=0
NimbusMonoPS-Bold:       upm=2048 checked=95 diff=0
```

并且关键值符合 Helvetica 的公制表：`0-9` = 556/1000 em、`space` = 278/1000 em。
**因此不需要逐字横向缩放**（`设计文档` §3.2 的
「逐字缩放到目标 advance」这一步在选定 Nimbus Sans 后不再必要，保留为兜底）。

## 许可

- 字体：**AGPL-3.0**（URW base35，`COPYING-AGPL-3.0.txt` 为全文）。
- 与本项目 GPL-3.0-or-later 的兼容性判断见 `设计文档`。
- 源：<https://github.com/ArtifexSoftware/urw-base35-fonts>（`fonts/` 目录，2026-11-03 取）。

## 校验

`SHA256SUMS` 是本目录 5 个 ttf 的校验和。更新字体时必须同时更新它，
并在 `设计文档` §4 记录新的公制核对结果。

## 不要做的事

- **不要子集化**（v1 决策：先跑通，体积优化留到 M8 之后；5 个全量字体约 900 KB）。
- **不要**用 `.afm` 里的数据替代 `hmtx` 读取 —— `.afm` 只作为核对基准保留在
  `/tmp` 之外不随包发布（本目录只放 ttf + 校验和）。
