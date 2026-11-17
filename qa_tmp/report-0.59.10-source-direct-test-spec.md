# 报告 · v0.59.10 直出编码缺陷的回归测试规格（fc 只读轮）

日期：2026-11-17 · 版本仍 `5908 / 0.59.8`（本轮零改动，全部只读测量与规格）
目的：把「`source_direct` 少跑 encode」这个缺陷（根因 A）钉进一个**能看见它的回归判据**里。
现状：**没有任何常驻判据能看见它**。`run_source_direct.py` 不是门禁（无调用方），而且它的配置本来就走不进缺陷分支。

---

## 1 三条测量（修复后二进制实测，`qa_tmp/ramp_probe.py`）

256×64 中性斜坡图（列号 x = 灰度 x ∈ [0,255]），`render` `rgba16`，逐列采样中行。正确值：encode 开 → `g*257`；encode 关 → `round(EOTF(g/255)*65535)`。

| 配置 | 判据 | 实测最大偏差 | 缺陷信号 |
|---|---|---|---|
| **`sRGB→sRGB` + `output_cctf_encoding=true`（App 真实配置）** | `\|q − g*257\|` | **2**（仅 g=245–254 的 G 通道 +2；g≤244 全 0） | 修复前 g=240 → **57105**（Δ4575）、g=128 → **14146**（Δ18750） |
| `sRGB→sRGB` + `output_cctf_encoding=false` | `q == round(EOTF(g/255)*65535)` | **0**（256/256 全通道全 0） | 返回线性是 cut-off 时的原始症状 |
| `ProPhoto→sRGB`（现有 `run_source_direct.py` 的配置） | `\|q − g*257\|` | **10**（229/256 档 >1） | 空间适配+舍入的固有噪声 |

两个结论：

1. **App 配置能支撑紧判据**（≤2 实测），旧验收配置**不能**（基线就 10）。
   → 这就是为什么旧测试只能松到 `RMSE ≤ 6`：它用的不是 App 的配置，结构性地测不了紧的。
2. **encode 开关的两个分支各自正确**（on→编码、off→线性，都 ≤2/0），证明 0.59.10 把两条判据拆开是对的。

---

## 2 建议的回归判据（放进 `engine-ohos/tests/film_bypass/run_source_direct.py`）

用例名：`direct_neutral_ramp_roundtrip`。断言两段：

```python
RAMP = os.path.join(OUTDIR, "neutral_ramp.png")

def _s(_x):
    # sRGB EOTF of a code x in [0,1] -> linear; 本文件没导这一切，按 AGENTS §6.4 别抄注释的同名词
    return _x / 12.92 if _x <= 0.04045 else ((_x + 0.055) / 1.055) ** 2.4

def make_neutral_ramp():
    im = Image.new("RGB", (256, 64)); px = im.load()
    for x in range(256):
        for y in range(64):
            px[x, y] = (x, x, x)
    im.save(RAMP)

def check_neutral_ramp(host):
    make_neutral_ramp()
    p = dict(BASE)
    p.update({"input_color_space": "sRGB", "output_cctf_encoding": True,
              "preview_long_edge": 800, "source_direct": True})
    opened, _ = host.call("open", {"path": RAMP, "params": p})
    sess = opened["session"]
    try:
        res, body = host.call("render", {"session": sess, "tier": "live",
                                         "format": "rgba16"})
        w, h = res["image"]["width"], res["image"]["height"]
        assert w == 256, "直出不应缩放 256px 斜坡（预览边 800），实际 width=%d" % w
        codes = decode_rgba16(body, w, h)              # (h, w, 3) uint16
        y = h // 2
        worst_enc = 0
        for g in range(256):
            dev = int(np.abs(codes[y, g, :].astype(np.int32) - g * 257).max())
            worst_enc = max(worst_enc, dev)
        ok_enc = worst_enc <= 4
        # 第二段：encode 独立于矩阵 —— 关掉时必须是线性
        p2 = dict(p); p2["output_cctf_encoding"] = False
        opened2, _ = host.call("open", {"path": RAMP, "params": p2})
        try:
            res2, body2 = host.call("render", {"session": opened2["session"],
                                               "tier": "live", "format": "rgba16"})
            w2 = res2["image"]["width"]
            assert w2 == 256
            codes2 = decode_rgba16(body2, w2, res2["image"]["height"])
            worst_lin = 0
            for g in range(256):
                want = int(round(_s(g / 255.0) * 65535.0))
                dev = int(np.abs(codes2[h // 2, g, :].astype(np.int32) - want).max())
                worst_lin = max(worst_lin, dev)
            ok_lin = worst_lin <= 1
        finally:
            host.call("close", {"session": opened2["session"]})
    finally:
        host.call("close", {"session": sess})
    return {"direct_neutral_ramp_enc_max_dev": worst_enc, "direct_neutral_ramp_enc_ok": ok_enc,
            "direct_neutral_ramp_lin_max_dev": worst_lin, "direct_neutral_ramp_lin_ok": ok_lin}
```

阈值理由：

- **enc ≤4**：实测最大 2（G +2，g≥245），留一倍裕量；缺陷信号 ≥4575（g=240），比阈值大 1000×，不可能漏报或误报。**不许设 ≤2**——那会把自己钉在测量噪声上，跨编译选项一抖就假红。
- **lin ≤1**：实测 0。
- 两个 `finally close` 不能省：同进程二次 `open` 同一个文件，前一个 session 不关是会串皮的（`run_source_direct.py` 已有多处这样 pair）。

---

## 3 谁调用它 —— 现状缺口（AGENTS §2 的「门禁必须有人调」）

`grep -rn run_source_direct engine-ohos/scripts engine-ohos/tests doc design`：**除文件自身与两个 probe 的 docstring 外，零调用方**。`run.sh` 是纯 Node，`verify-release.sh` 只验 HAP。所以就算把这个用例加进去，缺了调用方还是没人跑 —— 正是 `gate-must-have-a-caller` 的坑。

建议**双层**：

1. 数值门禁：上节用例进 `run_source_direct.py`（引擎或管线改动时人工/脚本触发，需要 Vulkan + MinGW，不能进 `run.sh`）。
2. 廉价常驻守卫（进 `run.sh`，风格同现有 ArkTS 接线测试）：从 `pipeline.cpp` 读源码断言「encode 与矩阵是两条独立 `if`，且 `node_count_` 两行各自计数」。抓手用**代码行**，不用注释文字（AGENTS §6.4：`Cannot find name 'OUTPUT_COLOR_SPACE'` 就是匹配到注释里的同名词）：

   - `pipeline.cpp` 必须同时含 `node_count_ += source_direct_matrix_ ? 1 : 0;  // input -> output RGB` 与 `node_count_ += params_.io.output_cctf_encoding ? 1 : 0;  // cctf_encode` 两条**分开**的计数行；
   - 且 `SPK_NODE(matmul3(cur, baked_.source_direct_matrix, next, error));` 到 `SPK_NODE(node_cctf(cur, next, error)); cur = next;` 之间，`if (params_.io.output_cctf_encoding)` 必须**不**嵌套在 `if (source_direct_matrix_)` 体内（正则：在 `if (source_direct_matrix_) {` 之后、函数体末尾之前能独立匹配到 `    if (params_.io.output_cctf_encoding) {`）。

   回归形态是「把 encode 重新并回矩阵分支」——两段断言各挡一半，任何一段真回归都会红。

---

## 4 App 侧 8-bit 恒等式（设备验收判据必须用它，不能逐字节相等）

`q = g*257` 时 `(q+128)>>8 = g + (1 if g ≥ 128 else 0)`。这是 `rgba16_to_rgba8` 量化器的固有 +0.5 LSB 偏置，**不是直出路径的错，也不值得修**（改它全链路所有输出平移 ±1，且砸 A1 锚点）。

给 5d 设备侧验收判据的直接引用：

| 输入 g | 240 | 245 | 250 | 252 | 253 | 254 | 255 |
|---|---|---|---|---|---|---|---|
| 修复后设备应测得 | **241** | **246** | **251** | **253** | **254** | **255** | **255** |

- 判据：`测得值 ∈ {g, g+1}`，即 **±1**。**不要要求逐字节相等**（g≥128 恒 +1，按相等判会假红）；**也不要接受 < g 的值**（240→223 之类的压暗就是缺陷回来了）。

---

## 5 其余待办（已分别对齐）

- **版本/收口**：`app.json5` 仍 5908，0.59.10 收口代理（3d 已不在会话）待定，单一写入者规则不动它。
- **0.59.8 报告**：`report-0.59.8-photo-scrim.md` 的 §3.6/§6「待单独一轮查」可结案了 —— 纯白→黑、纯黄→绿是缺陷 A+B，非导入链路问题；那是 d4 的收口工序，fc 不并写。
- **`grade_kernel/run.sh` 无调用方**：已知，0.59.10 它在 napi 侧（缺陷 B），同样缺 gate。

---

## 6 验收数字（本轮实测）

| 项 | 值 |
|---|---|
| `ramp_probe.py` App 配置 encode 开 最大偏差 | **2**（g=245–254 G +2；g≤244 0/256） |
| App 配置 encode 关 最大偏差 | **0/256** |
| 旧验收配置（ProPhoto→sRGB）最大偏差 | **10**（229/256 档 >1）—— 说明旧测试只能松断言，结构性看不到缺陷 |
| 缺陷信号（修复前 g=128 / 240） | 14146/57105 vs 正确 32896/61680 |
| 代码改动 | 无（纯测量 + 规格） |