#!/usr/bin/env bash
# 做什么：把 `app/entry/src/main/ets/model/*.ets` 里的**纯函数**拉到 Node 上直接跑单测。
#         只挑没有 ArkTS 装饰器、没有 @kit import 的模块（目前是 frameParams）。
# 为什么：`ohosTest` 必须连设备；而这些函数错一个键名，引擎 `validate_delta` 就直接拒绝，
#         UI 只表现为"点了没反应"。用 Node 二十秒就能查出来。
# 用法：  bash engine-ohos/tests/arkts/run.sh
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${HERE}/../../.." && pwd)"
SRC="${ROOT}/app/entry/src/main/ets/model"
BUILD="${HERE}/.build"
rm -rf "${BUILD}" && mkdir -p "${BUILD}"

cp "${SRC}/frameParams.ets" "${BUILD}/frameParams.ts"
# frameParams 现在也 import SliderSpec（背印边距 spec），必须先于首组测试就位。
cp "${SRC}/paramSpec.ets" "${BUILD}/paramSpec.ts"
sed -i "s#from '\./paramSpec'#from './paramSpec.ts'#; s#^import { SliderSpec }#import type { SliderSpec }#" "${BUILD}/frameParams.ts"
cp "${SRC}/cropMath.ets" "${BUILD}/cropMath.ts"
cp "${SRC}/errorText.ets" "${BUILD}/errorText.ts"
cp "${SRC}/solveMath.ets" "${BUILD}/solveMath.ts"
cp "${SRC}/colorSpace.ets" "${BUILD}/colorSpace.ts"
cp "${SRC}/iccInject.ets" "${BUILD}/iccInject.ts"
# Sprint C1-b：EXIF 写入 / 水印（services 下的纯函数部分，去掉 @kit import 后可在 Node 跑）。
cp "${SRC}/../services/exifInject.ets" "${BUILD}/exifInject.ts"
# 源图 EXIF 解析器（v0.49.0）：无 @kit import，Node 直接跑同一份代码。
cp "${SRC}/../services/exifReader.ets" "${BUILD}/exifReader.ts"
# 导出 EXIF 纯装配层（v0.49.x）：单张/批量共用，Node 直接跑同一份代码。
cp "${SRC}/../services/exifExport.ets" "${BUILD}/exifExport.ts"
sed -i "s#from '\./exifInject'#from './exifInject.ts'#; s#from '\./exifReader'#from './exifReader.ts'#; s#from '\.\./model/materials'#from './materials.ts'#" "${BUILD}/exifExport.ts"
cp "${SRC}/../services/watermark.ets" "${BUILD}/watermark.ts"
sed -i "/^import .*@kit\./d" "${BUILD}/exifInject.ts" "${BUILD}/watermark.ts"
sed -i "s#from '\./exifReader'#from './exifReader.ts'#" "${BUILD}/exifInject.ts"
cp "${SRC}/rawGuard.ets" "${BUILD}/rawGuard.ts"
cp "${SRC}/splitMath.ets" "${BUILD}/splitMath.ts"
# 页面转场时长分档（审核第 3 条）：纯算术，无 @kit import。
cp "${SRC}/pageMotionMath.ets" "${BUILD}/pageMotionMath.ts"
# 首页多选「全选 / 全不选」三态算法：纯字符串数组运算，无 @kit import。
cp "${SRC}/selection.ets" "${BUILD}/selection.ts"
# R11 渲染中断：epoch 超车 / 单飞合并 / 防抖阈值 / 重试上限，纯数字与字符串，无 @kit import。
cp "${SRC}/renderLifecycle.ets" "${BUILD}/renderLifecycle.ts"
# 几何九键（v0.37.0）：中性判定 / 夹取 / 序列化 / 旋转后裁切坐标换算 / sameGeometry。
cp "${SRC}/geometryParams.ets" "${BUILD}/geometryParams.ts"
# v0.48.0 / C1-c：chip 状态键 ↔ 文案对照表（纯数据，无 import）。
cp "${SRC}/chipKeys.ets" "${BUILD}/chipKeys.ts"
# 导出保存位置（2026-11-09 审核）：picker 返回值 → saved/canceled/failed 三态判定。
cp "${SRC}/saveOutcome.ets" "${BUILD}/saveOutcome.ts"

echo "==> node ${BUILD}/frameParams.ts"
cd "${HERE}"
node --experimental-strip-types --no-warnings frameParams.test.mjs
echo "==> node ${BUILD}/cropMath.ts"
node --experimental-strip-types --no-warnings cropMath.test.mjs
echo "==> node ${BUILD}/rawGuard.ts"
node --experimental-strip-types --no-warnings rawGuard.test.mjs
echo "==> node ${BUILD}/splitMath.ts"
node --experimental-strip-types --no-warnings splitMath.test.mjs

# ---- 第二组：前期层（shoot）与印相层（print）的 delta 契约 ----
# 这两个模块 import 了 paramSpec 与 materials（都是纯数据/纯函数），一起拷过去就行。
cp "${SRC}/materials.ets" "${BUILD}/materials.ts"
cp "${SRC}/shootParams.ets" "${BUILD}/shootParams.ts"
cp "${SRC}/printParams.ets" "${BUILD}/printParams.ts"
cp "${SRC}/types.ets" "${BUILD}/types.ts"

# Node 的 ESM 必须带扩展名：`from './paramSpec'` 在浏览器/ArkTS 里合法，在 Node 里是找不到模块。
# 只改 import 路径，不动逻辑。
# 另外：`SliderSpec`/`FilmStock` 是 interface，Node 运行期没有对应导出，必须写成 `import type`。
sed -i "s#from '\./types'#from './types.ts'#; s#from '\./printParams'#from './printParams.ts'#; s#from '\./paramSpec'#from './paramSpec.ts'#; s#from '\./materials'#from './materials.ts'#;         s#^import { SliderSpec }#import type { SliderSpec }#; s#^import { FilmStock }#import type { FilmStock }#"   "${BUILD}/shootParams.ts" "${BUILD}/printParams.ts" "${BUILD}/solveMath.ts" "${BUILD}/frameParams.ts"

echo "==> node ${BUILD}/delta.test.mjs"
node --experimental-strip-types --no-warnings delta.test.mjs

echo "==> node ${BUILD}/errorText.test.mjs"
node --experimental-strip-types --no-warnings errorText.test.mjs

echo "==> node ${BUILD}/solveMath.test.mjs"
node --experimental-strip-types --no-warnings solveMath.test.mjs

echo "==> node ${BUILD}/colorSpace.test.mjs"
node --experimental-strip-types --no-warnings colorSpace.test.mjs

echo "==> node ${BUILD}/iccInject.test.mjs"
node --experimental-strip-types --no-warnings iccInject.test.mjs

echo "==> node ${BUILD}/exifInject.test.mjs"
node --experimental-strip-types --no-warnings exifInject.test.mjs

echo "==> node ${BUILD}/exifReader.test.mjs"
node --experimental-strip-types --no-warnings exif_reader.test.mjs

echo "==> node ${BUILD}/exifExport.ts"
node --experimental-strip-types --no-warnings exif_passthrough.test.mjs

echo "==> node ${BUILD}/watermark.test.mjs"
node --experimental-strip-types --no-warnings watermark.test.mjs

echo "==> node ${BUILD}/printui.test.mjs"
node --experimental-strip-types --no-warnings printui.test.mjs

echo "==> node ${BUILD}/paramsContract.test.mjs"
node --experimental-strip-types --no-warnings paramsContract.test.mjs

echo "==> node ${BUILD}/pageMotionMath.ts"
node --experimental-strip-types --no-warnings motion.test.mjs

echo "==> node ${BUILD}/selection.ts"
node --experimental-strip-types --no-warnings selection.test.mjs

echo "==> node ${BUILD}/renderLifecycle.ts"
node --experimental-strip-types --no-warnings renderLifecycle.test.mjs

echo "==> node ${BUILD}/geometryParams.ts"
node --experimental-strip-types --no-warnings geometryParams.test.mjs

# ---- 调色层（v0.35.0 起，v0.41.0 补进本脚本）：六支 / LGG / 曲线 / HSL 八带的纯函数契约 ----
# 之前只在手工 `node gradeParams.test.mjs` 时跑，v0.41.0 起纳入全绿门禁（40 + 35 项）。
echo "==> node gradeParams.test.mjs"
node --experimental-strip-types --no-warnings gradeParams.test.mjs

# ---- 批量导出（C1-d）：文件名清洗 / 进度文案 / applyPlan 顺序套用 ----
echo "==> node batch.test.mjs"
node --experimental-strip-types --no-warnings batch.test.mjs

# ---- 配方库内核（Sprint C1-a）：名称规则 / 损坏文件 / 导入补默认 / applyPlan 五组合 / reorder 幂等 ----
# 测试文件自己把 model/*.ets 拷成 .build/*.ts 并补扩展名，不依赖上面的拷贝顺序。
echo "==> node preset_test.mjs"
node --experimental-strip-types --no-warnings preset_test.mjs

# ---- 局部调整（LOCAL 层）：8 键 / 零开销 / 形状角度置灰 / 撤销快照 / 老配方默认 ----
echo "==> node localAdjust.test.mjs"
node --experimental-strip-types --no-warnings localAdjust.test.mjs

# ---- 状态键解耦（C1-c）：chip key ↔ 中文文案往返、未知输入不落中文 ----
echo "==> node chipKeys.test.mjs"
node --experimental-strip-types --no-warnings chipKeys.test.mjs

# ---- v0.48.3 小修批次：FR-141 读数输入解析 + FR-140 材料兼容闸（各 3 条） ----
echo "==> node compat.test.mjs"
node --experimental-strip-types --no-warnings compat.test.mjs

# ---- v0.49.0 审查修复：读取侧补齐 / 输入边界 / X-Trans 白名单 ----
cp "${SRC}/xtrans.ets" "${BUILD}/xtrans.ts"
echo "==> node ${BUILD}/normalize.test.mjs"
node --experimental-strip-types --no-warnings normalize.test.mjs
echo "==> node ${BUILD}/input.test.mjs"
node --experimental-strip-types --no-warnings input.test.mjs
echo "==> node ${BUILD}/xtrans.test.mjs"
node --experimental-strip-types --no-warnings xtrans.test.mjs

# ---- v0.49.1 F5/R2：导出 DI 前的会话重建判定（纯函数 + 源码顺序断言） ----
cp "${SRC}/exportPolicy.ets" "${BUILD}/exportPolicy.ts"
echo "==> node ${BUILD}/exportPolicy.ts"
node --experimental-strip-types --no-warnings export_di.test.mjs

# ---- 导出面板「分享」按需生成判定（shareUri 空 + 非运行中） ----
echo "==> node ${BUILD}/exportPolicy.ts (share)"
node --experimental-strip-types --no-warnings share.test.mjs

# ---- v0.49.0：135 半格双帧拼版（37:24 / 单格 18×24 / 1 mm 缝）+ 开关与配方往返 ----
cp "${SRC}/halfFrame.ets" "${BUILD}/halfFrame.ts"
sed -i "s#from '\./cropMath'#from './cropMath.ts'#; s#from '\./frameParams'#from './frameParams.ts'#" "${BUILD}/halfFrame.ts"
echo "==> node ${BUILD}/halfFrame.ts"
node --experimental-strip-types --no-warnings half_frame.test.mjs

# ---- 导出保存位置（2026-11-09 审核）：取消不得回退应用沙箱 ----
echo "==> node ${BUILD}/saveOutcome.ts"
node --experimental-strip-types --no-warnings saveOutcome.test.mjs

# ---- 新手教程（v0.49.x）：tour_seen 读写时机 / 步骤机推进回退 / 挖孔四块与气泡落点 ----
cp "${SRC}/tourGeometry.ets" "${BUILD}/tourGeometry.ts"
cp "${SRC}/../services/tour.ets" "${BUILD}/tour.ts"
sed -i "/^import .*@kit\./d" "${BUILD}/tour.ts"
echo "==> node ${BUILD}/tourGeometry.ts + tour.ts"
node --experimental-strip-types --no-warnings tour.test.mjs
