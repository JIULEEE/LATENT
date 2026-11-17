# 首启「使用指南 → 首页」转场时长修复（v0.47.8）

- 时间：2026-11-08
- 设备：模拟器 `127.0.0.1:5555`（x86_64 / emulator，1320×2856 px）
- 版本：**versionCode 4708 / versionName 0.47.8**（`app/AppScope/app.json5`，本轮唯一写入者）
- 结论：`replaceUrl` 在 API 20 上**完全不触发** `pageTransition`（onEnter/onExit 一次都不回调），
  改成 `pushUrl + 250ms 后 clear()` 后，首启「使用指南 → 首页」实测 **232 / 238 / 247 ms**（三次）。

## 1. 华为审核驳回原文

> 「转场动效时长过短。页面切换帧数为2帧, 切换时长为6ms。第1次启动软件，从使用指南跳到首页的时候。」

## 2. 三组实测表

探针：`[MOTION]` 时间戳（`console.info` → hilog `A03d00/JSAPP`，`hdc shell hilog | grep MOTION`）。
Δt = `PageTransitionEnter.onEnter(progress>=1)` − `onEnter(progress<=0)`（同一页同一回调的两次时间戳）。

| 走法 | 实现 | enter Δt（实测） | exit Δt | ≥200ms | 备注 |
|---|---|---|---|---|---|
| a 现状 | `router.replaceUrl({url:'pages/MainPage'})` | **0 ms（无回调）** | **0 ms（无回调）** | ❌ | 只打出 `[MOTION] onboarding finish tap t=1794127803101`，之后 `enter MainPage` / `exit OnboardingPage` 一次都没出现；与审核「2 帧 / 6ms」一致 |
| b push+clear | `router.pushUrl(...).then(() => setTimeout(() => router.clear(), 300))` | **247 / 238 / 232 ms**（三次） | 251 / 240 / 235 ms | ✅ | 与 S0Splash v0.46.2 已用的同一机制；`clear()` 后无第二次转场/无闪烁 |
| c 显式淡入淡出 | 离开页 `animateTo(250, pageCurve)` 把根节点 opacity 1→0，260ms 后 `replaceUrl`；进入页 `aboutToAppear` 里 16ms 后 `animateTo(250)` 0→1 | fadeOut **265 ms** / fadeIn **304 ms** | — | ✅ | 也能过 200ms，但多一份页面级 opacity 状态、两段动画之间有 ~100ms 空档（黑屏风险），且 `replaceUrl` 语义问题依旧存在 |

原始日志（节选，`t=` 为 `Date.now()` 毫秒）：

```
# (a) replaceUrl —— 只有点击时刻，没有任何 enter/exit 回调
16:50:03.101 JSAPP: [MOTION] onboarding finish tap t=1794127803101

# (b) pushUrl + clear —— 第 1 次
16:51:00.159 JSAPP: [MOTION] exit OnboardingPage start t=1794127860159
16:51:00.161 JSAPP: [MOTION] enter MainPage start    t=1794127860161
16:51:00.408 JSAPP: [MOTION] enter MainPage end      t=1794127860408   → 247 ms
16:51:00.410 JSAPP: [MOTION] exit OnboardingPage end t=1794127860410   → 251 ms

# (b) 第 2 次
16:51:20.329 exit OnboardingPage start t=1794127880329
16:51:20.330 enter MainPage start      t=1794127880330
16:51:20.568 enter MainPage end        t=1794127880568   → 238 ms
16:51:20.569 exit OnboardingPage end   t=1794127880569   → 240 ms

# (c) 显式淡入淡出
16:52:31.462 [MOTION] c fadeOut start t=1794127951462
16:52:31.727 [MOTION] c fadeOut end   t=1794127951727   → 265 ms
16:52:31.827 [MOTION] c fadeIn  start t=1794127951827
16:52:32.131 [MOTION] c fadeIn  end   t=1794127952131   → 304 ms
```

## 3. 最终实现（选 b，依据见 §4）

改动文件与行号：

| 文件 | 行 | 改法 |
|---|---|---|
| `app/entry/src/main/ets/pages/OnboardingPage.ets` | 119-130 | `finish()`：`replaceUrl` → `pushUrl({url:'pages/MainPage'}).then(() => setTimeout(() => router.clear(), 300))`；新增 `[MOTION] onboarding finish tap` |
| `app/entry/src/main/ets/pages/OnboardingPage.ets` | 440-451 | `pageTransition()` 补 `onEnter/onExit` 时间戳日志（enter/exit 各 start/end） |
| `app/entry/src/main/ets/pages/PrivacyPage.ets` | 56-70 | 同一路径族缺陷：`goNext()` 的 `replaceUrl` → `pushUrl + clear(300)`；新增 `[MOTION] privacy agree` |
| `app/entry/src/main/ets/pages/PrivacyPage.ets` | 34-40 | `PageTransitionExit` 补 `onExit` 时间戳日志 |
| `app/entry/src/main/ets/pages/MainPage.ets` | 166-170 | `PageTransitionExit` 补 `onExit` 时间戳日志（enter 日志 v0.46.2 已有） |
| `app/AppScope/app.json5` | 6-7 | `versionCode 4707 → 4708`、`versionName 0.47.7 → 0.47.8` |

规格未变（AGENTS §1.4）：`PageTransitionEnter/Exit({ duration: 250, curve: pageCurve() }).opacity(0)`，
字面量 250ms、弹簧 `curves.springCurve(0,1,228,30)`、纯淡入淡出（无 translate/offset/scale）、进/出同长。
`clear()` 在 300ms 后执行（> 250ms 转场），确保转场播完再清栈，不会截断动画。

## 4. 为什么选 b 而不是 c

1. **b 实测稳定 ≥200ms**（232/238/247，三次），且是**引擎自己的 pageTransition**——同一份 `pageTransition()` 代码对 `pushUrl` 生效，不存在「两套动画规范」。
2. b 与 `S0Splash` v0.46.2 的既有修法一致（该页注释已记录同一实测结论），后续维护只需记一条规则：**replaceUrl 不触发转场，首跳用 push + clear**。
3. c 虽然也达标，但需要在两个页面各加一个 opacity 状态并手动编排两段动画：进入页会常驻 `opacity(0→1)` 状态（影响所有进入 MainPage 的路径），两段之间还有 ~100ms 空档，黑屏/闪一帧的风险更高；而 b 没有新增视觉状态。

## 5. 同路径族回归

| 路径 | 机制 | 实测 |
|---|---|---|
| `S0Splash → MainPage`（已看过指南） | `pushUrl + clear`（v0.46.2 既有） | **231 ms**（`enter MainPage start t=1794128144377` → `end t=1794128144608`），未被本轮改动弄坏 |
| `S0Splash → PrivacyPage` | 同上 | exit S0Splash **286 ms**（`...103025` → `...103311`） |
| `PrivacyPage → OnboardingPage` | **本轮修复**（原 `replaceUrl`，实测 0 回调） | **238 ms**（`enter OnboardingPage start t=1794128107097` → `end t=1794128107335`），exit PrivacyPage 239 ms |
| `OnboardingPage → MainPage` | **本轮修复** | **232 ms**（`...110439` → `...110671`），exit 235 ms |
| `MainPage` 内部页签 | `HdsTabs.animationDuration(pageMotionDuration())` | 静态核对：`model/pageMotionMath.ets` 分档 220/250/300（<600 / ≤840 / >840 vp），本机窗口宽 <600vp ⇒ **220 ms**；`motion.test.mjs` 分档边界全过 |

返回栈验证：`OnboardingPage → MainPage` 后按返回键，**直接回桌面**（`uitest dumpLayout` 看到的是桌面图标，`aa dump -l` 里 `com.latentfilm.app` mission 仍在后台），
没有回到已看过的引导页 ⇒ `router.clear()` 生效、且没有双击穿透。

## 6. 模拟器截图（淡入淡出证据）

- `qa_tmp/shot-onb.jpeg` —— 引导页（跳转前）
- `qa_tmp/shot-t0.jpeg` —— **转场中途帧**：引导页文字与首页「还没有照片 / 导入照片 / 底栏」同时半透明叠在一起（纯淡入淡出，无位移）
- `qa_tmp/shot-main.jpeg` —— 首页（转场结束）

像素差（PIL，1320×2856，逐通道均值）：中途帧 vs 引导页 `[16.37, 13.20, 9.46]`，中途帧 vs 首页 `[3.46, 3.43, 4.89]` ⇒ 中途帧确实既不是起点也不是终点，是两页混合帧。
注：`snapshot_display` 单帧耗时约 250–400ms，抓到的中途帧已接近转场末段（更接近首页），因此与首页差值更小。

## 7. 门禁结果

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | **83 passed, 0 failed**（`ALL OK (gradeParams)`） |
| `bash engine-ohos/scripts/verify-release.sh dist/LATENT-v0.47.8-arm64-sign.hap --submit` | **RESULT: PASS** |
| `python engine-ohos/scripts/check-invisibles.py .` | 0 处不可见字符 |
| `python engine-ohos/scripts/check-fr-table.py` | 176 个引用，问题 0 个 |
| `python engine-ohos/scripts/check-ui-compliance.py .` | 44 处图标 · **FAIL 0 · WARN 0 · RESULT: PASS**（12/12 @Entry 页有 pageTransition） |

构建：`bash engine-ohos/scripts/build-hap.sh --app --rebuild-engine --clean`（arm64，引擎已重建，HAP 内 `.spv` 44/44）
+ `bash engine-ohos/scripts/build-app-release.sh`。

## 8. 产物

| 产物 | 大小 (B) | sha256 前 8 位 |
|---|---|---|
| `engine-ohos/dist/LATENT-v0.47.8-arm64-sign.hap` | 25,059,347 | `c209a454` |
| `engine-ohos/dist/LATENT-v0.47.8-arm64-unsigned.hap` | 28,060,159 | `48300e57` |
| `engine-ohos/dist/LATENT-v0.47.8.app` | 14,401,276 | `46637fea` |
| `engine-ohos/dist/LATENT-v0.47.8-x64-sign.hap`（模拟器验收用） | 28,318,135 | `dbbecf03` |

HAP 内 `module.json`：`versionName 0.47.8 / versionCode 4708`；`libs/arm64-v8a/liblatent.so` 1,468,688 B（2026-11-08 16:57）。

### 同轮另一代理的 v0.47.7 产物（**未覆盖**，仅记录）

| 产物 | 大小 (B) | sha256 前 8 位 |
|---|---|---|
| `LATENT-v0.47.7-arm64-sign.hap` | 25,052,020 | `93c37a73` |
| `LATENT-v0.47.7-arm64-unsigned.hap` | 28,058,583 | — |
| `LATENT-v0.47.7.app` | 14,400,753 | `bd5da5f5` |

> 备注：该代理的 0.47.7 产物时间戳为 16:53–16:54，与本轮模拟器包构建（16:53–16:54，`--abi x86_64 --clean`）时间重叠，
> 双方都未持构建互斥锁。本轮最终 arm64 包已在 16:57 于互斥锁下 `--clean` 全量重建，不受影响；
> 0.47.7 的产物是否被干扰未复核（不属于本轮范围）。

## 9. 真机状态

真机不在线，本轮全部结论为**模拟器验收，真机待补**（观感类结论按 AGENTS §2.5 不得以模拟器下最终判定）。
