# LATENT · 潜影

> 一台装在口袋里的胶片暗房 —— HarmonyOS NEXT 原生胶片风摄影与调色应用。

LATENT（中文名「潜影」）是一款基于 ArkTS / ArkUI 的鸿蒙原生影像应用：导入 RAW / JPEG，在移动端完成胶片模拟、调色、裁切、批印与导出。本仓库是它的**应用层（UI / 交互 / 业务逻辑）**源码。

## 仓库范围

本仓库**只包含应用层**：

| 路径 | 内容 |
|---|---|
| `app/` | HarmonyOS 工程：ArkTS 页面与组件、视图模型、服务层、资源（胶片 profile / LUT / 字体）、应用配置 |
| `app/entry/src/main/cpp/` | NAPI 桥接与 LibRaw 接入的 C++ 胶水代码（`third_party/libraw` 为 LGPL-2.1 原样引入） |

**不包含**：渲染引擎（C++ 内核及其 OHOS 移植层）、引擎构建脚本、设计稿与内部开发文档。这些内容属于作者本地工作区，未随本仓库发布；因此**单独检出本仓库不能直接构建出安装包**（见下节）。

## 构建

前提：

- DevEco Studio 6.1.1+（HarmonyOS SDK 6.1.1 / API 24），NDK 6.1.1
- 原生层需要一个预编译的 `liblatent.so`。`app/entry/src/main/cpp/CMakeLists.txt` 会从工作区的 `engine-ohos/build-verify/<abi>/engine/` 链接 `libspektralab_engine.a` 等静态库，并引用 `engine-ohos/upstream/engine` 的头文件；缺少这些，native 编译会报「缺少预编译引擎静态库」并中止。

步骤：

1. 用 DevEco Studio 打开 `app/` 目录；
2. Project Structure → Signing Configs 配置你自己的自动签名（本仓库不提供任何证书）；
3. Run / Build Hap。

## 签名与密钥

本仓库**不含**任何签名材料：`app/signing/`（`.p12` / `.cer` / `.p7b` / `.csr` / 口令文件）已被 `.gitignore` 排除，`app/build-profile.json5` 的 `signingConfigs` 也已清空。请使用你自己的证书与 profile。

## 隐私

- 不申请 `ohos.permission.INTERNET`：应用完全不联网，图片不上传。
- 仅声明两个安装即授予的普通权限：`ohos.permission.DETECT_GESTURE`（自动握持）与 `ohos.permission.VIBRATE`（触感）。
- 不收集任何个人数据；编辑、批印与导出全部在设备本地完成。

## 许可证

本项目以 **GNU General Public License v3.0** 发布，见 [`LICENSE`](LICENSE)。上游渲染引擎同为 GPL-3.0，本应用与其链接，因此整体适用 GPL-3.0。

第三方组件：

| 组件 | 许可证 |
|---|---|
| LibRaw 0.22.2（`app/entry/src/main/cpp/third_party/libraw`，原样引入） | LGPL-2.1（见目录内 `LICENSE.LGPL`） |
| Vulkan-Headers（引擎侧） | Apache-2.0 / MIT |
| 胶片 profile、LUT、字体等资源 | 见各自来源与上游工程说明 |

## 致谢

- SpektraLab / SpektraFilm —— 胶片渲染内核（GPL-3.0）
- LibRaw —— RAW 解码
