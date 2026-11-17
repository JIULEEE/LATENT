# 卡片「!」+ 首页「＋」白色（v0.33.0 应用层）

根：`D:/12423/Documents/project/SpektraLab-oh` ｜ 真机离线（只有代码 + 编译 + 字符串回读）
改动文件：`app/entry/src/main/ets/pages/S1Home.ets`（仅图标颜色）、`pages/S2Editor.ets`、新增 `components/MaterialDetailSheet.ets`。
未动：`theme/tokens.ets`（现有 token 够用，不需要新增颜色）、`pages/S7Market.ets`、`S6Settings`、`EditorGuidePage`、`SampleMatrixPage`、`app.json5`、`module.json5`、`EntryAbility`。

---

## §1 首页右上角「＋」改白色

### 改了什么
`pages/S1Home.ets:385-390`（`titleMenu()` 里的 `add`）：

```ts
// before
icon: new SymbolGlyphModifier($r('sys.symbol.plus')).fontSize(22),
// after
icon: new SymbolGlyphModifier($r('sys.symbol.plus')).fontSize(22).fontColor([DARK.textPrimary]),
```

同批把并排的「多选」也一起改（`S1Home.ets:376-381`）：它原来是裸 `$r('sys.symbol.checkmark_circle')`，压根没有颜色入口 → 渲染成系统默认色。两个图标一白一黑并排，看起来像其中一个被禁用，所以一起给 `fontColor`：

```ts
icon: new SymbolGlyphModifier($r('sys.symbol.checkmark_circle')).fontColor([DARK.textPrimary]),
```

### 为什么是 `DARK.textPrimary` 而不是纯白 `#FFFFFF`
顶栏底色不是黑箱：`components/GlassTopBar.ets` 的 `glassTitleBar()` 里
`barBg = withMaterial ? 'rgba(0,0,0,0.00)' : GLASS_FALLBACK_BG`（`#0B0B0C`）——取到沉浸材质时条子是透明的，压在下面的内容上，而所有页面底板都是 `DARK.bgBase #0B0B0C`；取不到材质时直接退成 `#0B0B0C` 不透明带。两种情况的"实底"都是 `#0B0B0C`，白/近白图标都成立。

对比度（WCAG 2.x 相对亮度，脚本算的，不是估的）：

| 前景 | 相对亮度 L | 对 `#0B0B0C` 的对比度 | 结论 |
|---|---|---|---|
| `#EDEDEF`（`DARK.textPrimary`，已采用） | 0.8480 | **16.83 : 1** | ✅ 远超 4.5:1 |
| `#FFFFFF`（未采用） | 1.0000 | 19.67 : 1 | 更亮，但会比同一条栏里的标题字（`textPrimary`）更抢眼 |
| `#FF453A`（删除，`TRASH_RED`，保持不动） | 0.2582 | 5.78 : 1 | ✅ 红是语义色，深底上仍过 AA |
| 原来的"系统默认黑" | — | ≈ 1.05 : 1 | ❌ 这就是用户看到的"黑色看不见" |

选 `textPrimary` 的理由：顶栏标题字用的就是这个 token，图标与标题同一档亮度，视觉上是一条栏里的同一层信息；纯白会形成"图标比标题亮"的第三档。

### 「多选 / 完成 / 删除」三项的一致性核对
- **多选**（`sys.symbol.checkmark_circle`）：已改成 `textPrimary`（见上），与「＋」同色。✅
- **删除**（`sys.symbol.trash`）：原本就是 `TRASH_RED = '#FF453A'`（`S1Home.ets:126`），保持红，未动。✅
- **完成**（多选态第三项）：是 **label 胶囊**（`label: '完成', type: TextStyleMode.NORMAL`），不是图标。`HdsNavigationIconOptions` 只有 `icon / label / isEnabled / action / type`，没有 label 颜色字段（原注释 `S1Home.ets:314-319` 已记过这条），颜色由 HDS 主题决定 → **本版无法改，也无法保证它与白色图标同色**。同样情况还有多选态第一项「全选 / 全不选」（label）。这是 HDS 的能力边界，不是遗漏；要统一只能把「完成」也换成图标（会丢掉"完成"这两个字的语义），本版不做。

### `modules.abc` 回读（构建产物，非源码）
```
$ cd app/entry/build/default/intermediates/loader_out/default/ets
$ ls -l modules.abc
-rw-r--r-- 1 jiulee 197121 1689068 Nov  6 10:45 modules.abc      # 本次构建 10:45 产出
$ grep -a -o -- "#EDEDEF" modules.abc | wc -l
1
$ grep -a -o -- "#000000" modules.abc | wc -l
1
$ grep -a -o -- "#FF453A" modules.abc | wc -l
1
```
- 字面量在 abc 里是**字符串常量池**（重复自动去重），所以各 1 次。`#000000` 那一条经查只来自 `S2Editor.ets:2026` 的全屏层 `.backgroundColor('#000000')`（全屏看图要纯黑），**与顶栏「＋」无关**：`grep -rn "#000000" --include=*.ets .` 的全部命中是 `S1Home.ets:328`（注释）、`S2Editor.ets:1966`（注释）、`S2Editor.ets:2026`（全屏底色），顶栏菜单一项都不在其中。
- `sys.symbol.plus` 在 abc 里 0 次是正常的：`$r('sys.symbol.*')` 编译成资源 id（数字），不进字符串池。
- 结论：顶栏两个图标的颜色只能绑到 `#EDEDEF` 这一个池内常量上，代码里也没有任何把它写成黑色的地方。

---

## §2 `MaterialDetailSheet` 设计

新文件：`app/entry/src/main/ets/components/MaterialDetailSheet.ets`（`@ComponentV2`）。

```ts
@ComponentV2
export struct MaterialDetailSheet {
  @Require @Param kind: string;        // 'film' | 'paper' | 'frame'
  @Require @Param materialId: string;  // marketData 的 id
  @Param previewPath: string = '';      // 本机已渲染成片（裸路径，无 file://），空串→封面素材
  @Event onClose: () => void = () => {};
  @Local imgFailed: boolean = false;    // 渲染图读失败 → 本次会话退回封面
}
```

> 参数名不叫 `id`：`CustomComponent` 基类已经有 `id(value: string)` 这个通用属性方法，`@Param id: string` 会直接编译报错
> （`Property 'id' in type 'MaterialDetailSheet' is not assignable to the same property in base type 'CustomComponent'`，本次真的踩到了）。所以叫 `materialId`。

### 内容与顺序（照市场详情的信息层级，不照它的版式）
1. 顶行：「材料详情」+ 右侧「关闭」（自绘浮层没有系统 sheet 的 ✕）。
2. 大图 `168vp` 高、`RADIUS.card` 圆角、`1vp DARK.lineSubtle` 描边：
   - 有 `previewPath` → `Image('file://' + previewPath)`（沙箱裸路径不加协议不显示，与 `S2Editor.framePreviewSrc` 同一处理）；
   - `Image.onError` → `imgFailed = true` → 退回素材图；
   - 素材图 `$rawfile('spk/covers/<film|paper|frame>_<id>.png')`；
   - 都拿不到就保持空（`DARK.bgBase` 底），**不另造占位图**——与卡片的"渲不出来"态同一套回退链。
   - `objectFit`：胶片/相纸 `Cover`（与卡片一致），边框 `Contain`（素材是 320×400 的整幅片门，裁掉就分不出画幅）。
3. 标题行：`${brand} ${name}`（边框无厂商，只写 name）+ 右侧徽标 `已支持` / `v1.1`（细描边小胶囊，`DARK.textTertiary`）。
4. 分组行：`group` 小胶囊（`DARK.bgSurface` 底）+ `meta` 副行（最多 2 行，超出省略）。
5. `desc` 正文（`TYPE.captionSize / captionLine`，`textSecondary`，**不限行**）。
6. 底行：`在市场中查看` + `市场 › 胶片 › 彩色负片`（路径文案），上方 1vp 分隔线。

高度估算：168 + 12 + 24 + 22 + 132（desc 最长 6 行）+ 28 + padding ≈ **430vp**，小屏 640vp 也放得下，所以**没有套 Scroll**（套了就得给确定高度，反而更容易在小屏上算出 0 高）。

### 为什么是自绘遮罩，不是 `bindSheet`
`pages/S2Editor.ets:2180` 根 Stack 已经挂了 `.bindSheet(this.helpOpen, this.helpSheet(), …)`（参数「!」的说明弹框，全页只此一处）。同一节点再挂第二个 `bindSheet` 会互相顶掉——这不是猜的：`imprintLayer()` 的注释（`S2Editor.ets:3663-3664`）就是上一版为此写下的结论（"说明弹框也是 bindSheet，两层 sheet 会抢同一个槽位；自己画一层反而能盖上它"）。所以照 `imprintLayer` 的形状做：

```
@Builder materialLayer()      // S2Editor.ets:3765
  Stack({ alignContent: Alignment.Bottom })
    ├ Column().width('100%').height('100%').backgroundColor('#66000000')   // 遮罩，onClick 关闭
    └ Column()  // 内容底板：DARK.bgRaised + 上圆角 RADIUS.sheetTop(20) + 1vp lineStrong 描边
         MaterialDetailSheet({ kind, materialId, previewPath, onClose })
        .padding({ bottom: safeBottomInset() })   // 手势条让位，不写死 16
```
遮罩与内容是**兄弟**而不是父子：挂在包着内容的 Column 上时，点内容会冒泡到遮罩把浮层关掉（`build()` 里 exportMenu 的那段注释 `S2Editor.ets:2129-2131` 记过同样的坑）。

挂载点：`build()` 里紧跟背印面板之后、渲染锁之前（`S2Editor.ets:2165-2168`）：
```ts
if (this.materialOpen) {
  this.materialLayer()
}
```
→ 层级 = 盖在胶囊条/卡片行/导出层之上，但仍被"显影中"整页上锁层盖住（渲染期不许开浮层，与背印面板同规矩）。

### 「在市场中查看」为什么只是个文案行
`pages/S7Market.ets` 的类别与详情都是**页内状态**（`kind` / `detailId` 两个 `@Local`），既没有路由参数入口，也没有 AppStorage 键；`MainPage` 的 `currentTab` 同样是本地状态。本版明确禁止改 `S7Market`，因此"跳市场并定位到该材料"做不到——留了 `市场 › 胶片 › 彩色负片` 这样的路径文案，用户照着走两步就能到同一个地方。将来要做，需要一个 `AppStorage` 键（例如 `marketJump: {kind, id}`）由 S7Market 在 `aboutToAppear` 消费，那是另一版的事。

---

## §3 卡片右上角「!」

### 结构（三个页签同一套）
每张材料卡片的图片外面套一层 `Stack({ alignContent: Alignment.TopEnd })`，`Stack` 的宽高**完全等于原来的图片**，所以卡片尺寸一个 vp 都没变：

| 页签 | 卡片 | 图片尺寸 | Stack 宽高 | 卡片宽 |
|---|---|---|---|---|
| 胶片 tab0 | `filmCards()` `S2Editor.ets:2924-2948` | `96 × (deckTotal-26)` | 同图片 | `FILM_CARD_W = 100`（未动） |
| 边框 tab3 | `frameDeck()` `S2Editor.ets:3141-3174` | `round((deckTotal-26)*0.8) × (deckTotal-26)` | 同图片 | 图片宽 + 6（未动） |
| 相纸 tab4 | `paperDeck()` `S2Editor.ets:3216-3237` | 同上 | 同图片 | 图片宽 + 6（未动） |

「无边框」那一格不是材料（`frame:none`），**不加**「!」；隐藏/未开放的材料也照样有「!」（详情里正好显示 `v1.1`，比卡片上的 40% 透明度更有信息量）。

### 那颗「!」本体（`materialHelpBadge()`，`S2Editor.ets:2657-2677`）
```ts
Column() { Text('!').fontFamily(FONT_FAMILY).fontSize(12).fontColor(DARK.textTertiary) }
  .width(16).height(16).borderRadius(8).backgroundColor('#16FFFFFF')
  .justifyContent(FlexAlign.Center)
  .position({ right: -2, top: -2 })                        // 叠在图上，不占布局
  .responseRegion({ x: -4, y: -4, width: 24, height: 24 }) // 热区 24×24
  .accessibilityText(`材料详情：${name}`)
  .onClick(() => { if (!this.tapAllowed(`mat:${kind}:${id}`)) return; this.openMaterial(kind, id, preview) })
```
- **尺寸**：圆 16vp、字形 12vp → 满足上架审核"有语义的图标 ≥12vp"这条下限（参数区那颗是 15vp/12vp，因为标签行只有 16/20vp 高）。
- **不占布局**：`position` 是绝对定位，Stack 的尺寸只由图片决定 → 胶片卡仍是 100vp，边框/相纸卡仍是 `图宽+6`，挤不变形。
- **不会溢出被裁**：胶片卡图片 96 宽、卡 100 宽（左右各 2vp 余量），`right:-2` 正好落在卡片右边缘内侧；垂直方向 `deckTotal - 26` 的图在 `deckTotal` 高的行里居中，上方有余量，`top:-2` 不会被 `deckParams()` 的 `.clip(true)` 切掉。
- **视觉与参数区的「!」同一套**：同一个 `'!'` 字形、同一个 `DARK.textTertiary` 前景、同一层 `#16FFFFFF` 底盘，只有直径 15→16 的差别（材料卡上空间足够，取审核下限之上更稳）。
- **热区为什么只到 24 而不是 44**：卡片本身只有 26vp 高（`CARD_TEXT_H`），热区撑到 44 会盖住上下相邻卡片，把"切换材料"的点击抢掉。24×24 是"点得到"与"不误伤"的折中。

### 点「!」不会顺手切换材料（关键）
ArkUI 的 click 会从里往外冒泡到祖先节点的 `onClick`——编辑器里已有前车之鉴（`build()` 里 exportMenu 那段注释：点击子节点 `SaveButton` 时外层 Column 也收到 click，导致"点保存没反应"）。三张卡片的 Column 外层都有 `onClick`（换胶片 / 换边框 / 换相纸），所以：

1. 「!」自己先 `tapAllowed('mat:<kind>:<id>')` 节流（300ms，与全站同一张表，但 key 前缀 `mat:` 独立，不会吃掉卡片的 `film:` / `paper:` / `frame:` 点击）；
2. `openMaterial()` 记下 `materialBadgeAt = Date.now()`；
3. 三个卡片的 `onClick` 第一行都改成 `if (this.materialBadgeTapped()) return;`（`S2Editor.ets:2963 / 3189 / 3251`）——`TAP_GUARD_MS = 300` 内的卡片点击一律不认。

没用 `hitTestBehavior`：它只能拦住兄弟/子节点，拦不住**祖先**的 `onClick`；所以真正起作用的是这道时间闸。（`GestureGroup` 也不需要：这里没有多个手势竞争。）

### 状态与打开
```ts
@Local materialOpen / materialKind / materialId / materialPreview;   // S2Editor.ets:585-593
private materialBadgeAt: number = 0;                                 // 不参与渲染，不进 @Local
openMaterial(kind, id, preview) → 写入四个字段 + 打时间戳 + materialOpen = true
```
`preview` 取裸路径：胶片 `filmPreviewPath(id)`（`previewPaths`）、相纸 `paperPreviewPath(id)`（`paperPaths`）、边框 `framePreviewSrc(id)`；三者没渲染结果时都是 `''` → sheet 自动退回 `spk/covers/<prefix>_<id>.png`。

---

## §4 文案复用证据（sheet 用的是 marketData，不是新写的字符串）

```bash
$ cd app/entry/src/main/ets
$ grep -c "findMarket" components/MaterialDetailSheet.ets
15
$ grep -n "import.*marketData" components/MaterialDetailSheet.ets
17:import { findMarketFilm, findMarketFrame, findMarketPaper } from '../model/marketData';
```

组件里**一个字的品牌/参数/文案都没抄**：
```bash
$ for k in Kodak Fujifilm Ilford ISO 推出 颗粒; do printf "%-10s %s\n" "$k" "$(grep -c "$k" components/MaterialDetailSheet.ets)"; done
Kodak      0
Fujifilm   0
Ilford     0
ISO        0
推出       0
颗粒       0
```
（唯一命中"画幅"的 1 处在第 64 行的注释里，是解释 `group` 字段是什么。）

组件里所有字面量文本节点只有 4 个，全是 UI 标签，没有一条是材料描述：
```bash
$ grep -oE "Text\('[^']+'\)" components/MaterialDetailSheet.ets | sort -u
Text('关闭')
Text('在市场中查看')
Text('材料详情')
$ grep -oE 'Text\(`[^`]+`\)' components/MaterialDetailSheet.ets | sort -u
Text(`市场 › ${this.kindLabel()} › ${this.groupText()}`)
```
（`已支持` / `v1.1` 由 `tagText()` 返回，判据是 `marketData` 里的 `available`，与 `S7Market.ets:612-616` 的 `detailTag()` 同一判据；品牌、名称、`group`、`meta`、`desc` 全部来自 `findMarketFilm/findMarketPaper/findMarketFrame` 的返回值。）

id 集合对得上（编辑器卡片能点名到的每个 id，详情都能查到文案）：
```
$ python - <<'EOF'   # marketData 与 frameParams / materials 的 id 集合比对
frames market=10 editor=10 一致=True
materials ids=34  漏在 market 外的: []
EOF
```
市场文案本身也没漂：`check-market-data.py` 输出 `films: 27/27 、papers: 7/7 、frames: 10/10 、RESULT: PASS`（见 §5）。

---

## §5 门禁

```
$ bash engine-ohos/tests/arkts/run.sh
PASS 12/12                                                     # exit=0
$ python engine-ohos/scripts/check-invisibles.py .
没有不可见字符                                                  # exit=0
$ python engine-ohos/scripts/check-fr-table.py
FR 表实现位置：检查 88 个引用，问题 0 个                          # exit=0
$ python engine-ohos/scripts/check-market-data.py .
films: 数据 27 / 代码 27
papers: 数据 7 / 代码 7
frames: 数据 10 / 代码 10
RESULT: PASS（市场文案与材料表逐条对齐）                          # exit=0
$ python engine-ohos/scripts/check-rawrefs.py . engine-ohos/dist/LATENT-v0.33.0-arm64-sign.hap
spk/covers/film_${film.id}.png   模板引用 27 条
spk/covers/paper_${paper.id}.png 模板引用 7 条
spk/covers/frame_${frameId}.png  模板引用 10 条
$rawfile 共 6 处（含模板），未匹配 0 处                          # 动态拼的封面路径被识别为模板，不报错
$ python engine-ohos/scripts/check-covers.py . engine-ohos/dist/LATENT-v0.33.0-arm64-sign.hap
covers: 胶片 27/27 、相纸 7/7 、边框 10    profiles: 胶片 27/27 有对应 json
```

构建：
```
$ bash engine-ohos/scripts/build-hap.sh --app
...
> hvigor Finished :latent:assembleHap... after 1 ms
> hvigor BUILD SUCCESSFUL in 3 s 214 ms
==> 签名 HAP
==> verify-app
Digest verify result: true, DigestAlgorithm: SHA-256
==> verify: Verify success
==> 产物
  dist/LATENT-v0.33.0-arm64-unsigned.hap   27013148  728b6693  26M
  dist/LATENT-v0.33.0-arm64-sign.hap       27131880  31f53143  26M
  HAP 内 .spv: 44（期望 44）
```
（最终代码定稿后又重跑一次：`BUILD SUCCESSFUL in 12 s 952 ms` + 签名 + `verify-app success`，产物
`dist/LATENT-v0.33.0-arm64-sign.hap` 27131879 B、10:49 生成。）
版本号仍是 `0.33.0`（`app/AppScope/app.json5` 未动，产物名自动带出 `v0.33.0`）。

编译期告警（不是本次引入，构建仍 SUCCESSFUL，仅记录）：
- `S2Editor.ets:1753:3 Duplicate '@Builder' decorators for method are not allowed`——`infoRow()` 上方本来就叠着两个 `@Builder`（v0.32 遗留）；
- 一批 `getContext has been deprecated`（S8Storage / S6Settings 等）。
第一次构建曾报过 `SettingsPage.ets:33:12 build 只能有一个容器根节点`，重跑即消失（增量编译的脏状态；`build()` 直接返回 `S6Settings({...})` 是仓库既有写法，本次未触碰该文件）。

---

## §6 未验证 / 已知取舍

1. **没有真机，也没有截图**。仓库里没有 `mockRender` 之类的离线渲染脚本（`engine-ohos/scripts/shot-*.py` 全是走 hdc 抓真机帧的），所以 `MaterialDetailSheet` 的**打开态外观、430vp 的实际高度、小屏是否放得下**只有尺寸推导，没有像素证据。
2. **「!」在浅色照片上的可读性**是这次唯一让我犹豫的地方：按用户要求与参数区的「!」同款式（`DARK.textTertiary #7C8288` 字形 + `#16FFFFFF` 底盘）。在深色标签行上它的对比度是 5.06:1（对 `#0B0B0C`），没问题；但它现在压在**任意亮度的照片**上，最坏情况（底 ≈ `#808080`）只有 ≈1.0:1，等于看不见。要稳就得换成"深底 + 浅字"（例如底盘 `#99000000` + 字形 `#EDEDEF`，白图/灰图/黑底三种情况下都 ≥4.9:1），但那样就和参数区的「!」不是同一套了。本次按"同款式"的明确指示保留，**改一行就切**：`materialHelpBadge()` 里的 `.fontColor(DARK.textTertiary)` → `.fontColor(DARK.textPrimary)`，`backgroundColor('#16FFFFFF')` → `backgroundColor('#99000000')`。
3. **点击冒泡的防护是"时间闸"而不是"拦事件"**（ArkUI 没有拦祖先 click 的开关）。极端情况：用户点完「!」后在同一个 300ms 内又点卡片 → 那一下会被吞掉（表现为"点了没反应"，不会误切材料）。方向是正确的取舍。
4. **`responseRegion` 的负偏移**（`x:-4, y:-4`）在图片左上边缘外的那 4vp 是否真的可点，取决于 ArkUI 对外扩热区的裁剪行为；视觉圆本身 16vp 完全可点，不依赖这 4vp。
5. **「在市场中查看」跳不过去**（§2 末），只留了路径文案。
6. **「完成 / 全选」两个 label 胶囊的颜色改不了**（HDS 无 label 颜色入口），深底上是否与白色图标协调，只能等真机看。
7. **没跑**：真机上的「!」误触率、长列表横滑时「!」是否会跟着列表一起被拖拽误判为点击、sheet 打开时音频/渲染等后台行为。
8. **没改** `doc/05-开发文档/45-FR实现对照表.md`（不在本次允许改动范围内）；新增的 `components/MaterialDetailSheet.ets` 因此还没有 FR 行。`check-fr-table.py` 只校验已有引用，所以门禁仍绿。

---

## 摘要（12 行）

1. 首页「＋」改为白色：`S1Home.ets:388` 加 `.fontColor([DARK.textPrimary])`（`#EDEDEF`），并排的「多选」同步改白（`S1Home.ets:379`），否则一白一黑像被禁用。
2. 顶栏实底是 `#0B0B0C`（玻璃条透明时压 `bgBase`，无材质时退回 `#0B0B0C`），`#EDEDEF` 对比度 **16.83:1**；纯白是 19.67:1，没选是为了和标题字同一档亮度。
3. 删除保持 `TRASH_RED #FF453A`（对比度 5.78:1）；「完成 / 全选」是 label 胶囊，HDS 没有 label 颜色入口 → 改不了，已在报告说明。
4. `modules.abc` 回读：`#EDEDEF` / `#000000` / `#FF453A` 各 1 次（字符串池去重），唯一的 `#000000` 来自 S2Editor 全屏层底色，与顶栏无关。
5. 新增 `components/MaterialDetailSheet.ets`：`@Param kind/materialId/previewPath` + `@Event onClose`，大图→标题+徽标→分组+meta→desc→「在市场中查看」路径行。
6. 大图回退链与卡片同一条：本机渲染成片 → `spk/covers/<prefix>_<id>.png` → 空（不造占位图）；边框用 `Contain`，胶片/相纸用 `Cover`。
7. 用**自绘遮罩浮层**而不是 `bindSheet`：根节点的 bindSheet 槽位已被参数说明占用（`imprintLayer` 的老结论），层级在渲染锁之下。
8. 三个页签（胶片/边框/相纸）的每张卡片图片外套 `Stack(TopEnd)`，右上角叠 16vp 圆 + 12vp「!」，「无边框」那格不加。
9. 「!」用 `position({right:-2, top:-2})` 绝对定位，不占布局 → 胶片卡仍 100vp、边框/相纸卡仍 `图宽+6`；热区 24×24（不敢撑到 44，会盖住相邻卡）。
10. 点「!」不会切换材料：`mat:` 前缀节流 + `materialBadgeAt` 时间戳，三张卡的 `onClick` 首行 `if (this.materialBadgeTapped()) return;`（300ms）。
11. 文案零重复：`grep -c findMarket` = 15，组件内品牌/ISO/描述关键词命中 0，字面量 `Text` 只有「材料详情 / 关闭 / 在市场中查看 / 市场 › …」四个 UI 标签。
12. 构建 `BUILD SUCCESSFUL`（`LATENT-v0.33.0-arm64-sign.hap`，26M，`verify-app success`，44 个 .spv）；门禁 `run.sh 12/12`、`check-invisibles` 0、`check-fr-table` 88 引用 0 问题、`check-market-data PASS`、`check-rawrefs`/`check-covers` 全绿——**未做真机验证**。
