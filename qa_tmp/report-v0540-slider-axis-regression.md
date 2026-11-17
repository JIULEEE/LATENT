# 报告：滑杆抓握点坐标轴回归（曝光能拖到 1.20 拖不回去）

- 版本：v0.55.0（本轮不改 `app/AppScope/app.json5`）
- 日期：2026-11-11
- 范围：**只改** `app/entry/src/main/ets/components/PrintSlider.ets` 的 `ruler()`
- 结论：编译通过；真机待补（本机无 `hdc`，见 §5）

---

## 1 现象（用户，真机）

> 「曝光能拖到 1.20 但拖不回去，抓握点已经超出 X 轴」

同类：印相 4 支滑杆、调色 LGG、情境滑杆（全部复用 `PrintSlider`）。

## 2 根因（82vp 算式）

v0.54.0「容器 30 → 34vp」那次改动，把 `ruler()` 外层 Stack 的对齐从 `Alignment.Start`
改成了 `Alignment.Center`：

```
Stack({ alignContent: Alignment.Center }) {   // PrintSlider.ets:335（改前）
  ...
  Stack({ alignContent: Alignment.Top }) {...}  // 抓握点：width 15vp
    .offset({ x: this.ratio() * this.trackW - 8 })   // PrintSlider.ets:366（改前）
}
```

`.offset()` 是**相对对齐后位置**的偏移，而 `ratio() * trackW - 8` 这套算式是**以左边缘为原点**推出来的
（`-8` 正好是抓握点宽 15vp 的一半取整，让 13vp 圆钮中心对准 `ratio*trackW`）。

`Alignment.Center` 后，15vp 子节点的静态左边缘变成 `(trackW - 15) / 2`，实际位置：

```
x = (trackW - 15) / 2 + ratio * trackW - 8
```

- `trackW ≈ 195vp` 时静态左边缘变成 `(195 - 15) / 2 = 90vp`，即**恒定右移 +90vp**；
  例：`ratio = 0` 时正确 x 应为 0，实际 90（且 `-8` 后落在 82）；
- `ratio() = 1`（曝光 1.20）时 x = 90 + 195 - 8 = **277vp**，而刻度尺 Stack 只有 `width('100%') = 195vp`
  → 抓握点左边缘已在轨道外 **277 - 195 = 82vp**，圆钮整颗落在命中矩形之外
  → 视觉溢出 X 轴，且**触摸命中不到**，于是「能拖出去、拖不回来」。

## 3 改法（同一文件，两处）

### 3.1 对齐回到左边缘为原点

```diff
-    Stack({ alignContent: Alignment.Center }) {
+    Stack({ alignContent: Alignment.Start }) {
```

`Alignment.Start` = 水平起始 + 垂直居中：刻度行仍垂直居中，抓握点回到「左边缘为原点」，
与 `offset` 算式一致。编译通过（未回退到 `Alignment.TopStart`）。

### 3.2 末端夹到轨道内（「超出 X 轴」的另一半）

```diff
     .width(15)
     .height(34)
+    // v0.54.0 回归修复：offset 以左边缘为原点，Stack 不能用 Center 对齐；
+    // 末端夹到轨道内，否则圆钮画在命中区之外，用户按不到（曝光 1.20 拖不回去）。
-    .offset({ x: this.ratio() * this.trackW - 8 })
+    .offset({ x: this.trackW > 0 ? Math.min(this.trackW - 15, Math.max(0, this.ratio() * this.trackW - 8)) : 0 })
```

- 未测量到 `trackW`（首帧 0）时 offset 取 0，不再出现 `-8` 的负偏移假象；
- `ratio() === 1` 时 `x = trackW - 15`，圆钮右边缘正好贴轨道右边缘，不再溢 7vp；
- `ratio() === 0` 时 `x = 0`（`-8` 被 `Math.max(0, …)` 吃掉），圆钮左边缘贴轨道左边缘。

## 4 验收数值

### 4.1 编译

命令（构建互斥先等，`MUTEX FREE` 后才起）：

```
bash engine-ohos/scripts/build-hap.sh --app      # 未加 --rebuild-engine
```

- `hvigor BUILD SUCCESSFUL in 9 s 600 ms`；`CompileArkTS 3 s 938 ms`
- 只有既有 `getContext is deprecated` 类 WARN，**无 error**
- 产物：
  - `engine-ohos/dist/LATENT-v0.55.0-arm64-sign.hap` — **29,109,920 B**，sha256 `ef1a07bfde64a7fc6c25fd91b6581524f243a88f3231d14c2dbe0f8b4f8749fa`
  - `engine-ohos/dist/LATENT-v0.55.0-arm64-unsigned.hap` — **28,994,244 B**，sha256 `5ceca879a5c4ba0a94504dd5aace9c0d522604d80766aa7d33c83f2cad64eb36`
  - HAP 内 `.spv`: 45（期望 45）；`libs/arm64-v8a/liblatent.so` 1,321,136 B @ 2026-11-11 11:37
  - `verify-app success`

### 4.2 单测

```
bash engine-ohos/tests/arkts/run.sh   → EXIT=0
```

- 16 个 `ALL OK` 汇总行，`filmSwitch.test.mjs` **PASS 16/16 / ALL OK (filmSwitch / A2)**
  —— 本轮该文件是绿的（任务说明里提到的 `filmSwitch.test.mjs:95` 误报本次未出现）；
  另两处 `FAIL` 字样只是测试用例名（`涨 65 MiB → 超预算（FAIL）`、`FAIL 行与错误原文…`），非失败。
- 末尾：`PASS 18/18 / ALL OK (FR-30 local colour)`。

### 4.3 同类写法排查

```
grep -rn "ratio() \* this.trackW" app/entry/src/main/ets
→ app/entry/src/main/ets/components/PrintSlider.ets:368（唯一一处，已修）
grep -rn "\.offset({ x:" app/entry/src/main/ets
→ PrintSlider.ets:368（本处）
  pages/S1Home.ets:1966  `.offset({ x: -2, y: -2 })` —— 父容器 `Alignment.BottomEnd` +
  `.position({x:'100%',y:'100%'})` + `markAnchor`，固定 -2 内缩是有意为之（卡片角标），
  不是「Center 对齐 + 比例 offset」组合，无同类风险。
```

结论：**没有第二处「Center 对齐 + 比例 offset」**。

## 5 真机待验证（必补）

本机 `hdc` 不在 PATH（`hdc: command not found`，且未在常见 DevEco toolchains 路径找到），
无法安装/取 bounds，故本轮只能标 **「编译通过，真机待补」**。真机上必须做的三项：

1. 曝光滑杆拖到 **+1.20**，确认圆钮右边缘不超出刻度尺（对比改前溢出约 82vp）；
2. 在 1.20 处**能按住并往回拖**（关键回归项）；
3. `uitest dumpLayout` 读抓握点与刻度尺 Stack 的 `bounds`，贴数值：要求
   `grip.left ≥ ruler.left`、`grip.right ≤ ruler.right + 1vp`，分别在 `ratio=0 / 0.5 / 1` 各取一次；
4. 同法抽查印相 4 支（含 0–100 与 ±偏移量程各一支）、调色 LGG、情境滑杆。

## 6 未做 / 未碰

- 未碰 `app/AppScope/app.json5`、未碰 `pages/S2Editor.ets`；
- 未 `git checkout/stash`、未提交、未 stage；
- `PrintSlider.ets` 里其它既有改动（`@Monitor('spec','neutralUi')` 重建刻度、刻度 key 加
  `major/zero`、34vp 容器与 `margin` 微调）属于**本轮之前**的工作副本内容，本报告只对本轮两处负责。
