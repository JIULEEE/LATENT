# 贡献指南（CONTRIBUTING）

**LATENT（潜影）** 是 SpektraLab 的 HarmonyOS NEXT 原生移植版。
**目录真相**：只有 `app/`（ArkTS/ArkUI + NAPI 桥接 + LibRaw）与 `engine-ohos/upstream/engine/`（Vulkan 渲染引擎 C++ 源码）最终进入 HAP；`engine-ohos/patches/` 为早期移植历史归档，当前引擎修改直接改 `engine-ohos/upstream/engine/`。

## 环境要求

- DevEco Studio 6.1.1+（HarmonyOS SDK 6.1.1 / API 24）、NDK 6.1.1、JDK 17
- Node.js（运行 ArkTS 纯函数单测）与 Python 3（运行静态门禁）
- Windows 下使用 **Git Bash**（`engine-ohos/scripts/*.sh` 均为 bash 脚本）

## 3 步构建与测试

```bash
# 1. 加载 DevEco / SDK / NDK 路径（可用同名环境变量覆盖）
source engine-ohos/scripts/env.sh

# 2. 交叉编译引擎静态库与 SPIR-V → engine-ohos/build-verify/arm64/
bash engine-ohos/scripts/build-engine.sh --abi arm64

# 3. 构建 HAP 与运行单元测试
bash engine-ohos/scripts/build-hap.sh --app --no-sign   # 仅改 ArkTS/NAPI；改引擎需加 --rebuild-engine
bash engine-ohos/tests/arkts/run.sh                     # ArkTS 单元测试
```

> 改了 `.ets` 后，单测全绿不等于能编译通过，务必跑一次 `build-hap.sh --app` 验证 hvigor 编译。
> 改了 shader 后务必执行 `engine-ohos/scripts/sync-shaders.sh`，避免 HAP 内旧 `.spv` 与 `.so` 不匹配。

## 5 项必跑门禁

提交或发版前必须全部通过：

```bash
bash engine-ohos/tests/arkts/run.sh                      # 1. ArkTS 单元测试
bash engine-ohos/scripts/verify-release.sh <hap> --submit # 2. Release HAP 验收校验
python engine-ohos/scripts/check-invisibles.py .         # 3. 隐藏/不可见字符检查
python engine-ohos/scripts/check-fr-table.py             # 4. FR 实现对照表一致性检查
python engine-ohos/scripts/check-ui-compliance.py        # 5. UI 合规静态检查（图标/转场/对比度）
```

## 关键命名与反直觉速查表

以下命名和结构均为历史演进或门禁绑定形成，**请按真相理解，勿随意重命名路径**：

| 现象 / 标识 | 真实含义与注意事项 |
|---|---|
| **7 层命名映射** | ① 仓库目录 `SpektraLab-oh` ② 应用英文名 `LATENT` ③ 中文名 `潜影` ④ Bundle ID `com.latentfilm.app` ⑤ NAPI 库 `liblatent.so` ⑥ 引擎静态库 `libspektralab_engine.a` / `libspektralab_core.a` / `libspk_volk.a` ⑦ 内置引擎资源 `app/entry/src/main/resources/rawfile/spk/` |
| **页面编号 `S0/S1/S2/S6/S7/S8` 断层** | 原设计稿的 `S3/S4/S5` 已合并为编辑器内浮层/抽屉或拆为独立语义命名页（如 `OnboardingPage`、`EditorGuidePage`），并非漏文件 |
| **`S1Home` / `S6Settings` / `S7Market`** | 虽放在 `pages/` 下，但实际是 `MainPage.ets` 承载的 Tab 子组件，不是独立路由页面 |
| **`DARK` 主题对象** | `DARK` 是全局动态主题**活对象**——浅色皮肤运行时同样读取 `DARK.*`；因静态合规门禁正则绑定 `DARK.`，暂保留该标识符 |
| **`debugService.ets`** | 历史原因承载了多项**核心生产偏好配置**，并非纯调试代码，切勿当作调试残余清理 |
| **`engine-ohos/build-verify/`** | **正式引擎静态库产出目录**，并非临时目录；`app/entry/src/main/cpp/CMakeLists.txt` 直接从 `engine-ohos/build-verify/<abi>/engine/` 链接 `.a` |
| **`engine-ohos/patches/`** | 早期移植阶段的补丁归档，不再作为构建输入；引擎改动直接提交到 `engine-ohos/upstream/engine/` |
| **根目录 `.gitignore`（`/*`）** | 采用 Fail-Closed 白名单策略，防止本地上游对照源码与临时目录误入库；新增顶层跟踪文件须显式加 `!/<path>` |

## 延伸规范与参考文档

- **`AGENTS.md`**（若本地工作区存在）：协作硬规则、华为审核 UI 合规红线（图标实测尺寸、热区、对比度、转场、挖孔避让）、性能纪律与已知事故清单。
- **`design/18-UI硬约束与单一来源.md`**：UI 冻结尺寸、液态玻璃（HDS 官方材质）与单一视觉出口规范；与旧设计稿冲突时以该文档为准。
- 许可证：本项目整体遵循 **GPL-3.0**（见根目录 [`LICENSE`](LICENSE)），提交代码即视为同意以 GPL-3.0 授权。
