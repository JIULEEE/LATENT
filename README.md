# LATENT · 潜影

**中文** · [English](README.en.md) · [贡献指南](CONTRIBUTING.md)

**SpektraLab 的 HarmonyOS NEXT 版本** —— 一台装在口袋里的胶片暗房。

LATENT（中文名「潜影」）是一款基于 ArkTS / ArkUI 的鸿蒙原生影像应用，把开源项目
[SpektraLab](https://github.com/JamesQiu2005/SpektraLab) 的胶片与相纸模拟引擎完整搬到
HarmonyOS 上：导入一张 RAW，选好胶片与相纸，几十秒内得到一张按物理过程建模的照片——
81 个波长穿过染料层，颗粒、光晕与成色剂耦合都按画幅的微米尺度计算，而不是 LUT 套色。

- 当前版本：**0.59.36**（bundle `com.latentfilm.app`）
- 目标平台：HarmonyOS NEXT（HarmonyOS 6.1.1 / API 24）
- 开源协议：**GPL-3.0**

## 界面

| 首页 | 编辑（材料 · 对比滑杆） | 市场（胶片墙） | 配方 |
|:--:|:--:|:--:|:--:|
| <img src="docs/screenshots/01-home.jpg" width="200" alt="首页"> | <img src="docs/screenshots/02-editor.jpg" width="200" alt="编辑"> | <img src="docs/screenshots/03-market.jpg" width="200" alt="市场"> | <img src="docs/screenshots/04-recipe.jpg" width="200" alt="配方"> |

## 功能特性

### 导入与解码

- **RAW**：`.DNG` `.CR2` `.CR3` `.NEF` `.ARW` `.SRF` `.SR2` `.ORF` `.RAF` `.RW2` `.PEF` `.SRW`
  —— LibRaw 原生解码，支持 2×2 Bayer 与线性 DNG，非 RAW 文件回落到系统 Image Kit
- **位图**：`.JPG` `.TIFF` 直接导入
- 相册 / 文件两条导入通路；导入即完成配光求解（`spk_solve`），随时换图不必重启

### 材料（胶片与相纸）

- 内置 **34 款官方 profile**，覆盖 **彩色负片 / 彩色反转 / 黑白负片 / 电影负片 /
  彩色相纸 / 黑白相纸 / 印片正片** 七个物理类别
- 材料详情页：每款 profile 的曲线、感光度与推荐用法
- 「不使用胶片」形态：只走相纸链路，做纯粹的黑白放相

### 四个编辑页签：材料 · 印相 · 前期 · 调色

- **印相**：曝光、曝光补偿、宽容度、局部对比、显影伽马、预闪、耦合量、
  高光收容、阴影提升、黑点 / 白点校正、分层颗粒与颗粒量、
  光晕（光晕量 / 扩散 / 去防光晕层）、眩光、扫描虚化 / 扫描光圈、滤镜、光源
- **前期**：画幅与片边尺度、镜头相关参数
- **调色**：HSL 三通道、亮度、饱和度、局部对比等常规调色项
- **局部调整**：线性渐变与圆形渐变两种遮罩，各自独立的曝光 / 亮度 / 饱和 /
  角度 / 范围 / 羽化

### 构图、边框与背印

- **10 种画幅**：135 全画幅、135 半格、645、6×6、6×7、6×8、6×9、XPAN、6×12、6×17，
  按真实胶片画幅比例加片边
- 裁切、旋转、水平翻转
- 边框：多种片边样式（含「135 半格」双联）、边距可调
- 背印：位置、字号、亮度、格式（拍摄参数）可调

### 配方（Preset）

- 官方配方 + 我的配方，支持命名保存、套用、删除
- 配方导入 / 导出（文件级），可跨设备共享
- **批量套用**：选中一张后一键套用到整个批次

### 导出与批印

- **JPEG · q95 · sRGB**，三档输出：分享 3400（长边 3400，最快）／
  标准原尺寸／高像素 24MP
- 渲染前给出耗时与尺寸预估；显存不足时自动退回 3400 长边并在界面上说明
- 分享链路复用已渲染成片，不重复渲染
- **批印**：整批素材按 3400 长边 JPEG 批量导出，取消语义为「当前项跑完后停止」

### 系统集成

- 触感反馈（`ohos.permission.VIBRATE`）
- 自动握持检测（`ohos.permission.DETECT_GESTURE`）
- 存储管理页：会话、缓存与导出产物的清理
- 诊断页、内置使用指南、隐私说明与关于页

## 技术架构

```
ArkTS / ArkUI (app/)                 页面、组件、视图模型、服务层
        │  NAPI 封装
        ▼
C++ 桥接层 (app/entry/src/main/cpp/)  LibRaw 解码 + 会话/渲染调度
        │  静态链接
        ▼
Vulkan 引擎 (engine-ohos/)            管线、胶片模拟、色彩与 IO（GPL-3.0）
```

引擎以静态库形式交叉编译到 OHOS（`libspektralab_engine.a` / `libspektralab_core.a` /
`libspk_volk.a`，并配套 45 个 SPIR-V 着色器），由 NAPI 层链接进 `liblatent.so`；
ArkTS 侧通过 `@ohos` native 接口与视图模型（VM）交互，UI 不直接触碰引擎内存。

## 仓库结构

| 路径 | 内容 |
|---|---|
| `app/` | HarmonyOS 工程：ArkTS 页面与组件、视图模型、服务层、资源（胶片 profile / LUT / 字体）、应用配置 |
| `app/entry/src/main/cpp/` | NAPI 桥接与 LibRaw 接入的 C++ 代码（`third_party/libraw` 为 LGPL-2.1 原样引入） |
| `engine-ohos/upstream/engine/` | 渲染引擎 C++ 源码（GPL-3.0）：Vulkan 管线、胶片模拟、色彩与 IO |
| `engine-ohos/scripts/` | OHOS 交叉编译、打包、签名、验收脚本 |
| `engine-ohos/patches/` | 引擎的 OHOS 移植补丁 |
| `engine-ohos/tests/` | 引擎与 ArkTS 层的测试与门禁 |
| `docs/screenshots/` | README 界面截图（640px 宽 JPEG） |

## 构建

**前提**：DevEco Studio 6.1.1+（HarmonyOS SDK 6.1.1 / API 24）、NDK 6.1.1、JDK 17，
Windows 上使用 Git Bash（所有脚本均为 bash）。

```bash
# 1. 定位 DevEco / SDK / NDK（脚本内默认值可用同名环境变量覆盖）
source engine-ohos/scripts/env.sh

# 2. 交叉编译引擎静态库与 SPIR-V → engine-ohos/build-verify/arm64/
bash engine-ohos/scripts/build-engine.sh --abi arm64

# 3. 出包
bash engine-ohos/scripts/build-hap.sh --app --no-sign   # 未签名 HAP：先用它验证能编过
bash engine-ohos/scripts/build-hap.sh --app             # 签名包（需先配置自己的签名）
```

也可以直接用 DevEco Studio 打开 `app/`，配置自动签名后 Run。

`app/entry/src/main/cpp/CMakeLists.txt` 会从 `engine-ohos/build-verify/<abi>/engine/` 链接
`libspektralab_engine.a`、`libspektralab_core.a`、`libspk_volk.a`，并引用
`engine-ohos/upstream/engine` 的头文件，因此第 2 步不能跳过。

常用脚本：

```bash
bash engine-ohos/scripts/build-engine.sh --abi arm64|x86_64|all   # 引擎
bash engine-ohos/scripts/build-hap.sh --app --abi x86_64 --no-sign # 模拟器联调包（无 Vulkan）
bash engine-ohos/scripts/build-hap.sh --app --rebuild-engine       # 连引擎一起重打
bash engine-ohos/tests/arkts/run.sh                                # ArkTS 单元测试
python engine-ohos/scripts/check-invisibles.py .                   # 隐藏字符检查
python engine-ohos/scripts/check-ui-compliance.py                  # UI 合规静态检查
```

## 签名

签名请使用你自己的证书：在 DevEco Studio 中打开 **Project Structure → Signing Configs**，
勾选自动签名或导入自备的 `.p12` / `.cer` / `.p7b` 即可，配置只写在本地、不会进入版本库。
命令行签名请参考 `engine-ohos/scripts/build-hap.sh` 与 `verify-release.sh` 中对
`hap-sign-tool` 的调用方式。

## 隐私

- **不联网**：不申请 `ohos.permission.INTERNET`，图片与配方绝不上传
- 仅声明两个安装即授予的普通权限：
  `ohos.permission.DETECT_GESTURE`（自动握持）、`ohos.permission.VIBRATE`（触感）
- 不收集、不上报任何个人数据；编辑、批印与导出全部在设备本地完成

## 项目来源与相关仓库

> 本项目是社区移植，不是上游官方版本。渲染引擎来自
> [andreavolpato/spektrafilm](https://github.com/andreavolpato/spektrafilm)，
> 应用形态与参数体系沿用 [SpektraLab](https://github.com/JamesQiu2005/SpektraLab)。

| 项目 | 地址 | 在 LATENT 里的角色 |
|---|---|---|
| **SpektraLab** | <https://github.com/JamesQiu2005/SpektraLab> | 上游桌面端应用：胶片/相纸 profile、参数体系与交互形态的来源 |
| **SpektraLab_library** | <https://github.com/JamesQiu2005/SpektraLab_library> | 上游共享库：色彩、profile 与打印链路的参考实现 |
| **spektrafilm** | <https://github.com/andreavolpato/spektrafilm> | 渲染引擎（Vulkan）：胶片模拟、颗粒、光晕、耦合的物理模型 |
| **SpektraLab for Android** | <https://github.com/SAINTTaiYi/SpektraLab-Android> | 姊妹移植工程：Android 侧的同源实现，可对照参考 |
| **LibRaw** | <https://github.com/LibRaw/LibRaw> | RAW 解码（LGPL-2.1，原样引入第三方目录） |

## 许可证

本项目以 **GNU General Public License v3.0** 发布，全文见 [`LICENSE`](LICENSE)。
渲染引擎同为 GPL-3.0（见 `engine-ohos/upstream/license/`），应用与其静态链接，
因此整体适用 GPL-3.0。

### 第三方组件

| 组件 | 位置 | 许可证 |
|---|---|---|
| LibRaw 0.22.2（原样引入） | `app/entry/src/main/cpp/third_party/libraw` | LGPL-2.1（见目录内 `LICENSE.LGPL`） |
| volk / Vulkan-Headers | `engine-ohos/upstream/engine/third_party` | MIT / Apache-2.0 OR MIT |
| 胶片 profile、LUT、字体等资源 | `app/entry/src/main/resources/rawfile/spk/` | 见各自来源与上游工程说明 |

## 致谢

- [SpektraLab](https://github.com/JamesQiu2005/SpektraLab) 与
  [spektrafilm](https://github.com/andreavolpato/spektrafilm) —— 胶片渲染内核与参数体系
- [SpektraLab for Android](https://github.com/SAINTTaiYi/SpektraLab-Android) —— 同源移植的对照参考
- [LibRaw](https://github.com/LibRaw/LibRaw) —— RAW 解码
- [volk](https://github.com/zeux/volk) —— Vulkan 函数加载器

## 反馈

欢迎通过 [Issues](https://github.com/JIULEEE/LATENT/issues) 反馈问题或提交 Pull Request。
