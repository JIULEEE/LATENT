# report · v0.52.0 收口（2026-11-09）

包：`engine-ohos/dist/LATENT-v0.52.0-arm64-sign.hap` **25,448,544 B** sha256 `4d7a3020dfc1e8fee6221274e304dd5a8822005f4d0ee729a02c6b0260fad408`
`.app`：`engine-ohos/dist/LATENT-v0.52.0.app` **14,559,981 B** sha256 `cbdc48a3cd99c1820e6bdeab87d1083ee52fb39df030759032d21e7e240eadca`
x86_64 验收包：`LATENT-v0.52.0-x86_64-sign.hap` 29,376,392 B `7fce3df6…`；unsigned arm64 29,109,648 B `650ff42b…`。

版本：`app/AppScope/app.json5:5` `versionCode 5200`、`:6` `versionName "0.52.0"`（本轮唯一写入者）。

---

## 1 市场底部被胶囊遮挡（截图实证）

### 改动点

| file:line | 改动 |
|---|---|
| `app/entry/src/main/ets/pages/S7Market.ets:34` | 引入 `TAIL_BREATH, tabBarReserve`，不再用 `GLASS_BAR_BOTTOM_MIN` 自算 |
| `app/entry/src/main/ets/pages/S7Market.ets:61` | `const TAB_BAR_RESERVE = tabBarReserve() + TAIL_BREATH;`（几何唯一来源 + 8vp 呼吸） |
| `app/entry/src/main/ets/pages/S7Market.ets:158` | `PRESET_THUMB_H` 104 → **100**（360vp 屏卡片宽≈160vp，16:10；卡片总高≈155vp < 200） |
| `app/entry/src/main/ets/pages/S7Market.ets:1913` | 列表/提示区底部 padding 统一贴 `TAB_BAR_RESERVE` |
| `app/entry/src/main/ets/pages/S7Market.ets:2429` | 配方详情 Scroll 内容底部 `SPACE.l` → `TAB_BAR_RESERVE`（最后一个按钮让出整颗胶囊 + 8vp） |
| `app/entry/src/main/ets/pages/S7Market.ets:2588` | 配方配置面板底部同样贴 `TAB_BAR_RESERVE` |
| `app/entry/src/main/ets/pages/OnboardingPage.ets:56` | 新手教程第 2 步文案改为「胶囊切到『材料』→ 最底行子切换挑『胶片/相纸』」，去掉过期的「切到胶片」表述 |

### 实测验数（`uitest dumpLayout`，模拟器 1276×2848 px，1vp≈3.544px）

- 列表最后一张卡（Portra 人像）：说明文字 bottom **2442 px**，卡片 bottom ≈ **2470 px**；底部胶囊 `TabBar` top **2526 px** → 间距 **56 px ≈ 15.8vp ≥ 8vp，PASS**。
- 卡片预览 `Image` bounds `[84,686][596,1036]` = **512×350 px ≈ 144.5×98.8vp**（≈16:10 目标，卡片总高约 155vp ≤200vp）。
- 详情页（滚到底）：`导出文件 [56,1988][617,2142]`、`分享 [659,1988][1220,2142]`、`删除配方 [56,2184][1220,2338]`；胶囊 top **2526 px** → 最后可点元素 bottom 2338，余量 **188 px ≈ 53vp ≥ 8vp，PASS**。
- 截图：`qa_tmp/v0520/04_recipe_bottom.jpeg`、`06_detail_bottom.jpeg`；布局 `layout_04_recipe_bottom.json`、`layout_06_detail_bottom.json`。

---

## 2 版本、出包与门禁

### 出包

- `bash engine-ohos/scripts/build-hap.sh --app` → BUILD SUCCESSFUL，arm64 unsigned 29,109,648 B / 签名 HAP（debug）29,229,407 B。
- `bash engine-ohos/scripts/build-app-release.sh` → release HAP **25,448,544 B** + `.app` **14,559,981 B**，`versionCode 5100 -> 5200（递增，OK）`，SPIR-V 45/45。
- 模拟器包：`bash engine-ohos/scripts/build-hap.sh --app --abi x86_64` → 29,376,392 B，安装成功（`install bundle successfully`）。

### 门禁原文

```
bash engine-ohos/tests/arkts/run.sh
  all 7 checks passed
  tour: 9 组断言全部通过
  EXIT=0

bash engine-ohos/scripts/verify-release.sh <hap> --submit
  ok  SPIR-V 45 个（与 build-verify 一致）
  ok  versionName 0.52.0（与 app.json5 一致）
  ok  bundleName com.latentfilm.app / versionCode 5200
  ok  UI 合规静态自检（检查 57 处图标 · FAIL 0 · WARN 0 · RESULT: PASS）
  RESULT: PASS

python engine-ohos/scripts/check-invisibles.py .    → 0（EXIT=0）
python engine-ohos/scripts/check-fr-table.py        → 检查 198 个引用，问题 0 个（EXIT=0）
python engine-ohos/scripts/check-ui-compliance.py   → 57 处图标 · FAIL 0 · WARN 0 · RESULT: PASS（EXIT=0）
python engine-ohos/scripts/check-market-data.py     → films 28/28 · papers 7/7 · frames 10/10 · RESULT: PASS（EXIT=0）
```

全部通过，无门禁失败项。

---

## 3 模拟器验收（5 项）

| # | 项目 | 结果 | 关键证据 |
|---|---|---|---|
| 1 | 市场 › 配方卡片与详情不再纯黑；「示例」角标可见；最后一张卡完整露出 | **PASS** | 卡片 Image 区域 mean **79.4 / 79.4 / 78.3**（800T / Velvia / Portra，改前 28）；详情大图 mean **73.3**（改前 11）；「示例」角标在 `dumpLayout` 中可见；最后卡 bottom 2470 < 胶囊 2526（15.8vp 余量）。`03_recipe.jpeg`、`04_recipe_bottom.jpeg`、`06_detail_bottom.jpeg` |
| 2 | 详情「导出文件 / 分享」完整可见 | **PASS** | 两按钮 bottom 2142，删除配方 bottom 2338，胶囊 top 2526（余量 53vp）。`06_detail_bottom.jpeg` |
| 3 | 编辑器照片区只有分屏竖线，无琥珀横线、无斜线 | **PASS** | `Image [57,720][1219,1494]`；分段扫描剔除竖线附近后，暖色像素仅 145 px / 23 行（无成行横线），视觉仅白色竖分屏线。`09_editor.jpeg`、`18_tour_done.jpeg` |
| 4 | 使用指南 3 个板块与当前 4 页签 + 材料子切换一致 | **PASS** | 标题「126 条 · 8 组」；抽查「界面与顶栏」「材料 · 胶片（5 条）」「印相（18 条）」：均描述四格胶囊与材料内胶片/边框/相纸子切换，无「胶囊切到胶片」过期描述。`12_guide.jpeg`、`13_guide_material.jpeg`、`14_guide_print.jpeg` |
| 5 | 新手教程从设置重看能走完 6 步 | **PASS** | 设置重置后进编辑器出现 `1/6`；连续点击「下一步」推进至 `3/6 → 4/6 → 5/6 → 6/6`，最后点「完成」退出，教程消失且编辑器正常。`16_tour_step1.jpeg`、`17_tour_step6.jpeg`、`18_tour_done.jpeg` |

截图目录：`qa_tmp/v0520/`（含 `cap.sh`、`tap.py`、`layout_*.json`）。

---

## 4 未通过 / 遗留

- 本版 5 项模拟器验收全部 PASS，门禁全绿。
- **真机待验**：模拟器无 Vulkan，渲染观感、触感、转场时长与折叠/挖孔避让仍需真机复验（已写入 `doc/05-开发文档/11-真机测试清单.md` §15.49）。
