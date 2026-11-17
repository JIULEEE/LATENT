# Android 版 UI 调研：裁剪 / 旋转 / 调色面板

> 调研角色：LATENT/潜影 只读 UI 调研子代理。只读源码、不写代码、不构建。本报告只描述 Android 现状并给出可借鉴模式；**不修改任何源文件**。
> HarmonyOS 侧建议基于标准 ArkUI/ArkTS API 常识推导，**未**读取 `SpektraLab-oh/app/`（遵守「只在 Android 目录里读」约束），落地前需与 `engine-ohos/` 实际参数键名核对。

## 0. 范围、路径与前提（先读）

- **路径与用户给的不一致**：`D:/12423/Documents/project/SpektraLab-android` 不存在。实际 Android 源码在
  `D:/12423/Documents/project/SpektraLab-oh/SpektraLab-Android-master`（下称 **AND**）。
  已确认全盘只有这一份含 `CropOverlay` 的源码：`grep -rl "CropOverlay" --include="*.java"` 只命中
  `SpektraLab-Android-master/app/src/main/java/app/spektralab/MainActivity.java`。
- **全部 UI 都在这一个文件里**：`app/src/main/java/app/spektralab/MainActivity.java`（10008 行），纯 Java 代码构建，
  `app/src/main/res/` 下**没有任何 layout XML**（只有 4 类 drawable/values/mipmap）。
  下文所有 `MainActivity.java:NNNN` 均指此文件，可从 AND 根直接 grep 校验。
- **README 已过期，不要拿它当结论**：`README.md:74` 写着
  `- 片边（Film Edge）、日期后背、半格拼接、几何裁剪、批量导出等**引擎已实现但 UI 尚未接入**。`，
  但 `update.json:3` = `"latest_version_name": "1.5.0e"`，且
  `update.json:11` = `"修：选了非 3:2 的裁切比例再加片边必然报错；片门现在跟着裁切走"`、
  `update.json:14` = `"新增：竖幅裁切 2:3 / 3:4 / 4:5"`、
  `update.json:16` = `"修：撤销对分级与曲线无效"`，
  证明裁剪/旋转/分级 UI **都已实现**。以代码为准。
- **先回答三个需求**：用户要的「图片上直接拖的边框手柄」「点一下转 90° 的按钮」，Android **都有现成实现**；
  「HSL / lift / gamma / gain 三个滑块太挤」Android **根本没有 HSL / lift / gamma / gain 这些控件**，它靠「分页 + 单滑杆复用 + 色轮」来避免堆叠。
  `grep -icE "\bhsl\b|\bgamma\b|\bgain\b" app/src/main/java/app/spektralab/MainActivity.java` = **0**；
  `lift` 只出现在 `maxLift`（`MainActivity.java:207`、`MainActivity.java:3887` 的「提升上限」冲印物理参数）和英文注释里。

### 0.1 全局导航结构（"不挤"的第一层）

- 顶层 6 个页签：`MainActivity.java:5337`
  `final String[] names = {"胶片", "冲印", "光学", "尺度", "构图", "边框"};`
  `buildTabs()` = `MainActivity.java:5333`，每格 58dp，选中项底部 26×3dp 蓝条（`MainActivity.java:5341-5352`）。
- 6 个面板按同一顺序加入 `panelHolder`：`MainActivity.java:1457-1462`；`setTab(int active)` = `MainActivity.java:6476`。
- **再点当前页签 = 收起整个参数面板**：`onTabClicked` `MainActivity.java:5358-5367` → `setPanelCollapsed(boolean)` `MainActivity.java:5369`。这是"一屏放不下"时的主要逃生口。
- 每个面板头部是 `sectionHead(String title, Runnable reset)` `MainActivity.java:2442-2455`：左侧标题（如 `"COMPOSITION / 构图"`），右侧 `重置当前页`，**只重置本页**。
- 「构图」页内部再分 2 个子页签（裁切 / 旋转）：`buildComposePanel()` `MainActivity.java:4172-4190`、
  `composeTabView(String text, int page)` `MainActivity.java:4192-4196`、`showComposePage(int page)` `MainActivity.java:4206-4229`。
- 「光学」页内部再分 5 个子页签：`MainActivity.java:3036`
  `final String[] cats = {"亮度", "颜色", "效果", "曲线", "分级"};`
  `buildViewPanel()` `MainActivity.java:3030-3076`，`showViewPage(int page)` `MainActivity.java:3081-3087`，
  每页套一个 `CappedScroll(this, dp(280))`（`MainActivity.java:3051`，类定义在 `MainActivity.java:5198`）
  —— **单个子页最高 280dp，超了滚动**，这是"不堆在一起"的硬约束。

---

## 1. 裁剪（crop）：直接在图片上拖的边框手柄

### 1.1 Android 现状

**结论：Android 就是用户要的那种手势裁剪。** 一个覆盖在画布 `FrameLayout` 上的自绘 `View`，四个角画 L 形手柄，
单指拖角缩放、拖框内移动，九宫格辅助线，外部压暗，可选锁比例，最小尺寸限制，且**拖动只是提案、点「应用裁切」才生效**。

#### 1.1.1 挂载与生命周期

- `cropOverlay` 字段：`MainActivity.java:116` `private CropOverlay cropOverlay;`
- 加入舞台：`MainActivity.java:1367-1369`
  ```java
  cropOverlay = new CropOverlay();
  cropOverlay.setVisibility(View.GONE);
  stage.addView(cropOverlay, new android.widget.FrameLayout.LayoutParams(-1, -1));
  ```
  `stage` 是 `FrameLayout`（`MainActivity.java:1304-1305`），`compare`（`CompareView`，画照片）在 `MainActivity.java:1311` 先加入，
  `cropOverlay` 在它**之上**铺满 `match_parent`。→ 对应 ArkUI 就是 `Stack { Image(...); CropOverlay(...) }`。
- **只在「构图 → 裁切」子页可见**，两处守卫：
  - `showComposePage` `MainActivity.java:4221`：`final boolean show = activeTabIndex == 4 && page == 0;`
    `MainActivity.java:4222-4226` 设 `VISIBLE/GONE` 并 `cropOverlay.sync(...)`。
  - `setTab` `MainActivity.java:6482`：`cropOverlay.setVisibility(active == 4 && composeSubPage == 0 ? View.VISIBLE : View.GONE);`
  代码注释 `MainActivity.java:4217-4220` 说明：只按 `page==0` 判断会让裁切框常驻在所有页面上（曾经的 bug「裁切框一直在画布上」）。

#### 1.1.2 坐标系：一切归一化到 0..1，且跟随缩放/平移

- 字段 `MainActivity.java:4593-4598`
  ```java
  private final class CropOverlay extends View {
      private final android.graphics.RectF image = new android.graphics.RectF();
      private float nx = 0f, ny = 0f, nw = 1f, nh = 1f;
      private float aspect = 0f;                 // picture w/h; 0 = free
      private int drag = 0;                      // 0 none, 1 move, 2 TL, 3 TR, 4 BL, 5 BR
      private float downX, downY, sx, sy, sw, sh;
  ```
- `void sync(float x, float y, float w, float h, float a)` `MainActivity.java:4602-4605` → `invalidate()`。
- `private void pullImage()` `MainActivity.java:4607-4609`：`if (compare != null) image.set(compare.imageRect());`
- `private float px(float n) { return image.left + n * image.width(); }` / `py` `MainActivity.java:4611-4612`。
- `imageRect()` 来自 `CompareView` `MainActivity.java:6857`：`android.graphics.RectF imageRect() { return new android.graphics.RectF(dst); }`
  `dst` 是 fit/zoom/pan 后的实际图片矩形（`MainActivity.java:6698`，zoom/pan 字段 `MainActivity.java:6709-6712`），
  注释 `MainActivity.java:6706-6709`：**"Everything stays in `dst`, so the crop frame and any other overlay that asks `imageRect()` follows the zoom for free."**
  → 手柄永远贴在照片上，而不是贴在屏幕上。

#### 1.1.3 怎么画（onDraw，`MainActivity.java:4614-4660`）

- 外部压暗：`0x99000000`，用 **4 个 drawRect** 拼出"挖洞"（`MainActivity.java:4619-4623`），不是 Path/裁剪。
- 白色边框：`Paint.Style.STROKE`、`strokeWidth = dp(1.4f)`、`0xFFFFFFFF`、`canvas.drawRect(l, t, r, b, edge)`（`MainActivity.java:4625-4630`）。
- **九宫格**：`MainActivity.java:4632-4641`，`strokeWidth = dp(0.8f)`、`0x66FFFFFF`，
  `for (int i = 1; i < 3; ++i)` 各画一条竖线 + 一条横线（i/3）。
- **四个角的 L 形手柄**：`MainActivity.java:4643-4659`
  ```java
  grip.setStrokeWidth(dp(3f)); grip.setColor(0xFFFFFFFF);
  final float arm = Math.min(dp(22), Math.min(r - l, b - t) * 0.28f);
  canvas.drawLine(l, t, l + arm, t, grip);
  canvas.drawLine(l, t, l, t + arm, grip);
  canvas.drawLine(r, t, r - arm, t, grip);
  canvas.drawLine(r, t, r, t + arm, grip);
  canvas.drawLine(l, b, l + arm, b, grip);
  canvas.drawLine(l, b, l, b - arm, grip);
  canvas.drawLine(r, b, r - arm, b, grip);
  canvas.drawLine(r, b, r, b - arm, grip);
  ```
  每角 2 条短线共 8 条；**臂长有上限** `min(22dp, 短边×0.28)`，框很小的时候手柄不会互相打架。
  只画角、**不画边中点手柄**（没有 8 向拉伸，只有 4 角 + 整体移动）。
- 比例卡片上的缩略形状是另一个类 `RatioMark` `MainActivity.java:4763-4790`
  （`onDraw` `MainActivity.java:4775`，`pad = density*7`，`w=boxW; h=boxW/aspect; if (h>boxH){h=boxH; w=boxH*aspect;}`，居中 `drawRect`）。

#### 1.1.4 手势（onTouchEvent，`MainActivity.java:4673-4713`）

- 命中判定 `private int cornerAt(float x, float y)` `MainActivity.java:4662-4671`：
  ```java
  final float tolerance = dp(30);
  if (Math.hypot(x - l, y - t) < tolerance) return 2;   // TL
  if (Math.hypot(x - r, y - t) < tolerance) return 3;   // TR
  if (Math.hypot(x - l, y - b) < tolerance) return 4;   // BL
  if (Math.hypot(x - r, y - b) < tolerance) return 5;   // BR
  if (x > l && x < r && y > t && y < b) return 1;       // 框内 = 移动
  return 0;                                            // 框外不接管
  ```
  **30dp 圆形热区**（比 22dp 的可视手柄大），框外返回 0 让手势穿透给下层缩放/平移。
- `ACTION_DOWN`（`MainActivity.java:4677-4686`）：`hit==0` 直接 `return false`；否则记 `downX/downY/sx/sy/sw/sh`，
  并 `getParent().requestDisallowInterceptTouchEvent(true)` 防止父容器抢滚动。
- `ACTION_POINTER_DOWN`（`MainActivity.java:4687-4693`）：`drag = 0;` 然后
  `return compare != null && compare.onTouchEvent(e);` —— **第二根手指显式转发给图片的捏合手势**；
  注释说明 Android 不会把已由本 View 接管的手势重新分发给兄弟 View，必须手动转。
- `ACTION_MOVE`（`MainActivity.java:4694-4699`）：`getPointerCount() > 1` → 转发 `compare.onTouchEvent(e)`；否则 `applyDrag(e.getX(), e.getY())`。
- `ACTION_UP / ACTION_CANCEL`（`MainActivity.java:4700-4710`）：`drag != 0` → `commitCrop()`，
  **不触发渲染**；否则 `compare.onTouchEvent(e)` 收尾捏合。
- `private void applyDrag(float x, float y)` `MainActivity.java:4715-4748`（约束逻辑核心）：
  ```java
  final float dxN = (x - downX) / Math.max(1f, image.width());
  final float dyN = (y - downY) / Math.max(1f, image.height());
  final float min = 0.04f;                              // 最小尺寸
  if (drag == 1) {                                      // 整体移动，夹在画布内
      nx = Math.max(0f, Math.min(1f - sw, sx + dxN));
      ny = Math.max(0f, Math.min(1f - sh, sy + dyN));
  } else {
      final float ax = (drag == 2 || drag == 4) ? sx + sw : sx;   // 对角为锚点
      final float ay = (drag == 2 || drag == 3) ? sy + sh : sy;
      float mx = (drag == 2 || drag == 4) ? sx + dxN : sx + sw + dxN;
      float my = (drag == 2 || drag == 3) ? sy + dyN : sy + sh + dyN;
      mx = Math.max(0f, Math.min(1f, mx)); my = Math.max(0f, Math.min(1f, my));
      float w = Math.abs(mx - ax), h = Math.abs(my - ay);
      if (aspect > 0.0001f && image.width() > 0f) {
          final float aspN = aspect * (image.height() / image.width());
          if (w / Math.max(1e-5f, h) > aspN) h = w / aspN; else w = h * aspN;
      }
      w = Math.max(min, Math.min(1f, w)); h = Math.max(min, Math.min(1f, h));
      nx = Math.max(0f, Math.min(1f - w, (mx < ax) ? ax - w : ax));
      ny = Math.max(0f, Math.min(1f - h, (my < ay) ? ay - h : ay));
      nw = w; nh = h;
  }
  invalidate();
  ```
  **锁比例的关键一行**：`final float aspN = aspect * (image.height() / image.width());`
  —— `aspect` 是"照片像素 w/h"，而归一化坐标被照片自身宽高比拉伸过，所以必须先换算成归一化空间的比例，否则锁出来的比例是错的。
- `private void commitCrop()` `MainActivity.java:4750-4762`：只写 4 个 `pendingCrop*`，
  `cropRatioIndex = -2;  // hand-dragged: no card owns this shape`，`showComposePage(0)` 刷新摘要，**不渲染**。

#### 1.1.5 比例卡片 / 自由比例 / 锁比例

- 卡片条在 `buildCropPage()` `MainActivity.java:4237-4358`：`HorizontalScrollView` + `LinearLayout` 横排，
  卡片 **76dp × 94dp**（`MainActivity.java:4273`），内含 `RatioMark` 44dp + 比例名 + 片门名。
- 数据源：`MainActivity.java:411-415` `EDGE_LABELS` / `EDGE_IDS`（10 个片门：135 全画幅、135 半格、135 XPan、645、6×6、6×7、6×8、6×9、6×12、6×17）；
  `MainActivity.java:441-443` `EDGE_RATIOS`（`36.25/24.3, 24.0/18.0, 65.0/24.0, 56.0/41.5, 1.0, 69.5/56.0, 76.0/56.0, 84.0/56.0, 112.0/56.0, 168.0/56.0`）；
  `MainActivity.java:460-462` `EDGE_RATIO_LABELS`（"3:2","4:3","65:24","4:3","1:1","5:4","4:3","3:2","2:1","3:1"）；
  `MainActivity.java:429-430` `PORTRAIT_LABELS = {"2:3","3:4","4:5"}` / `PORTRAIT_RATIOS = {2f/3f, 3f/4f, 4f/5f}`；
  `MainActivity.java:439` `PORTRAIT_GATES = {"135","135_half","120_6x7"}`。
  第 1 张卡是 `原始`（`index = -1`，`MainActivity.java:4249-4269`），点它回到整幅；竖幅卡追加在片门卡之后（`MainActivity.java:4278-4301`）。
- 选中边框 `cardBorder(boolean active)` `MainActivity.java:2689-2694`：`GradientDrawable`，选中 `UI_BLUE` 描边。
- `private void applyCropRatio(int index)` `MainActivity.java:4394-4419`：居中切出**最大内接窗口**
  `if (want >= have) { pendingCropW = 1f; pendingCropH = have / want; } else { pendingCropW = want / have; pendingCropH = 1f; }`，
  `pendingCropX = (1f - pendingCropW) * 0.5f; pendingCropY = (1f - pendingCropH) * 0.5f;`
- 当前锁的比例由 `private float cropAspectForSelection()` `MainActivity.java:4369-4376` 给出，`0f` = 自由；
  在 `showComposePage` `MainActivity.java:4223-4225` 传给 `cropOverlay.sync(pendingCropX, pendingCropY, pendingCropW, pendingCropH, cropAspectForSelection())`。
  `cropRatioIndex = -2`（手拖）会让 `cropAspectForSelection()` 落到 `0f` → **自由比例**。
  `MainActivity.java:4585-4591` 的类注释明确："Once a card has fixed a shape, the corners keep that shape while they scale (... the opposite corner is the anchor...); With 原始 or a hand-dragged frame the ratio is free and the corners move independently."
- `private float originalAspect()` `MainActivity.java:4231-4235`（用 `importedWidth/importedHeight`，**未经旋转**的原始尺寸）；
  `private float currentAspect()` `MainActivity.java:4364-4366`：`return originalAspect() * (geometryCropW / Math.max(1e-4f, geometryCropH));`

#### 1.1.6 「提案 → 应用」两层状态（很重要，避免重复裁剪）

- 字段 `MainActivity.java:87-95`：`pendingCropX/Y/W/H` 与 `MainActivity.java:118-119` `geometryCropW/H/X/Y`。
  注释 `MainActivity.java:87-94`：以前拖动直接写 `geometry_crop_*` 并渲染，导致"照片在框下变了 / 框被应用两次 / 裁切后边框没跟着图片"。
- 手势只改 `pendingCrop*`；`取消` / `应用裁切` 两个按钮在 `MainActivity.java:4321-4349`。
- `private void commitPendingCrop()` `MainActivity.java:4421-4465` 把嵌套窗口合成一个：
  ```java
  final float nw = geometryCropW * pendingCropW;
  final float nh = geometryCropH * pendingCropH;
  final float nx = geometryCropX + pendingCropX * geometryCropW;
  final float ny = geometryCropY + pendingCropY * geometryCropH;
  geometryCropW = Math.min(1f, nw);  geometryCropH = Math.min(1f, nh);
  geometryCropX = Math.max(0f, Math.min(1f - geometryCropW, nx));
  geometryCropY = Math.max(0f, Math.min(1f - geometryCropH, ny));
  ```
  然后清空 `pending*`、`cropRatioIndex = -1`、`commitCompose()`、`showComposePage(0)`。
- 摘要文字 `private String cropSummary()` `MainActivity.java:4378-4383`：`"整幅 · 未裁切"` 或 `"保留 %.0f%% × %.0f%%（按对角缩放）"`。

#### 1.1.7 与旋转 / 镜像 / 片门的联动

- **裁剪与 90° 旋转彼此独立、共用同一个归一化窗口**：`geometryTurns` `MainActivity.java:82`、
  `geometryRotation` `MainActivity.java:117`、`geometryFlipH/V` `MainActivity.java:96` 全部是引擎 geometry 节点参数，
  由 `applyParamsTo(...)` `MainActivity.java:8853` 一次写出（`MainActivity.java:8894-8897` 的格式串、
  `MainActivity.java:8940-8943` 的实参）：
  `"geometry_crop_x/y/w/h":%.6f`、`"geometry_rotation_deg":%.3f`、`"geometry_quarter_turns":%d`、`"geometry_flip_h/v":%s`。
  注释 `MainActivity.java:80-81`："Composition is part of the frame's Look, and goes through the engine's geometry node -- never a second bitmap transform at export time."
  → **UI 不做 Bitmap 旋转，画布上的框始终按未旋转的照片坐标画**，所以转 90° 不需要重算框。
- 「构图」页注释 `MainActivity.java:4159-4171`：裁剪/旋转原本是「尺度」页底部的三个下拉，因为"它们改变的是画面形状而不是尺度"被拆成独立页。
- `private void resetComposePanel()` `MainActivity.java:4564-4581`：**只重置当前子页**（裁切页重置 crop，旋转页重置 turns/rotation/flip），
  注释 `MainActivity.java:4558-4563` 说明一个「重置」同时抹掉刚框好的裁剪是陷阱。
- **「锁片门比例」约束**：`commitPendingCrop()` `MainActivity.java:4436-4452` 在应用裁剪时把所选卡片的片门一起带过去：
  `want = cropRatioIndex < EDGE_IDS.length ? EDGE_IDS[cropRatioIndex] : PORTRAIT_GATES[cropRatioIndex - EDGE_IDS.length];`
  若不同则改 `overscanFormat` 并用 `gateMm(String id)`（`MainActivity.java:465-468`）同步 `filmFormatMm`。
  原因见 `MainActivity.java:417-420` / `MainActivity.java:433-438`：引擎拒绝给不同形状的片门印片边（5% 容差），
  否则报 `"a 1365 x 1012 frame is not the 135 gate's shape"`；竖幅卡必须映射回真实片门的竖版，否则会被拒绝。
- **与 EXIF 旋转无关**：`rotateForOrientation(Bitmap bitmap, int orientation)` `MainActivity.java:8662-8682`
  （`Matrix.postRotate(90)` / `postRotate(-90)` + `postScale(-1,1)`）只在导入时纠正相机方向，属于解码阶段，不进 geometry 参数。

### 1.2 可借鉴点（具体到控件/手势/坐标/约束）

1. **手柄画在图片上，不画在屏幕上**：`Stack` 上层一个铺满的透明自绘层，坐标统一走 `imageRect()`（`MainActivity.java:4607-4612`、`MainActivity.java:6857`），
   缩放/平移后手柄自动跟随，无需重算。
2. **手柄形制**：4 角 L 形（每角 2 条 3vp 白线，臂长 `min(22vp, 短边×0.28)`）+ 1.4vp 白边框 + 0.8vp/40% 白九宫格 + 外部 60% 黑压暗（4 个矩形拼洞）。
   全部数值见 `MainActivity.java:4619-4659`。
3. **命中热区 30vp 圆形**（`Math.hypot`），可视手柄只有 22vp，容错大但不会误吞外层滚动；框内 = 移动，框外 = 不接管（`MainActivity.java:4662-4671`）。
4. **只有 5 种拖拽模式**：`drag = 0/1/2/3/4/5`，`ACTION_DOWN` 一次判定后锁定，整段手势不再改模式（跨过对角也保持原角）。
   `sx/sy/sw/sh` 存按下瞬间快照，`dxN/dyN` 用增量而非绝对坐标，避免跳变。
5. **对角锚点 + 比例锁**：锚点公式 `MainActivity.java:4723-4724`；比例锁公式
   `aspN = aspect * (image.height() / image.width()); if (w/h > aspN) h = w/aspN; else w = h*aspN;`（`MainActivity.java:4734-4738`）。
   最后再夹 `nx = max(0, min(1-w, ...))` 保证窗口不出界。
6. **最小尺寸 `min = 0.04f`**（归一化，`MainActivity.java:4718`），同时 `arm` 有上限防止小框手柄互压。
7. **提案/提交两段式**：`pendingCrop*` ↔ `geometryCrop*`，嵌套窗口合成公式 `MainActivity.java:4427-4434`；
   `取消` + `应用裁切` 按钮（`MainActivity.java:4321-4349`）。拖动过程**不触发渲染**，只在「应用」后
   `commitCompose()`（`MainActivity.java:4548-4554`）→ `applyParams()` + `renderImage()`。
8. **比例以「可见形状卡片」呈现**：`RatioMark`（`MainActivity.java:4763`）把 3:2 / 1:1 / 6:17 直接画成对应比例的空心框，比写数字直观；
   横排 `HorizontalScrollView`，切卡后 `scroll.post(() -> scroll.scrollTo(cropScrollX, 0))` 恢复滚动位置（`MainActivity.java:4300-4302`）。
9. **卡片 = 片门**：每张卡带 `EDGE_IDS` + `EDGE_MM`，应用裁剪时同步 `overscanFormat`/`filmFormatMm`（`MainActivity.java:4436-4452`）——这是「锁片门比例」的实际实现。
10. **多指让位**：第二根手指立刻放弃裁剪手势，把事件转给图片捏合缩放（`MainActivity.java:4687-4693`）；窗口级 `dispatchTouchEvent` 兜底捏合（`MainActivity.java:2468-2547`）。

> 注：`applyCropRatio` 上方的注释（`MainActivity.java:4385-4393`）仍写着
> `"There is no free-drag box yet -- the four numbers can carry one, but the gesture does not exist"`，
> 但 `CropOverlay` 已实现自由拖拽——**这是滞后注释，别被它误导**。

### 1.3 移植到 HarmonyOS 的注意事项

- **容器**：`FrameLayout` → `Stack`。`Image`/`Canvas` 先放，`CropOverlay` 作为后一个子组件 `width('100%').height('100%')`；
  用条件渲染 `if (this.activeTab === 4 && this.composeSubPage === 0) { CropOverlay() }` 复刻 `MainActivity.java:4221` / `:6482` 的双重可见性守卫，
  否则裁切框会常驻所有页面。
- **Rect**：Android `RectF` → ArkTS 没有同名的可变 `RectF`。用 `@ohos.graphics.common2D` 的 `common2D.Rect`（`left/top/right/bottom`），
  或自定义 `interface ImageRect { left:number; top:number; right:number; bottom:number }` 并自己写 `width()/height()`（ArkTS 严格模式不鼓励给接口加方法）。
  **务必让图片组件把 `imageRect` 作为共享状态暴露**（`@Provider`/`@Consumer`、`@Link` 传 `@ObservedV2` 对象），
  复刻 `CompareView.imageRect()` 单一数据源（`MainActivity.java:6857`）。
- **绘制**：两种方案
  - (a) `Canvas(canvasRenderingContext)` + `RenderingContextSettings(true)`，`onReady` 里用
    `fillRect`（4 块压暗）、`strokeRect`（边框）、`moveTo/lineTo/stroke`（九宫格 + 8 条 L 形手柄）、`lineWidth`/`strokeStyle`。
    一一对应 `Canvas.drawRect/drawLine`（`MainActivity.java:4614-4660`）。
  - (b) 声明式：`Shape`/`Rect`/`Line`/`Path` 组件绑定 `@State` 数值，状态变自动重绘。
  ⚠️ **ArkUI 没有 `invalidate()`**：`Canvas` 是命令式的，必须在每次 `onTouch`/`PanGesture.onActionUpdate` 里显式调用同一个 `draw()` 方法
  （把 `MainActivity.java:4614` 的 `onDraw` 抽成一个普通方法），或选 (b) 让框架驱动重绘。这是最容易踩的坑。
- **手势**：
  - `MotionEvent` → `onTouch(event: TouchEvent)`（`event.touches[]` 相当于 `getPointerCount()`/`getX(i)`，
    `event.type` 为 `TouchType.Down/Move/Up/Cancel`），或 `PanGesture({ fingers: 1, distance: 1 })` 配
    `.onActionStart/.onActionUpdate/.onActionEnd/.onActionCancel`。
  - `ACTION_POINTER_DOWN` 手动转发 `compare.onTouchEvent(e)` 的模式**不要照抄**：ArkUI 建议在同一组件上用
    `GestureGroup(GestureMode.Parallel)` 组合 `PanGesture`（裁剪/平移）与 `PinchGesture`（缩放），
    让两个识别器共享全部触点；或用 `GestureGroup(GestureMode.Exclusive)` + `.priorityGesture` 控制优先级。
  - `parent.requestDisallowInterceptTouchEvent(true)`（`MainActivity.java:4684`）无直接等价物 → 用
    `.hitTestBehavior(HitTestMode.Block)` / `HitTestMode.Transparent` 控制命中穿透，并在 overlay 的 `onTouch` 中对热区外不消费。
  - 命中判定 30vp：ArkTS 用 `Math.hypot(x - l, y - t) < 30`（`onTouch` 与 `Canvas` 同为 vp 单位，保持一致即可，不必 `vp2px`）。
- **单位**：`dp()` → `vp`。照抄 `30` / `22` / `3` / `1.4` / `0.8` / `min=0.04` 这几个数
  （`MainActivity.java:4663,4648,4645,4628,4635,4718`）。
- **状态管理**：`nx/ny/nw/nh` 用 `@State`，`pendingCrop*` 与 `geometryCrop*` 分两组存；
  `cropRatioIndex` 的三个语义要保留（`-1` 原始 / `-2` 手拖自由 / `>=0` 卡片索引），`MainActivity.java:4369-4376`。
- **比例锁公式必须原样搬**：归一化空间被照片宽高比拉伸，`aspN = aspect * (imageH/imageW)`（`MainActivity.java:4735`）。
  直接拿 `aspect` 比较会得到错误比例。
- **引擎对接**：Android 侧参数键 `geometry_crop_x/y/w/h`、`geometry_quarter_turns`、`geometry_rotation_deg`、`geometry_flip_h/v`
  （`MainActivity.java:8894-8897`）。移植时先确认 `engine-ohos` 的 `setParams` 是否同名；若同名可直接沿用「不做 Bitmap 变换」的设计。
- **片门联动可裁剪范围**：Android 的 `overscanFormat`/`filmFormatMm` 同步（`MainActivity.java:4436-4452`）是为片边印刷服务的，
  若 OHOS 版**没有 overscan/片边功能，这段可以整体删掉**，反而更简单；若有，则必须一起搬，否则非 3:2 裁剪会渲染失败。
- **横向卡片条**：`HorizontalScrollView` → `Scroll(scroller) { Row() {...} }.scrollable(ScrollDirection.Horizontal)`，
  用 `Scroller.scrollTo({ xOffset, yOffset })` + `onDidScroll` 复刻 `cropScrollX` 保持滚动位置（`MainActivity.java:4300-4302`）。
- **对话框输入**：Android `editNumber` 用 `AlertDialog` + `EditText`（`MainActivity.java:3488-3516`）→ ArkUI `CustomDialog` / `promptAction` + `TextInput`。

---

## 2. 旋转（rotate）：点一下转 90° 的按钮

### 2.1 Android 现状

**结论：Android 同时提供「一下 90° 的圆形按钮」和「±45° 精细角度滑杆」**，两者并存、语义分离。
用户要的 90° 按钮就是 `circleAction("↺", "向左 90°", () -> turnBy(-1))`。

- 位置：顶层「构图」页（`activeTabIndex == 4`）→ 子页签「旋转」(`composeSubPage == 1`)，
  `buildRotatePage()` `MainActivity.java:4467-4517`；子页签在 `MainActivity.java:4180-4181`。
- 四个圆形按钮一行等分（`MainActivity.java:4495-4510`）：
  ```java
  row.addView(circleAction("↺", "向左 90°", () -> turnBy(-1)), cell);
  row.addView(circleAction("↻", "向右 90°", () -> turnBy(1)), cell);
  row.addView(circleAction("⇆", "水平翻转", () -> {
      geometryFlipH = !geometryFlipH; showComposePage(1); commitCompose(); }), cell);
  row.addView(circleAction("⇅", "垂直翻转", () -> {
      geometryFlipV = !geometryFlipV; showComposePage(1); commitCompose(); }), cell);
  ```
- `private void turnBy(int direction)` `MainActivity.java:4542-4546`：
  ```java
  geometryTurns = ((geometryTurns + direction) % 4 + 4) % 4;
  commitCompose();
  ```
  **每次正好 90°，模 4 循环**，没有自由角度累积；`+4)%4` 处理负数。
- `private View circleAction(String glyph, String caption, Runnable tap)` `MainActivity.java:4519-4540`：
  46dp × 46dp 圆形（`GradientDrawable` `OVAL` + `stroke(dp(1), UI_LINE)`，`MainActivity.java:4526-4531`），
  中间 15sp 字形（↺ / ↻ / ⇆ / ⇅），下面 8sp 汉字说明，**圆形和文字都 `setOnClickListener`**（扩大点击热区，`MainActivity.java:4532-4538`）。
- 精细角度（**另一个独立控件，不替代 90° 按钮**）：`MainActivity.java:4468-4492`
  - 读数 `TextView` 显示 `"%.1f°"`（16sp，居中，32dp 高）。
  - `ScrubBar bar = new ScrubBar(this); bar.setMax(900); bar.setProgress(Math.round((geometryRotation + 45f) * 10f));`
    → 范围 **±45.0°，步进 0.1°**；`onProgressChanged`: `geometryRotation = (value - 450) / 10f;`
  - `bar.setResetTarget(450, ...)` 双击滑杆圆点归零（`ScrubBar` 见下文）。
  - `onStopTrackingTouch` 才 `commitCompose()`，**不是每次 progress 变化都渲染**。
  - 页脚说明 `MainActivity.java:4513-4516`：`"角度 ±45°；双击滑杆上的圆点归零。翻转和 90° 是整幅换向，画面不变形。"`
- `private void commitCompose()` `MainActivity.java:4548-4554`：`applyParams()` → `showingOriginal=false; setOriginalVisual(false); renderImage();`
  **"One write, one render: every control on this page ends here."**
- `resetComposePanel()` `MainActivity.java:4564-4581` 在旋转子页把 `geometryTurns=0; geometryRotation=0f; geometryFlipH/V=false`。
- **旋转状态会随 Look 持久化**：`Look` 序列化 `MainActivity.java:754-761`
  （`gturn`/`grot`/`gcw`/`gch`/`gcx`/`gcy`/`gcri`/`gfh`/`gfv`），反序列化 `MainActivity.java:852-859`；
  恢复 Look 时 `MainActivity.java:2107-2111` 明确把 `pendingCrop*` 重置为整幅
  （"A restored Look describes the file's crop, not a proposal."）。
- `private static final class ScrubBar extends SeekBar` `MainActivity.java:531-619`：
  `thumbSlop = (int)(26 * density)`（`MainActivity.java:541`）、`setResetTarget(int progress, Runnable action)` `MainActivity.java:552`、
  `thumbX()` `MainActivity.java:557-560`、`onTouchEvent` `MainActivity.java:562-610`（**只有拖圆点才动，点轨道无效**；300ms 内双击圆点复位；
  `ACTION_UP` 手动触发 `onStopTrackingTouch`）、`seekTo(float x)` `MainActivity.java:612-618`。
  注释 `MainActivity.java:522-529`："One JNI call per gesture rather than one per hundredth of a stop."

### 2.2 可借鉴点

1. **90° 是按钮，不是滑杆**：`↺ / ↻` 两个 46dp 圆形按钮 + 汉字标签，一步一档、模 4 循环（`MainActivity.java:4542-4546`）。
   glyph + caption 双层都可点，热区比视觉大。
2. **把「换向」和「校正角度」拆成两个控件、写进两个不同参数**：
   `geometryTurns`（0..3 整幅换向、不变形）vs `geometryRotation`（±45° 精细角度）；再加 `geometryFlipH/V` 两个镜像按钮。
   页脚一句话讲清区别（`MainActivity.java:4513`）。
3. **四个操作并排一行、等分权重**（`MainActivity.java:4495-4510`），不占竖向空间；读数单独一行 16sp。
4. **只在手势结束时提交一次**：`onStopTrackingTouch → commitCompose()`（`MainActivity.java:4490-4492`），
   `ScrubBar` 的 `ACTION_UP` 主动 fire `onStopTrackingTouch`（`MainActivity.java:602-605`），避免拖动中每帧调引擎。
5. **双击滑杆圆点归零**：`setResetTarget(450, ...)` + 300ms 判定（`MainActivity.java:552-555`、`MainActivity.java:572-578`）。
6. **重置只管当前子页**（`MainActivity.java:4564-4581`），旋转归零不会抹掉刚框好的裁剪。

### 2.3 移植到 HarmonyOS 的注意事项

- 圆形按钮 → `Button`/`Text` 组合：`Text('↺').width(46).height(46).borderRadius(23).border({width:1,color:UI_LINE})`
  + 下方 `Text('向左 90°').fontSize(8)`，两者共用 `onClick`。四个用 `Row() { ... }.justifyContent(FlexAlign.SpaceEvenly)`，
  每个子组件 `.layoutWeight(1)` 复刻 `new LinearLayout.LayoutParams(0, -2, 1f)`。
- `geometryTurns` 用 `@State turns: number = 0`，`onClick(() => { this.turns = ((this.turns + dir) % 4 + 4) % 4; this.commitCompose(); })`
  —— **ArkTS 里 `%` 对负数返回负值，`+4)%4` 必须保留**。
- ±45° 精细角度 → ArkUI `Slider({ min: -45, max: 45, step: 0.1, value: this.rotation })` + `.onChange((v, mode) => ...)`；
  但 Android 的「只有圆点可拖 / 双击圆点归零」`Slider` 不提供，需要自定义：
  `Stack` + 自绘轨道/圆点 + `PanGesture`（`onActionUpdate` 按 `x/width` 换算）+ `TapGesture({ count: 2 })` 复位，
  并在 `onActionEnd` 才 `commitCompose()`。
- `commitCompose()` 统一成 ArkTS 里一个方法：`this.applyParams(); this.renderImage();`，
  所有构图控件（4 个按钮 + 滑杆 + 镜像）都走它，避免多处重复渲染逻辑。
- 90° 换向**不要**用 ArkUI 的 `.rotate({ angle: 90 })` 去做真实图像变换——Android 是把 `geometry_quarter_turns` 交给引擎
  （`MainActivity.java:80-81`），预览/导出一致且不会二次重采样。若 OHOS 引擎无此参数，再考虑 `Matrix4`/`PixelMap` 变换，但要注意与裁剪窗口的顺序。
- 状态持久化：Android `Look` 用 `JSONObject`（`MainActivity.java:754-761`）；ArkTS 侧对应 `Preferences`/`AppStorageV2` 或
  `@ObservedV2` + `PersistenceV2`，恢复时记得把 `pendingCrop*` 清成整幅（`MainActivity.java:2110-2111`）。
- 顶层页签「再点收起面板」（`MainActivity.java:5358-5367`）在 ArkUI 用 `if (!this.panelCollapsed) { Panel() }` 条件渲染即可。

---

## 3. HSL / Lift-Gamma-Gain / 调色 UI：怎么分组才不挤

### 3.1 Android 现状（先说清「没有 HSL/LGG」）

**Android 版没有名为 HSL 的控件，也没有 lift / gamma / gain 三个滑块。**
`grep -inE "\bhsl\b|\bgamma\b|\bgain\b" app/src/main/java/app/spektralab/MainActivity.java` → 0 命中；
`lift` 只作为 `maxLift`（`MainActivity.java:207`、`MainActivity.java:3887` 的「提升上限」，冲印物理参数 0.25..12.0）与英文散文出现。
所以「LGG 与 HSL 各自在面板里的位置与形态」这个问题的准确答案是：**它们被拆散成 4 个互斥的子页 + 1 个色轮 + 1 组曲线，从不并列摆放**。
功能等价物如下：

#### 3.1.1 「光学」页的 5 个互斥子页（`MainActivity.java:3030-3076`）

`cats = {"亮度", "颜色", "效果", "曲线", "分级"}`（`MainActivity.java:3036`），
`TextView` 小页签高 26dp、等分一行（`MainActivity.java:3040-3048`），
`showViewPage(int page)` `MainActivity.java:3081-3087` 只把 1 个 `viewPages[i]` + 对应 `viewScrolls[i]` 设 `VISIBLE`，其余 `GONE`。
**每页套 `CappedScroll(this, dp(280))` 限高**（`MainActivity.java:3051`）。

| 子页 | 构建方法 | 控件形态 |
|---|---|---|
| 亮度 | `buildTonePage` `MainActivity.java:3204-3224` | 8 条 `adjustRow` 滑杆：相机曝光 -4..4、曝光 -3..3、对比/亮度/高光/阴影 -100..100、黑场/白场 0..50；顶部「复位」按钮 |
| 颜色 | `buildColourPage` `MainActivity.java:3226-3245` | 先复用 `buildWhiteBalancePage`（`MainActivity.java:3166-3202`：7 个白平衡预设 chips + 解码色温 2000..12000 + 解码色调 -150..150，这两个 `redecode=true` 会**重新解码**），再用文字分组标题 `"调色 / TONE"` 隔开，下面 4 条滑杆：色温/色调/饱和度/自然饱和度（-100..100），每条带一句 hint |
| 效果 | `buildEffectsPage` `MainActivity.java:3457-3462` | 只有 1 条「暗角」滑杆 + 一段说明，把光晕/眩光/镜头模糊**指向别的页** |
| 曲线 | `buildCurvesPage` `MainActivity.java:3464-3486` | 5 个通道 chips `{"RGB","亮度","R","G","B"}` + 一个 150dp 的 `CurveView`；提示 `"拖动控制点；空白处点一下加点，最多 8 个"` |
| 分级 | `buildGradingPage` `MainActivity.java:3247-3283` | **4 个影调分区 chips `{"主","阴影","中间调","高光"}`（`MainActivity.java:3250`）+ 1 个 196dp 色轮 + 1 条「明亮度」滑杆** |

#### 3.1.2 「分级」= LGG 的功能等价物（色轮，不是三条滑杆）

- 数据：`MainActivity.java:2934-2937`
  ```java
  /** Four-zone colour balance: hue in degrees, amount 0..1, lightness -1..1. */
  private final float[] cbHue = new float[4];
  private final float[] cbSat = new float[4];
  private final float[] cbLum = new float[4];
  ```
  4 个分区 × 3 个数 = 12 个参数，但 UI 上**同一时刻只显示 1 个分区的 1 个色轮 + 1 条滑杆**（`cbZone` `MainActivity.java:3285`）。
- `buildGradingPage` `MainActivity.java:3247-3283` 注释："Four zones, one wheel -- Lightroom's shape: pick the tonal range, then drag a dot. Hue is the angle, saturation the distance from grey."
  切 chip 只改 `cbZone` 并 `colorWheel.invalidate()`（`MainActivity.java:3258-3265`）。
- `private final class ColorWheel extends View` `MainActivity.java:3300-3453`：
  - `private float radius() { return Math.min(getWidth(), getHeight()) / 2f - dp(6); }` `MainActivity.java:3309`。
  - `buildDisc(int size)` `MainActivity.java:3311-3334`：逐像素生成 HSV 圆盘（`hue = toDegrees(atan2(-dy, dx))`、`hsv[1] = d`、`Color.HSVToColor`），
    边缘用 `alpha = 255 * min(1, (1-d)*24)` 淡出。
  - `onDraw` `MainActivity.java:3336-3394`：虚线半径轨道 `new DashPathEffect(new float[]{dp(3), dp(4)}, 0f)`；
    **外圈实心手柄 dp(8)**（颜色 = 当前色相，`HSVToColor`）只管色相；
    **内圈空心手柄 dp(9)**（3 层 Paint：深色填充 + UI_INK 描边 + 半透明白描边）只管饱和度；中心 dp(4) 小圈。
  - `onTouchEvent` `MainActivity.java:3396-3436`：圆外 `d > radius() + dp(12)` 直接 `return false`
    （**不抢列表滚动**，注释 `MainActivity.java:3399-3403`）；
    `dragMode = d > radius() * 0.84f ? 1 : 2;`（`1` = 外圈色相，`2` = 盘内饱和度，
    注释 `MainActivity.java:3404-3408` 说明一次拖动同时改两者曾是 bug）；
    `ACTION_UP` 才 `pushViewAdjust(); applyParams(); renderImage();`。
  - `private boolean applyWheelTouch(android.view.MotionEvent e, int mode)` `MainActivity.java:3438-3451`：
    mode1 `hue = toDegrees(atan2(dy,dx)); cbHue[cbZone] = hue > 180f ? hue - 360f : hue;`；
    mode2 `cbSat[cbZone] = max(0, min(1, d/radius()))`（纯距离，不摆动色相）。
  - 读数 `refreshCbReadout()` `MainActivity.java:3289-3295`：`"色相 %d°   饱和度 %.0f%%"`。
- 唯一并列的滑杆是 `adjustRow(page, "明亮度", -1f, 1f, () -> cbLum[cbZone], ...)`（`MainActivity.java:3281-3282`），
  即「分区亮度」。**LGG 的 lift/gamma/gain 在这里被表达为「阴影/中间调/高光 3 个分区 + 主 1 个」，每个分区共用一个色轮，永不三滑杆并排。**

#### 3.1.3 「颜色」页 = 全局 HSL 的功能等价物

`buildColourPage` `MainActivity.java:3226-3245` 用**文字小标题 + 说明段落**做视觉分组：
上半 `"白平衡（解码）/ WHITE BALANCE"`（`MainActivity.java:3167`），
中间 `"调色 / TONE"`（`MainActivity.java:3230`）+ 两行说明
`"上面两个 = 解码时改（等于换一种光拍，会重新解码）；下面两个 = 冲印后再偏色（立刻生效，亮部会跟着平移）。"`（`MainActivity.java:3231-3233`），
下面才是色温/色调/饱和度/自然饱和度。**关键：把「会重新解码的参数」和「即时生效的参数」在视觉上隔开，并用一句话解释代价。**

#### 3.1.4 通用滑杆 `adjustRow`（`MainActivity.java:3088-3164`）

`private void adjustRow(LinearLayout parent, String title, float lo, float hi, java.util.function.Supplier<Float> get, java.util.function.Consumer<Float> set, boolean redecode)` `:3088`
与含 `String hint` 的重载 `:3095`：
- 一行「标题（9sp）+ 数值（9sp 蓝）」，数值可点 → `editNumber` 弹窗输入（`MainActivity.java:3488-3516`，"Lightroom's tap the number"）。
- 下面一条 `ScrubBar`（`setMax(1000)`），`refresh` Runnable 注册到 `viewRefreshers`（`MainActivity.java:3111-3117`）。
- `setResetTarget` 双击圆点回默认值（`MainActivity.java:3122-3132`）。
- `onStopTrackingTouch` 才提交：`redecode=true` 走 `redecodeWithWhiteBalance()`，否则 `applyParams() + renderImage()`（`MainActivity.java:3143-3156`）。
- `hint` 是可选的一行 7.5sp 说明（`MainActivity.java:3158-3162`）——**每条滑杆自带解释，不需要额外帮助页**。

#### 3.1.5 「冲印」页：22 个参数只用 1 条滑杆（最强的「别堆在一起」模式）

`buildOpticsPanel()` `MainActivity.java:3807-3917`：
- 一条 `ScrubBar knobBar`（`MainActivity.java:3830-3853`）+ 一个 `HorizontalScrollView knobStrip`（`MainActivity.java:3855-3865`，固定 78dp 高）。
- `private void knob(String label, String glyph, float lo, float hi, java.util.function.Consumer<Float> set, java.util.function.Supplier<Float> get)` `MainActivity.java:3919-3953`
  只往条里加 **52×34dp 矩形 chip**（字母 glyph + 7.5sp 名称），共 22 个（`MainActivity.java:3868-3896`：
  放大曝光 E、高光保护 H、暗部保护 S、颗粒 G、光晕 ○、光晕增强 +、乳剂散射 ~、散射半径 ◍、眩光 ✳、镜头模糊 ◌、
  黄滤镜 Y、品红滤镜 M、滤镜强度 C、预闪 ⚡、曲线柔度 ∿、提升上限 L，以及 8 个 0/1 开关）。
- `selectKnob(int index)` `MainActivity.java:3955-3959` → `refreshKnob()` `MainActivity.java:3963-3972`
  把当前参数的名字/值/hint 显示到**同一条**滑杆上；`refreshKnobChips()` `MainActivity.java:4138-4155` 只高亮选中 chip。
- 注释 `MainActivity.java:3818-3823`："twenty-two parameter names are a vocabulary, not an explanation" → 用一行 `knobHintView` 解释当前那一个。
  注释 `MainActivity.java:3890-3891`："the panel has one slider by design, and a second kind of control would be a second thing to explain."
- 数据结构 `private static final class Knob` `MainActivity.java:364`、`private final ArrayList<Knob> knobs` `:375`、`private int activeKnob` `:376`。

#### 3.1.6 曲线（`CurveView` `MainActivity.java:3708-3804`）

`onDraw` `MainActivity.java:3725-3754`：3×3 网格 + 64 点样条曲线（`curveAt` Hermite，`MainActivity.java:3690-3705`）+ dp(4) 方形控制点；
`onTouchEvent` `MainActivity.java:3756-3802`：`dp(26)` 内找最近点拖动（`MainActivity.java:3762-3768`），空白点新增（上限 8），
`ACTION_MOVE` 把 x 夹在相邻点 ±0.005 之间（`MainActivity.java:3777-3785`），`ACTION_UP` 才 `pushViewCurves()` + 渲染。
5 个通道 chips 共用这**一个**方形（`MainActivity.java:3465-3480`）。
`pushViewAdjust()` `MainActivity.java:3577-3586` 把 24 个数（含 4×3 分级）一次传给
`SpektraLabEngine.setViewAdjust(double[] values)`（`app/src/main/java/app/spektralab/engine/SpektraLabEngine.java:468-470`）；
曲线走 `setViewCurves(double[] packed)`（`SpektraLabEngine.java:473-475`）；
参数总入口 `public void setParams(String paramsJson)`（`SpektraLabEngine.java:237`）。

#### 3.1.7 分组 / 折叠 / 复位的其它细节

- `resetViewPanel()` `MainActivity.java:3545-3574`：`switch (viewPage)` **只清当前子页**（case 4 分级才清 `cbHue/cbSat/cbLum`），
  注释 `MainActivity.java:3538-3543`："The chips are five different tools that happen to share a page; one button that wipes all of them is a trap."
- `sectionHead` 每个顶层面板一个「重置当前页」（`MainActivity.java:2442-2455`）。
- `refreshViewPanel()` `MainActivity.java:3527-3534` 统一跑 `viewRefreshers` + 重绘 `curveView`/`colorWheel` + `refreshCbReadout()`。
- 面板可整体收起（`MainActivity.java:5358-5367` / `setPanelCollapsed` `MainActivity.java:5369`）。
- `outlineBox(boolean selected)` `MainActivity.java:3518-3525` 给分组套细边框。

### 3.2 可借鉴点（针对「HSL、lift、gamma、gain 三个滑块太挤」）

1. **别把 HSL / LGG 放在同一屏**：Android 把它们拆成 5 个互斥子页（亮度 / 颜色 / 效果 / 曲线 / 分级），
   一屏只显示一个子页，每页还有 `CappedScroll 280dp` 限高（`MainActivity.java:3051`）。顶层 6 页签 → 光学 5 子页，两级分页。
2. **LGG 用「分区 chips + 一个复用的色轮」替代三条滑杆**：
   `{"主","阴影","中间调","高光"}` 4 个 chip 共用一个 196dp `ColorWheel`（`MainActivity.java:3250`、`:3273-3274`），
   色相 = 角度（外圈 >0.84R 带）、饱和度 = 半径（内盘），另加**唯一一条**「明亮度」滑杆（`:3281-3282`）。
   12 个参数压成 1 轮 + 1 杆 + 1 行 chip。
3. **HSL 拆成「全局颜色」与「解码白平衡」两段，中间用标题 + 说明隔开**（`MainActivity.java:3226-3245`），
   并明确标注哪些参数会触发**重新解码**（`redecode=true`），哪些是即时生效。避免用户把代价不同的控件混看。
4. **N 个参数 / 1 条滑杆 / 1 条横向 chip 条**（`MainActivity.java:3807-3959`）：
   如果一定要保留很多标量参数，这是最省纵向空间的做法——点 chip 切换当前参数，共用一条滑杆 + 一行「标题/值/hint」。
   可直接套用到 HSL 的 H/S/L 与 LGG 的 lift/gamma/gain：**6 个 chip + 1 条滑杆**，而不是 6 条滑杆。
5. **每条滑杆自带 hint**（`adjustRow` 的 `hint` 参数 `MainActivity.java:3158-3162`）、数值可点输入（`MainActivity.java:3488-3516`）、
   双击圆点归零（`MainActivity.java:3122-3132`）——在不增加控件数量的前提下补齐可用性。
6. **只在手势结束提交**（`onStopTrackingTouch` / `ACTION_UP`），拖动中不重渲染，避免滑杆堆叠时的卡顿。
7. **重置按子页作用域**（`MainActivity.java:3545-3574`），不会一按就清掉别的分组。
8. **色轮不要让手势抢滚动**：圆外 `radius()+12dp` 返回 false（`MainActivity.java:3399-3403`）；
   外圈/内盘用 `0.84 * radius` 分带（`MainActivity.java:3404-3411`），避免一次拖动同时改色相与饱和度。
9. **曲线也是「5 通道 chips + 1 个方形」复用**（`MainActivity.java:3464-3486`），同一套「选择器 + 单一编辑区」模式。

### 3.3 移植到 HarmonyOS 的注意事项

- **两级分页**：顶层用 `Tabs`/`TabContent`（6 页）或 `Row` + `@State activeTab`；
  子页用 `Row` 的 `Text` chips + `if/else` 或 `Stack` + `.visibility()` 控制 5 个分组。
  Android `showViewPage` 是 `VISIBLE/GONE`（`MainActivity.java:3081-3087`），ArkUI 里**优先条件渲染 `if`**，能真正卸载不显示的控件。
- **限高滚动**：`CappedScroll(dp(280))`（`MainActivity.java:5198`）→ `Scroll() { Column() {...} }.constraintSize({ maxHeight: 280 })`
  或 `.constraintSize({ maxHeight: '280vp' })`；注意 ArkUI `Scroll` 需要子组件高度确定才生效。
- **色轮**：`Canvas` + `RenderingContextSettings(true)`，`onReady` 里逐像素写 `ImageData`（对应 `buildDisc` `MainActivity.java:3311-3334`），
  或用 `createConicGradient` / `createRadialGradient` 避免 O(n²) 像素循环。
  手柄用 `Circle`/`Shape` 声明式组件绑定 `@State hue/sat`，比每帧重画整盘更省。⚠️ 同样**没有 `invalidate()`**，
  需要在 `onTouch` 里调重绘方法或让 `@State` 驱动声明式重绘。
  `0.84 * radius` 分带、`radius()+12vp` 外不接管（`MainActivity.java:3399-3411`）照搬。
- **曲线**：`Canvas` + `Path`（`moveTo/lineTo/bezierCurveTo`），`onTouch` 找最近控制点（`dp(26)` → 26vp），
  或用 `Shape`/`Path` 声明式；`@State points: number[][]` 驱动重绘，`onActionEnd` 才提交。
- **滑杆**：`Slider({ value, min, max, step })` + `.onChange((value, mode) => ...)`。
  Android「拖动中只改 UI、松手才提交」对应 `mode === SliderChangeMode.End`（或 `Click`/`Moving` 分流）；
  「数值可点输入」→ `Text` + `onClick` 打开 `CustomDialog` / `promptAction.openCustomDialog` + `TextInput({ type: InputType.Number })`；
  「双击圆点归零」→ `TapGesture({ count: 2 })`，内置 `Slider` 不支持，需自绘。
- **1 条滑杆 + N 个 chip** 模式在 ArkTS 里最自然：`@State activeKnob: number`，
  `Slider` 的 `value` 绑定 `this.params[this.activeKnob].value`，`onChange` 写回数组；
  `Row` 里 `ForEach` 渲染 chip，`.border({ width: active ? 2 : 1, color: active ? UI_BLUE : UI_LINE })` 复刻 `refreshKnobChips()`（`MainActivity.java:4138-4155`）。
  ⚠️ ArkTS 中直接修改数组元素**不会触发 UI 刷新**，需用 `@ObservedV2`/`@Trace` 或整体替换数组（移植时最易出的 bug）。
- **引擎接口**：Android 用 `SpektraLabEngine.setViewAdjust(double[])`（`SpektraLabEngine.java:468`）一次传 24 个 double、
  `setViewCurves(double[])`（`SpektraLabEngine.java:473`）传曲线点。
  OHOS 侧需确认 `engine-ohos` 暴露的是同构数组还是 JSON；若仍是 JSON `setParams`，可直接沿用
  「一组控件集中 `applyParams()` 一次写」的模式（`MainActivity.java:8853-8965`）。
- **`redecode=true` 的分组**（白平衡，`MainActivity.java:3144-3150`、`MainActivity.java:3200-3202`）在 ArkTS 里要显式标成异步重解码流程，
  与「即时生效」的调色参数分开，避免拖动滑杆时多次触发昂贵的解码。
- **重置作用域**：`@State` 里按 `activeSubPage` 分支清对应字段（`MainActivity.java:3545-3574`），不要一个 `reset()` 全清。
- **双向手势冲突**：色轮/曲线都在 `Scroll` 里，ArkUI 需给交互区设置 `.hitTestBehavior(HitTestMode.Block)` 或
  `GestureGroup(GestureMode.Exclusive)` + `.priorityGesture`，否则 `Scroll` 会抢走拖拽。

---

## 4. 建议的 HarmonyOS 等价实现（小结）

> 目标：满足用户三条要求——① 裁剪用手柄直接拖，不要滑杆；② 旋转用点一下 90° 的按钮；③ HSL/LGG 分组，别堆三滑杆。

### 4.1 裁剪：手柄画在哪

- **层级**：`Stack` 里 `Image`（照片）在下、`CropOverlay` 在上，铺满舞台。
  只在「构图 → 裁切」子页渲染（`if (activeTab === 4 && composeSubPage === 0)`），切页/切页签立刻移除
  ——对齐 `MainActivity.java:4221` 与 `MainActivity.java:6482`。
- **坐标**：所有状态用归一化 `nx/ny/nw/nh ∈ [0,1]`；屏幕坐标由共享的 `imageRect`（`common2D.Rect` 或自定义接口）换算
  `px(n) = rect.left + n*rect.width()`。缩放/平移只改 `imageRect`，手柄自动跟随（`MainActivity.java:4607-4612`、`:6857`）。
- **画法**：4 块半透明黑矩形压暗框外；1.4vp 白 `strokeRect` 边框；0.8vp/40% 白 3×3 九宫格；
  **4 个角各 2 条 3vp L 形白线**，臂长 `min(22vp, 短边×0.28)`。不画边中点手柄（4 角 + 移动就够，少歧义）。
- **手势**：`onTouch`/`PanGesture` 在 `Down` 用 30vp 圆形热区判定 `TL/TR/BL/BR/框内移动/框外`，
  框外不接管（让位给图片缩放）；多指 `PinchGesture` 用 `GestureGroup(GestureMode.Parallel)` 并行识别，不要手动转发事件。
  拖动增量除以 `imageRect.width()/height()`；**对角为锚点**；锁比例时用
  `aspN = aspect * (imageH/imageW)` 换算（`MainActivity.java:4735`）；`min = 0.04`，最后夹到 `[0, 1-w]`。
- **两段式提交**：`pendingCrop*`（提案）↔ `geometryCrop*`（已生效），
  `取消` / `应用裁切` 两个按钮；只在「应用」时按 `MainActivity.java:4427-4434` 合成嵌套窗口并渲染，拖动过程绝不渲染。
- **比例选择**：底部一条横向 `Scroll` 放「可见形状」卡片（把 3:2 / 1:1 / 2:3 / 4:3 画成对应比例的空心框，照 `RatioMark`）；
  首卡「原始」= 自由比例；选中卡锁比例，手拖后自动降级为自由（`cropRatioIndex = -2`）。
- **片门联动**：若 OHOS 没有片边/overscan，`MainActivity.java:4436-4452` 整段可省略；若有，
  应用裁剪时必须同步 gate + mm，否则非 3:2 裁剪会渲染失败。

### 4.2 旋转：按钮怎么放

- 顶层「构图」页 → 「旋转」子页，一行 4 个等分圆形按钮：`↺ 向左 90°`、`↻ 向右 90°`、`⇆ 水平翻转`、`⇅ 垂直翻转`
  （46vp 空心圆 + 15vp glyph + 8vp 汉字，圆与字都可点）。
- `onClick(() => { turns = ((turns + dir) % 4 + 4) % 4; commitCompose(); })` —— **每次正好 90°**，模 4，不累积小数角度。
- 需要精细校正时，**另起一行**放读数 `%.1f°` + 独立 `Slider(-45..45, step 0.1)`，并写一句页脚
  `"角度 ±45°；翻转和 90° 是整幅换向，画面不变形"`（对齐 `MainActivity.java:4513`）。
  不要把 90° 按钮和角度滑杆合并成一个控件。
- 90° 换向写引擎的 `geometry_quarter_turns`（`MainActivity.java:8896`），**不要**用 ArkUI `.rotate()` 做真实图像变换；
  镜像写 `geometry_flip_h/v`。所有构图控件统一走 `commitCompose() = applyParams() + renderImage()` 一个出口。
- 「重置」只清当前子页：旋转页归零不会抹掉刚框好的裁剪（`MainActivity.java:4564-4581`）。

### 4.3 调色：怎样分组才不会挤

建议照 Android 的**两级分页 + 选择器复用**重构（把现有 HSL / lift / gamma / gain 六条滑杆收进去）：

```
顶层 Tabs（6）: 胶片 | 冲印 | 光学 | 尺度 | 构图 | 边框     ← 再点当前页签 = 收起面板
└─ 光学 → 子页 chips（5）: 亮度 | 颜色 | 效果 | 曲线 | 分级   ← 互斥，只渲染 1 个，Scroll 限高 ≤280vp
   ├─ 亮度   : 8 条 adjustRow（可按需保留 / 收进「更多」）
   ├─ 颜色   : 【白平衡·解码段】preset chips + 色温 K + 色调
   │           ── 分组标题「调色 / TONE」+ 一句说明 ──
   │           【即时段】HSL 或 色温/色调/饱和度/自然饱和度
   ├─ 效果   : 暗角 + 指向其它页的说明
   ├─ 曲线   : 通道 chips（RGB/亮度/R/G/B） + 1 个 150vp 曲线方形
   └─ 分级   : 分区 chips（主/阴影/中间调/高光） + 1 个 196vp 色轮 + 1 条「明亮度」滑杆
```

针对「三个滑块太挤」的**两个可选收敛方案**（都来自 Android）：

- **方案 A（推荐，对齐「冲印」页的 1 杆 N 参）**：把 HSL 与 lift/gamma/gain 统一成
  「**6 个 chip：H / S / L / Lift / Gamma / Gain + 1 条复用 Slider + 一行标题/数值/hint**」
  ——即 `MainActivity.java:3807-3959` 的 `knob()` 模式。一个分屏里**永远只有 1 条滑杆**，
  点 chip 切换当前编辑对象；每组的数值/说明随之变化。既保留 6 个参数，又彻底消除堆叠。
- **方案 B（更贴近专业调色，对齐「分级」页）**：LGG 用「阴影/中间调/高光」3 个分区 chips 共用 1 个色轮
  （色相 = 角、饱和度/增益 = 半径），HSL 放在「颜色」子页作为全局段；两组物理上不同屏。
  照 `buildGradingPage` `MainActivity.java:3247-3283` + `ColorWheel` `:3300-3453`。
- 无论哪种，都补上 4 个 Android 的低成本可用性点：
  ① 每条滑杆自带一行 hint；② 数值可点弹出数字输入；③ 双击圆点/按钮归零；
  ④ **只在 `SliderChangeMode.End` / `onActionEnd` 提交一次渲染**。
- 重置按当前子页作用域，不要一键全清（`MainActivity.java:3545-3574`）。
- 会触发重新解码的参数（白平衡）与即时参数之间必须有视觉分隔与文字说明（`MainActivity.java:3226-3245`）。

---

## 5. 附录：引用清单（可 grep 校验）

所有路径相对 AND = `D:/12423/Documents/project/SpektraLab-oh/SpektraLab-Android-master`。
表中 `M` = `app/src/main/java/app/spektralab/MainActivity.java`，`E` = `app/src/main/java/app/spektralab/engine/SpektraLabEngine.java`（均为相对 AND 的完整路径）。

| 主题 | 位置 | 内容 |
|---|---|---|
| 版本/前提 | `README.md:74` / `update.json:3` / `update.json:11` / `update.json:14` / `update.json:16` | README 说裁剪 UI 未接入（过期）vs 1.5.0e 已实现 |
| 顶层页签 | `M:5337` | `{"胶片","冲印","光学","尺度","构图","边框"}` |
| 顶层页签 | `M:5333` / `M:5358` / `M:5369` / `M:6476` | `buildTabs` / `onTabClicked` / `setPanelCollapsed` / `setTab` |
| 面板装配 | `M:1457-1462` / `M:2442` | 6 面板顺序 / `sectionHead` |
| 构图页 | `M:4172` / `M:4192` / `M:4206` / `M:4221` / `M:4564` | `buildComposePanel` / `composeTabView` / `showComposePage` / 可见性守卫 / `resetComposePanel` |
| 比例卡 | `M:4237` / `M:2689` / `M:4763` / `M:4775` | `buildCropPage` / `cardBorder` / `RatioMark` 类 / `onDraw` |
| 比例常量 | `M:411-415` / `M:429-430` / `M:439` / `M:441-443` / `M:448-450` / `M:460-462` / `M:465` | `EDGE_LABELS/IDS`、`PORTRAIT_*`、`PORTRAIT_GATES`、`EDGE_RATIOS`、`EDGE_MM`、`EDGE_RATIO_LABELS`、`gateMm` |
| 裁剪状态 | `M:82` / `M:87-95` / `M:96` / `M:116-119` | `geometryTurns`、`pendingCrop*`、`geometryFlipH/V`、`cropOverlay`/`geometryCrop*` |
| 裁剪挂载 | `M:1304-1311` / `M:1367-1369` / `M:6482` | stage / compare / cropOverlay 加入 |
| **CropOverlay** | `M:4593` / `M:4602` / `M:4607` / `M:4611-4612` / `M:4614` / `M:4662` / `M:4673` / `M:4715` / `M:4750` | 类 / `sync` / `pullImage` / `px,py` / `onDraw` / `cornerAt` / `onTouchEvent` / `applyDrag` / `commitCrop` |
| 裁剪计算 | `M:4231` / `M:4364` / `M:4369` / `M:4378` / `M:4394` / `M:4421` | `originalAspect` / `currentAspect` / `cropAspectForSelection` / `cropSummary` / `applyCropRatio` / `commitPendingCrop` |
| 图片矩形 | `M:6698` / `M:6706-6712` / `M:6857` | `dst` / 缩放注释 / `imageRect()` |
| 旋转 | `M:4467` / `M:4495-4510` / `M:4513` / `M:4519` / `M:4542` / `M:4548` | `buildRotatePage` / 四按钮 / 页脚 / `circleAction` / `turnBy` / `commitCompose` |
| 滑杆 | `M:531` / `M:541` / `M:552` / `M:562` / `M:612` | `ScrubBar` / `thumbSlop` / `setResetTarget` / `onTouchEvent` / `seekTo` |
| 引擎参数 | `M:8853` / `M:8894-8897` / `M:8940-8943` | `applyParamsTo` / `geometry_*` 格式串 / 实参 |
| 引擎门面 | `E:237` / `E:468` / `E:473` | `setParams` / `setViewAdjust` / `setViewCurves` |
| 光学分组 | `M:3030` / `M:3036` / `M:3051` / `M:3081` / `M:5198` | `buildViewPanel` / 5 子页 / `CappedScroll(280)` / `showViewPage` / `CappedScroll` |
| 滑杆行 | `M:3088` / `M:3095` / `M:3488` / `M:3518` / `M:3527` / `M:3545` / `M:3577` | `adjustRow` / 重载 / `editNumber` / `outlineBox` / `refreshViewPanel` / `resetViewPanel` / `pushViewAdjust` |
| 颜色 | `M:3166` / `M:3204` / `M:3226` / `M:3230` / `M:3231-3233` | `buildWhiteBalancePage` / `buildTonePage` / `buildColourPage` / 分组标题 / 说明 |
| 分级 | `M:2934-2937` / `M:3247` / `M:3250` / `M:3281` / `M:3289` | `cbHue/cbSat/cbLum` / `buildGradingPage` / 4 分区 / 明亮度 / `refreshCbReadout` |
| 色轮 | `M:3300` / `M:3309` / `M:3311` / `M:3336` / `M:3396` / `M:3438` | `ColorWheel` / `radius` / `buildDisc` / `onDraw` / `onTouchEvent` / `applyWheelTouch` |
| 曲线 | `M:3464` / `M:3465` / `M:3708` / `M:3725` / `M:3756` | `buildCurvesPage` / 5 通道 / `CurveView` / `onDraw` / `onTouchEvent` |
| 效果 | `M:3457` | `buildEffectsPage` |
| 1 杆 N 参 | `M:3807` / `M:3830` / `M:3855` / `M:3868-3896` / `M:3919` / `M:3955` / `M:3963` / `M:4138` | `buildOpticsPanel` / `knobBar` / `knobStrip` / 22 个 `knob` / `knob()` / `selectKnob` / `refreshKnob` / `refreshKnobChips` |
| 窗口级捏合 | `M:2468` / `M:2540` | `dispatchTouchEvent` / `overCanvas` |

**校验命令**（在 AND 根执行）：
```
grep -n "class CropOverlay\|private void applyDrag\|private void turnBy\|final String\[\] cats\|final String\[\] zones" app/src/main/java/app/spektralab/MainActivity.java
grep -icE "\bhsl\b|\bgamma\b|\bgain\b" app/src/main/java/app/spektralab/MainActivity.java      # 0
grep -n "geometry_crop_x\|geometry_quarter_turns\|geometry_flip_h" app/src/main/java/app/spektralab/MainActivity.java
```
