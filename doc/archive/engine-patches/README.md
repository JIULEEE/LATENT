# 引擎历史补丁归档（`engine-patches`）

本目录归档了项目早期（M5 / M7 阶段）移植 SpektraLab 上游引擎到 HarmonyOS NEXT 时使用的 `0001`–`0011` 号 `.patch` 补丁序列（原位于 `engine-ohos/patches/`）。

## 当前维护方式

- **不再使用补丁队列**：`engine-ohos/scripts/` 与构建流程已**零引用**这些补丁文件，补丁也不再参与重放。
- **直接源码维护**：所有面向 OpenHarmony / Vulkan 的引擎修改已合并并直接维护在 `engine-ohos/upstream/engine/` 源码树中。
- **构建产物来源**：正式编译由 `engine-ohos/scripts/build-engine.sh` 直接编译 `engine-ohos/upstream/engine/` 生成静态库与 `.spv` 着色器。

> 如需查阅早期补丁的设计背景与验收记录，可对照 [`doc/04-技术架构.md`](../../04-技术架构.md) 与 `doc/05-开发文档/` 中对应章节（`12`、`17`、`20`、`23`、`25`、`28`、`32`、`34`、`39`）。
