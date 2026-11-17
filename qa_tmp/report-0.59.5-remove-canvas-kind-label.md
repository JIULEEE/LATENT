# 报告 · v0.59.5 删除画布左下角胶片类型标签

- 日期：2026-11-16
- 版本：**5905 / 0.59.5**
- 需求来源：用户 2026-11-16 口头「左下角那个标签删了吧」；经二选一确认为 **v0.56.6 / FR-197 的画布左下角标签**，不是 0.58.2 的材料卡左下角徽标。
- 范围：页面一处删除 + 一条负向断言 + 一处引擎注释措辞修正（零行为变化）。引擎代码零行为改动，shader 未改。

---

## 1. 现象与改法

| 项 | 内容 |
|---|---|
| 现象 | 编辑器画布左下角常驻一枚胶片类型文字标签（「彩色负片 / 无胶片」等），用户要求删除 |
| 改法 | 删 `pages/S2Editor.ets#filmKindText()` 定义与 `CanvasStage` 内唯一调用（那枚 `Text`） |
| 不动的 | 材料卡左下角 `filmKindBadge()`（FR-208 / 0.58.2，用户点名要的）；前期「胶片」参数副标题里的 `kindLabel`（另一处 inline 用法） |

### 删除前后计数

```
grep -c "filmKindText" app/entry/src/main/ets/pages/S2Editor.ets
  删除前: 2   （:583 定义 + :761 唯一调用）
  删除后: 0
```

保留项核对（均为 0 处改动）：

```
grep -n "filmKindBadge" pages/S2Editor.ets
  4809:  filmKindBadge(film: FilmStock) {      ← 定义仍在
  5170:              this.filmKindBadge(film)   ← 调用仍在
```

### 页面色值字面量（AGENTS §5.6：只减不增）

```
grep -cE "#[0-9A-Fa-f]{6}|rgba\(" pages/S2Editor.ets
  删除前: 18
  删除后: 18
```

（删掉的那枚 `Text` 用的是 `DARK.overlayText` / `DARK.overlay` token，本身不贡献字面量，所以计数不变。）

---

## 2. 负向断言（防回潮）

落在 `engine-ohos/tests/arkts/round2Fixes.test.mjs`（该文件本就是编辑器页面回归门禁，顶部已有 `ED = read('pages/S2Editor.ets')` 且做了 CRLF→LF 归一）：

```js
// v0.59.5：画布左下角的胶片类型标签已移除（FR-197 作废）。加回来就会红，
// 失败信息直接指到「谁把 filmKindText 加回来了」。锚点是标识符本身，不扫注释；
// `ED` 已在顶部按 CRLF→LF 归一。
ok('画布不再有 filmKindText（FR-197 已于 0.59.5 移除）', () => {
  assert.equal((ED.match(/filmKindText/g) || []).length, 0,
    '画布左下角的胶片类型标签（FR-197）已在 0.59.5 移除，不要加回来；' +
    '材料卡左下角的 filmKindBadge（0.58.2）是另一处，不在本条范围内');
});
```

运行结果：`PASS 29/29 · ALL OK (round 2 fixes)`（新增 1 条，其余 28 条不变）。

---

## 3. 引擎注释修正（无行为变化）

`engine-ohos/upstream/engine/src/pipeline/pipeline.cpp` 的 `run_source_direct` 内，`node_overscan` 之前那段注释原写「the input is linear RGB」，该前提只在 host harness（输入 ProPhoto → 输出 sRGB，`source_direct_transform_` 为真）成立；App 自身路径是 sRGB→sRGB 不解码，帧是**已编码**的，边框画布在编码域合成。改写为分两种情况陈述，并点名这是 0.59.3 的已知取舍。

**只动注释的证明**（用「改前重建副本 vs 当前文件」做隔离 diff，避开工作树里其它会话的未提交改动）：

```
diff -U0 pipeline_before.cpp pipeline_after.cpp | grep -E "^[+-]" \
  | grep -vE "^(\+\+\+|---)" | grep -vE "^[+-]\s*//"
（输出为空 ⇒ 所有 +/- 行都是 // 注释行）
```

diff 内容：`@@ -2617,7 +2617,15 @@`，删除 7 行注释、新增 15 行注释，无代码行。

证据副本留在 `qa_tmp/v0595-comment-diff/`（`pipeline_before.cpp` 是按改后文件反向替换重建的改前副本，`pipeline_after.cpp` 是当前文件），可用上面的 `diff -U0` 复现。

**src hash 变更说明**：

| 项 | 值 |
|---|---|
| `engine_src_sha256`（基线，0.58.2） | `3cfbc248…234cb4` |
| `engine_src_sha256`（当前，含注释修正） | `186233a0…11e29c` |
| 若把注释改回原文 | `d8ea11e2…cf9ebb`（仍 ≠ 基线，因为 0.59.0–0.59.3 的引擎改动早已改变该 hash） |
| 结论 | 本次相对 0.59.4 的 hash 增量**只来自注释行**；`engine_source_differs_from_baseline` 仍为 true（预期） |

**宿主回归**：`cmake --build engine-ohos/build/host-film`（Ninja Release）重编后跑 `run_source_direct.py`：

```
26 项 checks 全 true · all_pass: true · ALL PASS
host_sha256_current  b0405c99…78026
engine_src_sha256_current  186233a0…11e29c
engine_src_files  118
```

其中 `nofilm_byte_identical_to_0582` / `nofilm_ae_off_byte_identical_to_0582` / `real_film_byte_identical_to_0582` / `di_nofilm_byte_identical_to_head` 全 true —— 注释不改行为，逐字节验证通过。

> 构建备注：本机 `g++.exe` 在未把 `/c/msys64/mingw64/bin` 放进 `PATH` 时，`-E`/`-S`/`-c` 全阶段静默退出 1（无任何 stderr），`cmake --build` 因此报 `FAILED: pipeline.obj`。加 `PATH` 后一次通过。这是环境问题，与本次改动无关，记录备查。

---

## 4. 门禁数值

| 门禁 | 结果 |
|---|---|
| `bash engine-ohos/tests/arkts/run.sh` | **1318 ok / 0 failed**（含新增 1 条负向断言） |
| `python engine-ohos/scripts/check-ui-compliance.py` | **FAIL 0 · WARN 1 · PASS**（检查 69 处图标；WARN 是 `EditorGuidePage.ets:189` 历史自绘徽标，不属本轮） |
| `python engine-ohos/scripts/check-invisibles.py .` | **0 处不可见字符** |
| `python engine-ohos/scripts/check-fr-table.py` | **254 个引用，问题 0** |
| `bash engine-ohos/scripts/build-hap.sh --app --no-sign` | **BUILD SUCCESSFUL**，ArkTS ERROR 0，HAP 内 `.spv` 45/45 |
| `bash engine-ohos/scripts/build-app-release.sh` | **RESULT: PASS**（签名验签、profile release、rawfile 引用、材料封面、FR 表、UI 合规全过） |
| `bash engine-ohos/scripts/verify-release.sh <hap> --submit` | **RESULT: PASS** —— 本条由 3d 独立补跑（含提审校验；`build-app-release.sh` 内部只做签名验签与 profile 检查，不含 `--submit` 的提审口径） |

---

## 5. 产物

| 文件 | 大小 (B) | sha256 |
|---|---|---|
| `engine-ohos/dist/LATENT-v0.59.5-arm64-sign.hap` | 26,135,023 | `89a34e0ce41e65b10197f028c509ea6da537e3cabc507b4353bcc228188d148f` |
| `engine-ohos/dist/LATENT-v0.59.5.app` | 14,942,758 | `ff61edb21df708c5887d1eb178913271deb3d990989e58be0519af2cb3941ae3` |
| `engine-ohos/dist/LATENT-v0.59.5-arm64-unsigned.hap` | 29,499,308 | `9906628c…`（仅编译验证用） |

HAP 内容核对：`module.json` = `5905 / 0.59.5`；`.spv` 45 个；`.so` 仅 `arm64-v8a`（`libc++_shared.so` / `liblatent.so` / `libraw.so`）；`abiFilters` 仍仅 `arm64-v8a`。

0.59.4 的 dist 产物未触碰（`LATENT-v0.59.4-arm64-sign.hap` 26,142,235 B / `.app` 14,943,468 B 仍在）。

---

## 6. 文档同步

| 文件 | 改动 |
|---|---|
| `doc/05-开发文档/45-FR实现对照表.md` | FR-197 行改「**已移除（0.59.5）**」，保留行不删，补删除原因、删除范围、负向断言与门禁数值；真机列改「—（功能已移除）」 |
| `design/23-v0.56.6-差异说明.md` | §三 标题加「**已作废（v0.59.5 移除）**」，正文加 ⚠️ 作废说明（保留原规格供追溯，禁止据此加回） |
| `design/29-v0.58.2-卡片类型徽标.md` | 「画布左下角的 FR-197 类型标签保留，本轮不动」补注 v0.59.5 已移除，并指明材料卡徽标不受影响 |
| `doc/00-项目总览与路线图.md` | 新增 v0.59.5 版本行 |
| `app/entry/src/main/ets/model/changelog.ets` | 顶部插 0.59.5（3 条用户文案），0.59.4 的 `current` 改回 false |
| `engine-ohos/tests/arkts/changelog.test.mjs` | 「current 版本号为 0.59.4」→ `0.59.5` |

---

## 7. 待验 / 遗留

- **真机**：本次是纯删除，无新增视觉元素，真机只需确认「画布左下角不再有标签、材料卡徽标仍在、分屏时『原图 / 成品』标签位置正常」。属 ⏳ 真机待补。
- **不在本轮**：`pipeline.cpp` 的注释修正已顺手完成，3d 登记的「下轮遗留」可关闭。
- **不在本轮**：0.59.4 亚克力相关的对比度证据（3d 已在 0.59.4 轮补齐 116 组，含亚克力 60 组），本轮未触碰 `theme/glass.ets` 与三颗浮钮。
