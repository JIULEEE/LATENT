# report · 隐私托管适配（删除自建隐私弹窗）

> 根：`D:/12423/Documents/project/SpektraLab-oh` · 日期：2026-11-09 · 版本：v0.49.x（**本代理不改版本号**，由收口代理写 `app/AppScope/app.json5`）
> 触发：华为官方通知「您已接入平台隐私托管服务，建议您删除自行构建的隐私声明弹窗，防止应用首次打开时出现多次弹出隐私弹窗」。
> 范围：仅应用层（`app/entry/src/main/ets`）。**未构建、未改引擎、未改 shader、未改版本号。**

---

## 1 现象（改前）

1. 首启链：`EntryAbility` → `S0Splash` → **`if (!loadPrivacyAgreed()) → pages/PrivacyPage`** → 自绘「同意并继续 / 不同意退出应用」弹窗 → 同意后写 `privacy_agreed_v1` → 首页。
2. 同时 `PrivacyPage.aboutToAppear()` 还会主动调 `privacyManager.requestAppPrivacyConsent()`（AGC 弹窗）——**两个弹窗都会出现**。
3. 这正是通知说的「首次打开出现多次隐私弹窗」：托管弹窗（系统）+ 自建页（应用）。

## 2 改法（file:line）

| 文件:行 | 改动 |
|---|---|
| `app/entry/src/main/ets/pages/S0Splash.ets:11` | import 去掉 `loadPrivacyAgreed` |
| `app/entry/src/main/ets/pages/S0Splash.ets:38-42` | 删除「未同意 → PrivacyPage」整段；`const target = loadOnboardingSeen(context) ? 'pages/MainPage' : 'pages/OnboardingPage'` |
| `app/entry/src/main/ets/pages/PrivacyPage.ets:1-135`（整文件重写） | 只读政策页：删 `requestConsent/loadConsent/acceptLocally/goNext/agree/refuse/terminateSelf`；保留摘要正文 + 「用浏览器打开完整政策」(`:57` `openPolicy`)；`:47` `onBackPress(){ router.back(); return true; }`；`:125` `hideBackButton(false)`；`:33` `pageTransition()` 250ms 淡入淡出保留 |
| `app/entry/src/main/ets/services/privacyService.ets:1-12`（整文件重写） | 只剩 `PRIVACY_URL`（`:12`）。删除 `agcAgreed/loadConsent/requestConsent/acceptLocally/PrivacyMode/agreedIn` 与全部 `privacy_agreed` 读写 |
| `app/entry/src/main/ets/services/debugService.ets`（改前 `:139-177`） | 删除 `KEY_PRIVACY='privacy_agreed_v1'`、`KEY_PRIVACY_LEGACY='privacy_agreed'`、`loadPrivacyAgreed()`、`savePrivacyAgreed()`；`KEY_ONBOARDING`（现 `:140`）与 `loadOnboardingSeen()`（现 `:148`）及其 `guide_done` 迁移**原样保留** |
| `app/entry/src/main/ets/pages/AboutDetailPage.ets:96-101` | 入口本就是 `openUrl(context, PRIVACY_URL)`（`:99-100`），未改行为；仅注释从「与首启页」改为「与 AGC 上架表单/隐私托管」 |
| `app/entry/src/main/ets/pages/OnboardingPage.ets:5` | 注释「被谁用」去掉 `PrivacyPage` |
| `app/entry/src/main/ets/services/openUrl.ets:5` | 注释「被谁用」更新为只读政策页 |
| `app/entry/src/main/resources/base/profile/main_pages.json` | 未改（`pages/PrivacyPage` 保留，见 §4） |

`entryability/EntryAbility.ets` 无需改动：它一直只有 `windowStage.loadContent('pages/S0Splash')`，隐私分支从来不在 Ability 里，而在 `S0Splash`（`EntryAbility.ets` 全文件 grep 无 privacy）。

## 3 验收（静态）

```text
$ grep -rn "privacy_agreed\|requestAppPrivacyConsent" app/entry/src/main/ets
（无输出，count = 0 —— 连注释字面量也清掉了）

$ grep -rn "PrivacyPage" app/entry/src/main/ets
pages/PrivacyPage.ets:26:struct PrivacyPage {                        ← 自身定义
pages/PrivacyPage.ets:37:  ... exit PrivacyPage start ...            ← 自身转场日志
pages/PrivacyPage.ets:38:  ... exit PrivacyPage end ...
services/openUrl.ets:5:  * 被谁用：pages/PrivacyPage（只读政策页…）   ← 注释
services/privacyService.ets:4: * 被谁用：…、pages/PrivacyPage（只读政策页）← 注释

$ python -c "json.load(open('app/entry/src/main/resources/base/profile/main_pages.json'))"
main_pages.json valid
```

`grep` 证明：**没有任何 `router.pushUrl({ url: 'pages/PrivacyPage' })`**，即应用内无入口。

## 4 PrivacyPage 保留 or 删除：选择「保留」

- 按任务 #2 要求，页面已改造为**只读政策页**，因此保留文件与 `main_pages.json:4` 注册（系统深链/未来入口可直接复用，不阻断启动）。
- 代价：它当前是**无入口页面**（`grep` 见 §3）。若后续想清干净，删除 `app/entry/src/main/ets/pages/PrivacyPage.ets` + `main_pages.json` 第 4 行 + `openUrl.ets:5` / `privacyService.ets:4` 两处注释即可，无其它引用。
- 未选「删除」的原因：任务 #2 明确要求「PrivacyPage 改造为只读政策页 + 返回改为 router.back()」，保留改造结果更符合指令；且它不参与启动链，不产生第二弹窗。

## 5 启动链走查（改后）

```
EntryAbility.onWindowStageCreate
  └─ loadContent('pages/S0Splash')
       └─ S0Splash.aboutToAppear → projectStore().countProjects()
            └─ leave()  [SPLASH_MIN_MS=260]
                 ├─ loadOnboardingSeen() == false → router.pushUrl('pages/OnboardingPage')
                 └─ true                          → router.pushUrl('pages/MainPage')
                 （随后 router.clear()）
```

**S0Splash → MainPage 之间没有任何隐私判断、没有 PrivacyPage、没有 AGC 同意请求。**
首次启动的隐私声明只由 AGC 隐私托管弹出（系统侧，非本应用代码）。
`onboarding_seen`（`latent_onboarding_seen_v1`）首启引导未动。

## 6 未做 / 风险

- 未构建（按指令）；ArkTS 编译期风险点已自查：`PrivacyPage.ets` 无未使用 import、无删除符号引用；`debugService` 删除的函数无外部调用方（全仓 grep `loadPrivacyAgreed|savePrivacyAgreed|loadConsent|requestConsent|acceptLocally|agcAgreed|PrivacyMode` = 0）。
- 真机待补：首次安装应**只出现一次** AGC 托管弹窗；若真机上不弹，原因是 AGC 后台未启用隐私托管（此前 `privacyManager` 恒抛 1006700003），属 §7 待办，不是代码问题。

## 7 上线前 AGC 侧待办

1. AGC 控制台启用「隐私托管」。
2. 隐私声明填写并发布政策 URL（与 `services/privacyService.ets:12` 完全一致）：
   `https://agreement-drcn.hispace.dbankcloud.cn/index.html?lang=zh&agreementId=2076989633148810688`
3. 托管声明文案与本应用实际权限一致（无 `requestPermissions`、无 INTERNET）。
4. `doc/06-上架材料/04-上架检查清单.md` 的「隐私政策外链」行改为「AGC 隐私托管（已启用）」。

## 8 文档同步

- `doc/05-开发文档/79-转场动画与隐私合规.md` 追加 **§ 9 v0.49.x：改用 AGC 隐私托管，删除自建弹窗**（含改动表、静态验收、AGC 侧待办）。
