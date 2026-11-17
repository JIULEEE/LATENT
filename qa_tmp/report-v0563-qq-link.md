# report-v0563 · 设置「加入 QQ 群反馈」链接替换 + 拉起链三级化（真机验收 PASS）

版本 5603 / 0.56.3（2026-11-14）· 设备 2NP0224A10015764（arm64，1260×2844）

## 1 现象
1. v0.56.1 URL qun.qq.com/join.html?grp=1014548812：鸿蒙 QQ（com.tencent.mqq）不认领 qun.qq.com，
   裸 want 被拒，浏览器回落也不是加群界面。
2. aa start -U "https://qm.qq.com/q/vf1J8Fgd6a" 命令行可直达 QQ 加群页。
3. 0.56.3 首包（仅换短链、隐式 want）真机点行：hilog handled by qq/app-linking，但 aa dump -l
   FOREGROUND=com.huawei.hmos.browser（qun.qq.com 网页），mqq 仍 BACKGROUND——
   应用内隐式 https want 被浏览器默认处理者抢先（截图 qa_tmp/qq_step2_browser.jpeg）。
4. 只给 bundleName 不给 abilityName 的显式 want reject 16000019：QQ 的 qm.qq.com skill 为
   domainVerify:true App Linking（bm dump -n com.tencent.mqq 实证），普通匹配不通过。

## 2 改法
- services/openUrl.ets：QQ_GROUP_JOIN_URL 单一来源；joinQQGroup 三级：
  ① {bundleName:'com.tencent.mqq', abilityName:'EntryAbility', action:viewData, uri:短链}
  ② 裸 viewData want ③ openUrl 浏览器回落+toast；hilog 逐级 step1/2/3；QQ_GROUP_NUMBER 留作文案。
- S6Settings 行 sub=「群号 1014548812 · 点击拉起 QQ 加入【潜影交流群】」；app.json5 5603；
  changelog 0.56.3 三条置首；changelog.test.mjs 断言同步。

## 3 门禁
run.sh 44/0·167/0·102/0；check-invisibles 0；check-fr-table 218 引用 0 问题；
check-ui-compliance 69 图标 FAIL 0 WARN 0 PASS；build-hap --app SUCCESSFUL（.spv 45/45）；
build-app-release RESULT: PASS。

## 4 真机验收（终包）
- install：debug-profile sign hap 09364639…「install bundle successfully」；
  release-profile sign hap 9ff1a69a…报 9568322 not trusted app source（未 uninstall，需协调签名）。
- bounds：行 Row [108,1980][1152,2142]（162px≈52.6vp≥44）；chevron SymbolGlyph
  [1098,2034][1152,2088]（54×54px≈17.5vp≥16）；标题 [108,2006][466,2065]；sub [108,2072][1018,2116]。
- 点击 hilog：joinQQGroup step1 explicit qq want ok url=https://qm.qq.com/q/vf1J8Fgd6a（两次复现）。
- 前台：aa dump -l Mission #189 com.tencent.mqq:entry:EntryAbility state #FOREGROUND
  （原文 qa_tmp/aa_dump_final.txt）。
- 截图：qa_tmp/qq_t2_early.jpeg（QQ 转场加载中）→ qa_tmp/qq_t8_late.jpeg（QQ 原生
  【潜影交流群】页，群号 1014548812，分享群聊/编辑资料/发消息）。修复前浏览器态存证
  qa_tmp/qq_before_oldlink_0563.jpeg、qa_tmp/qq_step2_browser.jpeg。

## 5 结论
应用内点行 → 直接进 QQ 群界面 = PASS。产物：dist/LATENT-v0.56.3.app 14,900,171 B sha256 0467e0e5…。
遗留：release-profile 包真机安装 9568322（IDE debug 证书不被设备信任，同 0.56.1），需主会话协调签名。

## 6 主会话补记
- 过程迭代：首包（仅换短链 + 隐式 want）真机点行仍被浏览器抢（§1.3），故加第一级显式 want
  直达 com.tencent.mqq；只 bundleName 不 abilityName 被 16000019 拒（App Linking domainVerify），
  最终 bundleName+abilityName:'EntryAbility' 才走通。
- 真机上已安装验收包（debug-profile 签名 09364639），与 .app 同源码。
